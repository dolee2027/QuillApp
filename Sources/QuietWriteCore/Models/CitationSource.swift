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
import CryptoKit

/// 摘录的规范化与短摘录生成。
///
/// 摘录的身份不依赖资料位置：规范化空白后取前 `maxLength` 字，再算 SHA-256。
/// 资料移动、改名、重存或重建检索索引都不会影响它。
public enum CitationExcerpt {
    public static let maxLength = 120

    /// 去掉首尾空白，把连续空白（含换行）压成一个空格。
    public static func normalize(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var pendingSpace = false
        var started = false
        for ch in text {
            if ch.isWhitespace || ch.isNewline {
                if started { pendingSpace = true }
                continue
            }
            if pendingSpace {
                out.append(" ")
                pendingSpace = false
            }
            out.append(ch)
            started = true
        }
        return out
    }

    public static func hash(_ normalized: String) -> String {
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 从一段原文生成（摘录，哈希）；空原文返回 nil。
    public static func make(from raw: String, maxLength: Int = CitationExcerpt.maxLength) -> (excerpt: String, hash: String)? {
        let normalized = normalize(raw)
        guard !normalized.isEmpty else { return nil }
        let clipped = String(normalized.prefix(maxLength))
        let trimmed = clipped.trimmingCharacters(in: CharacterSet.whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return (trimmed, hash(trimmed))
    }
}

public enum CitationStatus: String, Equatable, Sendable {
    /// 资料存在，且找到了摘录原文。
    case located
    /// 资料存在，但摘录已不在当前正文里（资料被改动或摘录已删）。
    case changed
    /// 找不到这条资料（已删除、移出工程或尚未加载）。
    case missingNote
    /// 旧式整条资料级引用，没有片段信息。
    case legacy
    /// 待补出处占位。
    case pending
    /// 手边文献直引：出处是引用仓里的书目条目，没有对应资料笔记。
    case bibliographic
}

public struct ResolvedCitation: Equatable, Sendable {
    public var status: CitationStatus
    public var excerpt: String?
    /// 定位到资料纯文本的 UTF-16 范围（仅 `located` 时有值）。
    public var charStart: Int?
    public var charEnd: Int?

    public init(status: CitationStatus, excerpt: String? = nil, charStart: Int? = nil, charEnd: Int? = nil) {
        self.status = status
        self.excerpt = excerpt
        self.charStart = charStart
        self.charEnd = charEnd
    }
}

/// 只读派生：从当前资料状态判断引用是否仍可核对。不落盘任何状态。
public enum CitationResolver {
    public static let pendingKey = "__pending__"

    /// 统一格式：`〔《标题》〕`。编辑器、导出、投影、PDF/打印都走这里。
    public static func displayLabel(title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let wrapped: String
        if trimmed.hasPrefix("《") && trimmed.hasSuffix("》") && trimmed.count >= 2 {
            wrapped = trimmed
        } else {
            wrapped = "《\(trimmed)》"
        }
        return "〔\(wrapped)〕"
    }

    public static func displayLabel(for note: Note) -> String {
        displayLabel(title: note.displayTitle)
    }

    /// 正文插入用的显示标签（不带 `〔〕`），供旧导出路径的兜底映射复用。
    public static func titleLabel(for note: Note) -> String {
        let trimmed = note.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("《") && trimmed.hasSuffix("》") && trimmed.count >= 2 ? trimmed : "《\(trimmed)》"
    }

    /// 统一到「〔…〕」形式；输入已带括号则原样返回，空串返回空串。
    public static func inlineLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.hasPrefix("〔") && trimmed.hasSuffix("〕") && trimmed.count >= 2 { return trimmed }
        return "〔\(trimmed)〕"
    }

    public static func pending() -> CitationRef {
        CitationRef(noteID: "", label: L("〔待补出处〕"), pending: true)
    }

    public static func resolve(_ citation: CitationRef, note: Note?) -> ResolvedCitation {
        if citation.isPending {
            return ResolvedCitation(status: .pending)
        }
        if let sourceID = citation.sourceID, !sourceID.isEmpty, note == nil {
            return ResolvedCitation(status: .bibliographic, excerpt: citation.excerpt)
        }
        guard let note else {
            return ResolvedCitation(status: .missingNote, excerpt: citation.excerpt)
        }
        let excerpt = (citation.excerpt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if excerpt.isEmpty {
            return ResolvedCitation(status: .legacy)
        }
        let plain = note.doc?.plainText ?? note.bodyText
        if let range = locate(excerpt: excerpt, in: plain) {
            return ResolvedCitation(status: .located,
                                    excerpt: excerpt,
                                    charStart: range.location,
                                    charEnd: range.location + range.length)
        }
        return ResolvedCitation(status: .changed, excerpt: excerpt)
    }

    /// 按规范化空白在正文纯文本中查找摘录，返回原文本上的 UTF-16 范围。
    public static func locate(excerpt: String, in plainText: String) -> NSRange? {
        let target = CitationExcerpt.normalize(excerpt)
        guard !target.isEmpty, !plainText.isEmpty else { return nil }
        let mapped = normalizedWithMap(plainText)
        let ns = mapped.normalized as NSString
        let range = ns.range(of: target)
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        let s = range.location
        let e = range.location + range.length
        guard s < mapped.startMap.count, e > 0, e - 1 < mapped.endMap.count else { return nil }
        let start = mapped.startMap[s]
        let end = mapped.endMap[e - 1]
        return NSRange(location: start, length: max(0, end - start))
    }

    private struct MappedText {
        var normalized: String
        var startMap: [Int]
        var endMap: [Int]
    }

    /// 规范化文本的每个 UTF-16 单元映射回原文的起止 UTF-16 偏移。
    private static func normalizedWithMap(_ text: String) -> MappedText {
        var out = ""
        var starts: [Int] = []
        var ends: [Int] = []
        var offset = 0
        var pendingSpace = false
        var spaceStart = 0
        var spaceEnd = 0
        var started = false
        for ch in text {
            let len = ch.utf16.count
            if ch.isWhitespace || ch.isNewline {
                if started {
                    if !pendingSpace {
                        pendingSpace = true
                        spaceStart = offset
                    }
                    spaceEnd = offset + len
                }
                offset += len
                continue
            }
            if pendingSpace {
                out.append(" ")
                starts.append(spaceStart)
                ends.append(spaceEnd)
                pendingSpace = false
            }
            let start = offset
            let end = offset + len
            out.append(ch)
            for _ in 0..<len {
                starts.append(start)
                ends.append(end)
            }
            offset += len
            started = true
        }
        return MappedText(normalized: out, startMap: starts, endMap: ends)
    }
}
