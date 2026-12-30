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

/// 作者决定「留给本节」的资料片段。只保存关系与短摘录，不复制资料正文。
public struct SupportCandidate: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var noteID: String
    public var excerpt: String
    public var excerptHash: String
    public var locator: CitationLocator?
    /// 留给哪一节（写作项目里的小节节点 id）。
    public var sectionID: String
    public var memo: String
    public var createdAt: Date

    public init(id: String = IDGen.new("cand"),
                noteID: String,
                excerpt: String,
                excerptHash: String? = nil,
                locator: CitationLocator? = nil,
                sectionID: String,
                memo: String = "",
                createdAt: Date = Date()) {
        self.id = id
        self.noteID = noteID
        self.excerpt = excerpt
        self.excerptHash = excerptHash ?? CitationExcerpt.hash(excerpt)
        self.locator = locator
        self.sectionID = sectionID
        self.memo = memo
        self.createdAt = createdAt
    }
}

/// 写作约定的作用域：全书或某一小节。
public enum ConventionScope: Equatable, Hashable, Sendable {
    case work
    case section(nodeID: String)

    public var sectionID: String? {
        if case .section(let nodeID) = self { return nodeID }
        return nil
    }
}

extension ConventionScope: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw.hasPrefix("section:") {
            let id = String(raw.dropFirst("section:".count))
            self = id.isEmpty ? .work : .section(nodeID: id)
        } else {
            self = .work
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .work: try container.encode("work")
        case .section(let nodeID): try container.encode("section:\(nodeID)")
        }
    }
}

/// 作者明确保存的写作约定。只有这些约定会跨会话生效；不从对话自动学习。
public struct WritingConvention: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var scope: ConventionScope
    public var isEnabled: Bool
    public var createdAt: Date

    public init(id: String = IDGen.new("conv"),
                text: String,
                scope: ConventionScope = .work,
                isEnabled: Bool = true,
                createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.scope = scope
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    public func covers(sectionID: String?) -> Bool {
        guard isEnabled else { return false }
        switch scope {
        case .work: return true
        case .section(let nodeID): return nodeID == sectionID
        }
    }
}

/// 写作支撑真源（`写作/<书名>/support.json`）。
/// 「已用」「待解决」从正文引用派生，不存这里。
public struct WritingSupportFile: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var candidates: [SupportCandidate]
    public var conventions: [WritingConvention]

    public init(schemaVersion: Int = WritingSupportFile.currentSchemaVersion,
                candidates: [SupportCandidate] = [],
                conventions: [WritingConvention] = []) {
        self.schemaVersion = schemaVersion
        self.candidates = candidates
        self.conventions = conventions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        candidates = try c.decodeIfPresent([SupportCandidate].self, forKey: .candidates) ?? []
        conventions = try c.decodeIfPresent([WritingConvention].self, forKey: .conventions) ?? []
    }

    public var isEmpty: Bool { candidates.isEmpty && conventions.isEmpty }

    public func conventions(for sectionID: String?) -> [WritingConvention] {
        conventions.filter { $0.covers(sectionID: sectionID) }
    }
}
