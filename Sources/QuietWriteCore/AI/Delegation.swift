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

/// 作者此刻邀请 AI 做的一件具体的事（原位协作条里的四个快捷委托）。
public enum QuickDelegate: String, CaseIterable, Codable, Sendable {
    case findAccumulation
    case ponder
    case polish
    case verify

    public var title: String {
        switch self {
        case .findAccumulation: return L("找积累")
        case .ponder: return L("推敲")
        case .polish: return L("改表达")
        case .verify: return L("核出处")
        }
    }

    public var summary: String {
        switch self {
        case .findAccumulation: return L("只在本机资料里找相关片段，不调用模型")
        case .ponder: return L("指出缺的一步、另一种解释或反例，不改正文")
        case .polish: return L("对照原稿改表达，不检索、不引入新事实")
        case .verify: return L("先找最接近的资料，标出支持到哪、不支持哪")
        }
    }

    /// 1–4，原位条里的数字键。
    public var digit: Int {
        switch self {
        case .findAccumulation: return 1
        case .ponder: return 2
        case .polish: return 3
        case .verify: return 4
        }
    }

    public static func forDigit(_ digit: Int) -> QuickDelegate? {
        QuickDelegate.allCases.first { $0.digit == digit }
    }
}

public enum DelegateRetrieval: Equatable, Sendable {
    case none
    /// 只查本机资料库。
    case local(limit: Int)

    public var limit: Int {
        if case .local(let limit) = self { return limit }
        return 0
    }
}

public enum DelegateOutput: String, Equatable, Sendable {
    case sources
    case discussion
    case suggestion
    case verification
}

/// 一次委托的策略：决定是否查库、带不带邻文、产出什么形态。作者的动作给出默认值即可。
public struct DelegatePolicy: Equatable, Sendable {
    public var delegate: QuickDelegate
    public var retrieval: DelegateRetrieval
    public var includesNeighbors: Bool
    public var output: DelegateOutput

    public init(delegate: QuickDelegate,
                retrieval: DelegateRetrieval,
                includesNeighbors: Bool,
                output: DelegateOutput) {
        self.delegate = delegate
        self.retrieval = retrieval
        self.includesNeighbors = includesNeighbors
        self.output = output
    }

    public var usesModel: Bool { output != .sources }

    public static func policy(for delegate: QuickDelegate) -> DelegatePolicy {
        switch delegate {
        case .findAccumulation:
            return DelegatePolicy(delegate: delegate, retrieval: .local(limit: 3), includesNeighbors: false, output: .sources)
        case .ponder:
            return DelegatePolicy(delegate: delegate, retrieval: .none, includesNeighbors: true, output: .discussion)
        case .polish:
            return DelegatePolicy(delegate: delegate, retrieval: .none, includesNeighbors: true, output: .suggestion)
        case .verify:
            return DelegatePolicy(delegate: delegate, retrieval: .local(limit: 3), includesNeighbors: false, output: .verification)
        }
    }
}

/// 本次请求实际送给模型的资料片段。只有出现在这里的 noteID 才能被引用。
public struct SentSource: Codable, Equatable, Sendable, Identifiable {
    public var noteID: String
    public var label: String
    public var excerpt: String
    public var excerptHash: String
    public var locator: CitationLocator?
    public var truncated: Bool

    public var id: String { "\(noteID)|\(excerptHash)" }

    public init(noteID: String,
                label: String,
                excerpt: String,
                excerptHash: String,
                locator: CitationLocator? = nil,
                truncated: Bool = false) {
        self.noteID = noteID
        self.label = label
        self.excerpt = excerpt
        self.excerptHash = excerptHash
        self.locator = locator
        self.truncated = truncated
    }

    public var citation: CitationRef {
        CitationRef(noteID: noteID, label: label, excerpt: excerpt, excerptHash: excerptHash, locator: locator)
    }
}

/// 本次请求的「可引用来源清单」。发送前生成，随建议保存；清洗 `{{cite:noteID}}` 时以此为准，
/// 而不是以“工程里有没有这条资料”为准。
public struct SentContextManifest: Codable, Equatable, Sendable {
    public var sources: [SentSource]

    public init(sources: [SentSource] = []) {
        self.sources = sources
    }

    public static let empty = SentContextManifest()

    public var noteIDs: Set<String> { Set(sources.map { $0.noteID }) }
    public var isEmpty: Bool { sources.isEmpty }

    public func source(for noteID: String) -> SentSource? {
        sources.first { $0.noteID == noteID }
    }

    public func citationsByNoteID() -> [String: CitationRef] {
        var map: [String: CitationRef] = [:]
        for source in sources where map[source.noteID] == nil {
            map[source.noteID] = source.citation
        }
        return map
    }

    /// 用实际送出的材料与带 noteID 的附件生成清单（附件只取送进提示词的前 600 字）。
    public static func make(materials: [RetrievedSnippet],
                            attachments: [AIContextAttachment],
                            notesByID: [String: Note]) -> SentContextManifest {
        var sources: [SentSource] = []
        var seen = Set<String>()
        for material in materials where !material.noteID.isEmpty {
            guard let made = CitationExcerpt.make(from: material.text) else { continue }
            let title = notesByID[material.noteID]?.displayTitle ?? material.book
            sources.append(SentSource(noteID: material.noteID,
                                      label: CitationResolver.displayLabel(title: title),
                                      excerpt: made.excerpt,
                                      excerptHash: made.hash,
                                      locator: material.locator,
                                      truncated: false))
            seen.insert(material.noteID)
        }
        for attachment in attachments {
            guard let id = attachment.noteID, !id.isEmpty, !seen.contains(id) else { continue }
            let shown = String(attachment.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
            guard let made = CitationExcerpt.make(from: shown) else { continue }
            let title = notesByID[id]?.displayTitle ?? attachment.title
            let clipped = attachment.truncated || attachment.content.count > 600
            sources.append(SentSource(noteID: id,
                                      label: CitationResolver.displayLabel(title: title),
                                      excerpt: made.excerpt,
                                      excerptHash: made.hash,
                                      locator: nil,
                                      truncated: clipped))
            seen.insert(id)
        }
        return SentContextManifest(sources: sources)
    }
}
