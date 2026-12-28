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

public struct ChatImage: Equatable, Sendable {
    public var mimeType: String
    public var data: Data

    public init(mimeType: String, data: Data) {
        self.mimeType = mimeType
        self.data = data
    }

    public var base64: String {
        data.base64EncodedString()
    }

    public var dataURL: String {
        "data:\(mimeType);base64,\(base64)"
    }
}

public struct ChatMessage: Equatable, Identifiable, Sendable {
    public enum Role: String, Codable, Sendable {
        case system
        case user
        case assistant
    }

    public var id: String
    public var role: Role
    public var content: String
    public var images: [ChatImage]

    public init(id: String = IDGen.new("msg"), role: Role, content: String, images: [ChatImage] = []) {
        self.id = id
        self.role = role
        self.content = content
        self.images = images
    }
}

public protocol ChatProvider: Sendable {
    var displayName: String { get }
    func stream(system: String?, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

public enum ChatProviderFactory {
    public static func make(config: ChatConfig, apiKey: String, session: URLSession = .shared) -> ChatProvider? {
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        let baseString = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = URL(string: baseString.isEmpty ? config.kind.defaultBaseURL : baseString)
            ?? URL(string: config.kind.defaultBaseURL)!
        switch config.kind {
        case .openAICompatible:
            return OpenAICompatibleChat(baseURL: baseURL, model: model, apiKey: apiKey, session: session)
        case .anthropic:
            return AnthropicChat(baseURL: baseURL, model: model, apiKey: apiKey, session: session)
        case .ollama:
            return OllamaChat(baseURL: baseURL, model: model, session: session)
        }
    }
}

enum StreamSupport {
    static func readBody(_ bytes: URLSession.AsyncBytes, limit: Int = 4096) async -> Data {
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit { break }
            }
        } catch {
            // Return whatever we collected.
        }
        return data
    }

    static func errorMessage(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = obj["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = obj["message"] as? String { return message }
            if let error = obj["error"] as? String { return error }
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? L("未知错误") : String(text.prefix(300))
    }
}

public struct OpenAICompatibleChat: ChatProvider {
    public let baseURL: URL
    public let model: String
    public let apiKey: String
    public let session: URLSession

    public var displayName: String { L("OpenAI 兼容") }

    public init(baseURL: URL, model: String, apiKey: String = "", session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.session = session
    }

    public func stream(system: String?, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        let baseURL = self.baseURL
        let model = self.model
        let apiKey = self.apiKey
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if !apiKey.isEmpty {
                        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    var wire: [[String: Any]] = []
                    if let system, !system.isEmpty {
                        wire.append(["role": "system", "content": system])
                    }
                    for message in messages where message.role != .system {
                        if message.images.isEmpty {
                            wire.append(["role": message.role.rawValue, "content": message.content])
                        } else {
                            var parts: [[String: Any]] = []
                            if !message.content.isEmpty {
                                parts.append(["type": "text", "text": message.content])
                            }
                            for image in message.images {
                                parts.append(["type": "image_url", "image_url": ["url": image.dataURL]])
                            }
                            wire.append(["role": message.role.rawValue, "content": parts])
                        }
                    }
                    let body: [String: Any] = ["model": model, "messages": wire, "stream": true]
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw ProviderError(L("AI 服务返回了无效响应"))
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        let data = await StreamSupport.readBody(bytes)
                        throw ProviderError(LF("AI 请求失败（%d）：%@", http.statusCode, StreamSupport.errorMessage(data)))
                    }
                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let error = obj["error"] as? [String: Any], let message = error["message"] as? String {
                            throw ProviderError(message)
                        }
                        if let choices = obj["choices"] as? [[String: Any]],
                           let delta = choices.first?["delta"] as? [String: Any],
                           let content = delta["content"] as? String,
                           !content.isEmpty {
                            continuation.yield(content)
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
