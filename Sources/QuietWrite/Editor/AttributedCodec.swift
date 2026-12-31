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

import AppKit
import QuietWriteCore

extension NSAttributedString.Key {
    static let qwParagraphStyle = NSAttributedString.Key("com.quietwrite.paragraphStyle")
    static let qwParagraphID = NSAttributedString.Key("com.quietwrite.paragraphID")
    static let qwSectionID = NSAttributedString.Key("com.quietwrite.sectionID")
    static let qwBold = NSAttributedString.Key("com.quietwrite.bold")
    static let qwItalic = NSAttributedString.Key("com.quietwrite.italic")
    static let qwCitationID = NSAttributedString.Key("com.quietwrite.citationID")
    /// 完整引用（含摘录、哈希、定位提示）的 JSON 载荷；读取时优先于 `.link`。
    static let qwCitationPayload = NSAttributedString.Key("com.quietwrite.citationPayload")
    /// Section id of the paragraph that follows a separator newline; lets the trailing empty
    /// paragraph of a Scrivenings session keep its owning section.
    static let qwNextSectionID = NSAttributedString.Key("com.quietwrite.nextSectionID")
    /// 显式段落对齐（ParagraphAlignment rawValue）；未设置则沿用样式默认。
    static let qwAlignment = NSAttributedString.Key("com.quietwrite.alignment")
    /// 表格单元格所属表格的稳定 ID，用于重建 NSTextTable 与合并同格多行。
    static let qwTableID = NSAttributedString.Key("com.quietwrite.tableID")
}

enum AttributedCodec {
    // MARK: - Key helpers

    static func bool(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let flag = value as? Bool { return flag }
        return false
    }

    static func style(from attrs: [NSAttributedString.Key: Any]) -> ParagraphStyle {
        if let raw = attrs[.qwParagraphStyle] as? String, let style = ParagraphStyle(rawValue: raw) {
            return style
        }
        return .body
    }

    static func alignment(from attrs: [NSAttributedString.Key: Any]) -> ParagraphAlignment? {
        guard let raw = attrs[.qwAlignment] as? String else { return nil }
        return ParagraphAlignment(rawValue: raw)
    }

    static func noteID(from link: URL) -> String? {
        guard link.scheme == "qwnote" else { return nil }
        if let host = link.host, !host.isEmpty { return host }
        var path = link.path
        while path.hasPrefix("/") { path.removeFirst() }
        return path.isEmpty ? nil : path
    }

    static func citationURL(noteID: String) -> URL {
        URL(string: "qwnote:///\(noteID)") ?? URL(string: "qwnote:///unknown")!
    }

    /// 从一段属性里恢复引用：优先完整载荷，其次旧的 noteID 属性 / 链接。
    static func citationRef(from attrs: [NSAttributedString.Key: Any], fallbackNoteID: String? = nil) -> CitationRef? {
        if let data = attrs[.qwCitationPayload] as? Data,
           let citation = try? JSONCoding.decode(CitationRef.self, from: data) {
            return citation
        }
        if let cid = attrs[.qwCitationID] as? String, !cid.isEmpty {
            return CitationRef(noteID: cid, label: "")
        }
        if let fallbackNoteID, !fallbackNoteID.isEmpty {
            return CitationRef(noteID: fallbackNoteID, label: "")
        }
        return nil
    }

    static func loadImage(ref: ImageRef, assetsDir: URL?) -> NSImage? {
        guard let url = resolveImageURL(ref: ref, assetsDir: assetsDir) else { return nil }
        return ImageThumbnailCache.shared.image(at: url)
    }

