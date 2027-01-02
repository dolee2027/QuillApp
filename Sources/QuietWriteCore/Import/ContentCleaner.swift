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

/// 编辑菜单「文本整理」里的确定性动作。只做有把握、不改写原意的清理。
public enum ContentTidyAction: String, CaseIterable, Identifiable, Sendable {
    case tidyAll
    case collapseBlankLines
    case normalizeSpacing
    case rejoinBrokenLines
    case splitInlineNumberedItems
    case cleanArtifacts

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tidyAll: return L("一键基础整理")
        case .collapseBlankLines: return L("合并多余空行")
        case .normalizeSpacing: return L("清理多余空格")
        case .rejoinBrokenLines: return L("修复断行与编号")
        case .splitInlineNumberedItems: return L("拆分并列编号")
        case .cleanArtifacts: return L("清理导出残留")
        }
    }
}

/// 作用于 `RichDoc` 的规则整理引擎：保护图片段落、表格段落与引用标记。
public enum ContentCleaner {
    public struct Result: Equatable, Sendable {
        public let doc: RichDoc
        public let changed: Bool

        public init(doc: RichDoc, changed: Bool) {
            self.doc = doc
            self.changed = changed
        }
    }

    public static func tidy(_ doc: RichDoc, action: ContentTidyAction) -> Result {
        var paragraphs = doc.paragraphs
        switch action {
        case .tidyAll:
            paragraphs = cleanArtifacts(paragraphs)
            paragraphs = collapseBlankLines(paragraphs)
            paragraphs = rejoinBrokenLines(paragraphs)
            paragraphs = splitInlineNumberedItems(paragraphs)
            paragraphs = normalizeSpacing(paragraphs)
            paragraphs = dedupeListMarkers(paragraphs)
            paragraphs = collapseBlankLines(paragraphs)
        case .collapseBlankLines:
            paragraphs = collapseBlankLines(paragraphs)
        case .normalizeSpacing:
            paragraphs = normalizeSpacing(paragraphs)
        case .rejoinBrokenLines:
            paragraphs = dedupeListMarkers(rejoinBrokenLines(paragraphs))
        case .splitInlineNumberedItems:
            paragraphs = splitInlineNumberedItems(paragraphs)
        case .cleanArtifacts:
            paragraphs = cleanArtifacts(paragraphs)
        }
        let result = RichDoc(schemaVersion: doc.schemaVersion, paragraphs: paragraphs)
        return Result(doc: result, changed: result != doc)
    }

    // MARK: - Blank lines

