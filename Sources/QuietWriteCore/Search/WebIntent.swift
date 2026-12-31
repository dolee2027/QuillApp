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

/// 一条用户消息是否需要联网。
public enum WebIntentVerdict: Equatable, Sendable {
    /// 直接联网，携带查询词（最多两条）。
    case search([String])
    /// 规则拿不准，交给模型的极小判定调用；失败视为不搜。
    case classify
    case skip
}

/// 联网判定规则（纯逻辑，可单测）：`必搜` / `不搜` / `去问模型`。
/// 只在用户已打开「联网」开关时才会用到。
public enum WebIntent {
    /// 明确指向外部时效 / 事实的信号词（小写比较）。
    public static let strongSignals: [String] = [
        "搜索", "搜一下", "搜搜", "查一下", "查查", "查询", "百度", "谷歌", "谷歌一下",
        "最新", "最近", "目前", "当前", "现在", "今天", "今日", "今年", "去年", "昨晚", "本周", "本月", "实时",
        "新闻", "报道", "发布", "上市", "价格", "多少钱", "股价", "汇率", "市值", "财报", "营收", "政策", "新规",
        "天气", "比分", "比赛结果", "票房", "官网", "链接", "网址", "论文", "文献", "研究进展", "数据", "统计",
        "核实", "查证", "验证一下", "出处", "来源",
        "latest", "current", "today", "news", "release", "price", "stock", "weather", "verify", "search the web",
        "search for", "look up", "who is", "when did", "where is", "official site", "paper", "study", "statistics",
    ]

    private static let questionMarkers: [String] = [
        "?", "？", "什么", "怎么", "如何", "为什么", "为何", "哪", "谁", "多少", "是否", "能否", "吗", "呢",
    ]

    public static func containsURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("http://") || lower.contains("https://") || lower.contains("www.")
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func containsYear(_ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "(?<![0-9])(19|20)[0-9]{2}(?![0-9])") else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    /// - Parameters:
    ///   - text: 用户输入（已去首尾空白）。
    ///   - isWritingAction: 改写 / 精简 / 扩写 / 续写 / 技能 / 计划步骤 / 翻译 / 排版等写作动作。
    ///   - isExplicitWebAction: 核出处 / `/查出处` 等明确要查证的动作。
    public static func verdict(text: String,
                               isWritingAction: Bool = false,
                               isExplicitWebAction: Bool = false) -> WebIntentVerdict {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .skip }
        if isWritingAction { return .skip }
        if isExplicitWebAction { return .search(queries(from: trimmed)) }
        if containsURL(trimmed) { return .search(queries(from: trimmed)) }
        let lower = trimmed.lowercased()
        if containsYear(trimmed) { return .search(queries(from: trimmed)) }
        if strongSignals.contains(where: { lower.contains($0) }) {
            return .search(queries(from: trimmed))
        }
        if questionMarkers.contains(where: { lower.contains($0) }) {
            return .classify
        }
        return .skip
    }

    /// 从输入中拆出最多两条搜索词（换行 / 分号分隔），每条最多 300 字。
    public static func queries(from text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let parts = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "\n；;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts {
            let clipped = part.count > 300 ? String(part.prefix(300)) : part
            if !unique.contains(clipped) { unique.append(clipped) }
            if unique.count >= 2 { break }
        }
        return unique
    }

    /// 用户在普通对话里发出的「对文字本身动手」的请求（改写、翻译、总结等）：即使打开了联网也不去搜。
    public static func looksLikeLocalWritingTask(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "改写", "润色", "精简", "压缩一下", "扩写", "续写", "翻译", "译成", "改成", "改得",
            "更简洁", "更通顺", "更准确", "更流畅", "顺一顺", "通顺一点", "提炼一下", "概括一下", "总结一下这段",
            "rewrite", "polish", "shorten", "condense", "expand this", "continue writing", "translate",
            "make it more concise", "make this clearer", "proofread",
        ]
        return markers.contains { lower.contains($0) }
    }

    /// 给模型的极小判定提示：只允许回答 `YES: 查询词` 或 `NO`。
    public static let classifierSystemPrompt = "你是一个检索判定器。判断回答用户这条消息是否需要查询互联网上的最新或外部事实信息。只输出一行：`YES: 查询词` 或 `NO`。如果用户只是让你改写、总结、闲聊、询问写作方法或针对他本人资料的内容，输出 NO。不要解释。"
}