    /// 定位图片文件：优先当前库 `assets/`，找不到时从旧 `.assets/`、同工程其他资料库
    /// 以及迁移备份中找回并复制回当前库，修复历史双资料库导致的图片错放。
    static func resolveImageURL(ref: ImageRef, assetsDir: URL?) -> URL? {
        guard let assetsDir else { return nil }
        let fm = FileManager.default
        let name = (ref.filename as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        let primary = assetsDir.appendingPathComponent(name)
        if fm.fileExists(atPath: primary.path) { return primary }

        var candidates: [URL] = []
        let libraryDir = assetsDir.deletingLastPathComponent()
        candidates.append(libraryDir.appendingPathComponent(".assets", isDirectory: true).appendingPathComponent(name))
        let researchDir = libraryDir.deletingLastPathComponent()
        if let libs = try? fm.contentsOfDirectory(at: researchDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for lib in libs where lib.standardizedFileURL != libraryDir.standardizedFileURL {
                candidates.append(lib.appendingPathComponent("assets", isDirectory: true).appendingPathComponent(name))
                candidates.append(lib.appendingPathComponent(".assets", isDirectory: true).appendingPathComponent(name))
            }
        }
        let workRoot = researchDir.deletingLastPathComponent()
        let hiddenRoots = [
            workRoot.appendingPathComponent(".quietwrite", isDirectory: true),
            workRoot.deletingLastPathComponent().appendingPathComponent(".quietwrite", isDirectory: true),
        ]
        for hidden in hiddenRoots {
            let migrations = hidden.appendingPathComponent("migrations", isDirectory: true)
            guard fm.fileExists(atPath: migrations.path) else { continue }
            // 备份里的旧图片可能位于隐藏的 `.assets/` 中，不能跳过隐藏目录。
            if let enumerator = fm.enumerator(at: migrations, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator where url.lastPathComponent == name {
                    candidates.append(url)
                    break
                }
            }
        }
        for candidate in candidates where fm.fileExists(atPath: candidate.path) {
            do {
                try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
                try fm.copyItem(at: candidate, to: primary)
                return primary
            } catch {
                if fm.fileExists(atPath: primary.path) { return primary }
            }
        }
        return nil
    }

    /// 兼容旧数据：早期把像素直接记成 `naturalWidth`；按文件 DPI 换算为文档点数，
    /// 并同步调整缩放比例以保持原有显示大小不变。
    static func normalizedImageRef(_ ref: ImageRef, assetsDir: URL?) -> ImageRef {
        guard ref.pixelWidth == nil, let assetsDir,
              let info = ImageThumbnailCache.pixelInfo(at: assetsDir.appendingPathComponent(ref.filename)),
              info.dpi > 0, info.width > 0, info.height > 0 else { return ref }
        let pointW = Double(info.width) * 72.0 / Double(info.dpi)
        let pointH = Double(info.height) * 72.0 / Double(info.dpi)
        guard abs(ref.naturalWidth - Double(info.width)) < 2,
              abs(ref.naturalWidth - pointW) > 2 else { return ref }
        let displayWidth = ref.displayWidth
        var out = ref
        out.naturalWidth = pointW
        out.naturalHeight = pointH
        out.pixelWidth = Double(info.width)
        out.pixelHeight = Double(info.height)
        out.scale = displayWidth / pointW
        return out
    }

    // MARK: - Attributes

    static func paragraphAttributes(style: ParagraphStyle, bold: Bool, italic: Bool, settings: AppSettings, theme: AppTheme, paragraphID: String, sectionID: String, alignment: ParagraphAlignment? = nil, list: NSTextList? = nil) -> [NSAttributedString.Key: Any] {
        let typo = EditorTypography(settings: settings)
        let font = FontLibrary.font(name: settings.fontName, size: typo.fontSize(for: style), bold: style.isHeading || bold, italic: italic)
        let color = style == .quote ? theme.nsSecondaryText : theme.nsText
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: typo.paragraphStyle(for: style, font: font, alignment: alignment, list: list),
            .qwParagraphStyle: style.rawValue,
            .qwParagraphID: paragraphID,
            .qwSectionID: sectionID,
        ]
        if let alignment { attrs[.qwAlignment] = alignment.rawValue }
        if bold { attrs[.qwBold] = NSNumber(value: true) }
        if italic {
            attrs[.qwItalic] = NSNumber(value: true)
            // 宋体 / 苹方等中文字体没有真正的斜体字面，使用合成倾斜保证斜体可见。
            attrs[.obliqueness] = NSNumber(value: 0.22)
        }
        return attrs
    }

