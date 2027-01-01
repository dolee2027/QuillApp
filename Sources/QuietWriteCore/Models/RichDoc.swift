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

public enum ParagraphStyle: String, Codable, CaseIterable, Sendable {
    case body
    case h1
    case h2
    case h3
    case quote
    // 列表样式（Word 式）
    case bullet
    case bulletCircle
    case bulletSquare
    case bulletDash
    case check
    case ordered
    case orderedParen
    case alphaUpper
    case alphaLower
    case romanUpper
    case romanLower

    public var headingLevel: Int? {
        switch self {
        case .h1: return 1
        case .h2: return 2
        case .h3: return 3
        default: return nil
        }
    }

    public var isHeading: Bool { headingLevel != nil }

    public var isList: Bool {
        switch self {
        case .bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
             .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower:
            return true
        default: return false
        }
    }

    /// 列表在工具栏与样式菜单中的直观符号。
    public var listSymbol: String? {
        switch self {
        case .bullet: return "●"
        case .bulletCircle: return "○"
        case .bulletSquare: return "■"
        case .bulletDash: return "–"
        case .check: return "✓"
        case .ordered: return "1. 2. 3."
        case .orderedParen: return "1) 2) 3)"
        case .alphaUpper: return "A. B. C."
        case .alphaLower: return "a. b. c."
        case .romanUpper: return "I. II. III."
        case .romanLower: return "i. ii. iii."
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .body: return "正文"
        case .h1: return "标题 1"
        case .h2: return "标题 2"
        case .h3: return "标题 3"
        case .quote: return "引用"
        case .bullet: return "实心项目符号"
        case .bulletCircle: return "空心项目符号"
        case .bulletSquare: return "方块项目符号"
        case .bulletDash: return "短横线列表"
        case .check: return "勾选列表"
        case .ordered: return "编号 1. 2. 3."
        case .orderedParen: return "编号 1) 2) 3)"
        case .alphaUpper: return "大写字母 A. B. C."
        case .alphaLower: return "小写字母 a. b. c."
        case .romanUpper: return "大写罗马 I. II. III."
        case .romanLower: return "小写罗马 i. ii. iii."
        }
    }
}

/// 列表段落在正文中显示的符号 / 编号文本（与 Markdown / Word 导出的编号规则一致）。
public enum ListMarker {
    public static func text(style: ParagraphStyle, index: Int) -> String {
        let n = max(1, index)
        switch style {
        case .bullet, .bulletCircle, .bulletSquare, .bulletDash:
            return style.listSymbol ?? "●"
        case .check:
            return "☐"
        case .ordered:
            return "\(n)."
        case .orderedParen:
            return "\(n))"
        case .alphaUpper:
            return "\(alpha(n, upper: true))."
        case .alphaLower:
            return "\(alpha(n, upper: false))."
        case .romanUpper:
            return "\(roman(n, upper: true))."
        case .romanLower:
            return "\(roman(n, upper: false))."
        default:
            return ""
        }
    }

    /// 编号类列表（1. / A. / i. 等）按序号递增；项目符号列表只显示固定符号。
    public static func isNumbered(_ style: ParagraphStyle) -> Bool {
        switch style {
        case .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower:
            return true
        default:
            return false
        }
    }

    public static func alpha(_ n: Int, upper: Bool) -> String {
        let index = max(0, (max(1, n) - 1) % 26)
        let scalar = UnicodeScalar((upper ? 65 : 97) + index) ?? UnicodeScalar(65)!
        return String(Character(scalar))
    }

    public static func roman(_ n: Int, upper: Bool) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
                                      (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
                                      (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var remaining = max(1, n)
        var result = ""
        for (value, symbol) in table {
            while remaining >= value {
                result += symbol
                remaining -= value
            }
        }
        return upper ? result : result.lowercased()
    }
}

/// 引用在资料里的定位提示：只帮助作者回到原文，不承担身份。身份由 `excerpt` 与 `excerptHash` 决定。
public struct CitationLocator: Codable, Equatable, Hashable, Sendable {
    public var paragraphID: String?
    /// 相对资料正文纯文本（段落以换行连接）的 UTF-16 偏移。
    public var charStart: Int?
    public var charEnd: Int?
    public var page: String?

