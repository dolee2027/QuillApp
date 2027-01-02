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

/// AI 输入栏「技能」：把一段可复用的指令（系统提示）包装成可搜索、可选择的能力。
///
/// 技能可以是内置的（随应用发布），也可以是用户新建或从外部 JSON 文件导入的。
/// 外部技能文件示例（扩展名 `.json` 或 `.qwskill`）：
///
///     {
///       "name": "整理读书摘录",
///       "summary": "把电子书摘录整理成清晰条目",
///       "instruction": "只整理「目标段落」……不得续写……",
///       "symbol": "text.quote"
///     }
///
/// `id`、`summary`、`symbol` 可省略；`instruction` 也可以写成 `prompt`。
public struct AISkill: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var instruction: String
    public var symbolName: String
    public var isBuiltin: Bool

    public init(id: String = IDGen.new("skill"),
                name: String,
                summary: String = "",
                instruction: String,
                symbolName: String = "wand.and.stars",
                isBuiltin: Bool = false) {
        self.id = id
        self.name = name
        self.summary = summary
        self.instruction = instruction
        self.symbolName = symbolName
        self.isBuiltin = isBuiltin
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case summary
        case instruction
        case prompt
        case symbol
        case symbolName
        case isBuiltin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        name = decodedName.trimmingCharacters(in: .whitespacesAndNewlines)
        summary = (try c.decodeIfPresent(String.self, forKey: .summary) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let decodedInstruction = try c.decodeIfPresent(String.self, forKey: .instruction)
            ?? c.decodeIfPresent(String.self, forKey: .prompt)
            ?? ""
        instruction = decodedInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawID = (try c.decodeIfPresent(String.self, forKey: .id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        id = rawID.isEmpty ? IDGen.new("skill") : rawID
        let rawSymbol = try c.decodeIfPresent(String.self, forKey: .symbol)
            ?? c.decodeIfPresent(String.self, forKey: .symbolName)
            ?? ""
        let trimmedSymbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
        symbolName = trimmedSymbol.isEmpty ? "wand.and.stars" : trimmedSymbol
        isBuiltin = try c.decodeIfPresent(Bool.self, forKey: .isBuiltin) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(summary, forKey: .summary)
        try c.encode(instruction, forKey: .instruction)
        try c.encode(symbolName, forKey: .symbolName)
        try c.encode(isBuiltin, forKey: .isBuiltin)
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 内置技能随界面语言本地化；自定义技能保持用户输入的原样。
    public var displayName: String { isBuiltin ? L(name) : name }

    public var displaySummary: String { isBuiltin ? L(summary) : summary }

    public var promptInstruction: String { isBuiltin ? L(instruction) : instruction }
}

/// 内置技能清单。内置技能只提供指令，不随格式版本迁移；用户自定义技能保存在 `AppSettings.customSkills`。
public enum AISkillCatalog {
    public static let excerptSkillID = "builtin.organize-excerpts"
    public static let readingNotesSkillID = "builtin.organize-reading-notes"
    public static let tidyResearchDocSkillID = "builtin.tidy-research-doc"

    private static let excerptInstructionZH = """
    把「目标段落」当作从电子书或阅读材料中导出的摘录来整理。只做清理与排版，绝对不得续写、扩写、补写原文没有的内容，也不得加入自己的评论、总结或观点。
    要求：
    1. 按原意拆分为清晰的条目，每条一个要点；没有明确结构时保持原有先后顺序。
    2. 修正明显的错别字和识别错误，但不要改写作者用词、专有名词与观点。
    3. 电子书导出造成的断行、断句要接上：同一句话被拆成多行或两段时合并为一句，缺少标点的地方补上规范中文标点。
    4. 去掉多余的空格、空行、重复标点、乱码、页码、页眉以及导出残留的多余符号；保留必要的引号、书名号。
    5. 每条以「• 」开头，条目之间换行；不要使用 Markdown 标题、加粗、代码块等其他标记。
    6. 只输出整理后的摘录条目，不要解释、不要寒暄。
    """

    private static let excerptInstructionEN = """
    Treat the "Target Paragraph" as excerpts exported from an e-book or reading material. Only clean up and reorganize the existing text: never continue, expand, or add content that is not in the source, and do not add your own commentary, summary, or opinions.
    Requirements:
    1. Split the text into clear entries, one point per entry, preserving the original order when no structure is given.
    2. Fix obvious typos and OCR errors, but do not rewrite the author's wording, proper nouns, or stance.
    3. Rejoin sentences broken by e-book line breaks or paragraph splits, and add standard punctuation where it is missing.
    4. Remove extra spaces, blank lines, repeated punctuation, garbled characters, page numbers, running headers, and other export artifacts; keep necessary quotation marks and book-title marks.
    5. Start each entry with "• " and put each entry on its own line; do not use Markdown headings, bold, code fences, or other markup.
    6. Output only the organized excerpt entries, with no explanation or small talk.
    """

    private static let readingNotesInstructionZH = """
    把「目标段落」或用户附上的材料整理成清晰的读书笔记。只基于已有文字整理，不得续写、扩写，也不得编造原文没有的事实或观点。
    要求：
    1. 按主题或原意分条，每条以「• 」开头，条目之间换行，保持逻辑顺序。
    2. 修正明显的错别字与错误断句，接上被断开的两句话，清理多余的空格、重复符号和导出噪声。
    3. 原文提供页码、章节或作者标注时保留；没有提供就不要编造。
    4. 不要使用 Markdown 标题、加粗、代码块等其他标记。
    5. 只输出整理后的笔记条目，不要解释、不要寒暄。
    """

    private static let readingNotesInstructionEN = """
    Organize the "Target Paragraph" or user-attached material into clear reading notes. Work only from the existing text: never continue or expand it, and never invent facts or views not present in the source.
    Requirements:
    1. Group the text into entries by topic or original meaning, each starting with "• " and on its own line, in logical order.
    2. Fix obvious typos and broken sentence boundaries, rejoin sentences that were split apart, and remove extra spaces, repeated symbols, and export noise.
    3. Keep page numbers, chapter labels, or author notes only when they appear in the source; never fabricate them.
    4. Do not use Markdown headings, bold, code fences, or other markup.
    5. Output only the organized notes entries, with no explanation or small talk.
    """

    private static let tidyResearchDocInstructionZH = """
    你在整理从 PDF/电子书导出并导入的中文读书笔记。只做排版与文字清理，严禁续写、扩写、总结、评论，也不得补写原文没有的任何内容、事实、观点、页码或书名。
    输入按行给出原文，每一行对应原文的一个段落；输出必须与输入行数一一对应、顺序不变，空段落仍以空行占位。
    要求：
    1. 修复被硬换行截断的列表编号与正文：孤立的「1.」「2.」「①」应与其后同一条内容接在同一行，保持原有编号顺序。
    2. 把同一句被 PDF 行宽切断的残行接回上一行；只有确认是新的编号、标题或自然段时才另起一行。
    3. 清除导出残留：乱码替换符、方框占位符、页码、页眉、重复标点与多余空格；保留规范中文标点、引号与书名号。
    4. 保留作者、书名、出版社、年份等书目信息，不改写专有名词与作者用词；明显识别错字可修正，存疑处保持原样。
    5. 只输出与输入等行数的整理结果，不要输出 Markdown 标题、加粗、代码块、行号、解释或寒暄。
    """

    private static let tidyResearchDocInstructionEN = """
    You are cleaning up Chinese reading notes exported from PDF/e-books and imported into a research library. Only clean up formatting and text: never continue, expand, summarize, comment on, or invent any content, facts, views, page numbers, or book titles not present in the source.
    The input is given line by line, where each line corresponds to one paragraph of the original. Your output must have exactly the same number of lines, in the same order; keep empty paragraphs as empty lines.
    Requirements:
    1. Repair list numbering split by hard line breaks: an isolated "1.", "2.", or "①" should be joined with the content that follows it on the same line, keeping the original numbering order.
    2. Rejoin fragments of the same sentence broken by PDF column/line width; start a new line only for a genuinely new number, heading, or paragraph.
    3. Remove export artifacts: replacement characters, missing-glyph boxes, page numbers, running headers, duplicate punctuation, and excess spaces; keep standard punctuation, quotation marks, and book-title marks.
    4. Preserve author, book title, publisher, year, proper nouns, and the author's wording; fix only obvious OCR errors and leave anything doubtful untouched.
    5. Output only the cleaned lines with the same line count as the input. Do not output Markdown headings, bold, code fences, line numbers, explanations, or small talk.
    """

    public static let builtIn: [AISkill] = [
        AISkill(id: excerptSkillID,
                name: "整理读书摘录",
                summary: "修正错字、接上断句、清理多余符号，按条目排版；只整理，不续写。",
                instruction: excerptInstructionZH,
                symbolName: "text.quote",
                isBuiltin: true),
        AISkill(id: readingNotesSkillID,
                name: "整理读书笔记",
                summary: "把零散笔记按主题分条整理，保留原文信息；只整理，不续写。",
                instruction: readingNotesInstructionZH,
                symbolName: "book",
                isBuiltin: true),
        AISkill(id: tidyResearchDocSkillID,
                name: "整理导入资料",
                summary: "逐段对齐清理 PDF/Markdown 导入造成的断行、孤立编号与乱码；只整理，不改写观点。",
                instruction: tidyResearchDocInstructionZH,
                symbolName: "wand.and.text",
                isBuiltin: true),
    ]

    /// 内置技能的英文指令（供英文界面与英文提示词使用）。
    public static func localizedInstruction(for skill: AISkill) -> String {
        guard skill.isBuiltin else { return skill.instruction }
        if L10n.language == .en {
            switch skill.id {
            case excerptSkillID: return excerptInstructionEN
            case readingNotesSkillID: return readingNotesInstructionEN
            case tidyResearchDocSkillID: return tidyResearchDocInstructionEN
            default: break
            }
        }
        return skill.instruction
    }

    public static func skill(withID id: String?, custom: [AISkill]) -> AISkill? {
        guard let id, !id.isEmpty else { return nil }
        return builtIn.first(where: { $0.id == id }) ?? custom.first(where: { $0.id == id })
    }
}