    static func citationAttributes(style: ParagraphStyle, settings: AppSettings, theme: AppTheme, paragraphID: String, sectionID: String, citation: CitationRef, alignment: ParagraphAlignment? = nil, list: NSTextList? = nil) -> [NSAttributedString.Key: Any] {
        var attrs = paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, alignment: alignment, list: list)
        attrs[.foregroundColor] = theme.nsAccent
        if !citation.noteID.isEmpty {
            attrs[.link] = citationURL(noteID: citation.noteID)
        }
        attrs[.qwCitationID] = citation.noteID
        if let data = try? JSONCoding.encode(citation) {
            attrs[.qwCitationPayload] = data
        }
        return attrs
    }

    static func citationAttributes(style: ParagraphStyle, settings: AppSettings, theme: AppTheme, paragraphID: String, sectionID: String, noteID: String, alignment: ParagraphAlignment? = nil, list: NSTextList? = nil) -> [NSAttributedString.Key: Any] {
        citationAttributes(style: style, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, citation: CitationRef(noteID: noteID, label: ""), alignment: alignment, list: list)
    }

    static func typingAttributes(style: ParagraphStyle, sectionID: String, settings: AppSettings, theme: AppTheme, paragraphID: String? = nil, alignment: ParagraphAlignment? = nil, list: NSTextList? = nil) -> [NSAttributedString.Key: Any] {
        paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID ?? IDGen.new("p"), sectionID: sectionID, alignment: alignment, list: list)
    }

    // MARK: - Table blocks

    static func makeTable(columns: Int) -> NSTextTable {
        let table = NSTextTable()
        table.numberOfColumns = max(1, columns)
        table.collapsesBorders = true
        table.hidesEmptyCells = false
        return table
    }

    private static func makeTableBlock(table: NSTextTable, cell: TableCellRef, theme: AppTheme) -> NSTextTableBlock {
        let block = NSTextTableBlock(table: table,
                                     startingRow: cell.row,
                                     rowSpan: max(1, cell.rowSpan),
                                     startingColumn: cell.column,
                                     columnSpan: max(1, cell.columnSpan))
        let columns = max(1, cell.columns)
        let percentage = CGFloat(100.0 / Double(columns) * Double(max(1, cell.columnSpan)))
        block.setContentWidth(percentage, type: .percentageValueType)
        block.setWidth(4, type: .absoluteValueType, for: .padding)
        block.setWidth(0.5, type: .absoluteValueType, for: .border)
        let borderColor = theme.nsHairline.blended(withFraction: 0.45, of: theme.nsSecondaryText) ?? theme.nsHairline
        for edge in [NSRectEdge.minX, .maxX, .minY, .maxY] {
            block.setBorderColor(borderColor, for: edge)
        }
        if cell.row == 0 {
            block.backgroundColor = theme.nsFieldBackground
        }
        return block
    }

    static func tableCellAttributes(cell: TableCellRef, table: NSTextTable, settings: AppSettings, theme: AppTheme, paragraphID: String, sectionID: String, alignment: ParagraphAlignment? = nil) -> [NSAttributedString.Key: Any] {
        let typo = EditorTypography(settings: settings)
        let size = max(13, typo.fontSize(for: .body) - 1)
        let font = FontLibrary.font(name: settings.fontName, size: size, bold: false, italic: false)
        var attrs = paragraphAttributes(style: .body, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, alignment: alignment)
        attrs[.font] = font
        let paraStyle = typo.tableCellParagraphStyle(font: font, alignment: alignment)
        paraStyle.textBlocks = [makeTableBlock(table: table, cell: cell, theme: theme)]
        attrs[.paragraphStyle] = paraStyle
        attrs[.qwTableID] = cell.tableID
        return attrs
    }

    /// 新建一张空表（每个单元格一个以换行结尾的段落）。
    static func emptyTableBlock(rows: Int, columns: Int, tableID: String, sectionID: String, settings: AppSettings, theme: AppTheme) -> NSAttributedString {
        tableBlock(rows: rows, columns: columns, cells: [], tableID: tableID, sectionID: sectionID, settings: settings, theme: theme).attributed
    }

    struct TableCellContent {
        var row: Int
        var column: Int
        var runs: [TextRun]
        var alignment: ParagraphAlignment?
    }

    struct TableBlockResult {
        let attributed: NSAttributedString
        /// 每个单元格段落起始位置（key = row * columns + column）。
        let cellLocations: [Int: Int]
    }

    /// 按行列内容重建整张 NSTextTable，供增删行列后原位替换。
    static func tableBlock(rows: Int, columns: Int, cells: [TableCellContent], tableID: String, sectionID: String, settings: AppSettings, theme: AppTheme) -> TableBlockResult {
        let rowCount = max(1, rows)
        let colCount = max(1, columns)
        let table = makeTable(columns: colCount)
        let typo = EditorTypography(settings: settings)
        let size = max(13, typo.fontSize(for: .body) - 1)
        let result = NSMutableAttributedString()
        var locations: [Int: Int] = [:]
        for row in 0..<rowCount {
            for column in 0..<colCount {
                let ref = TableCellRef(tableID: tableID, row: row, column: column, rows: rowCount, columns: colCount)
                let content = cells.first(where: { $0.row == row && $0.column == column })
                let alignment = content?.alignment
                let attrs = tableCellAttributes(cell: ref, table: table, settings: settings, theme: theme, paragraphID: IDGen.new("p"), sectionID: sectionID, alignment: alignment)
                locations[row * colCount + column] = result.length
                var runs = content?.runs ?? [TextRun(text: "")]
                if runs.isEmpty { runs = [TextRun(text: "")] }
                let paragraph = Paragraph(style: .body, runs: runs, alignment: alignment)
                let cellString = NSMutableAttributedString()
                appendRuns(paragraph.runs, paragraph: paragraph, baseAttrs: attrs, style: .body, size: size, settings: settings, theme: theme, sectionID: sectionID, into: cellString, citationLabels: [:] as [String: String])
                cellString.append(NSAttributedString(string: "\n", attributes: attrs))
                result.append(cellString)
            }
        }
        return TableBlockResult(attributed: result, cellLocations: locations)
    }

    // MARK: - Build from canonical model

    private static func appendRuns(_ runs: [TextRun], paragraph: Paragraph, baseAttrs: [NSAttributedString.Key: Any], style: ParagraphStyle, size: CGFloat, settings: AppSettings, theme: AppTheme, sectionID: String, into result: NSMutableAttributedString, citationLabels: [String: String] = [:]) {
        for run in runs {
            if let citation = run.attrs?.citation {
                let fallback = run.text.isEmpty ? citation.label : run.text
                let rawLabel: String
                if citation.isNumbered {
                    rawLabel = citation.label.isEmpty ? "[?]" : citation.label
                } else {
                    rawLabel = citation.noteID.isEmpty ? fallback : (citationLabels[citation.noteID].flatMap { $0.isEmpty ? nil : $0 } ?? fallback)
                }
                let label = rawLabel
                var attrs = citationAttributes(style: style, settings: settings, theme: theme, paragraphID: paragraph.id, sectionID: sectionID, citation: citation, alignment: paragraph.alignment)
                attrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false)
                if let ps = baseAttrs[.paragraphStyle] { attrs[.paragraphStyle] = ps }
                result.append(NSAttributedString(string: label, attributes: attrs))
            } else {
                let bold = run.attrs?.bold == true
                let italic = run.attrs?.italic == true
                var attrs = baseAttrs
                if bold || italic {
                    attrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading || bold, italic: italic)
                    if bold { attrs[.qwBold] = NSNumber(value: true) }
                    if italic { attrs[.qwItalic] = NSNumber(value: true) }
                } else {
                    attrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false)
                }
                if !run.text.isEmpty {
                    result.append(NSAttributedString(string: run.text, attributes: attrs))
                }
            }
        }
    }

    static func build(merged rawMerged: MergedDoc, settings: AppSettings, theme: AppTheme, assetsDir: URL? = nil, volumeLabels: [String: String] = [:], maxColumnWidth: CGFloat? = nil, citationLabels: [String: String] = [:]) -> NSAttributedString {
        let merged = CitationProjection.applying(CitationProjection.numbering(in: rawMerged), to: rawMerged)
        let result = NSMutableAttributedString()
        let paragraphs = merged.paragraphs
        let typo = EditorTypography(settings: settings)
        var tables: [String: NSTextTable] = [:]
        /// 连续的同种列表段落共用一个 NSTextList，编号才能递增；切换样式时重新起编号。
        var activeListStyle: ParagraphStyle? = nil
        var activeList: NSTextList? = nil
        var previousSectionID: String? = nil
        for (index, item) in paragraphs.enumerated() {
            let paragraph = item.paragraph
            let style = paragraph.style
            let isVolumeBoundary = previousSectionID != nil && previousSectionID != item.sectionID && volumeLabels[item.sectionID] != nil
            previousSectionID = item.sectionID
            var baseAttrs: [NSAttributedString.Key: Any]
            var list: NSTextList? = nil
            if style.isList {
                if activeListStyle == style, let existing = activeList {
                    list = existing
                } else {
                    let created = typo.textList(for: style)
                    activeListStyle = style
                    activeList = created
                    list = created
                }
            } else {
                activeListStyle = nil
                activeList = nil
            }

            if let image = paragraph.image {
                let alignment = paragraph.alignment ?? .center
                let font = FontLibrary.font(name: settings.fontName, size: typo.fontSize(for: style), bold: style.isHeading, italic: false)
                baseAttrs = paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraph.id, sectionID: item.sectionID, alignment: alignment)
                baseAttrs[.paragraphStyle] = typo.imageParagraphStyle(for: style, font: font, alignment: alignment)
                baseAttrs[.font] = font
                if isVolumeBoundary { addVolumeSpacing(to: &baseAttrs, settings: settings) }
                let image = normalizedImageRef(image, assetsDir: assetsDir)
                let nsImage = loadImage(ref: image, assetsDir: assetsDir)
                var displaySize: NSSize? = nil
                if let maxColumnWidth, maxColumnWidth > 0 {
                    let fittedScale = min(image.scale, max(0.02, maxColumnWidth / max(1, image.naturalWidth)))
                    displaySize = NSSize(width: image.naturalWidth * fittedScale, height: image.naturalHeight * fittedScale)
                }
                let attachment = QWImageAttachment(ref: image, image: nsImage, displaySize: displaySize)
                var attrs = baseAttrs
                attrs[.attachment] = attachment
                result.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
            } else if let cell = paragraph.table {
                let table: NSTextTable
                if let existing = tables[cell.tableID] {
                    table = existing
                } else {
                    let created = makeTable(columns: cell.columns)
                    tables[cell.tableID] = created
                    table = created
                }
                baseAttrs = tableCellAttributes(cell: cell, table: table, settings: settings, theme: theme, paragraphID: paragraph.id, sectionID: item.sectionID, alignment: paragraph.alignment)
                let size = max(13, typo.fontSize(for: .body) - 1)
                appendRuns(paragraph.runs, paragraph: paragraph, baseAttrs: baseAttrs, style: .body, size: size, settings: settings, theme: theme, sectionID: item.sectionID, into: result, citationLabels: citationLabels)
            } else {
                baseAttrs = paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraph.id, sectionID: item.sectionID, alignment: paragraph.alignment, list: list)
                if isVolumeBoundary { addVolumeSpacing(to: &baseAttrs, settings: settings) }
                let size = typo.fontSize(for: style)
                appendRuns(paragraph.runs, paragraph: paragraph, baseAttrs: baseAttrs, style: style, size: size, settings: settings, theme: theme, sectionID: item.sectionID, into: result, citationLabels: citationLabels)
            }

            if index < paragraphs.count - 1 {
                var separatorAttrs = baseAttrs
                separatorAttrs[.qwNextSectionID] = paragraphs[index + 1].sectionID
                separatorAttrs.removeValue(forKey: .attachment)
                result.append(NSAttributedString(string: "\n", attributes: separatorAttrs))
            }
        }
        return result
    }

    private static func addVolumeSpacing(to attrs: inout [NSAttributedString.Key: Any], settings: AppSettings) {
        guard let ps = attrs[.paragraphStyle] as? NSParagraphStyle else { return }
        let mutable = ps.mutableCopy() as! NSMutableParagraphStyle
        mutable.paragraphSpacingBefore = max(mutable.paragraphSpacingBefore, CGFloat(settings.fontSize) * 2.6)
        attrs[.paragraphStyle] = mutable
    }

    // MARK: - Parse to canonical model

    private static func normalizeRuns(_ runs: [TextRun]) -> [TextRun] {
        var result: [TextRun] = []
        for run in runs where !run.text.isEmpty {
            if let last = result.last, last.attrs == run.attrs {
                result[result.count - 1].text += run.text
            } else {
                result.append(run)
            }
        }
        return result.isEmpty ? [TextRun(text: "")] : result
    }

    static func extract(from attributed: NSAttributedString, sectionIDs: [String], defaultSectionID: String) -> MergedDoc {
        let validSections = Set(sectionIDs)
        let fallbackSection = sectionIDs.first ?? defaultSectionID
        var merged: [MergedParagraph] = []
        var seenParagraphIDs = Set<String>()
        let ns = attributed.string as NSString
        var lastSectionID = fallbackSection

        var tableIDsByObject: [ObjectIdentifier: String] = [:]
        var generatedTableIDs = Set<String>()

        func tableInfo(_ attrs: [NSAttributedString.Key: Any]) -> (key: String, block: NSTextTableBlock)? {
            guard let pStyle = attrs[.paragraphStyle] as? NSParagraphStyle,
                  let block = pStyle.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first else { return nil }
            let table = block.table
            let key: String
            if let stored = attrs[.qwTableID] as? String, !stored.isEmpty {
                key = stored
            } else {
                let oid = ObjectIdentifier(table)
                if let existing = tableIDsByObject[oid] {
                    key = existing
                } else {
                    var candidate = IDGen.new("tbl")
                    while generatedTableIDs.contains(candidate) { candidate = IDGen.new("tbl") }
                    generatedTableIDs.insert(candidate)
                    tableIDsByObject[oid] = candidate
                    key = candidate
                }
            }
            return (key, block)
        }

        var tableDims: [String: (rows: Int, columns: Int)] = [:]
        if attributed.length > 0 {
            var scanCursor = 0
            while scanCursor < ns.length {
                let paraRange = ns.paragraphRange(for: NSRange(location: scanCursor, length: 0))
                if paraRange.length == 0 { break }
                let attrs = attributed.attributes(at: scanCursor, effectiveRange: nil)
                if let info = tableInfo(attrs) {
                    let previous = tableDims[info.key] ?? (0, 0)
                    let rows = max(previous.rows, info.block.startingRow + max(1, info.block.rowSpan))
                    let columns = max(previous.columns, info.block.table.numberOfColumns)
                    tableDims[info.key] = (rows, columns)
                }
                scanCursor = paraRange.upperBound
            }
        }

        if attributed.length > 0 {
            var cursor = 0
            while cursor < ns.length {
                let paraRange = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
                if paraRange.length == 0 { break }
                var contentEnd = paraRange.upperBound
                if contentEnd > cursor && ns.character(at: contentEnd - 1) == 10 {
                    contentEnd -= 1
                }
                let contentRange = NSRange(location: paraRange.location, length: contentEnd - paraRange.location)
                let attrIndex = min(paraRange.location, attributed.length - 1)
                let attrs = attributed.attributes(at: attrIndex, effectiveRange: nil)
                let style = AttributedCodec.style(from: attrs)
                var sectionID = (attrs[.qwSectionID] as? String) ?? lastSectionID
                if !validSections.isEmpty && !validSections.contains(sectionID) {
                    sectionID = lastSectionID
                }
                lastSectionID = sectionID
                var paragraphID = (attrs[.qwParagraphID] as? String) ?? IDGen.new("p")
                if seenParagraphIDs.contains(paragraphID) {
                    paragraphID = IDGen.new("p")
                }
                seenParagraphIDs.insert(paragraphID)
                let alignment = AttributedCodec.alignment(from: attrs)

                var imageRef: ImageRef? = nil
                if contentRange.length > 0 {
                    attributed.enumerateAttribute(.attachment, in: contentRange, options: []) { value, _, stop in
                        if let attachment = value as? QWImageAttachment {
                            imageRef = attachment.ref
                            stop.pointee = true
                        }
                    }
                }

                var cellRef: TableCellRef? = nil
                if imageRef == nil, let info = tableInfo(attrs) {
                    let dims = tableDims[info.key] ?? (info.block.startingRow + max(1, info.block.rowSpan), info.block.table.numberOfColumns)
                    cellRef = TableCellRef(tableID: info.key,
                                           row: info.block.startingRow,
                                           column: info.block.startingColumn,
                                           rows: max(1, dims.rows),
                                           columns: max(1, dims.columns),
                                           rowSpan: max(1, info.block.rowSpan),
                                           columnSpan: max(1, info.block.columnSpan))
                }

                var runs: [TextRun] = []
                if imageRef == nil, contentRange.length > 0 {
                    attributed.enumerateAttributes(in: contentRange, options: []) { runAttrs, subRange, _ in
                        let rawText = ns.substring(with: subRange)
                        let text = rawText.contains("\u{FFFC}") ? rawText.replacingOccurrences(of: "\u{FFFC}", with: "") : rawText
                        if text.isEmpty { return }
                        let inlineAttrs: InlineAttrs?
                        if let payload = runAttrs[.qwCitationPayload] as? Data,
                           var citation = try? JSONCoding.decode(CitationRef.self, from: payload) {
                            if !text.isEmpty { citation.label = text }
                            inlineAttrs = InlineAttrs(citation: citation)
                        } else if let url = runAttrs[.link] as? URL, let noteID = AttributedCodec.noteID(from: url) {
                            inlineAttrs = InlineAttrs(citation: CitationRef(noteID: noteID, label: text))
                        } else if let cid = runAttrs[.qwCitationID] as? String, !cid.isEmpty {
                            inlineAttrs = InlineAttrs(citation: CitationRef(noteID: cid, label: text))
                        } else {
                            let bold = AttributedCodec.bool(runAttrs[.qwBold])
                            let italic = AttributedCodec.bool(runAttrs[.qwItalic])
                            if bold || italic {
                                inlineAttrs = InlineAttrs(bold: bold ? true : nil, italic: italic ? true : nil, citation: nil)
                            } else {
                                inlineAttrs = nil
                            }
                        }
                        if let last = runs.last, last.attrs == inlineAttrs {
                            runs[runs.count - 1].text += text
                        } else {
                            runs.append(TextRun(text: text, attrs: inlineAttrs))
                        }
                    }
                }
                let paragraph = Paragraph(id: paragraphID,
                                          style: imageRef != nil ? .body : style,
                                          runs: normalizeRuns(runs),
                                          alignment: alignment,
                                          image: imageRef,
                                          table: cellRef)

                if let cell = cellRef,
                   let lastIndex = merged.indices.last,
                   let lastCell = merged[lastIndex].paragraph.table,
                   lastCell.tableID == cell.tableID,
                   lastCell.row == cell.row,
                   lastCell.column == cell.column {
                    var combined = merged[lastIndex].paragraph.runs
                    combined.append(TextRun(text: "\n"))
                    combined.append(contentsOf: paragraph.runs)
                    merged[lastIndex].paragraph.runs = normalizeRuns(combined)
                } else {
                    merged.append(MergedParagraph(sectionID: sectionID, paragraph: paragraph))
                }
                cursor = paraRange.upperBound
            }
            if ns.length > 0 && ns.character(at: ns.length - 1) == 10 {
                let separatorAttrs = attributed.attributes(at: ns.length - 1, effectiveRange: nil)
                var sectionID = (separatorAttrs[.qwNextSectionID] as? String) ?? merged.last?.sectionID ?? fallbackSection
                if !validSections.isEmpty && !validSections.contains(sectionID) {
                    sectionID = merged.last?.sectionID ?? fallbackSection
                }
                merged.append(MergedParagraph(sectionID: sectionID, paragraph: Paragraph(style: .body, runs: [TextRun(text: "")])))
            }
        }
        if merged.isEmpty {
            merged.append(MergedParagraph(sectionID: fallbackSection, paragraph: Paragraph(style: .body, runs: [TextRun(text: "")])))
        }
        return MergedDoc(paragraphs: merged)
    }

    // MARK: - Paragraph ranges

    /// 选区（或光标所在段落）覆盖的所有段落范围（含结尾换行）。
    static func paragraphRanges(in ns: NSString, range: NSRange) -> [NSRange] {
        guard ns.length > 0 else { return [] }
        let location = min(max(0, range.location), ns.length)
        if range.length == 0 {
            if ns.length == 0 { return [] }
            // 光标在文末时，仍作用于最后一个段落（例如文末图片段落的缩放与对齐）。
            return [ns.paragraphRange(for: NSRange(location: min(location, ns.length - 1), length: 0))]
        }
        let start = min(location, ns.length - 1)
        let end = min(ns.length, range.location + range.length)
        var result: [NSRange] = []
        var cursor = start
        while cursor < end && cursor < ns.length {
            let para = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
            if para.length == 0 { break }
            result.append(para)
            cursor = para.upperBound
        }
        return result
    }

    static func paragraphContainsImage(_ storage: NSTextStorage, range: NSRange) -> Bool {
        guard range.length > 0 else { return false }
        var found = false
        storage.enumerateAttribute(.attachment, in: range, options: []) { value, _, stop in
            if value is QWImageAttachment {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// 从实际 NSTextStorage 段落计算标题位置，与点击跳转使用的 UTF-16 偏移完全一致
    /// （正文含引用锚点、图片、表格时，模型偏移可能与排版偏移不同）。
    static func headings(in storage: NSTextStorage) -> [HeadingItem] {
        let ns = storage.string as NSString
        var items: [HeadingItem] = []
        var location = 0
        var index = 0
        while location < ns.length {
            let paraRange = ns.paragraphRange(for: NSRange(location: location, length: 0))
            let attrs = storage.attributes(at: location, effectiveRange: nil)
            let style = Self.style(from: attrs)
            if let level = style.headingLevel, let pid = attrs[.qwParagraphID] as? String {
                let title = ns.substring(with: paraRange).trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    items.append(HeadingItem(id: pid, level: level, title: title, utf16Location: location, paragraphIndex: index))
                }
            }
            location = paraRange.upperBound
            index += 1
        }
        return items
    }

    // MARK: - Formatting

    static func applyParagraphStyle(_ style: ParagraphStyle, to storage: NSTextStorage, range: NSRange, settings: AppSettings, theme: AppTheme, list: NSTextList? = nil) {
        let ns = storage.string as NSString
        guard ns.length > 0 else {
            storage.addAttributes(paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: IDGen.new("p"), sectionID: ""), range: NSRange(location: 0, length: 0))
            return
        }
        let safeRange = NSRange(location: min(range.location, ns.length), length: min(range.length, max(0, ns.length - min(range.location, ns.length))))
        let paraRange = ns.paragraphRange(for: NSRange(location: min(safeRange.location, ns.length - 1), length: 0))
        let anchorAttrs = storage.attributes(at: min(paraRange.location, storage.length - 1), effectiveRange: nil)
        // 图片段落与表格单元格保持原样，不参与标题 / 引用切换。
        if anchorAttrs[.attachment] != nil || anchorAttrs[.qwTableID] != nil { return }
        let paragraphID = (anchorAttrs[.qwParagraphID] as? String) ?? IDGen.new("p")
        let sectionID = (anchorAttrs[.qwSectionID] as? String) ?? ""
        let alignment = alignment(from: anchorAttrs)
        let typo = EditorTypography(settings: settings)
        let size = typo.fontSize(for: style)
        let list = list ?? typo.textList(for: style)
        var nextSectionID: Any? = nil
        if ns.character(at: paraRange.upperBound - 1) == 10 {
            nextSectionID = storage.attribute(.qwNextSectionID, at: paraRange.upperBound - 1, effectiveRange: nil)
        }
        var updates: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: paraRange, options: []) { attrs, subRange, _ in
            if let noteID = attrs[.qwCitationID] as? String, attrs[.qwCitationPayload] != nil || attrs[.link] != nil || !noteID.isEmpty {
                let citation: CitationRef
                if let data = attrs[.qwCitationPayload] as? Data,
                   let decoded = try? JSONCoding.decode(CitationRef.self, from: data) {
                    citation = decoded
                } else {
                    citation = CitationRef(noteID: noteID, label: "")
                }
                var citationAttrs = citationAttributes(style: style, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, citation: citation, alignment: alignment, list: list)
                if let link = attrs[.link] { citationAttrs[.link] = link } else { citationAttrs.removeValue(forKey: .link) }
                citationAttrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false)
                updates.append((subRange, citationAttrs))
                return
            }
            if attrs[.qwCitationPayload] != nil {
                var citationAttrs = citationAttributes(style: style, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, citation: CitationRef(noteID: (attrs[.qwCitationID] as? String) ?? "", label: ""), alignment: alignment, list: list)
                citationAttrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false)
                updates.append((subRange, citationAttrs))
                return
            }
            let bold = bool(attrs[.qwBold])
            let italic = bool(attrs[.qwItalic])
            let font = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading || bold, italic: italic)
            var newAttrs = paragraphAttributes(style: style, bold: bold, italic: italic, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, alignment: alignment, list: list)
            newAttrs[.font] = font
            updates.append((subRange, newAttrs))
        }
        storage.beginEditing()
        for (subRange, attrs) in updates {
            storage.setAttributes(attrs, range: subRange)
        }
        // Paragraph style applies to the newline terminator too.
        let paraStyle = typo.paragraphStyle(for: style, font: FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false), alignment: alignment, list: list)
        var paraAttrs: [NSAttributedString.Key: Any] = [.paragraphStyle: paraStyle, .qwParagraphStyle: style.rawValue, .qwParagraphID: paragraphID, .qwSectionID: sectionID]
        if let alignment { paraAttrs[.qwAlignment] = alignment.rawValue }
        storage.addAttributes(paraAttrs, range: paraRange)
        if let nextSectionID {
            storage.addAttribute(.qwNextSectionID, value: nextSectionID, range: NSRange(location: paraRange.upperBound - 1, length: 1))
        }
        storage.endEditing()
    }

    static func toggleBold(in storage: NSTextStorage, range: NSRange, settings: AppSettings, theme: AppTheme) {
        guard range.length > 0, range.upperBound <= storage.length else { return }
        let current = bool(storage.attribute(.qwBold, at: range.location, effectiveRange: nil))
        let newValue = !current
        applyInlineTrait(bold: newValue, italic: nil, in: storage, range: range, settings: settings, theme: theme)
    }

    static func toggleItalic(in storage: NSTextStorage, range: NSRange, settings: AppSettings, theme: AppTheme) {
        guard range.length > 0, range.upperBound <= storage.length else { return }
        let current = bool(storage.attribute(.qwItalic, at: range.location, effectiveRange: nil))
        let newValue = !current
        applyInlineTrait(bold: nil, italic: newValue, in: storage, range: range, settings: settings, theme: theme)
    }

    private static func applyInlineTrait(bold: Bool?, italic: Bool?, in storage: NSTextStorage, range: NSRange, settings: AppSettings, theme: AppTheme) {
        let typo = EditorTypography(settings: settings)
        var updates: [(range: NSRange, bold: Bool, italic: Bool, style: ParagraphStyle, alignment: ParagraphAlignment?, preserved: NSParagraphStyle?, fontSize: CGFloat?, list: NSTextList?)] = []
        storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            if attrs[.qwCitationID] != nil || attrs[.qwCitationPayload] != nil { return }
            if attrs[.attachment] != nil { return }
            let existingBold = bool(attrs[.qwBold])
            let existingItalic = bool(attrs[.qwItalic])
            let style = style(from: attrs)
            let newBold = bold ?? existingBold
            let newItalic = italic ?? existingItalic
            let isTable = attrs[.qwTableID] != nil
            let existingPara = attrs[.paragraphStyle] as? NSParagraphStyle
            let preserved = isTable ? existingPara : nil
            let existingSize = isTable ? (attrs[.font] as? NSFont)?.pointSize : nil
            let list = isTable ? nil : existingPara?.textLists.first
            updates.append((subRange, newBold, newItalic, style, alignment(from: attrs), preserved, existingSize, list))
        }
        storage.beginEditing()
        for update in updates {
            let pid = (storage.attribute(.qwParagraphID, at: update.range.location, effectiveRange: nil) as? String) ?? IDGen.new("p")
            let sid = (storage.attribute(.qwSectionID, at: update.range.location, effectiveRange: nil) as? String) ?? ""
            var attrs = paragraphAttributes(style: update.style, bold: update.bold, italic: update.italic, settings: settings, theme: theme, paragraphID: pid, sectionID: sid, alignment: update.alignment, list: update.list)
            let size = update.fontSize ?? typo.fontSize(for: update.style)
            attrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: update.style.isHeading || update.bold, italic: update.italic)
            if let preserved = update.preserved {
                attrs[.paragraphStyle] = preserved
            }
            storage.addAttributes(attrs, range: update.range)
            if !update.bold { storage.removeAttribute(.qwBold, range: update.range) }
            if !update.italic {
                storage.removeAttribute(.qwItalic, range: update.range)
                storage.removeAttribute(.obliqueness, range: update.range)
            }
        }
        storage.endEditing()
    }

    // MARK: - Image alignment & scaling

    /// 给选区（或光标所在段落）里的图片段落设置对齐方式。
    @discardableResult
    static func applyImageAlignment(_ alignment: ParagraphAlignment, in storage: NSTextStorage, selection: NSRange) -> Bool {
        let ns = storage.string as NSString
        let ranges = paragraphRanges(in: ns, range: selection)
        var changed = false
        storage.beginEditing()
        for paraRange in ranges {
            guard paragraphContainsImage(storage, range: paraRange) else { continue }
            let attrs = storage.attributes(at: paraRange.location, effectiveRange: nil)
            let paraStyle = ((attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            paraStyle.alignment = alignment == .left ? .left : (alignment == .center ? .center : .right)
            storage.addAttributes([.paragraphStyle: paraStyle, .qwAlignment: alignment.rawValue], range: paraRange)
            changed = true
        }
        storage.endEditing()
        return changed
    }

    /// 缩放上限：显示宽度不超过栏宽，避免超大原图超出纸张而被裁切、看起来「怎么调都不动」。
    private static func clampedScale(_ scale: Double, naturalWidth: Double, maxWidth: CGFloat) -> Double {
        let available = max(120, Double(maxWidth))
        let upper = max(0.02, available / max(1, naturalWidth))
        return min(max(scale, 0.02), upper)
    }

    /// 调整选区（或光标所在段落）里图片的显示比例。
    /// 百分比 / 放大 / 缩小都相对当前显示大小，适应栏宽则贴合栏宽。
    @discardableResult
    static func applyImageScale(_ command: ImageScaleCommand, in storage: NSTextStorage, selection: NSRange, maxWidth: CGFloat, assetsDir: URL?) -> Bool {
        let ns = storage.string as NSString
        let ranges = paragraphRanges(in: ns, range: selection)
        var updates: [(NSRange, QWImageAttachment)] = []
        let available = max(120, Double(maxWidth))
        for paraRange in ranges {
            guard paragraphContainsImage(storage, range: paraRange) else { continue }
            storage.enumerateAttribute(.attachment, in: paraRange, options: []) { value, subRange, _ in
                guard let attachment = value as? QWImageAttachment else { return }
                let ref = attachment.ref
                let naturalWidth = max(1, ref.naturalWidth)
                var target: Double
                switch command {
                case .fitWidth:
                    target = available / naturalWidth
                case .actualSize:
                    target = 1.0
                case .percent(let value):
                    target = ref.scale * value
                case .exact(let value):
                    target = value
                case .enlarge:
                    target = ref.scale * 1.1
                case .shrink:
                    target = ref.scale / 1.1
                }
                target = clampedScale(target, naturalWidth: naturalWidth, maxWidth: maxWidth)
                var updated = ref
                updated.scale = target
                let image = loadImage(ref: updated, assetsDir: assetsDir)
                let newAttachment = QWImageAttachment(ref: updated, image: image)
                updates.append((NSRange(location: subRange.location, length: 1), newAttachment))
            }
        }
        guard !updates.isEmpty else { return false }
        storage.beginEditing()
        for (range, attachment) in updates {
            storage.addAttribute(.attachment, value: attachment, range: range)
        }
        storage.endEditing()
        for (range, _) in updates {
            for layout in storage.layoutManagers {
                layout.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            }
        }
        return true
    }

    /// 按图片 id 调整显示比例（供「编辑图像」面板使用，不依赖当前选区）。
    @discardableResult
    static func applyImageScale(imageID: String, scale: Double, in storage: NSTextStorage, maxWidth: CGFloat, assetsDir: URL?) -> Bool {
        var updates: [(NSRange, QWImageAttachment)] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let attachment = value as? QWImageAttachment, attachment.ref.id == imageID else { return }
            let ref = attachment.ref
            var updated = ref
            updated.scale = clampedScale(scale, naturalWidth: ref.naturalWidth, maxWidth: maxWidth)
            let image = loadImage(ref: updated, assetsDir: assetsDir)
            updates.append((NSRange(location: range.location, length: 1), QWImageAttachment(ref: updated, image: image)))
        }
        guard !updates.isEmpty else { return false }
        storage.beginEditing()
        for (range, attachment) in updates {
            storage.addAttribute(.attachment, value: attachment, range: range)
        }
        storage.endEditing()
        for (range, _) in updates {
            for layout in storage.layoutManagers {
                layout.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            }
        }
        return true
    }

    /// 图片段落的富文本片段（单个 U+FFFC 附件字符）。
    static func imageAttributedString(ref: ImageRef, image: NSImage?, sectionID: String, settings: AppSettings, theme: AppTheme, paragraphID: String = IDGen.new("p"), alignment: ParagraphAlignment = .center) -> NSAttributedString {
        let typo = EditorTypography(settings: settings)
        let font = FontLibrary.font(name: settings.fontName, size: typo.fontSize(for: .body), bold: false, italic: false)
        var attrs = paragraphAttributes(style: .body, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, alignment: alignment)
        attrs[.paragraphStyle] = typo.imageParagraphStyle(for: .body, font: font, alignment: alignment)
        attrs[.font] = font
        attrs[.attachment] = QWImageAttachment(ref: ref, image: image)
        return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
    }

    // MARK: - Suggestion replacement

    static func replacementAttributedString(text: String, style: ParagraphStyle, sectionID: String, settings: AppSettings, theme: AppTheme, notesByID: [String: Note], citations: [String: CitationRef] = [:]) -> NSAttributedString {
        let lines = text.components(separatedBy: "\n")
        let typo = EditorTypography(settings: settings)
        let size = typo.fontSize(for: style)
        let result = NSMutableAttributedString()
        func resolvedLabel(for id: String) -> String {
            if let c = citations[id] { return c.label }
            if let note = notesByID[id] { return CitationResolver.displayLabel(for: note) }
            return ""
        }
        for (index, line) in lines.enumerated() {
            let paragraphID = IDGen.new("p")
            let segments = CitationMarkup.segments(in: line) { id in resolvedLabel(for: id) }
            for segment in segments {
                if !segment.noteID.isEmpty, !segment.label.isEmpty {
                    var citation = citations[segment.noteID] ?? notesByID[segment.noteID].map {
                        CitationRef(noteID: $0.id, label: CitationResolver.displayLabel(for: $0))
                    } ?? CitationRef(noteID: segment.noteID, label: segment.label)
                    citation.label = segment.label
                    var attrs = citationAttributes(style: style, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID, citation: citation)
                    attrs[.font] = FontLibrary.font(name: settings.fontName, size: size, bold: style.isHeading, italic: false)
                    result.append(NSAttributedString(string: segment.label, attributes: attrs))
                } else if !segment.label.isEmpty {
                    let attrs = paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID)
                    result.append(NSAttributedString(string: segment.label, attributes: attrs))
                }
            }
            if index < lines.count - 1 {
                let attrs = paragraphAttributes(style: style, bold: false, italic: false, settings: settings, theme: theme, paragraphID: paragraphID, sectionID: sectionID)
                result.append(NSAttributedString(string: "\n", attributes: attrs))
            }
        }
        return result
    }
}
