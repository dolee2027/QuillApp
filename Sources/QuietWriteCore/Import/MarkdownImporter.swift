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
import CoreFoundation

/// 把 Markdown / 纯文本导入为富文本真源 `RichDoc`。
/// 支持标题 1–3、引用、常用列表、段落以及粗体 / 斜体；提供可选的图片解析钩子
/// （`imageResolver`），由调用方把图片引用（`![](...)`、Obsidian `![[...]]`、`<img>`、
/// `data:` URI）落成图片文件并返回 `ImageRef`；未命中的引用渲染为占位文本段落。
public enum MarkdownImporter {
    /// 图片解析钩子：入参为引用原文（如 `images/a.png`、`b.png`、`data:image/png;base64,...`），
    /// 返回 nil 表示无法落地（调用方负责记录缺失）。
    public typealias ImageResolver = (String) -> ImageRef?

    public struct Result: Equatable, Sendable {
        public let title: String
        public let doc: RichDoc

        public init(title: String, doc: RichDoc) {
            self.title = title
            self.doc = doc
        }
    }

    public static func importFile(at url: URL) throws -> Result {
        let text = try readText(at: url)
        return importDocument(text: text, fileName: url.lastPathComponent)
    }

    public static func importDocument(text: String, fileName: String = "") -> Result {
        importDocument(text: text, fileName: fileName, imageResolver: nil)
    }

    public static func importDocument(text: String, fileName: String = "",
                                      imageResolver: ImageResolver?) -> Result {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let defaultTitle = Self.defaultTitle(from: fileName)
        if ["md", "markdown", "mdown", "mkd"].contains(ext) {
            return parseMarkdown(text, defaultTitle: defaultTitle, imageResolver: imageResolver)
        }
        return parsePlainText(text, defaultTitle: defaultTitle)
    }

    /// 读取文本，编码兜底顺序 UTF-8 → UTF-16 → GB18030。
    static func readText(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if data.isEmpty { return "" }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        let gbRaw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let text = String(data: data, encoding: String.Encoding(rawValue: gbRaw)) { return text }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }

    // MARK: - Plain text

