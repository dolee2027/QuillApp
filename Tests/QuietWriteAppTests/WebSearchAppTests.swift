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

private struct StubWebProvider: WebSearchProvider {
    let kind: WebSearchProviderKind
    var sources: [WebSource] = []
    var error: WebSearchError? = nil
    func search(_ request: WebSearchRequest) async throws -> [WebSource] {
        if let error { throw error }
        return sources
    }
}

@MainActor
@Suite("Web search in app", .serialized)
struct WebSearchAppTests {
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

    private func makeHost() -> TempHost {
        _ = NSApplication.shared
        if KeychainStore.read(account: KeychainStore.chatKeyAccount) == nil {
            KeychainStore.enableInMemoryStoreForTesting()
        }
        let previous = UserDefaults.standard.string(forKey: LibraryLayout.defaultsKey)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-websearch-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    private func enableWeb(_ model: AppModel) {
        var s = model.settings
        s.enableWebSearch = true
        s.aiMode = .standard
        model.applySettings(s)
    }

    private let sampleSource = WebSource(title: "来源A", url: "https://example.com/a", site: "example.com",
                                         publishedAt: "2026-01-02", excerpt: "要点A", provider: "Exa")

    private func waitUntil(_ deadline: TimeInterval = 20, _ condition: @escaping () -> Bool) async -> Bool {
        let start = Date()
        while Date().timeIntervalSince(start) < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    @Test func autoDecisionSearchesOnlyWhenNeeded() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        enableWeb(model)
        model.webSearchRouterOverride = WebSearchRouter(providers: [StubWebProvider(kind: .exa, sources: [sampleSource])], preference: .preferExa)

        var searchingCount = 0
        let writing = await model.resolveWebSearch(action: .chat, userText: "把这段改得更简洁", targetText: "", delegate: nil) {
            searchingCount += 1
        }
        #expect(writing == .none)
        #expect(searchingCount == 0)

        let chat = await model.resolveWebSearch(action: .chat, userText: "2025 年新能源汽车销量最新数据", targetText: "", delegate: nil) {
            searchingCount += 1
        }
        #expect(chat.state == .used)
        #expect(chat.sources.count == 1)
        #expect(searchingCount == 1)
        #expect(chat.note?.contains("已联网") == true)
        #expect(chat.note?.contains("Exa") == true)

        // 开关关闭时不搜索。
        var s = model.settings
        s.enableWebSearch = false
        model.applySettings(s)
        let off = await model.resolveWebSearch(action: .chat, userText: "2025 年最新数据", targetText: "", delegate: nil) {}
        #expect(off == .none)
    }

    @Test func failureIsReportedHonestly() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        enableWeb(model)
        model.webSearchRouterOverride = WebSearchRouter(providers: [
            StubWebProvider(kind: .exa, error: .rateLimited(.exa)),
            StubWebProvider(kind: .tavily, error: .unauthorized(.tavily)),
        ], preference: .automatic)
        let result = await model.resolveWebSearch(action: .chat, userText: "查一下最新消息", targetText: "", delegate: nil) {}
        #expect(result.state == .failed)
        #expect(result.sources.isEmpty)
        #expect(result.note?.contains("未能联网核实") == true)
    }

    @Test func ambiguousQuestionUsesTinyClassifier() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        enableWeb(model)
        model.webSearchRouterOverride = WebSearchRouter(providers: [StubWebProvider(kind: .exa, sources: [sampleSource])], preference: .preferExa)
        let provider = MockChatProvider(responses: [["YES: 注意力 开头"]])
        model.chatProviderOverride = provider

        let yes = await model.resolveWebSearch(action: .chat, userText: "帮我想想开头怎么写？", targetText: "", delegate: nil) {}
        #expect(yes.state == .used)
        #expect(yes.sources.count == 1)

        provider.setResponses([["NO"]])
        let no = await model.resolveWebSearch(action: .chat, userText: "帮我想想开头怎么写？", targetText: "", delegate: nil) {}
        #expect(no == .none)
    }

    @Test func chatPipelineInjectsSourcesAndSanitizesMarkers() async throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["根据来源 [W1]，结论如下。越界引用 [W9] 应被移除。"]])
        model.chatProviderOverride = provider
        enableWeb(model)
        model.webSearchRouterOverride = WebSearchRouter(providers: [StubWebProvider(kind: .exa, sources: [sampleSource])], preference: .preferExa)

        model.sendChat("2025 年新能源汽车销量最新数据")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.count >= 2 }
        #expect(finished)
        let assistant = try #require(model.messages.last)
        #expect(assistant.text.contains("[W1]"))
        #expect(!assistant.text.contains("[W9]"))
        #expect(assistant.webSources == [sampleSource])
        #expect(assistant.webState == .used)
        #expect(assistant.webNote?.contains("已联网") == true)
        let prompts = provider.recordedPrompts()
        #expect(prompts.count == 1)
        #expect(prompts[0].contains("### 网络检索来源"))
        #expect(prompts[0].contains("[W1] 来源A"))
    }

    @Test func writingRequestInChatDoesNotSearch() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.addChatProfile(presetID: ChatPreset.ollamaID, model: "mock-model")
        let provider = MockChatProvider(responses: [["改好了。"]])
        model.chatProviderOverride = provider
        enableWeb(model)
        model.webSearchRouterOverride = WebSearchRouter(providers: [StubWebProvider(kind: .exa, sources: [sampleSource])], preference: .preferExa)
        model.sendChat("把这段改得更简洁")
        let finished = await waitUntil { !model.isStreamingAI && model.messages.count >= 2 }
        #expect(finished)
        let assistant = model.messages.last
        #expect(assistant?.webState == WebUsageState.none)
        #expect(assistant?.webSources.isEmpty == true)
        #expect(provider.recordedPrompts().first?.contains("网络检索来源") == false)
    }

    @Test func saveWebSourceCreatesNoteAndWebSourceWork() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.saveWebSourceAsNote(sampleSource)
        #expect(model.notes.contains { $0.title == "来源A" })
        let work = model.citations.sources.first { $0.url == "https://example.com/a" }
        #expect(work?.kind == .web)
        #expect(work?.confirmed == true)
        #expect(work?.accessDate.isEmpty == false)
        if let work {
            #expect(BibliographyFormatter.missingFields(of: work).isEmpty)
        }
    }

    @Test func webSourcesRoundTripThroughConversationStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-ai-web-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AIConversationStore(directory: dir)
        var message = AIMessage(role: .assistant, text: "答案 [W1]")
        message.webSources = [sampleSource]
        message.webState = .used
        message.webNote = "已联网 · 1 个来源（Exa）"
        let conversation = AIConversation(title: "带联网的对话", messages: [message])
        try store.save(conversations: [conversation], currentID: conversation.id)
        let loaded = store.load()
        let restored = try #require(loaded.conversations.first?.messages.first)
        #expect(restored.webSources == [sampleSource])
        #expect(restored.webState == .used)
        #expect(restored.webNote == "已联网 · 1 个来源（Exa）")
    }
}
