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

/// 专业联网检索服务。两者都按次收费，Key 只从本地密钥文件读取。
public enum WebSearchProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case exa
    case tavily

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .exa: return "Exa"
        case .tavily: return "Tavily"
        }
    }

    public var secretName: String {
        switch self {
        case .exa: return LocalSecrets.exaKeyName
        case .tavily: return LocalSecrets.tavilyKeyName
        }
    }
}

/// 一条网络来源：标题、链接、站点、发布时间与摘录，随 AI 消息保存并在回答下展示。
public struct WebSource: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var site: String
    public var publishedAt: String
    public var excerpt: String
    public var provider: String

    public init(id: String? = nil,
                title: String,
                url: String,
                site: String = "",
                publishedAt: String = "",
                excerpt: String = "",
                provider: String = "") {
        self.url = url
        self.id = id ?? url
        self.title = title
        self.url = url
        self.site = site
        self.publishedAt = publishedAt
        self.excerpt = excerpt
        self.provider = provider
    }

    public var displaySite: String {
        if !site.isEmpty { return site }
        if let host = URL(string: url)?.host { return host.replacingOccurrences(of: "www.", with: "") }
        return url
    }

    public static func site(from urlString: String) -> String {
        guard let host = URL(string: urlString)?.host else { return "" }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}

public struct WebSearchRequest: Sendable {
    public var query: String
    public var maxResults: Int
    public var maxCharsPerResult: Int

    public init(query: String, maxResults: Int = 5, maxCharsPerResult: Int = 700) {
        self.query = query
        self.maxResults = maxResults
        self.maxCharsPerResult = maxCharsPerResult
    }
}

public enum WebSearchError: Error, Equatable, LocalizedError, Sendable {
    case missingKey(WebSearchProviderKind)
    case unauthorized(WebSearchProviderKind)
    case rateLimited(WebSearchProviderKind)
    case http(WebSearchProviderKind, status: Int, message: String)
    case timeout(WebSearchProviderKind)
    case transport(WebSearchProviderKind, message: String)
    case decoding(WebSearchProviderKind)
    case emptyQuery

    public var message: String {
        switch self {
        case .missingKey(let kind):
            return LF("%@ 的 API Key 未配置。请在设置 → 联网检索中填写，或写入本地密钥文件。", kind.title)
        case .unauthorized(let kind):
            return LF("%@ 的 API Key 无效或已失效（401）。", kind.title)
        case .rateLimited(let kind):
            return LF("%@ 当前限流或额度已用完（429）。", kind.title)
        case .http(let kind, let status, let message):
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? LF("%@ 请求失败（HTTP %d）。", kind.title, status)
                                  : LF("%@ 请求失败（HTTP %d）：%@", kind.title, status, String(detail.prefix(120)))
        case .timeout(let kind):
            return LF("%@ 请求超时。", kind.title)
        case .transport(let kind, let message):
            return LF("%@ 网络错误：%@", kind.title, message)
        case .decoding(let kind):
            return LF("无法解析 %@ 的返回结果。", kind.title)
        case .emptyQuery:
            return L("查询内容为空。")
        }
    }

    public var errorDescription: String? { message }
}

public protocol WebSearchProvider: Sendable {
    var kind: WebSearchProviderKind { get }
    func search(_ request: WebSearchRequest) async throws -> [WebSource]
}

/// 两家都遵循的轻量 HTTP 辅助：限制超时、把状态码映射成统一错误。
enum WebSearchHTTP {
    static let timeout: TimeInterval = 12

    static func send(request: URLRequest,
                     session: URLSession,
                     kind: WebSearchProviderKind) async throws -> Data {
        var mutable = request
        mutable.timeoutInterval = timeout
        do {
            let (data, response) = try await session.data(for: mutable)
            guard let http = response as? HTTPURLResponse else {
                throw WebSearchError.transport(kind, message: L("无效响应"))
            }
            if (200..<300).contains(http.statusCode) { return data }
            let body = String(data: data, encoding: .utf8) ?? ""
            switch http.statusCode {
            case 401, 403: throw WebSearchError.unauthorized(kind)
            case 429: throw WebSearchError.rateLimited(kind)
            default: throw WebSearchError.http(kind, status: http.statusCode, message: body)
            }
        } catch let error as WebSearchError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw WebSearchError.timeout(kind)
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw WebSearchError.transport(kind, message: error.localizedDescription)
        }
    }

    static func clean(_ text: String, limit: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > limit, limit > 0 else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }

    static func dedupeKey(for url: String) -> String {
        var key = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while key.hasSuffix("/") { key.removeLast() }
        return key
    }
}

