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
import SwiftUI
import QuietWriteCore

/// 一次请求的联网结果：来源（最多 5 条）、状态与给用户看的一行提示。
struct WebSearchResolution: Equatable {
    var sources: [WebSource] = []
    var state: WebUsageState = .none
    var note: String? = nil

    static let none = WebSearchResolution()
}

/// 联网检索：设置、Key 状态、自动判断、主备搜索与把网络来源存为资料。
extension AppModel {
    // MARK: - Settings

    func setWebSearchEnabled(_ enabled: Bool) {
        var s = settings
        s.enableWebSearch = enabled
        applySettings(s)
        if enabled {
            if !hasAnyWebSearchKey {
                aiNotice = L("尚未配置联网检索 Key：请到 设置 → 联网检索 填写 Exa 或 Tavily 的 Key。")
            }
        } else {
            aiNotice = nil
        }
    }

    func toggleWebSearch() {
        setWebSearchEnabled(!settings.enableWebSearch)
    }

    func setWebSearchPreference(_ preference: WebSearchPreference) {
        var s = settings
        s.webSearchPreference = preference
        applySettings(s)
    }

    var hasAnyWebSearchKey: Bool {
        WebSearchProviderKind.allCases.contains { hasWebSearchKey($0) }
    }

    func hasWebSearchKey(_ kind: WebSearchProviderKind) -> Bool {
        LocalSecrets.value(for: kind.secretName) != nil
    }

    func maskedWebSearchKey(_ kind: WebSearchProviderKind) -> String? {
        guard let value = LocalSecrets.value(for: kind.secretName) else { return nil }
        return LocalSecrets.mask(value)
    }

    /// 保存 Key 到 `~/.quill/secrets.env`（600 权限，不走 Keychain，不弹密码，不写日志）。
    @discardableResult
    func saveWebSearchKey(_ kind: WebSearchProviderKind, value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = LocalSecrets.save([kind.secretName: trimmed])
        if ok {
            webSearchTestMessage = LF("%@ 的 Key 已保存到本地密钥文件（~/.quill/secrets.env，仅本机可读）。", kind.title)
        } else {
            webSearchTestMessage = LF("保存 %@ 的 Key 失败：无法写入本地密钥文件。", kind.title)
        }
        return ok
    }

    func removeWebSearchKey(_ kind: WebSearchProviderKind) {
        let ok = LocalSecrets.save([kind.secretName: ""])
        if !ok {
            webSearchTestMessage = LF("移除 %@ 的 Key 失败。", kind.title)
            return
        }
        if hasWebSearchKey(kind) {
            webSearchTestMessage = LF("已从 ~/.quill/secrets.env 移除 %@ 的 Key，但开发仓库的 .env.local 里仍有该 Key。", kind.title)
        } else {
            webSearchTestMessage = LF("已从本地密钥文件移除 %@ 的 Key。", kind.title)
        }
    }

    func makeWebSearchRouter() -> WebSearchRouter {
        if let override = webSearchRouterOverride { return override }
        return WebSearchRouter(providers: WebSearchFactory.availableProviders(), preference: settings.webSearchPreference)
    }

    /// 设置页「测试连接」：逐个调用当前可用的服务并报告结果（不打印 Key）。
    func testWebSearchConnections() {
        guard !webSearchChecking else { return }
        webSearchChecking = true
        webSearchTestMessage = L("正在测试联网检索连接…")
        Task { [weak self] in
            guard let self else { return }
            let providers = WebSearchFactory.availableProviders()
            guard !providers.isEmpty else {
                self.webSearchTestMessage = L("尚未配置任何联网检索 Key。请在上方填入 Exa 或 Tavily 的 Key 并保存。")
                self.webSearchChecking = false
                return
            }
            var parts: [String] = []
            for provider in providers {
                if Task.isCancelled { break }
                do {
                    let results = try await provider.search(WebSearchRequest(query: "attention economy research", maxResults: 3, maxCharsPerResult: 300))
                    parts.append(LF("%@：连接正常（返回 %d 条）", provider.kind.title, results.count))
                } catch let error as WebSearchError {
                    parts.append(LF("%@：失败 — %@", provider.kind.title, error.message))
                } catch {
                    parts.append(LF("%@：失败 — %@", provider.kind.title, error.localizedDescription))
                }
            }
            self.webSearchTestMessage = parts.joined(separator: "\n")
            self.webSearchChecking = false
        }
    }

    // MARK: - Decision & search

