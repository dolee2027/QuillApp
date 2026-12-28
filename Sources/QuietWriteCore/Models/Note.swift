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

public enum Frontmatter {
    /// Parses a simple `---` delimited YAML subset: `key: value` lines with quoted scalars.
    public static func parse(_ text: String) -> (fields: [String: String], body: String)? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return nil }
        let rest = String(normalized.dropFirst(4))
        guard let endRange = rest.range(of: "\n---\n") ?? rest.range(of: "\n---") else { return nil }
        let header = String(rest[..<endRange.lowerBound])
        var body = String(rest[endRange.upperBound...])
        if body.hasPrefix("\n") { body.removeFirst() }
        var fields: [String: String] = [:]
        for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                if let data = value.data(using: .utf8), let decoded = try? JSONDecoder().decode(String.self, from: data) {
                    value = decoded
                } else {
                    value = String(value.dropFirst().dropLast())
                }
            }
            fields[key] = value
        }
        return (fields, body)
    }

    public static func quote(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "\"\""
    }

    public static func serialize(fields: [(String, String)], body: String) -> String {
        var lines = ["---"]
        for (key, value) in fields {
            lines.append("\(key): \(quote(value))")
        }
        lines.append("---")
        lines.append("")
        var result = lines.joined(separator: "\n") + "\n"
        result += body
        if !result.hasSuffix("\n") { result += "\n" }
        return result
    }
}

extension String {
    public var trimmedForNote: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum NoteKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case reading = "reading_note"
    case daily = "daily_note"
    case clip = "clip"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .reading: return "读书笔记"
        case .daily: return "日常笔记"
        case .clip: return "收录"
        }
    }

    public var emptyHint: String {
        switch self {
        case .reading: return "还没有读书笔记"
        case .daily: return "还没有日常笔记"
        case .clip: return "还没有收录的内容"
        }
    }

    public var symbolName: String {
        switch self {
        case .reading: return "book.closed"
        case .daily: return "calendar"
        case .clip: return "doc.on.doc"
        }
    }

    public static func parse(_ raw: String) -> NoteKind {
        switch raw {
        case "reading_note", "reading": return .reading
        case "daily_note", "daily": return .daily
        case "clip", "collection": return .clip
        default: return .reading
        }
    }
}

