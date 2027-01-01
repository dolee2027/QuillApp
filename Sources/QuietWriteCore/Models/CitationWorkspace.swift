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

/// 引用原子：资料里被引用/留作候选的一小段原文。只存关系与短摘录，不复制资料正文。
/// 同一段原文（同一资料 + 同一摘录哈希）只有一条，可被多篇正文、多个引用共用。
public struct CitationAtom: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var noteID: String
    public var excerpt: String
    public var excerptHash: String
    public var locator: CitationLocator?
    /// 留作候选时所在的小节（写作项目）；用于面板按小节筛选。
    public var sectionID: String?
    /// 手边文献直引指向的来源作品；此时 `noteID` 为空，摘录与页码保存在原子里。
    public var sourceID: String?
    public var createdAt: Date

    public init(id: String = IDGen.new("atom"),
                noteID: String,
                excerpt: String,
                excerptHash: String? = nil,
                locator: CitationLocator? = nil,
                sectionID: String? = nil,
                sourceID: String? = nil,
                createdAt: Date = Date()) {
        self.id = id
        self.noteID = noteID
        self.excerpt = excerpt
        self.excerptHash = excerptHash ?? CitationExcerpt.hash(CitationExcerpt.normalize(excerpt))
        self.locator = locator
        self.sectionID = sectionID
        self.sourceID = sourceID
        self.createdAt = createdAt
    }
}

/// 正文里的一处引用：指向一个原子。编号不存这里，按阅读顺序实时派生。
public struct CitationReference: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var atomID: String
    public var createdAt: Date

    public init(id: String = IDGen.new("ref"), atomID: String, createdAt: Date = Date()) {
        self.id = id
        self.atomID = atomID
        self.createdAt = createdAt
    }
}

/// 引用规则（预留：作者对引用的长期约束，如「只引已出版资料」）。
public struct CitationRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var isEnabled: Bool
    public var createdAt: Date

    public init(id: String = IDGen.new("rule"), text: String, isEnabled: Bool = true, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
}

/// 来源作品：生成参考文献时由作者确认后才写入，写作过程中不要求填写。
public struct SourceWork: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable, CaseIterable {
        case book
        case journal
        case web
        case other

        public var title: String {
            switch self {
            case .book: return L("图书")
            case .journal: return L("期刊/论文")
            case .web: return L("网络资料")
            case .other: return L("其他")
            }
        }
    }

    public var id: String
    /// 对应的资料笔记（同一本书的多条笔记归并为一个来源作品）。
    public var noteIDs: [String]
    public var title: String
    public var authors: [String]
    public var translators: [String]
    public var publisher: String
    public var year: String
    public var edition: String
    public var isbn: String
    public var doi: String
    public var kind: Kind
    public var site: String
    public var url: String
    public var accessDate: String
    /// 只有作者确认过的来源作品才会被生成参考文献时直接使用。
    public var confirmed: Bool
    /// 从资料里提取到的线索（书名、作者等），供核对时参考。
    public var clues: [String]
    public var updatedAt: Date

    public init(id: String = IDGen.new("src"),
                noteIDs: [String] = [],
                title: String = "",
                authors: [String] = [],
                translators: [String] = [],
                publisher: String = "",
                year: String = "",
                edition: String = "",
                isbn: String = "",
                doi: String = "",
                kind: Kind = .book,
                site: String = "",
                url: String = "",
                accessDate: String = "",
                confirmed: Bool = false,
                clues: [String] = [],
                updatedAt: Date = Date()) {
        self.id = id
        self.noteIDs = noteIDs
        self.title = title
        self.authors = authors
        self.translators = translators
        self.publisher = publisher
        self.year = year
        self.edition = edition
        self.isbn = isbn
        self.doi = doi
        self.kind = kind
        self.site = site
        self.url = url
        self.accessDate = accessDate
        self.confirmed = confirmed
        self.clues = clues
        self.updatedAt = updatedAt
    }
}

