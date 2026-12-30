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

public struct SuggestionDraft: Equatable, Sendable {
    public var replacement: String
    public var usedNoteIDs: [String]
    public var explanation: String

    public init(replacement: String, usedNoteIDs: [String], explanation: String) {
        self.replacement = replacement
        self.usedNoteIDs = usedNoteIDs
        self.explanation = explanation
    }
}

public enum SuggestionParser {
    /// Tolerant JSON extraction from model output (handles code fences and surrounding prose).
    public static func parse(_ raw: String) -> SuggestionDraft? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = text.lowercased()
        let isChatty = low != "null" && text.contains("\"replacement\"")
        if !isChatty { return nil }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let json = String(text[start...end])
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let replacement = (obj["replacement"] as? String) ?? (obj["replacement_text"] as? String) else { return nil }
        let ids = (obj["used_note_ids"] as? [String]) ?? []
        let explanation = (obj["explanation"] as? String) ?? ""
        return SuggestionDraft(replacement: replacement.trimmingCharacters(in: .whitespacesAndNewlines),
                               usedNoteIDs: ids,
                               explanation: explanation)
    }

    /// Validates citation placeholders so only known note ids survive.
    public static func sanitizeCitations(in text: String, knownNoteIDs: Set<String>) -> String {
        let pattern = #"\{\{cite:([^}|]+)(?:\|[^}]*)?\}\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result = text
        for match in matches.reversed() {
            let id = ns.substring(with: match.range(at: 1))
            if !knownNoteIDs.contains(id), let range = Range(match.range, in: result) {
                result.removeSubrange(range)
            }
        }
        return result
    }

    /// 按本次送出的上下文清单清洗：只有清单里实际送出的资料才允许被引用。
    public static func sanitizeCitations(in text: String, manifest: SentContextManifest) -> String {
        sanitizeCitations(in: text, knownNoteIDs: manifest.noteIDs)
    }
}

public enum DiffKind: Sendable {
    case equal
    case insert
    case delete
}

public struct DiffSegment: Equatable, Sendable {
    public var kind: DiffKind
    public var text: String

    public init(kind: DiffKind, text: String) {
        self.kind = kind
        self.text = text
    }
}

public enum DiffEngine {
    /// Character-level LCS diff; adjacent segments with the same kind are merged.
    public static func diff(old: String, new: String) -> [DiffSegment] {
        if old == new {
            return old.isEmpty ? [] : [DiffSegment(kind: .equal, text: old)]
        }
        let a = Array(old)
        let b = Array(new)
        if a.isEmpty { return [DiffSegment(kind: .insert, text: new)] }
        if b.isEmpty { return [DiffSegment(kind: .delete, text: old)] }
        if a.count * b.count > 6_000_000 {
            return [DiffSegment(kind: .delete, text: old), DiffSegment(kind: .insert, text: new)]
        }
        let n = a.count
        let m = b.count
        var dp = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var segments: [DiffSegment] = []
        func append(_ kind: DiffKind, _ character: Character) {
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text.append(character)
            } else {
                segments.append(DiffSegment(kind: kind, text: String(character)))
            }
        }
        var i = 0
        var j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                append(.equal, a[i])
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                append(.delete, a[i])
                i += 1
            } else {
                append(.insert, b[j])
                j += 1
            }
        }
        while i < n {
            append(.delete, a[i])
            i += 1
        }
        while j < m {
            append(.insert, b[j])
            j += 1
        }
        return segments
    }
}