    public init(paragraphID: String? = nil, charStart: Int? = nil, charEnd: Int? = nil, page: String? = nil) {
        self.paragraphID = paragraphID
        self.charStart = charStart
        self.charEnd = charEnd
        self.page = page
    }
}

/// 正文对资料的一次采用关系。
///
/// 旧数据只有 `noteID` 与 `label`（整条资料级引用）；新数据额外保存采用时的短摘录与内容哈希，
/// 用于在资料移动、改名、编辑或重建索引后仍能核对来源是否仍是同一处原文。
public struct CitationRef: Codable, Equatable, Hashable, Sendable {
    public var noteID: String
    public var label: String
    public var excerpt: String?
    public var excerptHash: String?
    public var locator: CitationLocator?
    /// 待补出处占位：此时 `noteID` 为空，正文可见，等待作者日后补全。
    public var pending: Bool?
    /// 新式引用：指向库级引用仓里的一条 `CitationReference`；编号按文档顺序派生，不存编号。
    public var refID: String?
    /// 手边文献直引：直接指向引用仓里的一条 `SourceWork`，不依赖资料笔记；随正文富文本一起移动。
    public var sourceID: String?

    public init(noteID: String,
                label: String,
                excerpt: String? = nil,
                excerptHash: String? = nil,
                locator: CitationLocator? = nil,
                pending: Bool? = nil,
                refID: String? = nil,
                sourceID: String? = nil) {
        self.noteID = noteID
        self.label = label
        self.excerpt = excerpt
        self.excerptHash = excerptHash
        self.locator = locator
        self.pending = pending
        self.refID = refID
        self.sourceID = sourceID
    }

    public var isPending: Bool { pending == true }
    public var isNumbered: Bool { !(refID ?? "").isEmpty && !isPending }
}

public enum ParagraphAlignment: String, Codable, CaseIterable, Sendable {
    case left
    case center
    case right

    public var displayName: String {
        switch self {
        case .left: return "靠左"
        case .center: return "居中"
        case .right: return "靠右"
        }
    }
}

/// 文档中一张图片的引用：图片文件保存在创作项目的 `assets/` 目录，文档只记录文件名与显示比例。
public struct ImageRef: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var filename: String
    /// 相对原始尺寸的缩放比例（1.0 = 原始大小，以文档点数计）。
    public var scale: Double
    /// 原始显示尺寸（文档点数，按图片 DPI 换算；旧数据可能记录为像素）。
    public var naturalWidth: Double
    public var naturalHeight: Double
    /// 原始像素尺寸，供「编辑图像」面板展示。
    public var pixelWidth: Double?
    public var pixelHeight: Double?

    public init(id: String = IDGen.new("img"),
                filename: String,
                scale: Double = 1,
                naturalWidth: Double,
                naturalHeight: Double,
                pixelWidth: Double? = nil,
                pixelHeight: Double? = nil) {
        self.id = id
        self.filename = filename
        self.scale = scale
        self.naturalWidth = max(1, naturalWidth)
        self.naturalHeight = max(1, naturalHeight)
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var displayWidth: Double { max(24, naturalWidth * scale) }

    public var displayHeight: Double {
        guard naturalWidth > 0 else { return max(24, naturalHeight * scale) }
        return max(16, displayWidth * naturalHeight / naturalWidth)
    }
}

/// 表格单元格在文档里的位置；同一 `tableID`、连续排列的段落组成一张表。
public struct TableCellRef: Codable, Equatable, Hashable, Sendable {
    public var tableID: String
    public var row: Int
    public var column: Int
    public var rows: Int
    public var columns: Int
    public var rowSpan: Int
    public var columnSpan: Int

    public init(tableID: String = IDGen.new("tbl"), row: Int, column: Int, rows: Int, columns: Int, rowSpan: Int = 1, columnSpan: Int = 1) {
        self.tableID = tableID
        self.row = row
        self.column = column
        self.rows = rows
        self.columns = columns
        self.rowSpan = rowSpan
        self.columnSpan = columnSpan
    }
}

public struct InlineAttrs: Codable, Equatable, Hashable, Sendable {
    public var bold: Bool?
    public var italic: Bool?
    public var citation: CitationRef?

