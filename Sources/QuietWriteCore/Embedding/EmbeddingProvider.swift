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

public protocol EmbeddingProvider: Sendable {
    var modelID: String { get }
    func embed(texts: [String]) async throws -> [[Float]]
}

public enum EmbeddingProviderFactory {
    public static func make(config: EmbeddingConfig, apiKey: String = "", session: URLSession = .shared) -> EmbeddingProvider? {
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        let baseString = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = URL(string: baseString.isEmpty ? config.kind.defaultBaseURL : baseString)
            ?? URL(string: config.kind.defaultBaseURL)!
        switch config.kind {
        case .ollama:
            return OllamaEmbedder(baseURL: baseURL, model: model, session: session)
        case .openAICompatible:
            return OpenAIEmbedder(baseURL: baseURL, apiKey: apiKey, model: model, session: session)
        }
    }
}

public struct OllamaEmbedder: EmbeddingProvider {
    public let baseURL: URL
    public let model: String
    public let session: URLSession

    public var modelID: String { "ollama:\(model)" }

    public init(baseURL: URL, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.session = session
    }

    public func embed(texts: [String]) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        let url = baseURL.appendingPathComponent("api/embed")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "input": texts])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError(L("嵌入服务返回了无效响应"))
        }
        if http.statusCode == 404 {
            return try await embedLegacy(texts)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ProviderError(LF("嵌入请求失败（%d）：%@", http.statusCode, Self.errorText(data)))
        }
        struct Response: Decodable {
            let embeddings: [[Float]]?
            let embedding: [Float]?
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        if let embeddings = decoded.embeddings {
            guard embeddings.count == texts.count else {
                throw ProviderError(L("嵌入服务返回的数量与文本数量不一致"))
            }
            return embeddings
        }
        if let single = decoded.embedding {
            guard texts.count == 1 else {
                throw ProviderError(L("嵌入服务只返回了一条向量"))
            }
            return [single]
        }
        throw ProviderError(L("无法解析嵌入结果"))
    }

    private func embedLegacy(_ texts: [String]) async throws -> [[Float]] {
        var result: [[Float]] = []
        for text in texts {
            let url = baseURL.appendingPathComponent("api/embeddings")
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 180
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "prompt": text])
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ProviderError(LF("嵌入请求失败：%@", Self.errorText(data)))
            }
            struct LegacyResponse: Decodable { let embedding: [Float] }
            let decoded = try JSONDecoder().decode(LegacyResponse.self, from: data)
            result.append(decoded.embedding)
        }
        return result
    }

    static func errorText(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = obj["error"] as? String { return error }
            if let message = obj["message"] as? String { return message }
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? L("未知错误") : String(text.prefix(240))
    }
}

public struct OpenAIEmbedder: EmbeddingProvider {
    public let baseURL: URL
    public let apiKey: String
    public let model: String
    public let session: URLSession

    public var modelID: String { "openai:\(model)" }

    public init(baseURL: URL, apiKey: String, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.session = session
    }

    public func embed(texts: [String]) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        var request = URLRequest(url: baseURL.appendingPathComponent("embeddings"))
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "input": texts])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError(L("嵌入服务返回了无效响应"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ProviderError(LF("嵌入请求失败（%d）：%@", http.statusCode, OllamaEmbedder.errorText(data)))
        }
        struct Response: Decodable {
            struct Item: Decodable { let embedding: [Float]; let index: Int? }
            let data: [Item]
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let sorted = decoded.data.sorted { ($0.index ?? 0) < ($1.index ?? 0) }
        guard sorted.count == texts.count else {
            throw ProviderError(L("嵌入服务返回的数量与文本数量不一致"))
        }
        return sorted.map { $0.embedding }
    }
}
