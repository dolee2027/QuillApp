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
import Foundation
@testable import QuietWriteCore

@Suite("Web search", .serialized)
struct WebSearchTests {

    private struct StubProvider: WebSearchProvider {
        let kind: WebSearchProviderKind
        var sources: [WebSource] = []
        var error: WebSearchError? = nil
        func search(_ request: WebSearchRequest) async throws -> [WebSource] {
            if let error { throw error }
            return sources
        }
    }

    private final class Capture: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: String] = [:]
        func set(_ key: String, _ value: String?) {
            lock.lock(); defer { lock.unlock() }
            if let value { storage[key] = value }
        }
        func get(_ key: String) -> String? {
            lock.lock(); defer { lock.unlock() }
            return storage[key]
        }
    }

    private static func readBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data.isEmpty ? nil : data
    }

    private func source(_ url: String, title: String = "标题") -> WebSource {
        WebSource(title: title, url: url, excerpt: "摘录", provider: "Stub")
    }

    @Test("解析本地密钥文件与写入 600 权限")
    func localSecretsParseAndSave() throws {
        let parsed = LocalSecrets.parse("""
        # 注释
        export EXA_API_KEY="abc123"
        TAVILY_API_KEY='tvly-xyz'
        EMPTY=
        """)
        #expect(parsed["EXA_API_KEY"] == "abc123")
        #expect(parsed["TAVILY_API_KEY"] == "tvly-xyz")
        #expect(parsed["EMPTY"] == "")
        #expect(LocalSecrets.mask("tvly-dev-1234567890").contains("…"))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-secrets-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("secrets.env")
        #expect(LocalSecrets.save(["EXA_API_KEY": "one", "TAVILY_API_KEY": "two"], to: file))
        #expect(LocalSecrets.save(["EXA_API_KEY": "three"], to: file))
        let loaded = LocalSecrets.parse(fileAt: file)
        #expect(loaded["EXA_API_KEY"] == "three")
        #expect(loaded["TAVILY_API_KEY"] == "two")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
    }

    @Test("Exa 请求头、请求体与结果归一化")
    func exaRequestAndResponse() async throws {
        let session = SearchMockProtocol.session()
        let capture = Capture()
        SearchMockProtocol.handler = { request in
            capture.set("key", request.value(forHTTPHeaderField: "x-api-key"))
            if let body = Self.readBody(request),
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                capture.set("query", json["query"] as? String)
                capture.set("numResults", (json["numResults"] as? Int).map(String.init))
            }
            let payload = """
            {"results":[{"title":"注意力研究","url":"https://example.com/a","publishedDate":"2026-01-02","text":"全文很长","highlights":["第一段要点","第二段要点"]}]}
            """
            return (200, [:], Data(payload.utf8))
        }
        defer { SearchMockProtocol.handler = nil }
        let provider = ExaSearchProvider(apiKey: "test-key", session: session)
        let results = try await provider.search(WebSearchRequest(query: "注意力 经济", maxResults: 3, maxCharsPerResult: 200))
        #expect(capture.get("key") == "test-key")
        #expect(capture.get("query") == "注意力 经济")
        #expect(capture.get("numResults") == "3")
        #expect(results.count == 1)
        #expect(results[0].title == "注意力研究")
        #expect(results[0].site == "example.com")
        #expect(results[0].publishedAt == "2026-01-02")
        #expect(results[0].excerpt.contains("第一段要点"))
        #expect(results[0].provider == "Exa")
    }

    @Test("Tavily 请求头、请求体与结果归一化")
    func tavilyRequestAndResponse() async throws {
        let session = SearchMockProtocol.session()
        let capture = Capture()
        SearchMockProtocol.handler = { request in
            capture.set("auth", request.value(forHTTPHeaderField: "Authorization"))
            let payload = """
            {"results":[{"title":"深度工作","url":"https://example.org/b","content":"注意力是稀缺资源。","published_date":"2025-05-01"}]}
            """
            return (200, [:], Data(payload.utf8))
        }
        defer { SearchMockProtocol.handler = nil }
        let provider = TavilySearchProvider(apiKey: "tvly-test", session: session)
        let results = try await provider.search(WebSearchRequest(query: "深度工作", maxResults: 5))
        #expect(capture.get("auth") == "Bearer tvly-test")
        #expect(results.count == 1)
        #expect(results[0].site == "example.org")
        #expect(results[0].excerpt == "注意力是稀缺资源。")
        #expect(results[0].provider == "Tavily")
    }

    @Test("状态码映射为可读错误")
    func statusMapping() async {
        let session = SearchMockProtocol.session()
        SearchMockProtocol.handler = { _ in (429, [:], Data("slow down".utf8)) }
        defer { SearchMockProtocol.handler = nil }
        let provider = TavilySearchProvider(apiKey: "k", session: session)
        do {
            _ = try await provider.search(WebSearchRequest(query: "x"))
            Issue.record("应当抛出 429")
        } catch let error as WebSearchError {
            #expect(error == .rateLimited(.tavily))
            #expect(error.message.contains("Tavily"))
        } catch {
            Issue.record("错误类型不对：\(error)")
        }

        SearchMockProtocol.handler = { _ in (401, [:], Data()) }
        do {
            _ = try await ExaSearchProvider(apiKey: "k", session: session).search(WebSearchRequest(query: "x"))
            Issue.record("应当抛出 401")
        } catch let error as WebSearchError {
            #expect(error == .unauthorized(.exa))
        } catch {
            Issue.record("错误类型不对：\(error)")
        }
    }

    @Test("主选失败时自动切备用；主选成功时不调用备用")
    func routerFallback() async {
        let failingExa = StubProvider(kind: .exa, error: .rateLimited(.exa))
        let workingTavily = StubProvider(kind: .tavily, sources: [source("https://a.com/1")])
        let router = WebSearchRouter(providers: [failingExa, workingTavily], preference: .preferExa)
        let outcome = await router.search(query: "test query")
        #expect(outcome.succeeded)
        #expect(outcome.usedProviders == [.tavily])
        #expect(outcome.failures.count == 1)
        #expect(outcome.failures[0].provider == .exa)
        #expect(outcome.summary.contains("Tavily"))

        let goodExa = StubProvider(kind: .exa, sources: [source("https://exa.com/1")])
        let failingTavily = StubProvider(kind: .tavily, error: .unauthorized(.tavily))
        let firstWins = WebSearchRouter(providers: [goodExa, failingTavily], preference: .preferExa)
        let outcome2 = await firstWins.search(query: "test query")
        #expect(outcome2.usedProviders == [.exa])
        #expect(outcome2.failures.isEmpty)
        #expect(outcome2.sources.first?.url == "https://exa.com/1")
    }

    @Test("空结果也会切到备用")
    func routerFallsBackOnEmpty() async {
        let emptyExa = StubProvider(kind: .exa, sources: [])
        let tavily = StubProvider(kind: .tavily, sources: [source("https://t.com/1")])
        let router = WebSearchRouter(providers: [emptyExa, tavily], preference: .preferExa)
        let outcome = await router.search(query: "q")
        #expect(outcome.sources.count == 1)
        #expect(outcome.usedProviders == [.tavily])
        #expect(outcome.failures.contains { $0.provider == .exa })
    }

    @Test("核出处模式并行双源并按链接去重合并")
    func routerVerifiedMerge() async {
        let exa = StubProvider(kind: .exa, sources: [source("https://same.com/x", title: "Exa 版"), source("https://exa.com/1")])
        let tavily = StubProvider(kind: .tavily, sources: [source("https://same.com/x/", title: "Tavily 版"), source("https://tavily.com/1")])
        let router = WebSearchRouter(providers: [exa, tavily], preference: .preferExa)
        let outcome = await router.search(query: "核对", mode: .verified, maxResults: 5)
        #expect(outcome.usedProviders == [.exa, .tavily])
        #expect(outcome.sources.count == 3)
        #expect(outcome.sources[0].title == "Exa 版")
        #expect(Set(outcome.sources.map(\.url)).count == 3)
    }

    @Test("自动顺序：按实测结果优先 Exa，Tavily 备用")
    func automaticOrdering() {
        let exa = StubProvider(kind: .exa)
        let tavily = StubProvider(kind: .tavily)
        let router = WebSearchRouter(providers: [exa, tavily], preference: .automatic)
        #expect(router.orderedProviders(for: "注意力经济 最新研究").map(\.kind) == [.exa, .tavily])
        #expect(router.orderedProviders(for: "recent research on attention economy").map(\.kind) == [.exa, .tavily])
        let tavilyFirst = WebSearchRouter(providers: [exa, tavily], preference: .preferTavily)
        #expect(tavilyFirst.orderedProviders(for: "q").map(\.kind) == [.tavily, .exa])
    }

    @Test("联网判定：写作动作不搜，明确事实或链接必搜，疑问句交给模型判定")
    func intentRules() {
        #expect(WebIntent.verdict(text: "把这段改得更简洁", isWritingAction: true) == .skip)
        #expect(WebIntent.verdict(text: "请核出处", isExplicitWebAction: true) == .search(["请核出处"]))
        if case .search = WebIntent.verdict(text: "看看 https://example.com/a 讲了什么") {} else {
            Issue.record("含链接应当必搜")
        }
        if case .search = WebIntent.verdict(text: "2025 年低轨卫星互联网有什么进展？") {} else {
            Issue.record("含年份与最新信号应必搜")
        }
        if case .search = WebIntent.verdict(text: "帮我查一下 DeepSeek 最新模型的价格") {} else {
            Issue.record("明确查询信号应必搜")
        }
        #expect(WebIntent.verdict(text: "帮我想想开头怎么写？") == .classify)
        #expect(WebIntent.verdict(text: "谢谢，写得不错") == .skip)
        #expect(WebIntent.verdict(text: "   ") == .skip)
        #expect(WebIntent.queries(from: "第一条\n第二条\n第三条") == ["第一条", "第二条"])
    }

    @Test("缺少 Key 时工厂不返回提供方")
    func factoryWithoutKeys() {
        let providers = WebSearchFactory.availableProviders(keyProvider: { _ in nil })
        #expect(providers.isEmpty)
        let onlyExa = WebSearchFactory.availableProviders(keyProvider: { name in
            name == "EXA_API_KEY" ? "k" : nil
        })
        #expect(onlyExa.map(\.kind) == [.exa])
    }

    @Test("网络标记只保留本次提供的编号")
    func webMarkersSanitize() {
        let raw = "第一句 [W1]，第二句 [W3]，第三句 [W0]。"
        let cleaned = WebMarkers.sanitize(raw, sourceCount: 2)
        #expect(cleaned.contains("[W1]"))
        #expect(!cleaned.contains("[W3]"))
        #expect(!cleaned.contains("[W0]"))
        #expect(WebMarkers.citedIndices(in: "见 [W2] 与 [W1] 以及 [W2]") == [2, 1])
        #expect(WebMarkers.sanitize("没有标记", sourceCount: 0) == "没有标记")
    }

    @Test("上下文构建器输出网络来源分区并标出 W 编号")
    func contextBuildsWebSection() {
        let context = SelectionContext(projectName: "项目",
                                       sectionTitle: "一节",
                                       targetText: "我的段落",
                                       webSources: [
                                           WebSource(title: "来源一", url: "https://a.com/1", site: "a.com", publishedAt: "2026-01-02", excerpt: "要点一", provider: "Exa"),
                                           WebSource(title: "来源二", url: "https://b.com/2", site: "b.com", excerpt: "要点二", provider: "Tavily"),
                                       ])
        let markdown = ContextBuilder.build(context)
        #expect(markdown.contains("### 网络检索来源"))
        #expect(markdown.contains("[W1] 来源一"))
        #expect(markdown.contains("https://b.com/2"))
        #expect(markdown.contains("摘录：要点二"))
        #expect(markdown.contains("[W1]、[W2]"))
        let plain = ContextBuilder.build(SelectionContext(projectName: "项目", sectionTitle: "一节", targetText: "x"))
        #expect(!plain.contains("网络检索来源"))
    }

    @Test("联网判定跳过改写类请求")
    func writingTaskDetection() {
        #expect(WebIntent.looksLikeLocalWritingTask("把这段改得更简洁"))
        #expect(WebIntent.looksLikeLocalWritingTask("please rewrite this paragraph"))
        #expect(!WebIntent.looksLikeLocalWritingTask("2025 年新能源汽车销量是多少？"))
        #expect(!WebIntent.looksLikeLocalWritingTask("最近有什么关于注意力经济的新研究"))
    }
}


private final class SearchMockProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, [String: String], Data))?

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchMockProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = SearchMockProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, headers, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
