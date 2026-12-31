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

/// 引用编号表：引用 id → 序号（从 1 开始），按文档阅读顺序派生。
/// 同一引用在文档里出现多次只占一个序号；没被使用的引用不编号。
public struct CitationNumbering: Equatable, Sendable {
    public let numbers: [String: Int]
    public let orderedReferenceIDs: [String]

    public static let empty = CitationNumbering(numbers: [:], orderedReferenceIDs: [])

    public init(numbers: [String: Int], orderedReferenceIDs: [String]) {
        self.numbers = numbers
        self.orderedReferenceIDs = orderedReferenceIDs
    }

    public var isEmpty: Bool { numbers.isEmpty }

    public func number(for refID: String) -> Int? {
        numbers[refID]
    }

    public func label(for refID: String) -> String? {
        guard let n = numbers[refID] else { return nil }
        return "[\(n)]"
    }
}

/// 统一编号投影：编辑器、导出、打印、Markdown 投影、PDF 都先经这里得到同一套 `[n]`。
/// 编号是派生值，不写入引用仓；正文里的标记文本只是它的投影。
public enum CitationProjection {

    /// 扫描文档里的引用标记，按出现顺序编号（段落内先出现的先得号）。
    public static func numbering(in doc: MergedDoc) -> CitationNumbering {
        numbering(in: [doc])
    }

    /// 多份文档（按阅读顺序传入）连起来编号，用于整篇/整卷范围。
    public static func numbering(in docs: [MergedDoc]) -> CitationNumbering {
        var numbers: [String: Int] = [:]
        var ordered: [String] = []
        for doc in docs {
            for item in doc.paragraphs {
                for run in item.paragraph.runs {
                    guard let citation = run.attrs?.citation,
                          citation.isNumbered,
                          let refID = citation.refID else { continue }
                    if numbers[refID] == nil {
                        numbers[refID] = ordered.count + 1
                        ordered.append(refID)
                    }
                }
            }
        }
        return CitationNumbering(numbers: numbers, orderedReferenceIDs: ordered)
    }

    /// 把编号投影回文档：新式引用标记统一成 `[n]`；待补出处与旧式引用保持原样。
    public static func applying(_ numbering: CitationNumbering, to doc: MergedDoc) -> MergedDoc {
        guard !numbering.isEmpty else { return doc }
        var result = doc
        for pIndex in result.paragraphs.indices {
            let runs = result.paragraphs[pIndex].paragraph.runs
            var changed = false
            var newRuns: [TextRun] = []
            newRuns.reserveCapacity(runs.count)
            for run in runs {
                guard var citation = run.attrs?.citation,
                      citation.isNumbered,
                      let refID = citation.refID,
                      let n = numbering.number(for: refID) else {
                    newRuns.append(run)
                    continue
                }
                let label = "[\(n)]"
                if run.text == label, citation.label == label {
                    newRuns.append(run)
                    continue
                }
                citation.label = label
                var attrs = run.attrs ?? InlineAttrs()
                attrs.citation = citation
                newRuns.append(TextRun(text: label, attrs: attrs))
                changed = true
            }
            if changed {
                result.paragraphs[pIndex].paragraph.runs = newRuns
            }
        }
        return result
    }

    /// 直接返回应用编号后的引用标记文本（供导出器按 run 输出）。
    public static func markerLabel(for citation: CitationRef, numbering: CitationNumbering) -> String {
        if citation.isNumbered, let refID = citation.refID, let label = numbering.label(for: refID) {
            return label
        }
        return citation.label
    }
}
