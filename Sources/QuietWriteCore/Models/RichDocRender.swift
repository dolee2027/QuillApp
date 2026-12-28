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

public struct CitationSegment: Equatable, Sendable {
    public let noteID: String
    public let label: String

    public init(noteID: String, label: String) {
        self.noteID = noteID
        self.label = label
    }
}

public enum CitationMarkup {
    /// Splits text containing `{{cite:noteID}}` or `{{cite:noteID|label}}` into plain and citation segments.
    public static func segments(in text: String, labelFor: (String) -> String) -> [CitationSegment] {
        var result: [CitationSegment] = []
        let pattern = #"\{\{cite:([^}|]+)(?:\|([^}]*))?\}\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return [CitationSegment(noteID: "", label: text)]
        }
        let ns = text as NSString
        var cursor = 0
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            if match.range.location > cursor {
                result.append(CitationSegment(noteID: "", label: ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            let id = ns.substring(with: match.range(at: 1))
            let explicit = match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)) : nil
            result.append(CitationSegment(noteID: id, label: explicit ?? labelFor(id)))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result.append(CitationSegment(noteID: "", label: ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))))
        }
        if result.isEmpty {
            result.append(CitationSegment(noteID: "", label: ""))
        }
        return result
    }

    public static func referencedNoteIDs(in text: String) -> [String] {
        segments(in: text) { id in id }.compactMap { $0.noteID.isEmpty ? nil : $0.noteID }
    }

    public static func strip(in text: String, labelFor: (String) -> String) -> String {
        segments(in: text, labelFor: labelFor).map { $0.label }.joined()
    }
}

public extension RichDoc {
    /// Clean Markdown view for AI / export. Visual attributes are discarded; structure is kept.
    func markdown(includeParagraphTags: Bool = true) -> String {
        paragraphs.map { paragraph in
            let tag = includeParagraphTags ? "[\(paragraph.contextTag)] " : ""
            if paragraph.image != nil {
                return tag + L("〔图片〕")
            }
            var line = ""
            for run in paragraph.runs {
                if let citation = run.attrs?.citation {
                    line += "{{cite:\(citation.noteID)}}"
                } else {
                    var piece = run.text
                    if run.attrs?.italic == true && !piece.isEmpty { piece = "*\(piece)*" }
                    if run.attrs?.bold == true && !piece.isEmpty { piece = "**\(piece)**" }
                    line += piece
                }
            }
            switch paragraph.style {
            case .h1: return tag + "# " + line
            case .h2: return tag + "## " + line
            case .h3: return tag + "### " + line
            case .quote: return tag + "> " + line
            case .body: return tag + line
            case .check: return tag + "- [ ] " + line
            case .bullet, .bulletCircle, .bulletSquare, .bulletDash: return tag + "- " + line
            case .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower: return tag + "1. " + line
            }
        }.joined(separator: "\n\n")
    }

    func textWithCitationLabels() -> String {
        paragraphs.map { paragraph in
            let prefix: String
            switch paragraph.style {
            case .h1: prefix = "# "
            case .h2: prefix = "## "
            case .h3: prefix = "### "
            case .quote: prefix = "> "
            case .check: prefix = "✓ "
            case .bullet, .bulletCircle, .bulletSquare, .bulletDash:
                prefix = (paragraph.style.listSymbol ?? "•") + " "
            case .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower:
                prefix = "1. "
            case .body: prefix = ""
            }
            return prefix + paragraph.text
        }.joined(separator: "\n\n")
    }
}