    private func classifyWebIntent(_ text: String) async -> [String]? {
        guard let provider = currentChatProvider() else { return nil }
        let streamTask = Task { () -> String in
            var output = ""
            do {
                for try await token in provider.stream(system: WebIntent.classifierSystemPrompt,
                                                       messages: [ChatMessage(role: .user, content: text)]) {
                    if Task.isCancelled { break }
                    output += token
                    if output.count > 120 { break }
                }
            } catch {}
            return output
        }
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            streamTask.cancel()
        }
        let reply = await streamTask.value
        timeoutTask.cancel()
        guard !Task.isCancelled else { return nil }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.uppercased().hasPrefix("YES") else { return nil }
        if let colon = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) {
            let query = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty { return WebIntent.queries(from: query) }
        }
        return WebIntent.queries(from: text)
    }

    /// 判断这次请求要不要联网并执行；只在「联网」开关打开时工作。
    /// - Parameter onSearching: 确实要搜索 / 要判断时回调，用来先把消息标成「正在联网检索…」。
    func resolveWebSearch(action: AIAction,
                          userText: String,
                          targetText: String,
                          delegate: QuickDelegate?,
                          onSearching: @escaping () -> Void) async -> WebSearchResolution {
        guard settings.enableWebSearch else { return .none }
        let router = makeWebSearchRouter()
        guard !router.providers.isEmpty else { return .none }

        let isVerify = action == .verifySource || delegate == .verify
        var queries: [String] = []
        var mode: WebSearchMode = .standard

        if isVerify {
            let trimmed = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .none }
            queries = WebIntent.queries(from: String(trimmed.prefix(600)))
            mode = .verified
        } else if action == .chat {
            let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .none }
            if WebIntent.looksLikeLocalWritingTask(trimmed) { return .none }
            switch WebIntent.verdict(text: trimmed) {
            case .skip:
                return .none
            case .search(let detected):
                queries = detected
            case .classify:
                onSearching()
                guard let detected = await classifyWebIntent(trimmed) else { return .none }
                queries = detected
            }
        } else {
            return .none
        }
        guard !queries.isEmpty, !Task.isCancelled else { return .none }
        onSearching()

        var collected: [WebSource] = []
        var used: [WebSearchProviderKind] = []
        var failures: [WebSearchFailure] = []
        for query in queries.prefix(2) {
            if Task.isCancelled { break }
            let outcome = await router.search(query: query, mode: mode, maxResults: 5, maxCharsPerResult: 700)
            failures += outcome.failures
            for kind in outcome.usedProviders where !used.contains(kind) { used.append(kind) }
            collected = WebSearchRouter.merge([collected, outcome.sources], maxResults: 5)
            if !collected.isEmpty { break }
        }
        guard !Task.isCancelled else { return .none }

        guard !collected.isEmpty else {
            let detail = failures.isEmpty ? L("没有找到相关来源") : failures.map(\.message).joined(separator: " ")
            return WebSearchResolution(sources: [],
                                       state: .failed,
                                       note: LF("未能联网核实：%@（已用模型自身知识回答）", detail))
        }
        let providers = used.map(\.title).joined(separator: " + ")
        return WebSearchResolution(sources: collected,
                                   state: .used,
                                   note: LF("已联网 · %d 个来源（%@）", collected.count, providers))
    }

    // MARK: - Save web source

    private static func webDateString(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 把一条网络来源存成资料笔记，并写入引用仓的「来源作品（网络资料）」，之后可用于参考文献 [EB/OL]。
    func saveWebSourceAsNote(_ source: WebSource) {
        let access = Self.webDateString()
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .h1, text: source.title),
            Paragraph(style: .body, runs: [
                TextRun(text: LF("来源：%@\n原始链接：%@\n访问日期：%@", source.displaySite, source.url, access)),
            ]),
            Paragraph(style: .body, text: source.excerpt),
        ])
        let note = Note(title: source.title, project: currentResearchID, folder: currentResearchFolder, doc: doc)
        do {
            let saved = try researchStore.save(note)
            notes = (try? researchStore.loadAll()) ?? notes
            try? researchStore.saveRichDoc(doc, id: saved.id, project: saved.project, folder: saved.folder)
            let work = SourceWork(noteIDs: [saved.id],
                                  title: source.title,
                                  kind: .web,
                                  site: source.displaySite,
                                  url: source.url,
                                  accessDate: access,
                                  confirmed: true)
            _ = confirmSource(work)
            setStatus(LF("已存为网络资料：「%@」", source.title))
        } catch {
            setStatus(LF("保存网络资料失败：%@", error.localizedDescription))
        }
    }
}