/// 库级引用仓的内存聚合（真源为 `<文库>/引用/` 下的 atoms/references/rules/sources 文件）。
public struct CitationWorkspace: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var atoms: [CitationAtom]
    public var references: [CitationReference]
    /// 作者用自由文本写下的规则（Markdown 风格，整库通用，随 AI 请求生效）。
    public var rulesText: String
    /// 旧版条目式引用规则：只用于读取旧 rules.json 并迁移进 rulesText，不再从界面写入。
    public var rules: [CitationRule]
    public var sources: [SourceWork]
    /// 已把旧式引用升级为新模型的写作项目 id（每个项目只升级一次）。
    public var upgradedProjectIDs: [String]

    public init(schemaVersion: Int = CitationWorkspace.currentSchemaVersion,
                atoms: [CitationAtom] = [],
                references: [CitationReference] = [],
                rulesText: String = "",
                rules: [CitationRule] = [],
                sources: [SourceWork] = [],
                upgradedProjectIDs: [String] = []) {
        self.schemaVersion = schemaVersion
        self.atoms = atoms
        self.references = references
        self.rulesText = rulesText
        self.rules = rules
        self.sources = sources
        self.upgradedProjectIDs = upgradedProjectIDs
    }

    public func atom(id: String) -> CitationAtom? {
        atoms.first { $0.id == id }
    }

    public func reference(id: String) -> CitationReference? {
        references.first { $0.id == id }
    }

    public func atom(forNoteID noteID: String, excerpt: String, sectionID: String? = nil, locator: CitationLocator? = nil) -> CitationAtom? {
        let hash = CitationExcerpt.hash(CitationExcerpt.normalize(excerpt))
        if let sectionID, let sameSection = atoms.first(where: { $0.noteID == noteID && $0.excerptHash == hash && $0.sectionID == sectionID }) {
            return sameSection
        }
        return atoms.first { $0.noteID == noteID && $0.excerptHash == hash }
    }

    public func references(forAtomID atomID: String) -> [CitationReference] {
        references.filter { $0.atomID == atomID }
    }

    /// 同一原子复用同一条引用（同号）；没有则返回 nil。
    public func reference(forAtomID atomID: String) -> CitationReference? {
        references.first { $0.atomID == atomID }
    }
}

/// 引用仓的读写接口：`<文库>/引用/atoms.json`、`references.json`、`rules.json`、`sources.json`。
public final class CitationStore {
    public let dir: URL

    public struct LoadResult {
        public var workspace: CitationWorkspace
        public var issues: [StorageIssue]
    }

    public init(dir: URL) {
        self.dir = dir
    }

    public init(layout: LibraryLayout) {
        self.dir = layout.citationDir
    }

    public var atomsURL: URL { dir.appendingPathComponent("atoms.json") }
    public var referencesURL: URL { dir.appendingPathComponent("references.json") }
    public var rulesURL: URL { dir.appendingPathComponent("rules.json") }
    public var sourcesURL: URL { dir.appendingPathComponent("sources.json") }

    private struct AtomsFile: Codable {
        var schemaVersion: Int = CitationWorkspace.currentSchemaVersion
        var atoms: [CitationAtom] = []
    }
    private struct ReferencesFile: Codable {
        var schemaVersion: Int = CitationWorkspace.currentSchemaVersion
        var references: [CitationReference] = []
    }
    private struct RulesFile: Codable {
        var schemaVersion: Int = CitationWorkspace.currentSchemaVersion
        var rulesText: String = ""
        var rules: [CitationRule] = []

        enum CodingKeys: String, CodingKey {
            case schemaVersion
            case rulesText
            case rules
        }

        init(rulesText: String, rules: [CitationRule]) {
            self.rulesText = rulesText
            self.rules = rules
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
                ?? CitationWorkspace.currentSchemaVersion
            rulesText = try container.decodeIfPresent(String.self, forKey: .rulesText) ?? ""
            rules = try container.decodeIfPresent([CitationRule].self, forKey: .rules) ?? []
        }
    }
    private struct SourcesFile: Codable {
        var schemaVersion: Int = CitationWorkspace.currentSchemaVersion
        var sources: [SourceWork] = []
        var upgradedProjectIDs: [String] = []
    }

    public func load() -> LoadResult {
        var workspace = CitationWorkspace()
        var issues: [StorageIssue] = []

        func read<T: Codable>(_ type: T.Type, at url: URL) -> T? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            do {
                return try JSONCoding.read(type, from: url)
            } catch {
                issues.append(CorruptFileGuard.makeIssue(for: url, error: error))
                return nil
            }
        }

        if let file = read(AtomsFile.self, at: atomsURL) { workspace.atoms = file.atoms }
        if let file = read(ReferencesFile.self, at: referencesURL) { workspace.references = file.references }
        if let file = read(RulesFile.self, at: rulesURL) {
            workspace.rulesText = file.rulesText
            workspace.rules = file.rules
            // 旧条目式规则一次性并成文本；之后清空文本也不会被重新迁回来。
            if workspace.rulesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !file.rules.isEmpty {
                workspace.rulesText = file.rules.map { "- \($0.text)" }.joined(separator: "\n")
                workspace.rules = []
            }
        }
        if let file = read(SourcesFile.self, at: sourcesURL) {
            workspace.sources = file.sources
            workspace.upgradedProjectIDs = file.upgradedProjectIDs
        }
        return LoadResult(workspace: workspace, issues: issues)
    }

    public func save(_ workspace: CitationWorkspace) throws {
        try JSONCoding.write(AtomsFile(atoms: workspace.atoms), to: atomsURL)
        try JSONCoding.write(ReferencesFile(references: workspace.references), to: referencesURL)
        try JSONCoding.write(RulesFile(rulesText: workspace.rulesText, rules: workspace.rules), to: rulesURL)
        try JSONCoding.write(SourcesFile(sources: workspace.sources,
                                         upgradedProjectIDs: workspace.upgradedProjectIDs),
                             to: sourcesURL)
    }
}
