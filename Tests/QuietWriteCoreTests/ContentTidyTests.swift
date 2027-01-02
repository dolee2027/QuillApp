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

import Testing
import Foundation
@testable import QuietWriteCore

@Suite("Content Tidy")
struct ContentTidyTests {

    @Test func importRepairsOrphanedNumberingAndExcessBlankLines() {
        let md = """
        作者：费雪  广东省出版社 2016


        1. 回顾历史，展望未来

        2.

            商业判断

        关于商业判断的重要性：某些时候，重大投资因素的本质变化影响到大部分股票。

        1.

        资本市场的两个主要变革

        正文继续。
        """
        let result = MarkdownImporter.importDocument(text: md, fileName: "读书笔记.md")
        let styles = result.doc.paragraphs.map { $0.style }
        let texts = result.doc.paragraphs.map { $0.text }
        #expect(styles == [.body, .ordered, .ordered, .body, .ordered, .body])
        #expect(texts[0] == "作者：费雪 广东省出版社 2016")
        #expect(texts[1] == "回顾历史，展望未来")
        #expect(texts[2] == "商业判断")
        #expect(texts[4] == "资本市场的两个主要变革")
        #expect(texts[5] == "正文继续。")
    }

    @Test func importKeepsCodeFenceUntouched() {
        let md = """
        正文

        ```text
        1.

            代码里的空行与原样缩进

        ```


        结尾
        """
        let result = MarkdownImporter.importDocument(text: md, fileName: "code.md")
        let texts = result.doc.paragraphs.map { $0.text }
        #expect(texts == ["正文", "1.", "    代码里的空行与原样缩进", "结尾"])
    }