    private static func collapseBlankLines(_ paragraphs: [Paragraph]) -> [Paragraph] {
        let kept = paragraphs.filter { paragraph in
            guard paragraph.image == nil, paragraph.table == nil else { return true }
            return !paragraph.runs.allSatisfy { run in
                run.attrs?.citation == nil && run.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return kept.isEmpty ? paragraphs : kept
    }

    // MARK: - Spacing

    private static func normalizeSpacing(_ paragraphs: [Paragraph]) -> [Paragraph] {
        paragraphs.map { paragraph in
            guard paragraph.image == nil, paragraph.table == nil else { return paragraph }
            let runs = paragraph.runs.enumerated().map { index, run -> TextRun in
                var mutable = run
                if run.attrs?.citation == nil {
                    mutable.text = normalizeRunSpacing(run.text,
                                                       trimLeading: index == 0,
                                                       trimTrailing: index == paragraph.runs.count - 1)
                }
                return mutable
            }
            var copy = paragraph
            copy.runs = runs
            return copy
        }
    }

    private static let multiSpaces = try! NSRegularExpression(pattern: " {2,}")

    private static func normalizeRunSpacing(_ raw: String, trimLeading: Bool, trimTrailing: Bool) -> String {
        // 全角空格保留：它是层级缩进（如 Word 版编号列表的层次），不按普通空格清理。
        var text = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
        let range = NSRange(text.startIndex..., in: text)
        text = multiSpaces.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")

        let chars = Array(text)
        var output: [Character] = []
        output.reserveCapacity(chars.count)
        for index in chars.indices {
            let ch = chars[index]
            if ch == " " {
                // 中文标点周围的空格一律去掉；中文之间的单个空格可能是字段分隔，保持不动。
                let prev = index > 0 ? chars[index - 1] : nil
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                if let next, isChinesePunctuation(next) { continue }
                if let prev, isChinesePunctuation(prev) { continue }
                if trimLeading, output.allSatisfy({ $0 == " " }) { continue }
                if trimTrailing, chars[(index + 1)...].allSatisfy({ $0 == " " }) { continue }
            }
            output.append(ch)
        }
        return String(output)
    }

    private static let chinesePunctuation: Set<Character> = [
        "，", "。", "、", "；", "：", "？", "！", "（", "）", "《", "》",
        "「", "」", "『", "』", "【", "】", "—", "…", "·", "“", "”", "‘", "’"
    ]

    private static func isChinesePunctuation(_ ch: Character) -> Bool {
        chinesePunctuation.contains(ch)
    }

    // MARK: - Broken lines

    private static let orphanNumber = try! NSRegularExpression(
        pattern: "^\\s*(?:\\d{1,3}[.)、]|\\(\\d{1,3}\\)|（\\d{1,3}）|[①②③④⑤⑥⑦⑧⑨⑩])\\s*$")

    private static func isOrphanNumber(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return orphanNumber.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func rejoinBrokenLines(_ paragraphs: [Paragraph]) -> [Paragraph] {
        var result: [Paragraph] = []
        var index = 0
        while index < paragraphs.count {
            let current = paragraphs[index]
            let nextIndex = index + 1
            if nextIndex < paragraphs.count,
               current.image == nil, current.table == nil,
               isOrphanNumber(current.text),
               canJoinHead(current, with: paragraphs[nextIndex]) {
                var merged = current
                merged.style = current.style == .body ? .ordered : current.style
                var tailRuns = paragraphs[nextIndex].runs
                if !tailRuns.isEmpty, tailRuns[0].attrs?.citation == nil {
                    tailRuns[0].text = String(tailRuns[0].text.drop(while: \.isWhitespace))
                }
                // 编号交给段落样式显示，正文不再重复写一遍，避免「2. 3. …」这类双重编号。
                merged.runs = tailRuns
                result.append(merged)
                index = nextIndex + 1
                continue
            }
            result.append(current)
            index += 1
        }
        return result
    }

    private static func canJoinHead(_ head: Paragraph, with next: Paragraph) -> Bool {
        guard next.image == nil, next.table == nil else { return false }
        guard !next.style.isHeading, next.style != .quote, !next.style.isList else { return false }
        let text = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.contains(where: { $0.isLetter || $0.isNumber })
    }

    /// 一个段落里粘连了多条连续编号（如「1. …。 2. …。 3. …。」）时按编号拆段。
    /// 只拆单一纯文本段，并要求编号从段首编号起连续递增，避免误伤小数、年份与零散数字。
    private static let leadingNumberPattern = try! NSRegularExpression(pattern: "^\\s*(\\d{1,2})[.)、]\\s*(?!\\d)")
    private static let inlineNumberPattern = try! NSRegularExpression(
        pattern: "(?:(?<=[。！？；：!?;:])|(?<=[\\p{Han}]))\\s*(\\d{1,2})[.)、]\\s*(?!\\d)(?=[\\p{Han}A-Za-z])")

    private static func splitInlineNumberedItems(_ paragraphs: [Paragraph]) -> [Paragraph] {
        var result: [Paragraph] = []
        for paragraph in paragraphs {
            guard paragraph.image == nil, paragraph.table == nil,
                  paragraph.runs.count == 1, paragraph.runs[0].attrs?.citation == nil else {
                result.append(paragraph)
                continue
            }
            let text = paragraph.runs[0].text
            let fullRange = NSRange(text.startIndex..., in: text)
            var expected: Int? = nil
            if let firstMatch = leadingNumberPattern.firstMatch(in: text, options: [], range: fullRange),
               let numberRange = Range(firstMatch.range(at: 1), in: text),
               let leading = Int(text[numberRange]) {
                expected = leading + 1
            }
            var cuts: [String.Index] = []
            for match in inlineNumberPattern.matches(in: text, options: [], range: fullRange) {
                guard let range = Range(match.range(at: 1), in: text),
                      let number = Int(text[range]) else { continue }
                if expected == nil {
                    // 段首没有编号：以第一个候选为起点，但只有在找到后续连续编号时才切分。
                    expected = number + 1
                } else if number == expected {
                    cuts.append(range.lowerBound)
                    expected = number + 1
                }
            }
            guard !cuts.isEmpty else {
                result.append(paragraph)
                continue
            }
            let bounds = [text.startIndex] + cuts + [text.endIndex]
            for index in 0..<(bounds.count - 1) {
                let piece = String(text[bounds[index]..<bounds[index + 1]])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !piece.isEmpty else { continue }
                var part = paragraph
                part.id = IDGen.new("p")
                part.runs = [TextRun(text: piece)]
                result.append(part)
            }
        }
        return result
    }

    /// 去掉双重编号：一是文本里连写两个序号（「2. 3. 历史的作用」），
    /// 二是列表样式自动编号与正文显式编号并存（`.ordered` +「3. …」）。
    private static let doubleNumberPrefix = try! NSRegularExpression(
        pattern: "^(\\s*)(\\d{1,2}[.)、)])\\s+(\\d{1,2}[.)、)])\\s*(?=[\\p{Han}A-Za-z])")
    private static let explicitOrderedPrefix = try! NSRegularExpression(pattern: "^\\s*\\d{1,2}\\s*[.)、)]\\s*")
    private static let explicitBulletPrefix = try! NSRegularExpression(pattern: "^\\s*(?:[●○■–•\\-]|☐|✓)\\s*")

    private static func dedupeListMarkers(_ paragraphs: [Paragraph]) -> [Paragraph] {
        paragraphs.map { paragraph in
            guard paragraph.image == nil, paragraph.table == nil,
                  paragraph.runs.count == 1, paragraph.runs[0].attrs?.citation == nil else { return paragraph }
            let text = paragraph.runs[0].text
            let fullRange = NSRange(text.startIndex..., in: text)
            var cleaned = doubleNumberPrefix.stringByReplacingMatches(in: text, options: [],
                                                                     range: fullRange, withTemplate: "$1$3 ")
            let cleanRange = NSRange(cleaned.startIndex..., in: cleaned)
            var style = paragraph.style
            if style == .ordered || style == .orderedParen {
                cleaned = explicitOrderedPrefix.stringByReplacingMatches(in: cleaned, options: [],
                                                                        range: cleanRange, withTemplate: "")
            } else if style.isList {
                // 圆点列表里却写了显式数字编号：恢复成有序列表，编号只由样式显示一次。
                if explicitOrderedPrefix.firstMatch(in: cleaned, options: [], range: cleanRange) != nil {
                    style = .ordered
                    cleaned = explicitOrderedPrefix.stringByReplacingMatches(in: cleaned, options: [],
                                                                            range: cleanRange, withTemplate: "")
                } else {
                    cleaned = explicitBulletPrefix.stringByReplacingMatches(in: cleaned, options: [],
                                                                           range: cleanRange, withTemplate: "")
                }
            }
            guard cleaned != text || style != paragraph.style else { return paragraph }
            var copy = paragraph
            copy.style = style
            copy.runs = [TextRun(text: cleaned)]
            return copy
        }
    }

    // MARK: - Export artifacts

    private static let standalonePageNumber = try! NSRegularExpression(
        pattern: "^[-—–\\s]*\\d{1,4}[-—–\\s]*$|^第\\s*\\d{1,4}\\s*页$|^[Pp]age\\s*\\d{1,4}$")

    /// PDF 字体映射残留：Wingdings/Symbol 私有区字符（方框问号）、项目符号与缺字方框。
    /// 这些字符在中文正文中不是合法文字，可全段归一为空格，再由空格规则收尾。
    private static let universalPDFSymbols = try! NSRegularExpression(
        pattern: "[\\x{F000}-\\x{F0FF}\\x{2756}\\x{2043}\\x{2022}\\x{00A7}\\x{00A1}\\x{00BF}\\x{FFFD}\\x{25A1}\\x{25A0}\\x{2610}\\x{2753}□▯]")

    /// 段首或标点后的问号占位：`[?]`、`(?)`、`【?】`、孤立 `?`（正常问句不受影响）。
    private static let strayBulletPattern = try! NSRegularExpression(
        pattern: "^\\s*(?:(?:\\[\\?\\]|\\(\\?\\)|【\\?】|\\?\\s+)\\s*)+"
            + "|(?<=[。！？；：，、）)\\]】”」!?;:])\\s*(?:\\[\\?\\]|\\(\\?\\)|【\\?】|\\?)\\s*(?=[\\p{Han}A-Za-z])")

    private static func stripStrayBullets(_ text: String) -> String {
        var result = text
        while true {
            let range = NSRange(result.startIndex..., in: result)
            guard let match = strayBulletPattern.firstMatch(in: result, options: [], range: range),
                  match.range.length > 0,
                  let matched = Range(match.range, in: result) else { break }
            result.removeSubrange(matched)
        }
        return result
    }

    private static func cleanArtifacts(_ paragraphs: [Paragraph]) -> [Paragraph] {
        var result: [Paragraph] = []
        for paragraph in paragraphs {
            guard paragraph.image == nil, paragraph.table == nil else {
                result.append(paragraph)
                continue
            }
            // 含引用的段落只清理引用标记之外的 run，避免改坏出处。
            var runs = paragraph.runs.map { run -> TextRun in
                guard run.attrs?.citation == nil else { return run }
                let range = NSRange(run.text.startIndex..., in: run.text)
                let noSymbols = universalPDFSymbols.stringByReplacingMatches(in: run.text, options: [],
                                                                             range: range, withTemplate: " ")
                return TextRun(text: stripStrayBullets(noSymbols), attrs: run.attrs)
            }
            var copy = paragraph
            copy.runs = runs.isEmpty ? [TextRun(text: "")] : runs
            let joined = copy.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let range = NSRange(joined.startIndex..., in: joined)
            if joined.isEmpty || standalonePageNumber.firstMatch(in: joined, options: [], range: range) != nil {
                continue
            }
            result.append(copy)
        }
        return result.isEmpty ? paragraphs : result
    }
}