    public init(bold: Bool? = nil, italic: Bool? = nil, citation: CitationRef? = nil) {
        self.bold = bold
        self.italic = italic
        self.citation = citation
    }

    public var isEmpty: Bool {
        bold != true && italic != true && citation == nil
    }
}

public struct TextRun: Codable, Equatable, Sendable {
    public var text: String
    public var attrs: InlineAttrs?

    public init(text: String, attrs: InlineAttrs? = nil) {
        self.text = text
        self.attrs = attrs
    }
}

public struct Paragraph: Codable, Equatable, Sendable {
    public var id: String
    public var style: ParagraphStyle
    public var runs: [TextRun]
    /// 显式设置的段落对齐；nil 表示沿用样式默认（正文靠左）。
    public var alignment: ParagraphAlignment?
    /// 图片段落：独占一段，只包含一张图片。
    public var image: ImageRef?
    /// 表格单元格段落：同一张表的单元格由连续的段落表示。
    public var table: TableCellRef?

    public init(id: String = IDGen.new("p"),
                style: ParagraphStyle = .body,
                runs: [TextRun] = [], 
                alignment: ParagraphAlignment? = nil,
                image: ImageRef? = nil,
                table: TableCellRef? = nil) {
        self.id = id
        self.style = style
        self.runs = runs.isEmpty ? [TextRun(text: "")] : runs
        self.alignment = alignment
        self.image = image
        self.table = table
    }

    public init(id: String = IDGen.new("p"), style: ParagraphStyle = .body, text: String) {
        self.id = id
        self.style = style
        self.runs = [TextRun(text: text)]
        self.alignment = nil
        self.image = nil
        self.table = nil
    }

    public var text: String {
        runs.map { $0.attrs?.citation?.label ?? $0.text }.joined()
    }

    /// 在富文本里这一段占用的 UTF-16 长度（图片段落额外占一个附件字符）。
    public var utf16ContentLength: Int {
        (text as NSString).length + (image != nil ? 1 : 0)
    }

    /// Stable short tag used when showing the paragraph to an AI model.
    public var contextTag: String {
        let stripped = id.hasPrefix("p_") ? String(id.dropFirst(2)) : id
        return "p_" + String(stripped.prefix(8))
    }

    public var citations: [CitationRef] {
        runs.compactMap { $0.attrs?.citation }
    }
}

public struct RichDoc: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var paragraphs: [Paragraph]

    public init(schemaVersion: Int = FormatVersion.current, paragraphs: [Paragraph] = []) {
        self.schemaVersion = schemaVersion
        self.paragraphs = paragraphs.isEmpty ? [Paragraph(style: .body, runs: [TextRun(text: "")])] : paragraphs
    }

    public var plainText: String {
        paragraphs.map { $0.text }.joined(separator: "\n")
    }

    /// 从纯文本构造富文本（用于旧资料首次切入富文本写作模式）。
    public static func fromPlainText(_ text: String, style: ParagraphStyle = .body) -> RichDoc {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        return RichDoc(paragraphs: lines.map { Paragraph(style: style, text: $0) })
    }

    public var wordCount: Int {
        WordCount.count(plainText)
    }

    public var allCitations: [CitationRef] {
        paragraphs.flatMap { $0.citations }
    }

    public func citationNoteIDs() -> Set<String> {
        Set(allCitations.map { $0.noteID })
    }

    public func applyingCitationLabel(noteID: String, label: String) -> RichDoc {
        var copy = self
        for pi in copy.paragraphs.indices {
            for ri in copy.paragraphs[pi].runs.indices {
                if copy.paragraphs[pi].runs[ri].attrs?.citation?.noteID == noteID {
                    copy.paragraphs[pi].runs[ri].attrs?.citation?.label = label
                    copy.paragraphs[pi].runs[ri].text = label
                }
            }
        }
        return copy
    }
}

public struct HeadingItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let level: Int
    public let title: String
    public let utf16Location: Int
    public let paragraphIndex: Int

    public init(id: String, level: Int, title: String, utf16Location: Int, paragraphIndex: Int) {
        self.id = id
        self.level = level
        self.title = title
        self.utf16Location = utf16Location
        self.paragraphIndex = paragraphIndex
    }
}

