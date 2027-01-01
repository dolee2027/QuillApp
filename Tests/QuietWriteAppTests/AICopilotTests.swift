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

import Testing
import AppKit
@testable import QuietWrite
import QuietWriteCore

// MARK: - Fakes

/// 可编排的假聊天模型：记录每次请求的提示词，按顺序吐出预设的流式片段。
final class MockChatProvider: ChatProvider, @unchecked Sendable {
    let displayName = "Mock"
    private let lock = NSLock()
    private var responses: [[String]]
    private var prompts: [String] = []
    var chunkDelayNanoseconds: UInt64 = 0

    init(responses: [[String]]) {
        self.responses = responses
    }

    func setResponses(_ responses: [[String]], delayNanoseconds: UInt64 = 0) {
        lock.lock()
        self.responses = responses
        self.chunkDelayNanoseconds = delayNanoseconds
        lock.unlock()
    }

    func recordedPrompts() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return prompts
    }

    func stream(system: String?, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        let userContent = messages.last?.content ?? ""
        prompts.append(userContent)
        let chunks = responses.isEmpty ? ["（空）"] : responses.removeFirst()
        let delay = chunkDelayNanoseconds
        lock.unlock()
        return AsyncThrowingStream { continuation in
            Task {
                for chunk in chunks {
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    continuation.yield(chunk)
                    if delay > 0 {
                        do {
                            try await Task.sleep(nanoseconds: delay)
                        } catch {
                            continuation.finish(throwing: CancellationError())
                            return
                        }
                    }
                }
                continuation.finish()
            }
        }
    }
}

@MainActor
final class FakeSpeechService: SpeechRecognitionServicing {
    var isAvailable = true
    var authorization: SpeechAuthorizationStatus = .authorized
    var startError: Error? = nil
    private(set) var startedLocale: String? = nil
    private(set) var stopCount = 0
    private(set) var cancelCount = 0

    var emitPartial: ((String) -> Void)?
    var emitFinal: ((String) -> Void)?
    var emitError: ((String) -> Void)?

    func requestAuthorization() async -> SpeechAuthorizationStatus {
        authorization
    }

    func start(localeIdentifier: String,
               onPartial: @escaping (String) -> Void,
               onFinal: @escaping (String) -> Void,
               onError: @escaping (String) -> Void) throws {
        if let startError { throw startError }
        startedLocale = localeIdentifier
        emitPartial = onPartial
        emitFinal = onFinal
        emitError = onError
    }

    func stop() {
        stopCount += 1
    }

    func cancel() {
        cancelCount += 1
    }
}

// MARK: - AI copilot app-layer tests

@MainActor
@Suite("AI copilot", .serialized)
struct AICopilotTests {
    static let settings = AppSettings()
    static let theme = AppTheme.paper

    // MARK: Temp AppModel harness

    private struct TempHost {
        let model: AppModel
        let root: URL
        let previousRoot: String?

        func cleanup() {
            if let previousRoot {
                UserDefaults.standard.set(previousRoot, forKey: LibraryLayout.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LibraryLayout.defaultsKey)
            }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeTempHost() -> TempHost {
        // 测试进程不访问系统钥匙串，避免每次 swift test 弹出钥匙串密码授权框。
        KeychainStore.enableInMemoryStoreForTesting()
        _ = NSApplication.shared
        let previous = UserDefaults.standard.string(forKey: LibraryLayout.defaultsKey)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-ai-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        let model = AppModel()
        return TempHost(model: model, root: root, previousRoot: previous)
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    private func makePlanMessage(contextMarkdown: String = "## 当前文档：测试 / 第一节") -> AIMessage {
        var plan = AIPlan(title: "测试计划",
                          intro: "先分析再改写",
                          steps: [
                            AIPlanStep(id: "s1", title: "分析文本", detail: "先分析语气", kind: .analysis, selected: true),
                            AIPlanStep(id: "s2", title: "起草第二段", detail: "被取消勾选", kind: .draft, selected: false),
                            AIPlanStep(id: "s3", title: "改写结尾", detail: "再润色", kind: .revise, selected: true),
                          ],
                          state: .ready,
                          userRequest: "帮我改进这一节",
                          contextMarkdown: contextMarkdown)
        plan.steps[1].status = .skipped
        var assistant = AIMessage(id: "plan-msg", role: .assistant, text: "先分析再改写", action: .chat)
        assistant.plan = plan
        assistant.retryRequest = "帮我改进这一节"
        assistant.retryMode = .plan
        return assistant
    }

    @Test func planExecutesSelectedStepsInOrderAndSkipsUnchecked() async {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["第一步", "产出"], ["第一段", "完成"]])
        model.chatProviderOverride = provider
        let assistant = makePlanMessage()
        model.messages = [AIMessage(id: "u1", role: .user, text: "帮我改进这一节"), assistant]

        model.executePlan(messageID: "plan-msg")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.first(where: { $0.id == "plan-msg" })?.plan?.state == .done }
        #expect(finished)

