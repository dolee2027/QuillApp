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

@Suite("Bibliography")
struct BibliographyTests {
    private let book = SourceWork(noteIDs: ["n1"],
                                  title: "深度工作",
                                  authors: ["卡尔·纽波特"],
                                  publisher: "江西人民出版社",
                                  year: "2016",
                                  kind: .book,
                                  confirmed: true)

    @Test("GB/T 7714 图书格式")
    func gbtBook() {
        let line = BibliographyFormatter.format(book, style: .gbt7714)
        #expect(line == "卡尔·纽波特. 深度工作[M]. 江西人民出版社, 2016.")
    }

    @Test("缺项保留待补占位，不编造")
    func missingFieldsBecomePlaceholders() {
        let incomplete = SourceWork(title: "深度工作", authors: [], publisher: "", year: "", kind: .book)
        let missing = BibliographyFormatter.missingFields(of: incomplete)
        #expect(missing.contains(.authors))
        #expect(missing.contains(.container))
        #expect(missing.contains(.year))
        #expect(missing.contains(.title) == false)
        let line = BibliographyFormatter.format(incomplete, style: .gbt7714)
        #expect(line.contains("〔待补：作者〕"))
        #expect(line.contains("〔待补：出版社〕"))
        #expect(line.contains("〔待补：年份〕"))
    }

    @Test("网络资料的必需字段与格式")
    func webSource() {
        var web = SourceWork(title: "注意力是稀缺资源", authors: ["某作者"], kind: .web)
        #expect(BibliographyFormatter.requiredFields(for: .web) == [.title, .url, .accessDate])
        let missing = BibliographyFormatter.missingFields(of: web)
        #expect(missing == [.url, .accessDate])
        web.site = "示例网"
        web.url = "https://example.com/a"
        web.accessDate = "2026-12-30"
        let line = BibliographyFormatter.format(web, style: .gbt7714)
        #expect(line.contains("[EB/OL]"))
        #expect(line.contains("https://example.com/a"))
        #expect(line.contains("2026-12-30"))
        #expect(BibliographyFormatter.missingFields(of: web).isEmpty)
    }

    @Test("APA / MLA / Chicago 各自格式")
    func otherStyles() {
        let apa = BibliographyFormatter.format(book, style: .apa)
        #expect(apa == "卡尔·纽波特. (2016). 深度工作. 江西人民出版社.")
        let mla = BibliographyFormatter.format(book, style: .mla)
        #expect(mla == "卡尔·纽波特. 深度工作. 江西人民出版社, 2016.")
        let chicago = BibliographyFormatter.format(book, style: .chicago)
        #expect(chicago.contains("卡尔·纽波特"))
        #expect(chicago.contains("2016"))
        // 期刊类型标记
        var journal = book
        journal.kind = .journal
        #expect(BibliographyFormatter.format(journal, style: .gbt7714).contains("[J]"))
    }
}