public struct Note: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: NoteKind
    /// 所属资料项目 ID（资料区里的项目，保存在 Research/<project>/ 下）。
    public var project: String
    /// 在资料项目内的文件夹路径（相对路径，如 "读书笔记" 或 "随学笔记/综合学习"；空字符串表示项目根目录）。
    public var folder: String
    /// 日常笔记 / 收录的标题；读书笔记用 `book` 作为标题。
    public var title: String
    public var book: String
    public var author: String
    public var page: String
    /// 收录的来源 / 出处（书名、网址、公众号等）。
    public var source: String
    public var tags: [String]
    public var createdAt: Date
    public var excerpt: String
    public var annotation: String
    /// 资料正文的富文本真源（保存为同目录 `<id>.qwdoc.json`）；旧资料为 nil，首次打开时由纯文本转换。
    public var doc: RichDoc?

    public init(id: String = IDGen.new("note"),
                kind: NoteKind = .reading,
                project: String = "",
                folder: String = "",
                title: String = "",
                book: String = "",
                author: String = "",
                page: String = "",
                source: String = "",
                tags: [String] = [],
                createdAt: Date = Date(),
                excerpt: String = "",
                annotation: String = "",
                doc: RichDoc? = nil) {
        self.id = id
        self.kind = kind
        self.project = project
        self.folder = folder
        self.title = title
        self.book = book
        self.author = author
        self.page = page
        self.source = source
        self.tags = tags
        self.createdAt = createdAt
        self.excerpt = excerpt
        self.annotation = annotation
        self.doc = doc
    }

    /// 列表与引用里显示的标题。
    public var displayTitle: String {
        switch kind {
        case .reading:
            let trimmed = book.trimmedForNote
            return trimmed.isEmpty ? L("未命名书目") : trimmed
        case .daily:
            let trimmed = title.trimmedForNote
            return trimmed.isEmpty ? L("未命名日常") : trimmed
        case .clip:
            let trimmed = title.trimmedForNote
            return trimmed.isEmpty ? L("未命名收录") : trimmed
        }
    }

    public var dateLabel: String {
        dateLabel(language: L10n.language)
    }

    public func dateLabel(language: AppLanguage) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language == .zh ? "zh_CN" : "en_US")
        formatter.dateFormat = language == .zh ? "M月d日" : "MMM d"
        return formatter.string(from: createdAt)
    }

    /// 列表里的副标题前缀：作者 / 来源 / 日期。
    public var displayByline: String {
        switch kind {
        case .reading:
            let trimmed = author.trimmedForNote
            return trimmed.isEmpty ? L("佚名") : trimmed
        case .daily:
            return dateLabel
        case .clip:
            let trimmed = source.trimmedForNote
            return trimmed.isEmpty ? L("未注明来源") : trimmed
        }
    }

    /// 供 AI 上下文与材料卡片使用的出处说明。
    public var referenceByline: String {
        switch kind {
        case .daily:
            return "日常笔记"
        case .reading, .clip:
            return displayByline
        }
    }

    public var referencePage: String {
        kind == .reading ? page.trimmedForNote : ""
    }

    /// 沉浸式笔记编辑区里展示的连续正文：摘录 / 收录内容与心得合在一起，不再分段填空。
    public var bodyText: String {
        if annotation.isEmpty { return excerpt }
        if excerpt.isEmpty { return annotation }
        return excerpt + "\n\n" + annotation
    }

    /// 列表第二行的预览：正文第一行非空内容。
    public var previewText: String {
        let candidate = excerpt.trimmedForNote.isEmpty ? annotation : excerpt
        for line in candidate.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    public var searchableText: String {
        [displayTitle, title, book, author, source, page, excerpt, annotation, tags.joined(separator: " ")]
            .joined(separator: "\n")
    }

    private var wrappedTitle: String {
        let t = displayTitle
        return t.hasPrefix("《") ? t : "《\(t)》"
    }

    /// Inline citation text shown in the draft, e.g. 〔《书名》p.87〕 / 〔《标题》·来源〕.
    public var citationLabel: String {
        let p = referencePage
        if !p.isEmpty { return "〔\(wrappedTitle)p.\(p)〕" }
        switch kind {
        case .reading:
            return "〔\(wrappedTitle)〕"
        case .daily:
            return "〔\(wrappedTitle)·\(dateLabel)〕"
        case .clip:
            let s = source.trimmedForNote
            return s.isEmpty ? "〔\(wrappedTitle)〕" : "〔\(wrappedTitle)·\(s)〕"
        }
    }

    /// Single-line reference used by AI context and cards.
    public var sourceLine: String {
        let base = "\(wrappedTitle)\(referenceByline)"
        let p = referencePage
        return p.isEmpty ? base : "\(base)，p.\(p)"
    }

    public func toMarkdown() -> String {
        let iso = ISO8601DateFormatter().string(from: createdAt)
        let tagJSON = (try? JSONEncoder().encode(tags)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        // 不再按「摘录 / 批注」拆分：资料正文统一是一块连续书写内容，Markdown 只作检索与兼容派生。
        let body = """
        ## 正文

        \(bodyText.trimmingCharacters(in: .newlines))
        """
        let fields: [(String, String)] = [
            ("id", id),
            ("type", kind.rawValue),
            ("project", project),
            ("folder", folder),
            ("title", title),
            ("book", book),
            ("author", author),
            ("page", page),
            ("source", source),
            ("created", iso),
            ("tags", tagJSON),
        ]
        return Frontmatter.serialize(fields: fields, body: body)
    }

    public static func parseMarkdown(_ text: String) -> Note? {
        guard let (fields, body) = Frontmatter.parse(text) else { return nil }
        guard let id = fields["id"], !id.isEmpty else { return nil }
        let iso = fields["created"] ?? ""
        let date = ISO8601DateFormatter().date(from: iso) ?? Date(timeIntervalSince1970: 0)
        var tags: [String] = []
        if let raw = fields["tags"], let data = raw.data(using: .utf8), let decoded = try? JSONDecoder().decode([String].self, from: data) {
            tags = decoded
        }
        let sections = splitSections(body)
        return Note(id: id,
                    kind: NoteKind.parse(fields["type"] ?? "reading_note"),
                    project: fields["project"] ?? "",
                    folder: fields["folder"] ?? "",
                    title: fields["title"] ?? "",
                    book: fields["book"] ?? "",
                    author: fields["author"] ?? "",
                    page: fields["page"] ?? "",
                    source: fields["source"] ?? "",
                    tags: tags,
                    createdAt: date,
                    excerpt: sections[L("摘录")] ?? sections[L("正文")] ?? sections[L("收录内容")] ?? "",
                    annotation: sections[L("批注")] ?? sections[L("想法")] ?? "")
    }

    private static func splitSections(_ body: String) -> [String: String] {
        var result: [String: String] = [:]
        var current: String?
        var buffer: [String] = []
        func flush() {
            guard let name = current else { return }
            result[name] = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            buffer = []
        }
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                flush()
                current = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if current != nil {
                buffer.append(line)
            }
        }
        flush()
        return result
    }
}