    private static func parsePlainText(_ text: String, defaultTitle: String) -> Result {
        let normalized = normalizeNewlines(text)
        var paragraphs: [Paragraph] = []
        var current: [String] = []

        func flush() {
            let lines = current.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            current.removeAll()
            guard !lines.isEmpty else { return }
            paragraphs.append(Paragraph(style: .body, runs: [TextRun(text: joinLines(lines))]))
        }

        for line in normalized.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                current.append(line)
            }
        }
        flush()
        return Result(title: defaultTitle, doc: RichDoc(paragraphs: paragraphs))
    }

    // MARK: - Markdown

    private static func parseMarkdown(_ text: String, defaultTitle: String,
                                      imageResolver: ImageResolver? = nil) -> Result {
        var source = normalizeImportNoise(normalizeNewlines(text))
        // 仅在提供图片钩子时做语法归一：Obsidian wiki 嵌入与 HTML <img> → 标准 ![](...)。
        if imageResolver != nil {
            source = normalizeImageSyntax(source)
        }
        let rawLines = source.components(separatedBy: "\n")
        var paragraphs: [Paragraph] = []
        var title = ""
        var paragraphLines: [String] = []
        var inCodeFence = false
        var codeLines: [String] = []

        func flushCode() {
            for line in codeLines where !line.isEmpty {
                paragraphs.append(Paragraph(style: .body, runs: [TextRun(text: line)]))
            }
            codeLines.removeAll()
        }

        func flushParagraph() {
            let lines = paragraphLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            paragraphLines.removeAll()
            guard !lines.isEmpty else { return }
            paragraphs.append(Paragraph(style: .body, runs: parseInline(joinLines(lines))))
        }

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if inCodeFence {
                    flushCode()
                    inCodeFence = false
                } else {
                    flushParagraph()
                    inCodeFence = true
                }
                continue
            }
            if inCodeFence {
                codeLines.append(rawLine)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if isHorizontalRule(trimmed) {
                flushParagraph()
                continue
            }
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                let runs = parseInline(heading.text)
                if heading.level <= 3 {
                    let style: ParagraphStyle
                    switch heading.level {
                    case 1: style = .h1
                    case 2: style = .h2
                    default: style = .h3
                    }
                    if heading.level == 1, title.isEmpty {
                        title = runs.map { $0.text }.joined()
                    }
                    paragraphs.append(Paragraph(style: style, runs: runs))
                } else {
                    paragraphs.append(Paragraph(style: .body, runs: runs))
                }
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var content = trimmed.dropFirst()
                if content.first == " " { content = content.dropFirst() }
                let text = String(content)
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    paragraphs.append(Paragraph(style: .quote, runs: parseInline(text)))
                }
                continue
            }
            if let item = parseListLine(trimmed) {
                flushParagraph()
                paragraphs.append(Paragraph(style: item.style, runs: parseInline(item.text)))
                continue
            }
            if let segments = splitImageSegments(trimmed, hasResolver: imageResolver != nil) {
                flushParagraph()
                for segment in segments {
                    switch segment {
                    case .text(let text):
                        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                            paragraphs.append(Paragraph(style: .body, runs: parseInline(text)))
                        }
                    case .image(let reference):
                        if let ref = imageResolver?(reference) {
                            paragraphs.append(Paragraph(style: .body, runs: [TextRun(text: "")], image: ref))
                        } else {
                            paragraphs.append(Paragraph(style: .body,
                                                        runs: [TextRun(text: LF("【缺失图片：%@】", reference))]))
                        }
                    }
                }
                continue
            }
            paragraphLines.append(trimmed)
        }
        if inCodeFence { flushCode() }
        flushParagraph()
        return Result(title: title.isEmpty ? defaultTitle : title, doc: RichDoc(paragraphs: paragraphs))
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var count = 0
        for ch in line {
            if ch == "#", count < 7 { count += 1 } else { break }
        }
        guard count >= 1, count <= 6 else { return nil }
        let rest = line.dropFirst(count)
        if rest.isEmpty { return (count, "") }
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var text = String(rest).trimmingCharacters(in: .whitespaces)
        // 去掉可选的结尾 # 标记。
        while text.hasSuffix("#") {
            text.removeLast()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return (count, text)
    }

    private static func parseListLine(_ line: String) -> (style: ParagraphStyle, text: String)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            let rest = String(line.dropFirst(marker.count))
            if rest.hasPrefix("[ ] ") {
                return (.check, String(rest.dropFirst(4)))
            }
            if rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") {
                return (.check, String(rest.dropFirst(4)))
            }
            return (.bullet, rest)
        }
        let chars = Array(line)
        var digits = 0
        while digits < chars.count, chars[digits].isNumber { digits += 1 }
        guard digits > 0, digits + 1 < chars.count,
              chars[digits] == "." || chars[digits] == ")",
              chars[digits + 1] == " " || chars[digits + 1] == "\t" else { return nil }
        let text = String(chars[(digits + 2)...]).trimmingCharacters(in: .whitespaces)
        return (chars[digits] == ")" ? .orderedParen : .ordered, text)
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.filter { !$0.isWhitespace }
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }
    }

    // MARK: - Images

    /// 行内图片引用：`![alt](path)`（含 preprocessing 后的 wiki / HTML 形式）。
    private static let inlineImagePattern = try! NSRegularExpression(pattern: "!\\[([^\\]]*)\\]\\(([^)]+)\\)")
    private static let wikiImagePattern = try! NSRegularExpression(pattern: "!\\[\\[([^\\]]+)\\]\\]")
    private static let htmlImagePattern = try! NSRegularExpression(
        pattern: "<img\\b[^>]*?src=(?:\"([^\"]*)\"|'([^']*)')",
        options: [.caseInsensitive])

    private enum Segment {
        case text(String)
        case image(String)
    }

    /// 语法归一：`![[name]]` 与 `<img src=...>` → 标准 `![](…)`。仅在提供 resolver 时调用。
    private static func normalizeImageSyntax(_ text: String) -> String {
        func replace(_ pattern: NSRegularExpression, in source: String,
                     extraction: (NSTextCheckingResult, String) -> String?) -> String {
            let range = NSRange(source.startIndex..., in: source)
            let matches = pattern.matches(in: source, options: [], range: range)
            guard !matches.isEmpty else { return source }
            var result = ""
            var cursor = source.startIndex
            for match in matches {
                guard let matchRange = Range(match.range, in: source) else { continue }
                result += String(source[cursor..<matchRange.lowerBound])
                if let inner = extraction(match, source) {
                    result += "![](\(inner))"
                } else {
                    result += String(source[matchRange])
                }
                cursor = matchRange.upperBound
            }
            result += String(source[cursor...])
            return result
        }
        let wiki = replace(wikiImagePattern, in: text) { match, source in
            Range(match.range(at: 1), in: source).map { String(source[$0]) }
        }
        return replace(htmlImagePattern, in: wiki) { match, source in
            if let doubleQuoted = Range(match.range(at: 1), in: source), !source[doubleQuoted].isEmpty {
                return String(source[doubleQuoted])
            }
            if let singleQuoted = Range(match.range(at: 2), in: source) {
                return String(source[singleQuoted])
            }
            return nil
        }
    }

    /// 把一行拆成 文本/图片 片段；没有图片引用（或未提供 resolver）时返回 nil，走原有正文流程。
    private static func splitImageSegments(_ line: String, hasResolver: Bool) -> [Segment]? {
        guard hasResolver else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        let matches = inlineImagePattern.matches(in: line, options: [], range: range)
        guard !matches.isEmpty else { return nil }
        var segments: [Segment] = []
        var cursor = line.startIndex
        for match in matches {
            guard let matchRange = Range(match.range, in: line) else { continue }
            if cursor < matchRange.lowerBound {
                segments.append(.text(String(line[cursor..<matchRange.lowerBound])))
            }
            let path = String(line[Range(match.range(at: 2), in: line)!])
            segments.append(.image(path))
            cursor = matchRange.upperBound
        }
        if cursor < line.endIndex {
            segments.append(.text(String(line[cursor...])))
        }
        return segments
    }

    // MARK: - Inline emphasis

    private static let emphasisMarkers: [[Character]] = [["*", "*", "*"], ["*", "*"], ["*"], ["_", "_", "_"], ["_", "_"], ["_"]]

    private static func parseInline(_ text: String) -> [TextRun] {
        let chars = Array(text)
        var runs: [TextRun] = []
        var plain = ""
        var i = 0

        func flushPlain() {
            guard !plain.isEmpty else { return }
            if let last = runs.last, last.attrs == nil {
                runs[runs.count - 1].text += plain
            } else {
                runs.append(TextRun(text: plain))
            }
            plain = ""
        }

        func appendStyled(_ content: String, markerCount: Int) {
            guard !content.isEmpty else { return }
            let bold = markerCount >= 2
            let italic = markerCount == 1 || markerCount == 3
            let attrs = InlineAttrs(bold: bold ? true : nil, italic: italic ? true : nil)
            if let last = runs.last, last.attrs == attrs {
                runs[runs.count - 1].text += content
            } else {
                runs.append(TextRun(text: content, attrs: attrs))
            }
        }

        while i < chars.count {
            let ch = chars[i]
            if ch == "\\", i + 1 < chars.count, isEscapable(chars[i + 1]) {
                plain.append(chars[i + 1])
                i += 2
                continue
            }
            var matched = false
            for marker in emphasisMarkers {
                guard matches(chars, at: i, pattern: marker) else { continue }
                let after = i + marker.count
                guard after < chars.count, !chars[after].isWhitespace else { continue }
                if marker[0] == "_", i > 0 {
                    let previous = chars[i - 1]
                    if previous.isLetter || previous.isNumber { continue }
                }
                if let close = findClosingMarker(chars, from: after + 1, pattern: marker) {
                    flushPlain()
                    let content = String(chars[after..<close])
                    appendStyled(content, markerCount: marker.count)
                    i = close + marker.count
                    matched = true
                    break
                }
            }
            if matched { continue }
            plain.append(ch)
            i += 1
        }
        flushPlain()
        return runs.isEmpty ? [TextRun(text: "")] : runs
    }

    private static func matches(_ chars: [Character], at index: Int, pattern: [Character]) -> Bool {
        guard index >= 0, index + pattern.count <= chars.count else { return false }
        for offset in 0..<pattern.count where chars[index + offset] != pattern[offset] {
            return false
        }
        return true
    }

    private static func findClosingMarker(_ chars: [Character], from start: Int, pattern: [Character]) -> Int? {
        guard !pattern.isEmpty else { return nil }
        var j = start
        while j + pattern.count <= chars.count {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == pattern[0], !chars[j - 1].isWhitespace, matches(chars, at: j, pattern: pattern) {
                return j
            }
            j += 1
        }
        return nil
    }

    private static func isEscapable(_ ch: Character) -> Bool {
        "*_\\`#>+-.[]()!~|".contains(ch)
    }

    // MARK: - Helpers

    private static func normalizeNewlines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// 导入期无损归一化：处理 PDF/电子书转出 Markdown 最常见的确定性噪声。
    /// 只做有把握的动作：行尾空白、全角/不换行空格、3+ 连续空行，以及「孤立编号行 + 下一行正文」断行。
    private static func normalizeImportNoise(_ text: String) -> String {
        var lines: [(text: String, fenced: Bool)] = []
        var inFence = false
        var blankRun = 0
        for raw in text.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
                          .replacingOccurrences(of: "\u{3000}", with: " ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                lines.append((trimmed, true))
                blankRun = 0
                continue
            }
            if inFence {
                lines.append((line, true))
                blankRun = 0
                continue
            }
            if trimmed.isEmpty {
                blankRun += 1
                if blankRun <= 1 { lines.append(("", false)) }
                continue
            }
            blankRun = 0
            lines.append((compactSpaces(trimmed), false))
        }

        var merged: [String] = []
        var index = 0
        while index < lines.count {
            let entry = lines[index]
            if !entry.fenced, let marker = bareListMarker(entry.text) {
                var nextIndex = index + 1
                var blanks = 0
                while nextIndex < lines.count, !lines[nextIndex].fenced, lines[nextIndex].text.isEmpty {
                    blanks += 1
                    nextIndex += 1
                }
                if blanks <= 2, nextIndex < lines.count, !lines[nextIndex].fenced,
                   canAttachContinuation(lines[nextIndex].text, to: marker) {
                    merged.append("\(marker) \(lines[nextIndex].text)")
                    index = nextIndex + 1
                    continue
                }
            }
            merged.append(entry.text)
            index += 1
        }
        return merged.joined(separator: "\n")
    }

    private static func compactSpaces(_ line: String) -> String {
        var result = ""
        var previousWasSpace = false
        for ch in line {
            if ch == " " {
                if !previousWasSpace { result.append(ch) }
                previousWasSpace = true
            } else {
                result.append(ch)
                previousWasSpace = false
            }
        }
        return result
    }

    /// 只含编号、不含内容的行，如 `2.`、`1)`、`(3)`、`①`。
    private static let bareListMarkerPattern = try! NSRegularExpression(
        pattern: "^\\d{1,3}[.)、]$|^\\(\\d{1,3}\\)$|^（\\d{1,3}）$|^[①②③④⑤⑥⑦⑧⑨⑩]$")

    private static func bareListMarker(_ line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        guard bareListMarkerPattern.firstMatch(in: line, options: [], range: range) != nil else { return nil }
        return line
    }

    private static func canAttachContinuation(_ continuation: String, to marker: String) -> Bool {
        guard !continuation.isEmpty else { return false }
        if continuation.hasPrefix("#") || continuation.hasPrefix(">") || continuation.hasPrefix("```")
            || continuation.hasPrefix("~~~") || isHorizontalRule(continuation) { return false }
        if continuation.hasPrefix("![") || continuation.hasPrefix("![[")
            || continuation.hasPrefix("<img") { return false }
        // 下一个编号行是平级或新的列表项，不吞并。
        if parseListLine(continuation) != nil { return false }
        // 完全由符号/标点构成的噪点不接上。
        let meaningful = continuation.filter { $0.isLetter || $0.isNumber }
        return !meaningful.isEmpty
    }

    private static func defaultTitle(from fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        return base.isEmpty ? L("导入的文档") : base
    }

    private static func joinLines(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            if result.isEmpty {
                result = line
                continue
            }
            let last = result.unicodeScalars.last
            let first = line.unicodeScalars.first
            if let last, let first, isCJK(last) || isCJK(first) {
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        if WordCount.isCJK(scalar) { return true }
        switch scalar.value {
        case 0x3000...0x303F, 0xFF00...0xFFEF, 0x2008...0x200F, 0x2010...0x2027:
            return true
        default:
            return false
        }
    }
}