        let plan = model.messages.first(where: { $0.id == "plan-msg" })?.plan
        #expect(plan?.state == .done)
        #expect(plan?.steps[0].status == .done)
        #expect(plan?.steps[0].output == "第一步产出")
        #expect(plan?.steps[1].status == .skipped)
        #expect(plan?.steps[1].output == "")
        #expect(plan?.steps[2].status == .done)
        #expect(plan?.steps[2].output == "第一段完成")
        #expect(plan?.completedCount == 2)

        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 2)
        #expect(prompts[0].contains("分析文本"))
        #expect(prompts[0].contains("写作计划「测试计划」"))
        #expect(prompts[0].contains("当前文档：测试"))
        // 第二步（s3）拿到第一步的产出作为衔接，且被跳过的 s2 不会被发送。
        #expect(prompts[1].contains("改写结尾"))
        #expect(prompts[1].contains("第一步产出"))
        #expect(!prompts[1].contains("起草第二段"))
    }

    @Test func stoppingPlanKeepsPartialOutputAndCanResume() async {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["部分产出"]])
        provider.chunkDelayNanoseconds = 2_000_000_000
        model.chatProviderOverride = provider
        var assistant = makePlanMessage()
        assistant.plan?.steps[1].selected = true
        assistant.plan?.steps[1].status = .pending
        model.messages = [AIMessage(id: "u1", role: .user, text: "帮我改进这一节"), assistant]

        model.executePlan(messageID: "plan-msg")
        let gotFirstChunk = await waitUntil { model.messages.first(where: { $0.id == "plan-msg" })?.plan?.steps[0].output == "部分产出" }
        #expect(gotFirstChunk)
        model.stopStreaming()
        let stopped = await waitUntil { !model.isStreamingAI && model.aiTask == nil }
        #expect(stopped)
        // 等被取消的任务收尾。
        try? await Task.sleep(nanoseconds: 80_000_000)

        var plan = model.messages.first(where: { $0.id == "plan-msg" })?.plan
        #expect(plan?.state == .stopped)
        #expect(plan?.steps[0].status == .done)
        #expect(plan?.steps[0].output == "部分产出")
        #expect(plan?.steps[1].status == .pending)
        #expect(model.messages.first(where: { $0.id == "plan-msg" })?.errorText == "已停止")

        // 继续执行：只跑未完成的步骤，已完成的产出保留。
        provider.setResponses([["第二", "段完成"], ["第三段完成"]], delayNanoseconds: 0)
        model.executePlan(messageID: "plan-msg")
        let resumed = await waitUntil { !model.isStreamingAI && model.messages.first(where: { $0.id == "plan-msg" })?.plan?.state == .done }
        #expect(resumed)
        plan = model.messages.first(where: { $0.id == "plan-msg" })?.plan
        #expect(plan?.state == .done)
        #expect(plan?.steps[0].output == "部分产出")
        #expect(plan?.steps[1].output == "第二段完成")
        #expect(plan?.steps[2].output == "第三段完成")
        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 3)
        #expect(prompts[1].contains("起草第二段"))
        #expect(prompts[1].contains("部分产出"))
        #expect(prompts[2].contains("改写结尾"))
        #expect(prompts[2].contains("第二段完成"))
    }

    @Test func planStepsCanBeToggledBeforeExecution() {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        let assistant = makePlanMessage()
        model.messages = [AIMessage(id: "u1", role: .user, text: "帮我改进这一节"), assistant]

        model.togglePlanStep(messageID: "plan-msg", stepID: "s1")
        var plan = model.messages.first(where: { $0.id == "plan-msg" })?.plan
        #expect(plan?.steps[0].selected == false)
        #expect(plan?.steps[0].status == .skipped)
        #expect(plan?.selectedCount == 1)

        model.togglePlanStep(messageID: "plan-msg", stepID: "s1")
        plan = model.messages.first(where: { $0.id == "plan-msg" })?.plan
        #expect(plan?.steps[0].selected == true)
        #expect(plan?.steps[0].status == .pending)

        model.adjustPlan(messageID: "plan-msg")
        #expect(model.composerText.contains("分析文本"))
        #expect(model.composerText.contains("测试计划"))

        model.discardPlan(messageID: "plan-msg")
        #expect(model.messages.isEmpty)
    }

    @Test func modelProfilesSwitchAndPersist() throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model

        let firstOrder = model.addChatProfile(presetID: "deepseek", name: "精修", model: "deepseek-chat")
        let secondOrder = model.addChatProfile(presetID: "openai", name: "", model: "gpt-4o-mini")
        #expect(model.settings.chatProfiles.count == 2)
        #expect(model.settings.activeChatProfileID == secondOrder)
        #expect(model.activeChatConfig.model == "gpt-4o-mini")
        #expect(model.activeChatConfig.kind == .openAICompatible)
        #expect(model.isChatConfigured)
        #expect(model.chatModelLabel.contains("gpt-4o-mini"))

        model.selectChatProfile(id: firstOrder)
        #expect(model.settings.activeChatProfileID == firstOrder)
        #expect(model.activeChatConfig.model == "deepseek-chat")
        #expect(model.settings.chat.model == "deepseek-chat")

        model.updateChatProfile(id: secondOrder,
                                name: "快速问答",
                                presetID: "openai",
                                kind: .openAICompatible,
                                baseURL: "https://api.openai.com/v1",
                                model: "gpt-4o")
        let updated = model.settings.chatProfiles.first(where: { $0.id == secondOrder })
        #expect(updated?.name == "快速问答")
        #expect(updated?.model == "gpt-4o")
        #expect(model.activeChatConfig.model == "deepseek-chat")

        // 重新从磁盘读取设置，确认模型列表与当前选择都持久化。
        let reloaded = SettingsStore(url: LibraryLayout.librarySettingsURL(host.root)).load()
        #expect(reloaded.chatProfiles.count == 2)
        #expect(reloaded.activeChatProfileID == firstOrder)
        #expect(reloaded.chatProfiles.first(where: { $0.id == secondOrder })?.displayName == "快速问答")
        #expect(reloaded.chat.model == "deepseek-chat")

        // 删除当前模型后回退到剩余的第一个。
        model.deleteChatProfile(id: firstOrder)
        #expect(model.settings.chatProfiles.count == 1)
        #expect(model.settings.activeChatProfileID == secondOrder)
        #expect(model.activeChatConfig.model == "gpt-4o")
        // 只剩一套时拒绝删除。
        model.deleteChatProfile(id: secondOrder)
        #expect(model.settings.chatProfiles.count == 1)

        model.setAIMode(.plan)
        #expect(model.settings.aiMode == .plan)
        let reloadedMode = SettingsStore(url: LibraryLayout.librarySettingsURL(host.root)).load()
        #expect(reloadedMode.aiMode == .plan)
    }

    @Test func contextAttachmentsRespectBudgetAndBecomeCitable() throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model

        // 长文本文件按单文件预算截断。
        let longURL = host.root.appendingPathComponent("long.txt")
        let longText = String(repeating: "长文内容。", count: 2600) // 13000 字 > 12000
        try longText.write(to: longURL, atomically: true, encoding: .utf8)
        model.addFileAttachment(url: longURL)
        #expect(model.composerContext.count == 1)
        let fileItem = try #require(model.composerContext.first)
        #expect(fileItem.kind == .file)
        #expect(fileItem.truncated)
        #expect(fileItem.content.count < longText.count)
        #expect(fileItem.content.hasPrefix("长文内容。"))

        // 图片附件按最长边缩放并保留缩略图。
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 2400, height: 1200)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 2400, height: 1200).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try #require(rep.representation(using: .png, properties: [:]))
        model.addImageAttachment(data: png, name: "大图.png")
        let imageItem = try #require(model.composerContext.first(where: { $0.kind == .image }))
        let image = try #require(imageItem.image)
        #expect(image.mimeType == "image/jpeg")
        #expect(image.data.count <= 4_000_000)
        #expect(imageItem.thumbnailData != nil)
        let normalized = try #require(NSImage(data: image.data))
        var rect = CGRect(origin: .zero, size: normalized.size)
        let cg = try #require(normalized.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        #expect(max(cg.width, cg.height) <= 1600 && max(cg.width, cg.height) >= 1590)
        #expect(model.resolveImages(model.composerContext).count == 1)

        // 资料作为可引用材料。
        let note = Note(id: "n1", title: "深度工作", body: "专注是一种需要训练的能力。")
        model.notes = [note]
        model.addNoteContext(noteID: "n1")
        let noteItem = try #require(model.composerContext.first(where: { $0.kind == .note }))
        let noteAttachment = try #require(model.resolveAttachments([noteItem]).first)
        #expect(noteAttachment.noteID == "n1")
        #expect(noteAttachment.title == "深度工作")
        #expect(noteAttachment.content.contains("专注是一种需要训练的能力"))

        // 多份文件共享总预算：超出的部分被截断而不是丢弃。
        let big = String(repeating: "甲", count: 11000)
        let items = (0..<3).map { index in
            AIContextItem(kind: .file, title: "f\(index).txt", content: big)
        }
        let resolved = model.resolveAttachments(items)
        #expect(resolved.count == 3)
        #expect(resolved[0].truncated == false)
        let total = resolved.reduce(0) { $0 + $1.content.count }
        #expect(total <= AICopilotTests.totalBudgetWithSuffixMargin)
        #expect(resolved[2].truncated)
        #expect(resolved[2].content.count < 2600)
        #expect(!resolved[2].content.isEmpty)

        // chip 摘要带截断标记；选择 / 剪贴板同类型替换而不是堆积。
        let summaries = model.contextSummaries(for: items)
        #expect(summaries.count == 3)
        #expect(summaries.allSatisfy { $0.truncated == true })
        model.addSelectionContext()
        model.composerContext.removeAll()
        model.composerText = ""
        model.addMessageContext(messageID: "missing")
        #expect(model.composerContext.isEmpty)
    }

    static var totalBudgetWithSuffixMargin: Int { AppModel.aiContextTotalBudget + 80 }

    // MARK: Voice input state machine

    @Test func voiceInputStateMachineWithFakeService() async {
        let service = FakeSpeechService()
        let controller = VoiceInputController(service: service, maxDuration: 60)
        var updates: [String] = []
        controller.onTranscriptUpdate = { text in updates.append(text) }

        controller.start()
        let listening = await waitUntil { controller.state == .listening }
        #expect(listening)
        #expect(controller.isBusy)
        #expect(service.startedLocale != nil)

        service.emitPartial?("你好")
        #expect(controller.transcript == "你好")
        #expect(updates == ["你好"])
        service.emitPartial?("你好，写作")
        #expect(updates.last == "你好，写作")

        // 再点一次：结束录音并等待最终结果。
        controller.toggle()
        #expect(service.stopCount == 1)
        #expect(controller.state == .finishing)
        service.emitFinal?("你好，写作助手")
        #expect(controller.state == .idle)
        #expect(controller.transcript == "你好，写作助手")
        #expect(updates.last == "你好，写作助手")
        #expect(!controller.isBusy)

        // 权限被拒绝。
        service.authorization = .denied
        controller.start()
        let denied = await waitUntil { controller.state == .denied }
        #expect(denied)
        #expect(controller.hintText != nil)

        // 设备不支持。
        service.isAvailable = false
        controller.start()
        #expect(controller.state == .unavailable)
        #expect(controller.hintText != nil)
        service.isAvailable = true

        // 启动失败进入 error 状态。
        service.authorization = .authorized
        service.startError = VoiceInputError.audioEngine("模拟音频错误")
        controller.start()
        let errored = await waitUntil { controller.state == .error("模拟音频错误") }
        #expect(errored)
        #expect(controller.hintText?.contains("模拟音频错误") == true)

        // 正在聆听时强制取消。
        service.startError = nil
        controller.start()
        let listeningAgain = await waitUntil { controller.state == .listening }
        #expect(listeningAgain)
        controller.cancel()
        #expect(controller.state == .idle)
        #expect(service.cancelCount >= 1)
    }

    // MARK: Inserting AI output into the editor

    private struct EditorHarness {
        let controller: EditorController
        let textView: CompositionTextView
        let container: EditorContainerView
        let coordinator: EditorView.Coordinator
        let window: NSWindow
    }

    private func makeEditorHarness(controller injected: EditorController? = nil) -> EditorHarness {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let container = EditorContainerView(frame: frame)
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)

        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 100), textContainer: textContainer)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.drawsBackground = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.textContainerInset = NSSize(width: 0, height: 56)
        tv.configure(settings: AICopilotTests.settings, theme: AICopilotTests.theme)
        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        let controller = injected ?? EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        coordinator.lastSettings = AICopilotTests.settings
        coordinator.lastTheme = AICopilotTests.theme
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)
        return EditorHarness(controller: controller, textView: tv, container: container, coordinator: coordinator, window: window)
    }

    @Test func generatedTextInsertsAsCleanParagraphWithCitationsAndUndo() throws {
        let h = makeEditorHarness()
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: "第一段原文。")])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        let length = (h.textView.string as NSString).length
        h.textView.setSelectedRange(NSRange(location: length, length: 0))
        let note = Note(id: "n1", title: "深度工作")
        let generated = "注意力是写作的货币，见{{cite:n1}}。\n\n第二段随后的展开。"

        let inserted = h.controller.insertGeneratedText(generated, notesByID: ["n1": note])
        #expect(inserted)
        var merged = try #require(h.controller.currentMerged())
        #expect(merged.paragraphs.count == 3)
        #expect(merged.paragraphs[0].paragraph.text == "第一段原文。")
        #expect(merged.paragraphs[1].paragraph.style == .body)
        #expect(merged.paragraphs[1].paragraph.text == "注意力是写作的货币，见〔《深度工作》〕。")
        #expect(merged.paragraphs[1].paragraph.citations.first?.noteID == "n1")
        #expect(merged.paragraphs[2].paragraph.text == "第二段随后的展开。")
        #expect(merged.paragraphs.allSatisfy { $0.sectionID == "s1" })

        // 生成内容写回正文后可以撤销。
        let undo = try #require(h.window.undoManager ?? h.textView.undoManager)
        #expect(undo.canUndo)
        undo.undo()
        merged = try #require(h.controller.currentMerged())
        #expect(merged.paragraphs.count == 1)
        #expect(merged.paragraphs[0].paragraph.text == "第一段原文。")
    }

    @Test func answerOnlyModeExcludesAutoSelectionAndPreservesModeOnRetry() async throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["这是一个回答。"]])
        model.chatProviderOverride = provider

        var settings = model.settings
        settings.aiMode = .answerOnly
        model.applySettings(settings)
        #expect(SettingsStore(url: LibraryLayout.librarySettingsURL(host.root)).load().aiMode == .answerOnly)

        let h = makeEditorHarness(controller: model.editor)
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: "绝密选区ALPHA的独特内容。")])
        model.editor.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        h.textView.setSelectedRange(NSRange(location: 0, length: (h.textView.string as NSString).length))

        model.addDroppedText("手动附加的贝塔材料")
        model.sendChat("这段在说什么？")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.count >= 2 }
        #expect(finished)

        let assistant = try #require(model.messages.last)
        #expect(assistant.mode == .answerOnly)
        #expect(assistant.retryMode == .answerOnly)
        #expect(assistant.plan == nil)
        #expect(assistant.suggestion == nil)
        #expect(assistant.text == "这是一个回答。")
        #expect(model.messages[model.messages.count - 2].mode == .answerOnly)

        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 1)
        #expect(prompts[0].contains("以下是本次提供的参考材料与上下文"))
        #expect(prompts[0].contains("手动附加的贝塔材料"))
        #expect(!prompts[0].contains("绝密选区ALPHA"))
        #expect(!prompts[0].contains("### 目标段落"))

        provider.setResponses([["重试回答"]])
        model.retryChat(messageID: assistant.id)
        let retried = await waitUntil { !model.isStreamingAI && provider.recordedPrompts().count == 2 }
        #expect(retried)
        #expect(model.messages.last?.mode == .answerOnly)
        #expect(model.messages.last?.text == "重试回答")
        #expect(!provider.recordedPrompts()[1].contains("绝密选区ALPHA"))
    }

    @Test func keychainInMemoryStoreIsIsolated() {
        KeychainStore.enableInMemoryStoreForTesting()
        #expect(KeychainStore.read(account: "test.account").isEmpty)
        #expect(KeychainStore.save("secret", account: "test.account"))
        #expect(KeychainStore.read(account: "test.account") == "secret")
        KeychainStore.delete(account: "test.account")
        #expect(KeychainStore.read(account: "test.account").isEmpty)
    }

    @Test func addSelectionToAIComposerCapturesSelectionAndRevealsPanel() throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.aiPanelVisible = false

        let h = makeEditorHarness(controller: model.editor)
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: "这段话要送给 AI。")])
        model.editor.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        h.textView.setSelectedRange(NSRange(location: 0, length: (h.textView.string as NSString).length))

        model.addSelectionToAIComposer()
        #expect(model.aiPanelVisible)
        let item = try #require(model.composerContext.first)
        #expect(item.kind == .selection)
        #expect(item.content == "这段话要送给 AI。")

        // 重复加入同一选区不会重复堆叠。
        model.addSelectionToAIComposer()
        #expect(model.composerContext.count == 1)
    }

    @Test func customAndImportedSkillsPersistSelectAndDelete() throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model

        #expect(model.allSkills.count == AISkillCatalog.builtIn.count)
        let created = try #require(model.addCustomSkill(name: "我的技能", summary: "说明", instruction: "只整理，不续写。"))
        #expect(model.activeSkillID == created.id)
        #expect(model.activeSkill?.name == "我的技能")
        #expect(SettingsStore(url: LibraryLayout.librarySettingsURL(host.root)).load().customSkills.map(\.name) == ["我的技能"])

        // 导入外部技能 JSON：保留名称与指令，忽略外部尝试伪装成内置技能的 id。
        let file = host.root.appendingPathComponent("external.qwskill")
        let json = """
        {"id":"builtin.organize-excerpts","name":"外部导入","summary":"外部","instruction":"保持原文，不续写。","symbol":"book"}
        """
        try Data(json.utf8).write(to: file)
        let imported = try #require(model.importSkill(from: file))
        #expect(imported.name == "外部导入")
        #expect(imported.isBuiltin == false)
        #expect(imported.id != AISkillCatalog.excerptSkillID)
        #expect(imported.id.hasPrefix("skill"))
        #expect(model.activeSkillID == imported.id)
        #expect(model.allSkills.contains(where: { $0.id == imported.id }))

        // 无效文件不改变技能列表。
        let bad = host.root.appendingPathComponent("bad.json")
        try Data("{\"name\":\"缺少指令\"}".utf8).write(to: bad)
        #expect(model.importSkill(from: bad) == nil)
        #expect(model.allSkills.count == AISkillCatalog.builtIn.count + 2)
        #expect(model.aiNotice != nil)

        model.setActiveSkill(id: AISkillCatalog.excerptSkillID)
        #expect(model.activeSkill?.id == AISkillCatalog.excerptSkillID)
        model.deleteCustomSkill(id: imported.id)
        #expect(!model.allSkills.contains(where: { $0.id == imported.id }))
        // 删除当前技能会清空选择。
        model.setActiveSkill(id: created.id)
        model.deleteCustomSkill(id: created.id)
        #expect(model.activeSkillID == nil)
    }

    @Test func excerptSkillProducesReplaceSuggestionFromSelection() async throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["• 第一条整理后的摘录。\n• 第二条整理后的摘录。"]])
        model.chatProviderOverride = provider

        let h = makeEditorHarness(controller: model.editor)
        let original = "第一条 整理后的摘录，\n第二条整理后的摘录"
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: original)])
        model.editor.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        h.textView.setSelectedRange(NSRange(location: 0, length: (original as NSString).length))

        model.setActiveSkill(id: AISkillCatalog.excerptSkillID)
        model.sendChat("")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.count >= 2 }
        #expect(finished)
        #expect(model.activeSkillID == nil)

        let assistant = try #require(model.messages.last)
        let suggestion = try #require(assistant.suggestion)
        #expect(suggestion.action == .skill)
        #expect(suggestion.title == "整理读书摘录")
        #expect(suggestion.skillID == AISkillCatalog.excerptSkillID)
        #expect(suggestion.originalText == original)
        #expect(suggestion.replacement == "• 第一条整理后的摘录。\n• 第二条整理后的摘录。")
        #expect(assistant.action == .skill)

        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 1)
        #expect(prompts[0].contains("整理读书摘录"))
        #expect(prompts[0].contains("请使用技能「整理读书摘录」"))
        #expect(prompts[0].contains("目标段落"))

        model.acceptSuggestion(messageID: assistant.id)
        let merged = try #require(model.editor.currentMerged())
        let text = merged.paragraphs.map { $0.paragraph.text }.joined(separator: "\n")
        #expect(text.contains("• 第一条整理后的摘录。"))
        #expect(text.contains("第二条整理后的摘录"))
    }

    @Test func focusModeWorksInResearchWorkspace() throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model

        _ = model.createWork(name: "资料专注测试")
        let project = try model.researchStore.loadLibrary()
        let saved = try model.researchStore.save(Note(title: "专注资料", project: project.id, folder: "日常笔记"))
        model.refreshNotesFromDisk()
        model.openNote(id: saved.id)

        #expect(model.isNoteWorkspace)
        #expect(model.canEnterFocus)
        model.enterFocus()
        #expect(model.isFocusMode)
        #expect(model.isNoteWorkspace)
        #expect(model.activeEditor === model.noteEditor)
        // 资料区专注态不显示写作项目的大纲浮层。
        model.toggleFocusOutline()
        #expect(!model.isFocusOutlineVisible)
        #expect(model.handleEscape())
        #expect(!model.isFocusMode)
        #expect(model.isNoteWorkspace)
    }

    @Test func standardChatHasNoDefaultContextAndKeepsManualContext() async throws {
        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["回答。"]])
        model.chatProviderOverride = provider

        let h = makeEditorHarness(controller: model.editor)
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: "绝密段落GAMMA的独特内容。")])
        model.editor.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        h.textView.setSelectedRange(NSRange(location: 0, length: (h.textView.string as NSString).length))

        model.sendChat("这段在说什么？")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.count >= 2 }
        #expect(finished)
        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 1)
        #expect(!prompts[0].contains("绝密段落GAMMA"))
        #expect(!prompts[0].contains("### 目标段落"))
        #expect(!prompts[0].contains("### 相邻上下文"))

        // 手动添加上下文仍照常发送，并在发送后清空待用清单。
        model.addSelectionToAIComposer()
        #expect(model.composerContext.count == 1)
        provider.setResponses([["手动上下文回答。"]])
        model.sendChat("请说明这段")
        let finished2 = await waitUntil { !model.isStreamingAI && provider.recordedPrompts().count == 2 }
        #expect(finished2)
        #expect(provider.recordedPrompts()[1].contains("绝密段落GAMMA"))
        #expect(model.composerContext.isEmpty)
    }

    @Test func aiComposerHeightClampsAndPersists() throws {
        #expect(AIComposerMetrics.clamp(10, min: AIComposerMetrics.minComposerHeight, max: 420) == AIComposerMetrics.minComposerHeight)
        #expect(AIComposerMetrics.maxComposerHeight(available: 300) == 160)
        #expect(AIComposerMetrics.maxComposerHeight(available: 900) == AIComposerMetrics.maxComposerHeight)

        let host = makeTempHost()
        defer { host.cleanup() }
        let model = host.model
        #expect(model.settings.aiComposerHeight == AIComposerMetrics.defaultComposerHeight)
        model.setAIComposerHeight(260, persist: true)
        let loaded = SettingsStore(url: LibraryLayout.librarySettingsURL(host.root)).load()
        #expect(loaded.aiComposerHeight == 260)

        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"paper"}"#.utf8))
        #expect(legacy.aiComposerHeight == AIComposerMetrics.defaultComposerHeight)
    }
}
