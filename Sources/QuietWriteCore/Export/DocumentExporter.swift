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

public enum ExportFormat: String, CaseIterable, Sendable {
    case markdown = "md"
    case plainText = "txt"
    case docx
    case pdf

    public var displayName: String {
        switch self {
        case .markdown: return "纯净 Markdown (.md)"
        case .plainText: return "纯文本 (.txt)"
        case .docx: return "Word (.docx) · Quill 默认出版样式"
        case .pdf: return "PDF (.pdf)"
        }
    }

    public var fileExtension: String { rawValue }

    /// 导出面板中显示的格式说明。
    public var summary: String {
        switch self {
        case .markdown:
            return L("原样导出 Markdown 结构（标题、列表、表格、图片引用、引用标注），不添加额外样式。适合备份、迁移到其他写作工具，或放进 Git 做版本控制。")
        case .plainText:
            return L("只保留文字内容，去掉 Markdown 与富文本标记；列表保留序号或符号，表格以制表符分列。适合粘贴到邮件、聊天或任何纯文本环境。")
        case .docx:
            return L("A4 纸；正文宋体 12pt、1.5 倍行距、首行缩进 2 字符、两端对齐；一至三级章节标题黑体加粗；页眉显示文档名，页脚显示「第 X 页 / 共 Y 页」。可直接投稿或继续排版。")
        case .pdf:
            return L("按当前书写排版生成 A4 页面，适合打印与分享。")
        }
    }
}

/// 把一份合并后的正文（含样式、引用锚点、图片、表格）导出为 Markdown 或 Word .docx。
/// 纯 Foundation 实现，不依赖 AppKit 或第三方库。
public enum DocumentExporter {
    // MARK: - Markdown

    public static func markdown(_ rawDoc: MergedDoc, title: String? = nil, citationLabels: [String: String] = [:], assetsFolder: String? = nil) -> String {
        let doc = CitationProjection.applying(CitationProjection.numbering(in: rawDoc), to: rawDoc)
        var lines: [String] = []
        if let title, !title.isEmpty {
            lines.append("# \(title)")
            lines.append("")
        }
        var activeListStyle: ParagraphStyle? = nil
        var listCounter = 0
        let paragraphs = doc.paragraphs
        var index = 0
        while index < paragraphs.count {
            let cellParagraph = paragraphs[index].paragraph
            if let cell = cellParagraph.table {
                let tableID = cell.tableID
                var columns = max(1, cell.columns)
                var scan = index
                while scan < paragraphs.count, let c = paragraphs[scan].paragraph.table, c.tableID == tableID {
                    columns = max(columns, c.columns)
                    scan += 1
                }
                var rows: [[String]] = []
                while index < scan {
                    guard let c = paragraphs[index].paragraph.table else { break }
                    while rows.count <= c.row { rows.append(Array(repeating: "", count: columns)) }
                    while rows[c.row].count < columns { rows[c.row].append("") }
                    if c.row >= 0, c.column >= 0, c.column < columns {
                        rows[c.row][c.column] = markdownTableCell(paragraphs[index].paragraph, citationLabels: citationLabels)
                    }
                    index += 1
                }
                if let first = rows.first, !first.isEmpty {
                    lines.append("| " + first.joined(separator: " | ") + " |")
                    lines.append("| " + Array(repeating: "---", count: first.count).joined(separator: " | ") + " |")
                    for row in rows.dropFirst() {
                        lines.append("| " + row.joined(separator: " | ") + " |")
                    }
                    lines.append("")
                }
                activeListStyle = nil
                listCounter = 0
                continue
            }
            index += 1
            let p = cellParagraph
            if p.style.isList {
                if activeListStyle == p.style {
                    listCounter += 1
                } else {
                    activeListStyle = p.style
                    listCounter = 1
                }
            } else {
                activeListStyle = nil
                listCounter = 0
            }
            if let image = p.image {
                let path = assetsFolder.map { "\($0)/\(image.filename)" } ?? image.filename
                lines.append(LF("![图片](%@)", path))
                lines.append("")
                continue
            }
            let body = markdownInline(p.runs, citationLabels: citationLabels)
            switch p.style {
            case .h1: lines.append("# \(body)")
            case .h2: lines.append("## \(body)")
            case .h3: lines.append("### \(body)")
            case .quote: lines.append("> \(body)")
            case .bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
                 .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower:
                lines.append(markdownListMarker(style: p.style, index: listCounter) + body)
            case .body: lines.append(body)
            }
            // 连续同款列表项之间不插空行，保持紧凑编号。
            if p.style.isList, index < paragraphs.count {
                let next = paragraphs[index].paragraph
                if next.table == nil, next.style == p.style { continue }
            }
            lines.append("")
        }
        return String(lines.joined(separator: "\n")).trimmingTrailingNewlines + "\n"
    }

