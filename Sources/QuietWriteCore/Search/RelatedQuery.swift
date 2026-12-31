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

/// 相关查询的四个相关性维度。界面按此顺序展示可展开的构成。
public enum RelevanceDimension: String, Codable, Equatable, Sendable, CaseIterable {
    case semantic
    case keyword
    case proximity
    case usage

    public var title: String {
        switch self {
        case .semantic: return L("语义")
        case .keyword: return L("关键词")
        case .proximity: return L("邻近")
        case .usage: return L("使用信号")
        }
    }

    public var detail: String {
        switch self {
        case .semantic: return L("与这段文字意思的接近程度")
        case .keyword: return L("字面词语的命中程度")
        case .proximity: return L("查询词在命中片段中靠得多近")
        case .usage: return L("这条资料过去被引用的次数")
        }
    }
}

/// 单个维度对总分的贡献：0–100 分由各维度的 `contribution` 相加得到。
public struct RelevanceFactor: Equatable, Sendable, Identifiable {
    public let dimension: RelevanceDimension
    /// 原始强度 0…1。
    public let raw: Double
    /// 归一后的权重（可用维度权重之和为 1）。
    public let weight: Double
    /// 对 0–100 总分的贡献。
    public let contribution: Double

    public var id: String { dimension.rawValue }

    public init(dimension: RelevanceDimension, raw: Double, weight: Double, contribution: Double) {
        self.dimension = dimension
        self.raw = raw
        self.weight = weight
        self.contribution = contribution
    }
}

/// 相关性因子构成。分数不落库，随查询实时计算，因此总分与构成永远一致。
public struct RelevanceBreakdown: Equatable, Sendable {
    public let factors: [RelevanceFactor]

    public init(factors: [RelevanceFactor]) {
        self.factors = factors
    }

    /// 基础权重：语义为主、关键词次之，邻近与使用信号各占一成。
    public static let baseWeights: [RelevanceDimension: Double] = [
        .semantic: 0.55,
        .keyword: 0.25,
        .proximity: 0.10,
        .usage: 0.10,
    ]

    /// 总分 0–100。
    public var total: Double {
        min(100, max(0, factors.reduce(0) { $0 + $1.contribution }))
    }

    public func factor(_ dimension: RelevanceDimension) -> RelevanceFactor? {
        factors.first { $0.dimension == dimension }
    }

    /// 传入 nil 的维度视为本次不可用，不参与权重归一；可用权重归一后按原始强度折成 0–100。
    public static func make(semantic: Double?,
                            keyword: Double?,
                            proximity: Double?,
                            usage: Double?) -> RelevanceBreakdown {
        var raw: [(RelevanceDimension, Double)] = []
        if let semantic { raw.append((.semantic, semantic)) }
        if let keyword { raw.append((.keyword, keyword)) }
        if let proximity { raw.append((.proximity, proximity)) }
        if let usage { raw.append((.usage, usage)) }
        let weightSum = raw.reduce(0) { $0 + (baseWeights[$1.0] ?? 0) }
        guard weightSum > 0 else { return RelevanceBreakdown(factors: []) }
        let factors = raw.map { dimension, value -> RelevanceFactor in
            let clamped = min(1, max(0, value))
            let weight = (baseWeights[dimension] ?? 0) / weightSum
            return RelevanceFactor(dimension: dimension, raw: clamped, weight: weight, contribution: weight * clamped * 100)
        }
        return RelevanceBreakdown(factors: factors)
    }
}