    @Test func tidyAllCleansNoiseAndRepairsOrphanedNumber() {
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .body, text: "作者：费雪  广东省出版社 2016"),
            Paragraph(style: .body, text: ""),
            Paragraph(style: .body, text: "  "),
            Paragraph(style: .body, text: "2."),
            Paragraph(style: .body, text: "  商业判断  "),
            Paragraph(style: .body, text: "□ 变革一： 这 1/4 世纪里， 企业管理 取得进步。 \u{FFFD}"),
            Paragraph(style: .body, text: "- 12 -"),
            Paragraph(style: .body, text: "第 3 页"),
            Paragraph(style: .body, text: "60 年代的两大变革。"),
        ])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.changed)
        #expect(result.doc.paragraphs.map(\.text) == [
            "作者：费雪 广东省出版社 2016",
            "商业判断",
            "变革一：这 1/4 世纪里，企业管理 取得进步。",
            "60 年代的两大变革。",
        ])
        #expect(result.doc.paragraphs[1].style == .ordered)
        #expect(ContentCleaner.tidy(result.doc, action: .tidyAll).changed == false)
    }

    @Test func tidyPreservesImagesTablesAndCitations() throws {
        let ref = ImageRef(id: "img1", filename: "a.png", scale: 1,
                           naturalWidth: 10, naturalHeight: 10, pixelWidth: 10, pixelHeight: 10)
        let cite = CitationRef(noteID: "n1", label: "[1]")
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .body, runs: [
                TextRun(text: " 观点 "),
                TextRun(text: "  ", attrs: InlineAttrs(citation: cite)),
            ]),
            Paragraph(style: .body, runs: [TextRun(text: "")], image: ref),
            Paragraph(style: .body, runs: [TextRun(text: "  单元格  ")],
                      table: TableCellRef(tableID: "t1", row: 0, column: 0, rows: 1, columns: 1)),
        ])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.doc.paragraphs.count == 3)
        #expect(result.doc.paragraphs[0].runs[1].attrs?.citation == cite)
        #expect(result.doc.paragraphs[1].image == ref)
        #expect(result.doc.paragraphs[2].table?.tableID == "t1")
        #expect(result.doc.paragraphs[2].runs[0].text == "  单元格  ")
    }

    @Test func splitInlineNumberedItemsSeparatesConsecutiveItemsWithoutChangingText() {
        let body = "1. 关于数学：在充满不确定性的世界中寻找确定性，在周而复始的变化中寻找恒常，最可依赖的工具依然是数字。 2. 为何危机一再发生：作者归结到人的本性。人们总是过于乐观，认为错误不容易再犯，一旦历史重演，就去寻找新的借口。 3. 历史的作用：美联储主席伯南克最近是总结金融危机的教训时引用了马克.吐温的一句名言：“历史不会重复自己，但会押着同样的韵脚”。 4. 危机的特点：我们关于各类危机的阐述有一个共同的主题，那就是过度举债。"
        let doc = RichDoc(paragraphs: [Paragraph(style: .body, text: body)])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.doc.paragraphs.count == 4)
        #expect(result.doc.paragraphs.map(\.text) == [
            "1. 关于数学：在充满不确定性的世界中寻找确定性，在周而复始的变化中寻找恒常，最可依赖的工具依然是数字。",
            "2. 为何危机一再发生：作者归结到人的本性。人们总是过于乐观，认为错误不容易再犯，一旦历史重演，就去寻找新的借口。",
            "3. 历史的作用：美联储主席伯南克最近是总结金融危机的教训时引用了马克.吐温的一句名言：“历史不会重复自己，但会押着同样的韵脚”。",
            "4. 危机的特点：我们关于各类危机的阐述有一个共同的主题，那就是过度举债。",
        ])
        #expect(result.doc.paragraphs.allSatisfy { $0.style == .body })
        #expect(ContentCleaner.tidy(result.doc, action: .tidyAll).changed == false)
    }

    @Test func splitInlineNumberedItemsDoesNotSplitDecimalsOrNonSequentialNumbers() {
        let decimals = "1. 本章讨论 1. 5 倍杠杆与 2. 3 倍保证金之间的关系，结论明确。"
        let nonSequential = "1. 第一点成立。 3. 第三点也成立。"
        let a = ContentCleaner.tidy(RichDoc(paragraphs: [Paragraph(style: .body, text: decimals)]),
                                    action: .splitInlineNumberedItems)
        let b = ContentCleaner.tidy(RichDoc(paragraphs: [Paragraph(style: .body, text: nonSequential)]),
                                    action: .splitInlineNumberedItems)
        #expect(a.doc.paragraphs.count == 1)
        #expect(b.doc.paragraphs.count == 1)
    }

    @Test func cleanArtifactsRemovesMissingGlyphBoxesAndQuestionMarks() {
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .body, text: "[?] 展开箭头："),
            Paragraph(style: .body, text: "? 总结箭头"),
            Paragraph(style: .body, text: "\u{FFFD} 强调箭头"),
            Paragraph(style: .body, text: "为什么危机一再发生？"),
        ])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.doc.paragraphs.map(\.text) == [
            "展开箭头：",
            "总结箭头",
            "强调箭头",
            "为什么危机一再发生？",
        ])
    }

    @Test func splitInlineNumberedItemsHandlesNumbersDirectlyAfterChinese() {
        let body = "4. 总结箭头 5. 笔记本的三大功能 6. 归纳要点"
        let result = ContentCleaner.tidy(RichDoc(paragraphs: [Paragraph(style: .body, text: body)]),
                                         action: .splitInlineNumberedItems)
        #expect(result.doc.paragraphs.map(\.text) == [
            "4. 总结箭头",
            "5. 笔记本的三大功能",
            "6. 归纳要点",
        ])
    }

    @Test func tidyHandlesInlineQuestionSymbolsAndUnnumberedOpening() {
        let body = "作者：格伦.阿诺德 李丽译 出版社：商务印书馆 2016 年9 月6 日1. 序言1) 伟大的投资者有哪些共同点：? 做企业分析师，不是做证券分析师。（企业视角）? 做功课：投资者不仅要认真下功夫分析特定的企业。2. 投资原则：? 克制感情：当市场上出现大喜大悲情绪时，投资者要镇定自若。"
        let result = ContentCleaner.tidy(RichDoc(paragraphs: [Paragraph(style: .body, text: body)]),
                                         action: .tidyAll)
        #expect(result.doc.paragraphs.count == 2)
        #expect(result.doc.paragraphs[0].text == "作者：格伦.阿诺德 李丽译 出版社：商务印书馆 2016 年9 月6 日1. 序言1) 伟大的投资者有哪些共同点：做企业分析师，不是做证券分析师。（企业视角）做功课：投资者不仅要认真下功夫分析特定的企业。")
        #expect(result.doc.paragraphs[1].text == "2. 投资原则：克制感情：当市场上出现大喜大悲情绪时，投资者要镇定自若。")
        #expect(!result.doc.plainText.contains("? "))
    }

    @Test func cleanArtifactsRemovesWingdingsPUAAndPDFBulletSymbols() {
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .body, text: "\u{F06C} 建立能力圈的必要性"),
            Paragraph(style: .body, text: "\u{F0D8} 能力圈的构成"),
            Paragraph(style: .body, text: "❖ 便宜货的思想"),
            Paragraph(style: .body, text: "⁃ 市场的波动性：认识到市场是波动的"),
            Paragraph(style: .body, text: "§ 底层阶级的成员"),
            Paragraph(style: .body, text: "¡ 投资者的心理：面对波动时应有的态度"),
            Paragraph(style: .body, text: "¡ 便宜货的思想"),
            Paragraph(style: .body, text: "将财务报告中常见的陷阱进行小结。\u{F06E} 通过对比发现异常。"),
        ])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.doc.paragraphs.map(\.text) == [
            "建立能力圈的必要性",
            "能力圈的构成",
            "便宜货的思想",
            "市场的波动性：认识到市场是波动的",
            "底层阶级的成员",
            "投资者的心理：面对波动时应有的态度",
            "便宜货的思想",
            "将财务报告中常见的陷阱进行小结。通过对比发现异常。",
        ])
    }

    @Test func dedupeListMarkersRemovesDoubleNumbering() {
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .ordered, text: "3. 定期看财务报表，将精力放到熟悉企业情况上"),
            Paragraph(style: .body, text: "2. 3. 历史的作用：历史不会重复自己。"),
            Paragraph(style: .ordered, text: "3) 能力圈的原则，在估值时要了解公司"),
            Paragraph(style: .bullet, text: "1.毛利润=营业收入-营业成本。"),
            Paragraph(style: .body, text: "1.1.1."),
        ])
        let result = ContentCleaner.tidy(doc, action: .tidyAll)
        #expect(result.doc.paragraphs[0].style == .ordered)
        #expect(result.doc.paragraphs[0].text == "定期看财务报表，将精力放到熟悉企业情况上")
        #expect(result.doc.paragraphs[1].text == "3. 历史的作用：历史不会重复自己。")
        #expect(result.doc.paragraphs[2].text == "能力圈的原则，在估值时要了解公司")
        #expect(result.doc.paragraphs[3].style == .ordered)
        #expect(result.doc.paragraphs[3].text == "毛利润=营业收入-营业成本。")
        #expect(result.doc.paragraphs[4].text == "1.1.1.")
    }
}