    private static func inlineCitationLabel(_ cite: CitationRef, citationLabels: [String: String]) -> String {
        // 新式引用已是投影后的 [n]，不再套资料标题。
        if cite.isNumbered {
            return cite.label.isEmpty ? "[?]" : cite.label
        }
        if !cite.noteID.isEmpty, let mapped = citationLabels[cite.noteID], !mapped.isEmpty {
            return CitationResolver.inlineLabel(mapped)
        }
        return CitationResolver.inlineLabel(cite.label)
    }

    private static func markdownInline(_ runs: [TextRun], citationLabels: [String: String]) -> String {
        var body = ""
        for run in runs {
            if let cite = run.attrs?.citation {
                body += inlineCitationLabel(cite, citationLabels: citationLabels)
            } else {
                var piece = run.text
                if run.attrs?.italic == true && !piece.isEmpty { piece = "*\(piece)*" }
                if run.attrs?.bold == true && !piece.isEmpty { piece = "**\(piece)**" }
                body += piece
            }
        }
        return body
    }

    private static func markdownTableCell(_ p: Paragraph, citationLabels: [String: String]) -> String {
        var lines: [String] = [""]
        for run in p.runs {
            if let cite = run.attrs?.citation {
                lines[lines.count - 1] += inlineCitationLabel(cite, citationLabels: citationLabels)
            } else {
                let raw = run.text
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "|", with: "\\|")
                let pieces = raw.components(separatedBy: "\n")
                for (i, piece) in pieces.enumerated() {
                    if i > 0 { lines.append("") }
                    if piece.isEmpty { continue }
                    var styled = piece
                    if run.attrs?.italic == true { styled = "*\(styled)*" }
                    if run.attrs?.bold == true { styled = "**\(styled)**" }
                    lines[lines.count - 1] += styled
                }
            }
        }
        while lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "<br>").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func markdownListMarker(style: ParagraphStyle, index: Int) -> String {
        switch style {
        case .check: return "- [ ] "
        case .bullet, .bulletCircle, .bulletSquare, .bulletDash: return "- "
        case .ordered: return "\(index). "
        case .orderedParen: return "\(index)) "
        case .alphaUpper: return "\(alphaLabel(index, upper: true)). "
        case .alphaLower: return "\(alphaLabel(index, upper: false)). "
        case .romanUpper: return "\(romanLabel(index, upper: true)). "
        case .romanLower: return "\(romanLabel(index, upper: false)). "
        default: return ""
        }
    }

    private static func alphaLabel(_ n: Int, upper: Bool) -> String {
        let index = max(0, (max(1, n) - 1) % 26)
        let scalar = UnicodeScalar((upper ? 65 : 97) + index) ?? UnicodeScalar(65)!
        return String(Character(scalar))
    }

    private static func romanLabel(_ n: Int, upper: Bool) -> String {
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

    // MARK: - Plain Text

    /// 纯文本导出：不带任何 Markdown / 富文本标记，列表保留可读的符号或序号。
    public static func plainText(_ rawDoc: MergedDoc, title: String? = nil, citationLabels: [String: String] = [:]) -> String {
        let doc = CitationProjection.applying(CitationProjection.numbering(in: rawDoc), to: rawDoc)
        var lines: [String] = []
        if let title, !title.isEmpty {
            lines.append(title)
            lines.append("")
        }
        var activeListStyle: ParagraphStyle? = nil
        var listCounter = 0
        let paragraphs = doc.paragraphs
        var index = 0
        while index < paragraphs.count {
            let cellParagraph = paragraphs[index].paragraph
            if let cell = cellParagraph.table {
                let tableID = cell.tableID
                var columns = max(1, cell.columns)
                var scan = index
                while scan < paragraphs.count, let c = paragraphs[scan].paragraph.table, c.tableID == tableID {
                    columns = max(columns, c.columns)
                    scan += 1
                }
                var rows: [[String]] = []
                while index < scan {
                    guard let c = paragraphs[index].paragraph.table else { break }
                    while rows.count <= c.row { rows.append(Array(repeating: "", count: columns)) }
                    while rows[c.row].count < columns { rows[c.row].append("") }
                    if c.row >= 0, c.column >= 0, c.column < columns {
                        rows[c.row][c.column] = plainTableCell(paragraphs[index].paragraph, citationLabels: citationLabels)
                    }
                    index += 1
                }
                for row in rows where row.contains(where: { !$0.isEmpty }) {
                    lines.append(row.joined(separator: "\t"))
                }
                lines.append("")
                activeListStyle = nil
                listCounter = 0
                continue
            }
            index += 1
            let p = cellParagraph
            if p.style.isList {
                if activeListStyle == p.style {
                    listCounter += 1
                } else {
                    activeListStyle = p.style
                    listCounter = 1
                }
            } else {
                activeListStyle = nil
                listCounter = 0
            }
            if let image = p.image {
                lines.append(LF("[图片：%@]", image.filename))
                lines.append("")
                continue
            }
            let body = plainInline(p.runs, citationLabels: citationLabels)
            switch p.style {
            case .h1, .h2, .h3:
                if let last = lines.last, !last.isEmpty { lines.append("") }
                lines.append(body)
            case .quote:
                lines.append(body)
            case .bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
                 .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower:
                lines.append(ListMarker.text(style: p.style, index: listCounter) + " " + body)
            case .body:
                lines.append(body)
            }
            if p.style.isList, index < paragraphs.count {
                let next = paragraphs[index].paragraph
                if next.table == nil, next.style == p.style { continue }
            }
            lines.append("")
        }
        return String(lines.joined(separator: "\n")).trimmingTrailingNewlines + "\n"
    }

    private static func plainInline(_ runs: [TextRun], citationLabels: [String: String]) -> String {
        var body = ""
        for run in runs {
            if let cite = run.attrs?.citation {
                body += inlineCitationLabel(cite, citationLabels: citationLabels)
            } else {
                body += run.text
            }
        }
        return body
    }

    private static func plainTableCell(_ p: Paragraph, citationLabels: [String: String]) -> String {
        plainInline(p.runs, citationLabels: citationLabels)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Word .docx

    /// 列表样式对应的 Word 编号定义：abstractNumId = 下标，numId = 下标 + 1。
    private static let listDefinitions: [(style: ParagraphStyle, numFmt: String, lvlText: String, font: String?)] = [
        (.bullet, "bullet", "•", "Arial"),
        (.bulletCircle, "bullet", "◦", "Arial"),
        (.bulletSquare, "bullet", "▪", "Arial"),
        (.bulletDash, "bullet", "–", "Arial"),
        (.check, "bullet", "✓", "Segoe UI Symbol"),
        (.ordered, "decimal", "%1.", nil),
        (.orderedParen, "decimal", "%1)", nil),
        (.alphaUpper, "upperLetter", "%1.", nil),
        (.alphaLower, "lowerLetter", "%1.", nil),
        (.romanUpper, "upperRoman", "%1.", nil),
        (.romanLower, "lowerRoman", "%1.", nil),
    ]

    /// Quill 默认出版样式：正文宋体 12pt、1.5 倍行距、首行缩进 2 字符、两端对齐；
    /// 章节标题黑体加粗；页眉为文档名，页脚为「第 X 页 / 共 Y 页」。
    public static let publicationStyleName = L("Quill 默认出版样式")

    /// 生成可被 Word / Pages / LibreOffice 打开的 OOXML 文档（ZIP store 打包，无第三方依赖）。
    /// `headerText` 为页眉文字，缺省时使用 `title`。
    public static func docx(_ rawDoc: MergedDoc, title: String? = nil, headerText: String? = nil, citationLabels: [String: String] = [:], assetsDir: URL? = nil) throws -> Data {
        let doc = CitationProjection.applying(CitationProjection.numbering(in: rawDoc), to: rawDoc)
        var entries: [(String, Data)] = []
        var rels: [String] = [
            #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>"#,
            #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>"#,
        ]
        var imageRels: [String: String] = [:]
        var nextRID = 3
        var nextDocPrID = 1
        var mediaCounter = 0

        var body = ""
        if let title, !title.isEmpty {
            body += #"<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>"# + runXml(title, bold: true) + "</w:p>"
        }

        let paragraphs = doc.paragraphs
        var index = 0
        while index < paragraphs.count {
            let p = paragraphs[index].paragraph
            if let cell = p.table {
                let tableID = cell.tableID
                let columns = max(1, cell.columns)
                var rows: [[Paragraph]] = Array(
                    repeating: Array(repeating: Paragraph(style: .body, runs: [TextRun(text: "")]), count: columns),
                    count: max(1, cell.rows)
                )
                while index < paragraphs.count, let tc = paragraphs[index].paragraph.table, tc.tableID == tableID {
                    let cellParagraph = paragraphs[index].paragraph
                    while rows.count <= tc.row {
                        rows.append(Array(repeating: Paragraph(style: .body, runs: [TextRun(text: "")]), count: columns))
                    }
                    if tc.row >= 0, tc.column >= 0, tc.column < columns {
                        rows[tc.row][tc.column] = cellParagraph
                    }
                    index += 1
                }
                body += tableXml(rows: rows, citationLabels: citationLabels)
                continue
            }
            index += 1

            let styleID: String
            switch p.style {
            case .h1: styleID = "Heading1"
            case .h2: styleID = "Heading2"
            case .h3: styleID = "Heading3"
            case .quote: styleID = "Quote"
            case .bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
                 .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower: styleID = "ListParagraph"
            case .body: styleID = "Normal"
            }

            if let image = p.image {
                let alignment = p.alignment ?? .center
                let pPr = #"<w:pPr><w:pStyle w:val="Normal"/><w:ind w:firstLine="0" w:firstLineChars="0"/>"# + alignmentXml(alignment) + "</w:pPr>"
                let imageURL = assetsDir?.appendingPathComponent(image.filename)
                let imageData = imageURL.flatMap { try? Data(contentsOf: $0) }
                if let imageData, !imageData.isEmpty {
                    let rid: String
                    if let existing = imageRels[image.filename] {
                        rid = existing
                    } else {
                        let newRID = "rId\(nextRID)"
                        nextRID += 1
                        imageRels[image.filename] = newRID
                        let ext = (image.filename as NSString).pathExtension.lowercased()
                        mediaCounter += 1
                        let mediaName = "image\(mediaCounter).\(ext.isEmpty ? "png" : ext)"
                        rels.append(#"<Relationship Id="\#(newRID)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/\#(mediaName)"/>"#)
                        entries.append(("word/media/\(mediaName)", imageData))
                        rid = newRID
                    }
                    let cx = Int(image.displayWidth * 9525)
                    let cy = Int(image.displayHeight * 9525)
                    body += "<w:p>" + pPr + drawXml(rid: rid, cx: cx, cy: cy, docPrId: nextDocPrID) + "</w:p>"
                    nextDocPrID += 1
                } else {
                    // 图片文件缺失时不建立空关系，保留文字占位提醒。
                    body += "<w:p>" + pPr + runXml(LF("〔图片缺失：%@〕", image.filename)) + "</w:p>"
                }
                continue
            }

            var pPr = #"<w:pPr><w:pStyle w:val="\#(styleID)"/>"#
            if p.style.isList, let listIndex = listDefinitions.firstIndex(where: { $0.style == p.style }) {
                pPr += #"<w:numPr><w:ilvl w:val="0"/><w:numId w:val="\#(listIndex + 1)"/></w:numPr>"#
            }
            let jc = alignmentXml(p.alignment)
            if !jc.isEmpty { pPr += jc }
            pPr += "</w:pPr>"

            let runs = runsXml(p.runs, citationLabels: citationLabels, forceBold: p.style.isHeading)
            body += "<w:p>" + pPr + runs + "</w:p>"
        }

        let headerResolved = (headerText ?? title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let headerRID = "rId\(nextRID)"
        nextRID += 1
        let footerRID = "rId\(nextRID)"
        nextRID += 1
        rels.append(#"<Relationship Id="\#(headerRID)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>"#)
        rels.append(#"<Relationship Id="\#(footerRID)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>"#)

        let sectPr = #"<w:sectPr><w:headerReference w:type="default" r:id="\#(headerRID)"/><w:footerReference w:type="default" r:id="\#(footerRID)"/>"#
            + #"<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="851" w:footer="992" w:gutter="0"/>"#
            + #"<w:cols w:space="425"/></w:sectPr>"#

        let documentXml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>"#
            + body
            + sectPr + "</w:body></w:document>"

        let stylesXml = buildStylesXml()
        let headerXml = buildHeaderXml(text: headerResolved)
        let footerXml = buildFooterXml()
        let numberingXml = buildNumberingXml()

        let contentTypes = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#
            + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
            + #"<Default Extension="xml" ContentType="application/xml"/>"#
            + #"<Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="jpeg" ContentType="image/jpeg"/><Default Extension="gif" ContentType="image/gif"/><Default Extension="webp" ContentType="image/webp"/>"#
            + #"<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>"#
            + #"<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>"#
            + #"<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>"#
            + #"<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>"#
            + #"<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>"#
            + "</Types>"

        let rootRels = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
            + #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>"#
            + "</Relationships>"

        let docRels = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"# + rels.joined() + "</Relationships>"

        var files: [(String, Data)] = [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("word/document.xml", Data(documentXml.utf8)),
            ("word/styles.xml", Data(stylesXml.utf8)),
            ("word/numbering.xml", Data(numberingXml.utf8)),
            ("word/header1.xml", Data(headerXml.utf8)),
            ("word/footer1.xml", Data(footerXml.utf8)),
            ("word/_rels/document.xml.rels", Data(docRels.utf8)),
        ]
        for (name, data) in entries where !data.isEmpty {
            files.append((name, data))
        }
        return try zip(files)
    }

    /// Quill 默认出版样式（中文学术 / 出版排版基础规则）。
    private static func buildStylesXml() -> String {
        let bodyFont = #"<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Songti SC" w:cs="Times New Roman"/>"#
        let headingFont = #"<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:eastAsia="Heiti SC" w:cs="Arial"/>"#
        let quoteFont = #"<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Kaiti SC" w:cs="Times New Roman"/>"#
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
            + #"<w:docDefaults><w:rPrDefault><w:rPr>"# + bodyFont
            + #"<w:sz w:val="24"/><w:szCs w:val="24"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault>"#
            + #"<w:pPrDefault><w:pPr><w:spacing w:before="0" w:after="0" w:line="360" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>"#
            // 正文：宋体 12pt，1.5 倍行距，首行缩进 2 字符（480 twips），两端对齐
            + #"<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:widowControl/><w:spacing w:before="0" w:after="0" w:line="360" w:lineRule="auto"/><w:ind w:firstLine="480" w:firstLineChars="200"/><w:jc w:val="both"/></w:pPr>"#
            + #"<w:rPr>"# + bodyFont + #"<w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:style>"#
            // 一级标题：黑体 18pt，居中，段前 24pt / 段后 18pt，不与正文首行缩进共用
            + #"<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="480" w:after="360" w:line="360" w:lineRule="auto"/><w:ind w:firstLine="0" w:firstLineChars="0"/><w:jc w:val="center"/><w:outlineLvl w:val="0"/></w:pPr>"#
            + #"<w:rPr>"# + headingFont + #"<w:b/><w:bCs/><w:sz w:val="36"/><w:szCs w:val="36"/></w:rPr></w:style>"#
            // 二级标题：黑体 16pt，左对齐
            + #"<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="360" w:after="180" w:line="360" w:lineRule="auto"/><w:ind w:firstLine="0" w:firstLineChars="0"/><w:outlineLvl w:val="1"/></w:pPr>"#
            + #"<w:rPr>"# + headingFont + #"<w:b/><w:bCs/><w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr></w:style>"#
            // 三级标题：黑体 14pt，左对齐
            + #"<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="240" w:after="120" w:line="360" w:lineRule="auto"/><w:ind w:firstLine="0" w:firstLineChars="0"/><w:outlineLvl w:val="2"/></w:pPr>"#
            + #"<w:rPr>"# + headingFont + #"<w:b/><w:bCs/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr></w:style>"#
            // 引用块：楷体 10.5pt，左右缩进 2 字符，灰色
            + #"<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:spacing w:before="120" w:after="120" w:line="360" w:lineRule="auto"/><w:ind w:left="480" w:right="480" w:firstLine="0" w:firstLineChars="0"/><w:jc w:val="both"/></w:pPr>"#
            + #"<w:rPr>"# + quoteFont + #"<w:color w:val="444444"/><w:sz w:val="21"/><w:szCs w:val="21"/></w:rPr></w:style>"#
            // 列表段落：悬挂缩进由 numbering.xml 定义，取消正文首行缩进
            + #"<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:spacing w:before="0" w:after="0" w:line="360" w:lineRule="auto"/><w:ind w:firstLine="0" w:firstLineChars="0"/><w:jc w:val="left"/></w:pPr></w:style>"#
            // 表格文字：五号（10.5pt），无首行缩进，紧凑行距
            + #"<w:style w:type="paragraph" w:styleId="TableText"><w:name w:val="Table Text"/><w:basedOn w:val="Normal"/><w:qFormat/>"#
            + #"<w:pPr><w:spacing w:before="40" w:after="40" w:line="300" w:lineRule="auto"/><w:ind w:firstLine="0" w:firstLineChars="0"/><w:jc w:val="left"/></w:pPr>"#
            + #"<w:rPr><w:sz w:val="21"/><w:szCs w:val="21"/></w:rPr></w:style>"#
            + "</w:styles>"
    }

    /// 页眉：文档名（居中、小五号灰字）+ 细下边线。
    private static func buildHeaderXml(text: String) -> String {
        let runProps = #"<w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Songti SC"/><w:color w:val="666666"/><w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr>"#
        let content = text.isEmpty ? "" : "<w:r>" + runProps + #"<w:t xml:space="preserve">"# + escapeXml(text) + "</w:t></w:r>"
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
            + #"<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="4" w:space="1" w:color="AAAAAA"/></w:pBdr>"#
            + #"<w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/><w:jc w:val="center"/>"#
            + runProps + "</w:pPr>" + content + "</w:p></w:hdr>"
    }

    /// Word 页脚的三段文本（分别位于 PAGE 域前、两域之间、NUMPAGES 域后）。
    public static func footerSegments(language: AppLanguage) -> (prefix: String, middle: String, suffix: String) {
        language == .en ? ("Page ", " of ", "") : ("第 ", " 页 / 共 ", " 页")
    }

    /// 页脚：居中「第 X 页 / 共 Y 页」或「Page X of Y」，X / Y 为 Word 动态域。
    private static func buildFooterXml() -> String {
        let runProps = #"<w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Songti SC"/><w:color w:val="666666"/><w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr>"#
        func textRun(_ text: String) -> String {
            "<w:r>" + runProps + #"<w:t xml:space="preserve">"# + escapeXml(text) + "</w:t></w:r>"
        }
        func field(_ instr: String) -> String {
            #"<w:fldSimple w:instr=" \#(instr) "><w:r>"# + runProps + #"<w:t>1</w:t></w:r></w:fldSimple>"#
        }
        let parts = footerSegments(language: L10n.language)
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
            + #"<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/><w:jc w:val="center"/>"#
            + runProps + "</w:pPr>"
            + textRun(parts.prefix) + field("PAGE") + textRun(parts.middle) + field("NUMPAGES") + textRun(parts.suffix)
            + "</w:p></w:ftr>"
    }

    private static func buildNumberingXml() -> String {
        var xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
            + #"<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
        for (index, def) in listDefinitions.enumerated() {
            var rPr = ""
            if let font = def.font {
                let escaped = escapeXml(font)
                rPr = #"<w:rPr><w:rFonts w:ascii="\#(escaped)" w:hAnsi="\#(escaped)" w:hint="default"/></w:rPr>"#
            }
            xml += #"<w:abstractNum w:abstractNumId="\#(index)"><w:multiLevelType w:val="hybridMultilevel"/>"#
                + #"<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="\#(def.numFmt)"/><w:lvlText w:val="\#(escapeXml(def.lvlText))"/><w:lvlJc w:val="left"/>"#
                + #"<w:pPr><w:ind w:left="720" w:hanging="360" w:firstLine="0"/></w:pPr>"#
                + rPr + "</w:lvl></w:abstractNum>"
        }
        for index in listDefinitions.indices {
            xml += #"<w:num w:numId="\#(index + 1)"><w:abstractNumId w:val="\#(index)"/></w:num>"#
        }
        xml += "</w:numbering>"
        return xml
    }

    private static func tableXml(rows: [[Paragraph]], citationLabels: [String: String]) -> String {
        var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders>"
            + #"<w:top w:val="single" w:sz="4" w:color="CCCCCC"/><w:left w:val="single" w:sz="4" w:color="CCCCCC"/><w:bottom w:val="single" w:sz="4" w:color="CCCCCC"/><w:right w:val="single" w:sz="4" w:color="CCCCCC"/>"#
            + "</w:tblBorders></w:tblPr>"
        for row in rows {
            xml += "<w:tr>" + row.map { cell -> String in
                let pPr = #"<w:pPr><w:pStyle w:val="TableText"/>"# + alignmentXml(cell.alignment) + "</w:pPr>"
                return "<w:tc><w:p>" + pPr + runsXml(cell.runs, citationLabels: citationLabels) + "</w:p></w:tc>"
            }.joined() + "</w:tr>"
        }
        xml += "</w:tbl>"
        return xml
    }

    private static func alignmentXml(_ alignment: ParagraphAlignment?) -> String {
        switch alignment {
        case .center: return #"<w:jc w:val="center"/>"#
        case .right: return #"<w:jc w:val="right"/>"#
        default: return ""
        }
    }

    private static func runsXml(_ runs: [TextRun], citationLabels: [String: String], forceBold: Bool = false) -> String {
        var out = ""
        for run in runs {
            var bold = run.attrs?.bold == true || forceBold
            var italic = run.attrs?.italic == true
            var text: String
            if let cite = run.attrs?.citation {
                text = inlineCitationLabel(cite, citationLabels: citationLabels)
                bold = false
                italic = false
            } else {
                text = run.text
            }
            let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            let pieces = normalized.components(separatedBy: "\n")
            for (i, piece) in pieces.enumerated() {
                if i > 0 { out += "<w:r><w:br/></w:r>" }
                if !piece.isEmpty { out += runXml(piece, bold: bold, italic: italic) }
            }
        }
        if out.isEmpty { out = runXml("") }
        return out
    }

    private static func runXml(_ text: String, bold: Bool = false, italic: Bool = false) -> String {
        let rPr = (bold ? "<w:b/>" : "") + (italic ? "<w:i/>" : "")
        let props = rPr.isEmpty ? "" : "<w:rPr>\(rPr)</w:rPr>"
        return "<w:r>\(props)<w:t xml:space=\"preserve\">\(escapeXml(text))</w:t></w:r>"
    }

    private static func drawXml(rid: String, cx: Int, cy: Int, docPrId: Int) -> String {
        return """
        <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(docPrId)" name="Image \(docPrId)"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(docPrId)" name="Image \(docPrId)"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="\(rid)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
        """
    }

    private static func escapeXml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - Minimal ZIP (store, no compression)

    private static let crcTable: [UInt32] = {
        (0..<256).map { i in
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) == 1 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    private static func zip(_ files: [(String, Data)]) throws -> Data {
        var out = Data()
        var central: [(name: String, crc: UInt32, size: UInt32, offset: UInt32)] = []
        for (name, data) in files {
            let nameData = Data(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)
            out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04]) // local header
            out.append(u16(20)) // version needed
            out.append(u16(0x0800)) // UTF-8 filename
            out.append(u16(0)) // store
            out.append(u16(0)); out.append(u16(0)) // time / date
            out.append(u32(crc))
            out.append(u32(UInt32(data.count)))
            out.append(u32(UInt32(data.count)))
            out.append(u16(UInt16(nameData.count)))
            out.append(u16(0))
            out.append(nameData)
            out.append(data)
            central.append((name, crc, UInt32(data.count), offset))
        }
        let centralStart = UInt32(out.count)
        for item in central {
            let nameData = Data(item.name.utf8)
            out.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            out.append(u16(20)); out.append(u16(20))
            out.append(u16(0x0800)); out.append(u16(0))
            out.append(u16(0)); out.append(u16(0))
            out.append(u32(item.crc))
            out.append(u32(item.size)); out.append(u32(item.size))
            out.append(u16(UInt16(nameData.count)))
            out.append(u16(0)); out.append(u16(0))
            out.append(u16(0)); out.append(u16(0))
            out.append(u32(0))
            out.append(u32(item.offset))
            out.append(nameData)
        }
        let centralSize = UInt32(out.count) - centralStart
        out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        out.append(u16(0)); out.append(u16(0))
        out.append(u16(UInt16(central.count))); out.append(u16(UInt16(central.count)))
        out.append(u32(centralSize)); out.append(u32(centralStart))
        out.append(u16(0))
        return out
    }

    private static func u16(_ value: UInt16) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 2)
    }

    private static func u32(_ value: UInt32) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 4)
    }
}

private extension String {
    var trimmingTrailingNewlines: String {
        var s = self
        while s.hasSuffix("\n") { s.removeLast() }
        return s
    }
}