/// 句级切分与上下文提取：命中句及其前后各一句，用于展示与临时高亮。
public enum TextSentences {
    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "\n", "\r"]

    public static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            current.append(ch)
            var boundary = terminators.contains(ch)
            if ch == ".", i + 1 < chars.count || i == chars.count - 1 {
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                let prev = i > 0 ? chars[i - 1] : " "
                if next.isWhitespace || i == chars.count - 1, !prev.isNumber {
                    boundary = true
                }
            }
            i += 1
            if boundary {
                // 引号、括号等收尾符号跟随前一句。
                while i < chars.count, "”’」』）)]".contains(chars[i]) {
                    current.append(chars[i])
                    i += 1
                }
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }
        return sentences
    }

    private static func matchCount(_ sentence: String, terms: [String]) -> Int {
        guard !terms.isEmpty else { return 0 }
        let lower = sentence.lowercased() as NSString
        var score = 0
        for term in terms {
            let t = term as NSString
            var cursor = 0
            var hits = 0
            while cursor < lower.length {
                let range = lower.range(of: t as String, options: [], range: NSRange(location: cursor, length: lower.length - cursor))
                if range.location == NSNotFound { break }
                hits += 1
                cursor = range.location + max(1, range.length)
                if hits >= 3 { break }
            }
            score += hits
        }
        return score
    }

    /// 选出与查询词最贴近的一句作为命中句，并给出前后各一句。没有任何词命中时取第一句。
    public static func context(in text: String, terms: [String]) -> (hit: String, before: String, after: String) {
        let sentences = split(text)
        guard !sentences.isEmpty else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed, "", "")
        }
        let uniqueTerms = Array(Set(terms.map { $0.lowercased() }))
        var bestIndex = 0
        var bestScore = -1
        for (index, sentence) in sentences.enumerated() {
            let score = matchCount(sentence, terms: uniqueTerms)
            if score > bestScore {
                bestScore = score
                bestIndex = index
            }
        }
        let before = bestIndex > 0 ? sentences[bestIndex - 1] : ""
        let after = bestIndex + 1 < sentences.count ? sentences[bestIndex + 1] : ""
        return (sentences[bestIndex], before, after)
    }
}

/// 查询词邻近度：所有查询词都在片段中出现时，取值随覆盖全部词的最短窗口收紧而升高（0…1）。
public enum QueryProximity {
    /// 少于两个不同查询词时没有「邻近」可言，返回 nil（该维度不可用）。
    public static func score(text: String, terms: [String]) -> Double? {
        let unique = Array(Set(terms.map { $0.lowercased() }.filter { !$0.isEmpty }))
        guard unique.count >= 2 else { return nil }
        let lower = text.lowercased() as NSString
        guard lower.length > 0 else { return 0 }
        var occurrences: [(start: Int, end: Int, term: Int)] = []
        for (termIndex, term) in unique.enumerated() {
            let needle = term as NSString
            var cursor = 0
            while cursor < lower.length {
                let range = lower.range(of: needle as String, options: [], range: NSRange(location: cursor, length: lower.length - cursor))
                if range.location == NSNotFound { break }
                occurrences.append((range.location, range.location + range.length, termIndex))
                cursor = range.location + max(1, range.length)
            }
        }
        let present = Set(occurrences.map(\.term))
        guard present.count == unique.count else { return 0 }
        occurrences.sort { $0.start < $1.start }

        var counts = [Int](repeating: 0, count: unique.count)
        var covered = 0
        var left = 0
        var bestSpan = Int.max
        for right in 0..<occurrences.count {
            let o = occurrences[right]
            if counts[o.term] == 0 { covered += 1 }
            counts[o.term] += 1
            while covered == unique.count {
                let l = occurrences[left]
                bestSpan = min(bestSpan, o.end - l.start)
                counts[l.term] -= 1
                if counts[l.term] == 0 { covered -= 1 }
                left += 1
            }
        }
        guard bestSpan != Int.max else { return 0 }
        let termLengths = unique.reduce(0) { $0 + ($1 as NSString).length }
        let gap = max(0, bestSpan - termLengths)
        let raw = 1.0 - Double(gap) / Double(lower.length)
        return min(1, max(0, raw))
    }
}

/// 使用信号：被引用次数越多越强，收益递减。
public enum UsageSignal {
    public static func score(count: Int) -> Double {
        guard count > 0 else { return 0 }
        return 1.0 - exp(-Double(count) / 2.0)
    }
}
