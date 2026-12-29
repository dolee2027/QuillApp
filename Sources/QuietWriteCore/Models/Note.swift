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

/// 新建资料菜单用的分类：不再写入真源文件，图标由资料所在的文件夹推导（默认文件夹「读书笔记 / 日常笔记 / 收录」）。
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

    /// 资料类型不再落盘：由所在文件夹的第一级名称推导（自定义文件夹按读书笔记处理）。
    public static func infer(fromFolder folder: String) -> NoteKind {
        let first = folder.split(separator: "/").first.map(String.init) ?? ""
        if first == "日常笔记" { return .daily }
        if first == "收录" { return .clip }
        return .reading
    }
}

/// 资料条目（v2）：作者只维护**一个标题 + 一段自由书写的正文**。
/// 真源是 `资料/<资料库>/sections/<id>.qwdoc.json`（`ResearchDocumentFile`），结构（文件夹层级、顺序、创建时间）在 `outline.json`。
public struct Note: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// 作者面对的唯一标题字段；留空时取正文第一行。
    public var title: String
    /// 所属资料库 ID。
    public var project: String
    /// 所在文件夹路径（相对路径，如 "读书笔记" 或 "随学笔记/综合学习"；空字符串表示资料库根）。
    public var folder: String
    public var createdAt: Date
    /// 资料正文的富文本真源。
    public var doc: RichDoc?

    public init(id: String = IDGen.new("note"),
                title: String = "",
                project: String = "",
                folder: String = "",
                createdAt: Date = Date(),
                body: String = "",
                doc: RichDoc? = nil) {
        self.id = id
        self.title = title
        self.project = project
        self.folder = folder
        self.createdAt = createdAt
        if let doc {
            self.doc = doc
        } else if !body.isEmpty {
            self.doc = RichDoc.fromPlainText(body)
        } else {
            self.doc = nil
        }
    }

    /// 自由正文（纯文本）。正文真源是 `doc`，这里只是派生视图。
    public var bodyText: String {
        doc?.plainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// 兼容旧调用方的只读派生：正文整体即摘录，不再有单独的批注字段。
    public var excerpt: String { bodyText }
    public var annotation: String { "" }

    /// 资料类型由文件夹决定（默认文件夹 → 对应类型）。
    public var kind: NoteKind { NoteKind.infer(fromFolder: folder) }

    /// 列表与引用里显示的标题：标题为空时取正文第一行，仍为空则显示占位符。
    public var displayTitle: String {
        let trimmed = title.trimmedForNote
        if !trimmed.isEmpty { return trimmed }
        let firstLine = bodyText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        if !firstLine.isEmpty { return String(firstLine.prefix(80)) }
        return L("未命名资料")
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

    /// 列表里的副标题：资料不再有预设属性，统一显示创建日期。
    public var displayByline: String { dateLabel }

    /// 供 AI 上下文与材料卡片使用的出处说明。
    public var referenceByline: String {
        kind == .daily ? L("日常笔记") : ""
    }

    public var referencePage: String { "" }

    /// 列表第二行的预览：正文第一行非空内容。
    public var previewText: String {
        for line in bodyText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    public var searchableText: String {
        [displayTitle, bodyText, folder].joined(separator: "\n")
    }

    private var wrappedTitle: String {
        let t = displayTitle
        return t.hasPrefix("《") ? t : "《\(t)》"
    }

    /// 正文中的引用标签，如 〔《深度工作》〕。
    public var citationLabel: String { "〔\(wrappedTitle)〕" }

    /// Single-line reference used by AI context and cards.
    public var sourceLine: String { wrappedTitle }

    /// 旧版 `.md` 兼容序列化（仅用于旧数据迁移与回收站兼容，v2 真源不再写 `.md`）。
    public func toMarkdown() -> String {
        let iso = ISO8601DateFormatter().string(from: createdAt)
        let body = """
        ## 正文

        \(bodyText)
        """
        let fields: [(String, String)] = [
            ("id", id),
            ("title", displayTitle),
            ("created", iso),
        ]
        return Frontmatter.serialize(fields: fields, body: body)
    }

    /// 解析旧版 `.md` 资料文件（迁移 / 旧回收站恢复用）。
    public static func parseMarkdown(_ text: String) -> Note? {
        guard let (fields, body) = Frontmatter.parse(text) else { return nil }
        guard let id = fields["id"], !id.isEmpty else { return nil }
        let iso = fields["created"] ?? ""
        let date = ISO8601DateFormatter().date(from: iso) ?? Date(timeIntervalSince1970: 0)
        let sections = splitSections(body)
        let rawBody = sections[L("正文")] ?? sections[L("摘录")] ?? sections[L("收录内容")] ?? ""
        let title = (fields["title"] ?? "").trimmedForNote.isEmpty ? (fields["book"] ?? "").trimmedForNote : (fields["title"] ?? "").trimmedForNote
        return Note(id: id,
                    title: title,
                    project: fields["project"] ?? "",
                    folder: fields["folder"] ?? "",
                    createdAt: date,
                    body: rawBody)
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

/// 资料库 v2 正文真源文件（`sections/<id>.qwdoc.json`）：唯一真源，外层带标题，`doc` 与写作正文同格式。
///
/// ```json
/// { "schemaVersion": 2, "title": "注意力是写作的货币", "doc": { "schemaVersion": 2, "paragraphs": [ ... ] } }
/// ```
public struct ResearchDocumentFile: Codable, Equatable, Sendable, AreaVersionedDocument {
    public var schemaVersion: Int
    public var title: String
    public var doc: RichDoc

    public init(schemaVersion: Int = FormatVersion.current, title: String, doc: RichDoc) {
        self.schemaVersion = schemaVersion
        self.title = title
        self.doc = doc
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? FormatVersion.current
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        doc = try c.decode(RichDoc.self, forKey: .doc)
    }
}