// MARK: - Exa

/// Exa 搜索：语义检索，请求 highlights / 正文，一次返回标题、链接、发布时间与摘录。
public struct ExaSearchProvider: WebSearchProvider {
    public let kind: WebSearchProviderKind = .exa
    public let apiKey: String
    public let baseURL: URL
    public let session: URLSession

    public init(apiKey: String, baseURL: URL = URL(string: "https://api.exa.ai")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    public func search(_ request: WebSearchRequest) async throws -> [WebSource] {
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw WebSearchError.emptyQuery }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw WebSearchError.missingKey(kind) }

        var url = baseURL.appendingPathComponent("search")
        if var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.path = "/search"
            url = components.url ?? url
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        let body: [String: Any] = [
            "query": query,
            "numResults": max(1, min(request.maxResults, 10)),
            "type": "auto",
            "contents": [
                "text": ["maxCharacters": max(200, request.maxCharsPerResult)],
                "highlights": ["numSentences": 2, "highlightsPerUrl": 3],
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await WebSearchHTTP.send(request: req, session: session, kind: kind)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw WebSearchError.decoding(kind)
        }
        var sources: [WebSource] = []
        for item in results {
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let link = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !link.isEmpty else { continue }
            let highlights = (item["highlights"] as? [String]) ?? []
            let text = (item["text"] as? String) ?? ""
            let excerptRaw = highlights.isEmpty ? text : highlights.joined(separator: " … ")
            let excerpt = WebSearchHTTP.clean(excerptRaw.isEmpty ? text : excerptRaw, limit: request.maxCharsPerResult)
            let published = (item["publishedDate"] as? String) ?? ""
            sources.append(WebSource(title: title.isEmpty ? link : title,
                                     url: link,
                                     site: WebSource.site(from: link),
                                     publishedAt: published,
                                     excerpt: excerpt,
                                     provider: kind.title))
        }
        return sources
    }
}

// MARK: - Tavily

/// Tavily 搜索：面向通用事实检索，返回已抽取好的正文片段。
public struct TavilySearchProvider: WebSearchProvider {
    public let kind: WebSearchProviderKind = .tavily
    public let apiKey: String
    public let baseURL: URL
    public let session: URLSession

    public init(apiKey: String, baseURL: URL = URL(string: "https://api.tavily.com")!, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    public func search(_ request: WebSearchRequest) async throws -> [WebSource] {
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw WebSearchError.emptyQuery }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw WebSearchError.missingKey(kind) }

        var url = baseURL.appendingPathComponent("search")
        if var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.path = "/search"
            url = components.url ?? url
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "query": query,
            "max_results": max(1, min(request.maxResults, 10)),
            "search_depth": "basic",
            "include_answer": false,
            "include_raw_content": false,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await WebSearchHTTP.send(request: req, session: session, kind: kind)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw WebSearchError.decoding(kind)
        }
        var sources: [WebSource] = []
        for item in results {
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let link = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !link.isEmpty else { continue }
            let content = (item["content"] as? String) ?? ""
            let excerpt = WebSearchHTTP.clean(content, limit: request.maxCharsPerResult)
            let published = (item["published_date"] as? String) ?? ""
            sources.append(WebSource(title: title.isEmpty ? link : title,
                                     url: link,
                                     site: WebSource.site(from: link),
                                     publishedAt: published,
                                     excerpt: excerpt,
                                     provider: kind.title))
        }
        return sources
    }
}

public enum WebSearchFactory {
    public static func provider(for kind: WebSearchProviderKind,
                                session: URLSession = .shared,
                                keyProvider: (String) -> String? = { LocalSecrets.value(for: $0) }) -> WebSearchProvider? {
        guard let key = keyProvider(kind.secretName)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return nil
        }
        switch kind {
        case .exa: return ExaSearchProvider(apiKey: key, session: session)
        case .tavily: return TavilySearchProvider(apiKey: key, session: session)
        }
    }

    public static func availableProviders(session: URLSession = .shared,
                                          keyProvider: (String) -> String? = { LocalSecrets.value(for: $0) }) -> [WebSearchProvider] {
        WebSearchProviderKind.allCases.compactMap { provider(for: $0, session: session, keyProvider: keyProvider) }
    }
}
