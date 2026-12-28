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

public struct OllamaModel: Decodable, Equatable, Identifiable, Sendable {
    public let name: String
    public let size: Int64?
    public let modifiedAt: String?

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case modifiedAt = "modified_at"
    }

    public var sizeText: String {
        guard let size else { return "" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

public struct OllamaPullProgress: Equatable, Sendable {
    public let status: String
    public let completed: Int64?
    public let total: Int64?

    public init(status: String, completed: Int64? = nil, total: Int64? = nil) {
        self.status = status
        self.completed = completed
        self.total = total
    }

    public var fraction: Double? {
        guard let completed, let total, total > 0 else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }

    public var displayText: String {
        if let fraction {
            return "\(status) \(Int(fraction * 100))%"
        }
        return status
    }
}

public struct OllamaClient: Sendable {
    public let baseURL: URL

    public init(baseURL: URL? = nil) {
        self.baseURL = baseURL ?? URL(string: "http://127.0.0.1:11434")!
    }

    public func listModels(session: URLSession = .shared) async throws -> [OllamaModel] {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError(L("无法连接 Ollama 服务"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ProviderError(LF("Ollama 返回错误（%d）：%@", http.statusCode, OllamaEmbedder.errorText(data)))
        }
        struct Response: Decodable { let models: [OllamaModel] }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.models.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Streams `/api/pull` progress. Streams NDJSON lines until success or error.
    public func pullModel(_ model: String, session: URLSession = .shared, onProgress: @escaping (OllamaPullProgress) -> Void) async throws {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ProviderError(L("请填写要下载的模型名称")) }
        var request = URLRequest(url: baseURL.appendingPathComponent("api/pull"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 3600
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "name": name, "stream": true])

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError(L("无法连接 Ollama 服务"))
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 2048 { break }
            }
            throw ProviderError(LF("下载模型失败（%d）：%@", http.statusCode, OllamaEmbedder.errorText(body)))
        }
        struct ProgressLine: Decodable {
            let status: String?
            let total: Int64?
            let completed: Int64?
            let error: String?
        }
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            guard let decoded = try? JSONDecoder().decode(ProgressLine.self, from: data) else { continue }
            if let error = decoded.error, !error.isEmpty {
                throw ProviderError(LF("下载模型失败：%@", error))
            }
            if let status = decoded.status {
                onProgress(OllamaPullProgress(status: status, completed: decoded.completed, total: decoded.total))
                if status.lowercased() == "success" { break }
            }
        }
    }
}
