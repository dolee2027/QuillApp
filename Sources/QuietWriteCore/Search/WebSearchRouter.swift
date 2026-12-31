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

/// 使用哪家搜索服务：自动（按查询语言）/ 优先 Exa / 优先 Tavily；另一家作为备用。
public enum WebSearchPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case preferExa
    case preferTavily

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: return L("自动（优先 Exa，Tavily 备用）")
        case .preferExa: return L("优先 Exa（Tavily 备用）")
        case .preferTavily: return L("优先 Tavily（Exa 备用）")
        }
    }
}

public enum WebSearchMode: Sendable {
    /// 普通联网问答：先用主选，失败或为空才用备用。
    case standard
    /// 核出处 / 查证：两家同时查，按链接去重合并（都失败才算失败）。
    case verified
}

public struct WebSearchFailure: Equatable, Sendable {
    public var provider: WebSearchProviderKind
    public var message: String

    public init(provider: WebSearchProviderKind, message: String) {
        self.provider = provider
        self.message = message
    }
}

public struct WebSearchOutcome: Equatable, Sendable {
    public var sources: [WebSource]
    public var usedProviders: [WebSearchProviderKind]
    public var failures: [WebSearchFailure]

    public init(sources: [WebSource] = [], usedProviders: [WebSearchProviderKind] = [], failures: [WebSearchFailure] = []) {
        self.sources = sources
        self.usedProviders = usedProviders
        self.failures = failures
    }

    public var succeeded: Bool { !sources.isEmpty }

    /// 给界面看的一句状态；不暴露 Key。
    public var summary: String {
        if sources.isEmpty {
            if failures.isEmpty { return L("没有找到相关网络来源。") }
            return failures.map(\.message).joined(separator: " ")
        }
        let names = usedProviders.map(\.title).joined(separator: " + ")
        return LF("已联网 · %d 个来源（%@）", sources.count, names)
    }
}

/// 搜索路由：主备自动切换 + 核出处时双源交叉合并。
public struct WebSearchRouter: Sendable {
    public let providers: [WebSearchProvider]
    public let preference: WebSearchPreference

    public init(providers: [WebSearchProvider], preference: WebSearchPreference = .automatic) {
        self.providers = providers
        self.preference = preference
    }

    public var availableKinds: [WebSearchProviderKind] {
        providers.map(\.kind)
    }

    /// 是否包含中日韩文字，用来决定「自动」顺序。
    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    /// 按偏好与查询语言给出去重后的尝试顺序；只包含当前可用的提供方。
    public func orderedProviders(for query: String) -> [WebSearchProvider] {
        let byKind = Dictionary(uniqueKeysWithValues: providers.map { ($0.kind, $0) })
        let order: [WebSearchProviderKind]
        switch preference {
        case .preferExa:
            order = [.exa, .tavily]
        case .preferTavily:
            order = [.tavily, .exa]
        case .automatic:
            // 实测（docs/search-eval.md）：Exa 在中文与英文查询上都更快、来源更权威，自动模式统一优先 Exa；
            // Tavily 作为备用，并在「核出处」时与 Exa 并行交叉核对。
            order = [.exa, .tavily]
        }
        return order.compactMap { byKind[$0] }
    }

    public func search(query: String,
                       mode: WebSearchMode = .standard,
                       maxResults: Int = 5,
                       maxCharsPerResult: Int = 700) async -> WebSearchOutcome {
        let ordered = orderedProviders(for: query)
        guard !ordered.isEmpty else {
            return WebSearchOutcome(sources: [], usedProviders: [], failures: [])
        }
        let request = WebSearchRequest(query: query, maxResults: maxResults, maxCharsPerResult: maxCharsPerResult)

        switch mode {
        case .standard:
            return await searchStandard(ordered: ordered, request: request, maxResults: maxResults)
        case .verified:
            return await searchVerified(ordered: ordered, request: request, maxResults: maxResults)
        }
    }

    private func searchStandard(ordered: [WebSearchProvider],
                                request: WebSearchRequest,
                                maxResults: Int) async -> WebSearchOutcome {
        var failures: [WebSearchFailure] = []
        var used: [WebSearchProviderKind] = []
        var collected: [WebSource] = []
        for provider in ordered {
            if Task.isCancelled { break }
            do {
                let sources = try await provider.search(request)
                if !sources.isEmpty {
                    used.append(provider.kind)
                    collected = WebSearchRouter.merge([sources], maxResults: maxResults)
                } else {
                    failures.append(WebSearchFailure(provider: provider.kind, message: LF("%@ 没有返回结果。", provider.kind.title)))
                }
            } catch is CancellationError {
                break
            } catch let error as WebSearchError {
                failures.append(WebSearchFailure(provider: provider.kind, message: error.message))
            } catch {
                failures.append(WebSearchFailure(provider: provider.kind, message: error.localizedDescription))
            }
            // 主选成功就不再打扰备用，除非主选结果为空。
            if !collected.isEmpty { break }
        }
        return WebSearchOutcome(sources: collected, usedProviders: used, failures: failures)
    }

    private func searchVerified(ordered: [WebSearchProvider],
                                request: WebSearchRequest,
                                maxResults: Int) async -> WebSearchOutcome {
        let results = await withTaskGroup(of: (WebSearchProviderKind, [WebSource], String?).self, returning: [(WebSearchProviderKind, [WebSource], String?)].self) { group in
            for provider in ordered {
                group.addTask {
                    do {
                        let sources = try await provider.search(request)
                        return (provider.kind, sources, nil)
                    } catch is CancellationError {
                        return (provider.kind, [], nil)
                    } catch let error as WebSearchError {
                        return (provider.kind, [], error.message)
                    } catch {
                        return (provider.kind, [], error.localizedDescription)
                    }
                }
            }
            var output: [(WebSearchProviderKind, [WebSource], String?)] = []
            for await item in group { output.append(item) }
            return output
        }
        guard !Task.isCancelled else { return WebSearchOutcome() }

        var lists: [[WebSource]] = []
        var used: [WebSearchProviderKind] = []
        var failures: [WebSearchFailure] = []
        // 按 ordered 的顺序合并，主选来源排在前面。
        for provider in ordered {
            guard let entry = results.first(where: { $0.0 == provider.kind }) else { continue }
            if let message = entry.2 {
                failures.append(WebSearchFailure(provider: provider.kind, message: message))
            } else if entry.1.isEmpty {
                failures.append(WebSearchFailure(provider: provider.kind, message: LF("%@ 没有返回结果。", provider.kind.title)))
            } else {
                used.append(provider.kind)
                lists.append(entry.1)
            }
        }
        return WebSearchOutcome(sources: WebSearchRouter.merge(lists, maxResults: maxResults),
                                usedProviders: used,
                                failures: failures)
    }

    /// 按链接去重合并；先出现的优先，单次最多保留 maxResults 条。
    public static func merge(_ lists: [[WebSource]], maxResults: Int) -> [WebSource] {
        var seen = Set<String>()
        var merged: [WebSource] = []
        for list in lists {
            for source in list {
                let key = WebSearchHTTP.dedupeKey(for: source.url)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                merged.append(source)
                if merged.count >= maxResults { return merged }
            }
        }
        return merged
    }
}