public enum HeadingExtractor {
    public static func extract(from doc: RichDoc, startOffset: Int = 0) -> [HeadingItem] {
        var offset = startOffset
        var items: [HeadingItem] = []
        for (index, paragraph) in doc.paragraphs.enumerated() {
            let length = paragraph.utf16ContentLength
            if let level = paragraph.style.headingLevel {
                let title = paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    items.append(HeadingItem(id: paragraph.id,
                                             level: level,
                                             title: title,
                                             utf16Location: offset,
                                             paragraphIndex: index))
                }
            }
            offset += length + 1
        }
        return items
    }

    /// The heading that owns the caret position (the last heading at or before the caret).
    public static func current(in headings: [HeadingItem], caretUTF16: Int) -> HeadingItem? {
        var result: HeadingItem?
        for heading in headings {
            if heading.utf16Location <= caretUTF16 {
                result = heading
            } else {
                break
            }
        }
        return result
    }
}

public struct MergedParagraph: Equatable, Sendable {
    public var sectionID: String
    public var paragraph: Paragraph

    public init(sectionID: String, paragraph: Paragraph) {
        self.sectionID = sectionID
        self.paragraph = paragraph
    }
}

public struct MergedDoc: Equatable, Sendable {
    public var paragraphs: [MergedParagraph]

    public init(paragraphs: [MergedParagraph]) {
        self.paragraphs = paragraphs
    }

    public var flattened: RichDoc {
        RichDoc(paragraphs: paragraphs.map { $0.paragraph })
    }

    public var sectionIDs: [String] {
        var seen: [String] = []
        for mp in paragraphs where !seen.contains(mp.sectionID) {
            seen.append(mp.sectionID)
        }
        return seen
    }

    public var wordCount: Int {
        WordCount.count(paragraphs.map { $0.paragraph.text }.joined(separator: "\n"))
    }
}

public enum Scrivenings {
    public static func merge(_ sections: [(id: String, doc: RichDoc)]) -> MergedDoc {
        var merged: [MergedParagraph] = []
        for (id, doc) in sections {
            let paragraphs = doc.paragraphs.isEmpty
                ? [Paragraph(id: "p_empty_\(id)", style: .body, runs: [TextRun(text: "")])]
                : doc.paragraphs
            for paragraph in paragraphs {
                merged.append(MergedParagraph(sectionID: id, paragraph: paragraph))
            }
        }
        if merged.isEmpty {
            let fallbackID = sections.first?.id ?? ""
            merged.append(MergedParagraph(sectionID: fallbackID, paragraph: Paragraph(id: "p_empty_\(fallbackID)", style: .body, runs: [TextRun(text: "")])))
        }
        return MergedDoc(paragraphs: merged)
    }

    public static func split(_ merged: MergedDoc, sectionIDs: [String]) -> [String: RichDoc] {
        var buckets: [String: [Paragraph]] = [:]
        let valid = Set(sectionIDs)
        for mp in merged.paragraphs {
            let target: String
            if valid.contains(mp.sectionID) {
                target = mp.sectionID
            } else if let first = sectionIDs.first {
                target = first
            } else {
                continue
            }
            buckets[target, default: []].append(mp.paragraph)
        }
        var result: [String: RichDoc] = [:]
        for sectionID in sectionIDs {
            let paragraphs = buckets[sectionID] ?? []
            if paragraphs.isEmpty {
                let empty = Paragraph(id: "p_empty_\(sectionID)", style: .body, runs: [TextRun(text: "")])
                result[sectionID] = RichDoc(paragraphs: [empty])
            } else {
                result[sectionID] = RichDoc(paragraphs: paragraphs)
            }
        }
        return result
    }
}

private extension Paragraph {
    var wordCountInternal: Int { WordCount.count(text) }
}

public enum WordCount {
    /// Chinese characters count one each; Latin letters/digits count as one word per run.
    /// Punctuation and whitespace are excluded.
    public static func count(_ text: String) -> Int {
        var total = 0
        var inLatinWord = false
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                total += 1
                inLatinWord = false
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inLatinWord {
                    total += 1
                    inLatinWord = true
                }
            } else {
                inLatinWord = false
            }
        }
        return total
    }

    public static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2EBEF, 0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }
}
