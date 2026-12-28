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

public struct AnthropicChat: ChatProvider {
    public let baseURL: URL
    public let model: String
    public let apiKey: String
    public let session: URLSession

    public var displayName: String { "Anthropic" }

    public init(baseURL: URL, model: String, apiKey: String, session: URLSession = .shared) {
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
                    var request = URLRequest(url: baseURL.appendingPathComponent("messages"))
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

                    // Anthropic requires alternating user/assistant turns.
                    var wire: [[String: Any]] = []
                    for message in messages where message.role != .system {
                        if let last = wire.last, last["role"] as? String == message.role.rawValue {
                            let existingContent = last["content"]
                            if message.images.isEmpty, let existingText = existingContent as? String {
                                wire[wire.count - 1]["content"] = existingText + "\n\n" + message.content
                            } else {
                                var blocks = Self.anthropicBlocks(existingContent)
                                blocks.append(contentsOf: Self.anthropicBlocks(message))
                                wire[wire.count - 1]["content"] = blocks
                            }
                        } else if message.images.isEmpty {
                            wire.append(["role": message.role.rawValue, "content": message.content])
                        } else {
                            wire.append(["role": message.role.rawValue, "content": Self.anthropicBlocks(message)])
                        }
                    }
                    var body: [String: Any] = [
                        "model": model,
                        "max_tokens": 4096,
                        "stream": true,
                        "messages": wire,
                    ]
                    if let system, !system.isEmpty {
                        body["system"] = system
                    }
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw ProviderError(L("Anthropic 返回了无效响应"))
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
                        guard let data = payload.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = obj["type"] as? String else { continue }
                        if type == "message_stop" { break }
                        if type == "error" {
                            let message = (obj["error"] as? [String: Any])?["message"] as? String ?? L("Anthropic 返回错误")
                            throw ProviderError(message)
                        }
                        if type == "content_block_delta",
                           let delta = obj["delta"] as? [String: Any],
                           delta["type"] as? String == "text_delta",
                           let text = delta["text"] as? String,
                           !text.isEmpty {
                            continuation.yield(text)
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

    private static func anthropicBlocks(_ message: ChatMessage) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        for image in message.images {
            blocks.append([
                "type": "image",
                "source": ["type": "base64", "media_type": image.mimeType, "data": image.base64],
            ])
        }
        if !message.content.isEmpty {
            blocks.append(["type": "text", "text": message.content])
        }
        return blocks
    }

    private static func anthropicBlocks(_ existing: Any?) -> [[String: Any]] {
        if let blocks = existing as? [[String: Any]] { return blocks }
        if let text = existing as? String, !text.isEmpty { return [["type": "text", "text": text]] }
        return []
    }
}

public struct OllamaChat: ChatProvider {
    public let baseURL: URL
    public let model: String
    public let session: URLSession

    public var displayName: String { L("Ollama 本地") }

    public init(baseURL: URL, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.session = session
    }

    public func stream(system: String?, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        let baseURL = self.baseURL
        let model = self.model
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    var wire: [[String: Any]] = []
                    if let system, !system.isEmpty {
                        wire.append(["role": "system", "content": system])
                    }
                    for message in messages {
                        var item: [String: Any] = ["role": message.role.rawValue, "content": message.content]
                        if !message.images.isEmpty {
                            item["images"] = message.images.map { $0.base64 }
                        }
                        wire.append(item)
                    }
                    // Disable chain-of-thought streaming for thinking-capable models: writing help needs fast answers.
                    let body: [String: Any] = ["model": model, "messages": wire, "stream": true, "think": false]
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw ProviderError(L("Ollama 返回了无效响应"))
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        let data = await StreamSupport.readBody(bytes)
                        throw ProviderError(LF("AI 请求失败（%d）：%@", http.statusCode, StreamSupport.errorMessage(data)))
                    }
                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !line.isEmpty, let data = line.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let error = obj["error"] as? String, !error.isEmpty {
                            throw ProviderError(error)
                        }
                        if let message = obj["message"] as? [String: Any],
                           let content = message["content"] as? String,
                           !content.isEmpty {
                            continuation.yield(content)
                        }
                        if obj["done"] as? Bool == true { break }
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
