// Copyright 2026 Quill contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import AVFoundation
import Speech
import QuietWriteCore

enum SpeechAuthorizationStatus: Equatable {
    case authorized
    case denied
    case restricted
    case unavailable
}

/// 可注入的语音识别服务，便于在测试中替换系统 API。
@MainActor
protocol SpeechRecognitionServicing: AnyObject {
    var isAvailable: Bool { get }
    func requestAuthorization() async -> SpeechAuthorizationStatus
    func start(localeIdentifier: String,
               onPartial: @escaping (String) -> Void,
               onFinal: @escaping (String) -> Void,
               onError: @escaping (String) -> Void) throws
    func stop()
    func cancel()
}

enum VoiceInputError: LocalizedError {
    case unavailable
    case audioEngine(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: return "当前设备或语言暂不支持语音识别"
        case .audioEngine(let message): return message
        }
    }
}

/// 语音输入状态机：点击麦克风开始 / 再点或 Esc 结束并定稿；约 60 秒自动结束。
@MainActor
final class VoiceInputController: ObservableObject {
    enum State: Equatable {
        case idle
        case requestingPermission
        case listening
        case finishing
        case denied
        case unavailable
        case error(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var transcript: String = ""
    /// 每次部分 / 最终识别结果更新时回调（传入本次会话识别到的文本）。
    var onTranscriptUpdate: ((String) -> Void)?

    private let service: SpeechRecognitionServicing
    private let maxDuration: TimeInterval
    private var authTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?

    init(service: SpeechRecognitionServicing? = nil, maxDuration: TimeInterval = 60) {
        self.service = service ?? SystemSpeechService()
        self.maxDuration = maxDuration
    }

    var isBusy: Bool {
        switch state {
        case .listening, .requestingPermission, .finishing: return true
        default: return false
        }
    }

    var isListening: Bool { state == .listening }

    var hintText: String? {
        switch state {
        case .denied: return "未获得麦克风或语音识别权限，请到系统设置 → 隐私与安全性中允许；也可使用系统「编辑 → 开始听写」。"
        case .unavailable: return "当前设备或语言暂不支持语音识别，请直接键盘输入。"
        case .error(let message): return "语音输入失败：\(message)"
        default: return nil
        }
    }

    func toggle() {
        if isBusy { stop() } else { start() }
    }

    func start() {
        switch state {
        case .idle, .denied, .unavailable, .error:
            break
        case .requestingPermission, .listening, .finishing:
            return
        }
        if !service.isAvailable {
            state = .unavailable
            return
        }
        transcript = ""
        state = .requestingPermission
        authTask?.cancel()
        authTask = Task { [weak self] in
            guard let self else { return }
            let auth = await self.service.requestAuthorization()
            guard !Task.isCancelled, self.state == .requestingPermission else { return }
            switch auth {
            case .authorized:
                self.beginListening()
            case .denied, .restricted:
                self.state = .denied
            case .unavailable:
                self.state = .unavailable
            }
        }
    }

    private func beginListening() {
        let locale = L10n.language.speechLocaleIdentifier
        do {
            try service.start(localeIdentifier: locale,
                              onPartial: { [weak self] text in self?.handlePartial(text) },
                              onFinal: { [weak self] text in self?.handleFinal(text) },
                              onError: { [weak self] message in self?.handleError(message) })
            state = .listening
            limitTask?.cancel()
            limitTask = Task { [weak self] in
                guard let self else { return }
                let nanos = UInt64(max(1, self.maxDuration) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                if Task.isCancelled { return }
                if self.state == .listening { self.stop() }
            }
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func handlePartial(_ text: String) {
        guard state == .listening || state == .finishing else { return }
        transcript = text
        onTranscriptUpdate?(text)
    }

    private func handleFinal(_ text: String) {
        guard state == .listening || state == .finishing else { return }
        if !text.isEmpty {
            transcript = text
            onTranscriptUpdate?(text)
        }
        finish()
    }

    private func handleError(_ message: String) {
        guard state == .listening else { return }
        service.cancel()
        state = .error(message)
    }

    /// 结束录音并等待最终识别结果；短暂超时后以已有文本定稿。
    func stop() {
        if state == .requestingPermission {
            authTask?.cancel()
            authTask = nil
            state = .idle
            return
        }
        guard state == .listening else { return }
        service.stop()
        state = .finishing
        finishTask?.cancel()
        finishTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            guard let self, self.state == .finishing else { return }
            self.finish()
        }
    }

    private func finish() {
        finishTask?.cancel()
        finishTask = nil
        limitTask?.cancel()
        limitTask = nil
        authTask = nil
        if state == .listening || state == .finishing || state == .requestingPermission {
            state = .idle
        }
    }

    /// 强制取消并清理音频（关闭面板 / 切换工程等）。
    func cancel() {
        finish()
        service.cancel()
        state = .idle
    }
}

/// 系统语音识别实现：SFSpeechRecognizer（中文优先）+ AVAudioEngine。
@MainActor
final class SystemSpeechService: NSObject, SpeechRecognitionServicing {
    private var recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var cancelled = false

    var isAvailable: Bool {
        SFSpeechRecognizer(locale: Locale(identifier: L10n.language.speechLocaleIdentifier))?.isAvailable ?? false
    }

    func requestAuthorization() async -> SpeechAuthorizationStatus {
        let micGranted = await requestMicrophoneAccess()
        guard micGranted else { return .denied }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                switch status {
                case .authorized: continuation.resume(returning: .authorized)
                case .denied: continuation.resume(returning: .denied)
                case .restricted: continuation.resume(returning: .restricted)
                case .notDetermined: continuation.resume(returning: .denied)
                @unknown default: continuation.resume(returning: .unavailable)
                }
            }
        }
    }

    private func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    func start(localeIdentifier: String,
               onPartial: @escaping (String) -> Void,
               onFinal: @escaping (String) -> Void,
               onError: @escaping (String) -> Void) throws {
        cancel()
        cancelled = false
        let preferred = Locale(identifier: localeIdentifier)
        let recognizer = SFSpeechRecognizer(locale: preferred)
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
            ?? SFSpeechRecognizer(locale: Locale.current)
        guard let recognizer, recognizer.isAvailable else {
            throw VoiceInputError.unavailable
        }
        self.recognizer = recognizer

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = false
        }
        self.request = request

        let engine = AVAudioEngine()
        self.audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceInputError.audioEngine(L("没有检测到可用的麦克风输入"))
        }
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            self.audioEngine = nil
            throw VoiceInputError.audioEngine(error.localizedDescription)
        }

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.cancelled else { return }
                    if isFinal {
                        onFinal(text)
                    } else if !text.isEmpty {
                        onPartial(text)
                    }
                    if let errorMessage, !isFinal {
                        self.finishAudio()
                        onError(errorMessage)
                    }
                }
            }
        }
    }

    private func finishAudio() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        request?.endAudio()
    }

    func stop() {
        finishAudio()
    }

    func cancel() {
        cancelled = true
        finishAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
    }
}
