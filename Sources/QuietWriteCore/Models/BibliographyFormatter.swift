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

/// 参考文献样式。
public enum CitationStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case gbt7714
    case apa
    case mla
    case chicago

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gbt7714: return "GB/T 7714"
        case .apa: return "APA"
        case .mla: return "MLA"
        case .chicago: return "Chicago"
        }
    }

    /// GB/T 7714 用 `[1]` 顺序编号；其余样式按作者/题名排序且不编号。
    public var numbered: Bool { self == .gbt7714 }
}

/// 生成参考文献所需的字段。缺项时输出 `〔待补：…〕`，绝不自动编造。
public enum BibliographyField: String, CaseIterable, Sendable {
    case title
    case authors
    case container
    case year
    case url
    case accessDate
}

public enum BibliographyFormatter {
    public static func fieldTitle(_ field: BibliographyField, kind: SourceWork.Kind) -> String {
        switch field {
        case .title: return L("题名")
        case .authors: return L("作者")
        case .container:
            switch kind {
            case .web: return L("站点")
            case .journal: return L("期刊")
            default: return L("出版社")
            }
        case .year: return L("年份")
        case .url: return L("网址")
        case .accessDate: return L("访问日期")
        }
    }

    /// 必要的字段：网络资料需要题名、网址、访问日期；其余需要题名、作者、出版方/期刊、年份。
    public static func requiredFields(for kind: SourceWork.Kind) -> [BibliographyField] {
        switch kind {
        case .web: return [.title, .url, .accessDate]
        case .book, .journal, .other: return [.title, .authors, .container, .year]
        }
    }

    public static func missingFields(of source: SourceWork) -> [BibliographyField] {
        var missing: [BibliographyField] = []
        for field in requiredFields(for: source.kind) {
            switch field {
            case .title: if source.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(field) }
            case .authors: if source.authors.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { missing.append(field) }
            case .container:
                let value = source.kind == .web ? source.site : source.publisher
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(field) }
            case .year: if source.year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(field) }
            case .url: if source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(field) }
            case .accessDate: if source.accessDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(field) }
            }
        }
        return missing
    }

    private static func textOrPlaceholder(_ value: String, _ field: BibliographyField, _ kind: SourceWork.Kind) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? LF("〔待补：%@〕", fieldTitle(field, kind: kind)) : trimmed
    }

    private static func authorsText(_ source: SourceWork) -> String {
        let names = source.authors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if names.isEmpty { return "〔待补：作者〕" }
        return names.joined(separator: ", ")
    }

    private static func containerText(_ source: SourceWork) -> String {
        source.kind == .web ? source.site : source.publisher
    }

    private static func typeMark(_ kind: SourceWork.Kind) -> String {
        switch kind {
        case .book: return "[M]"
        case .journal: return "[J]"
        case .web: return "[EB/OL]"
        case .other: return "[Z]"
        }
    }

    public static func format(_ source: SourceWork, style: CitationStyle) -> String {
        let kind = source.kind
        let title = textOrPlaceholder(source.title, .title, kind)
        let authors = authorsText(source)
        let container = textOrPlaceholder(containerText(source), .container, kind)
        let year = textOrPlaceholder(source.year, .year, kind)
        let url = textOrPlaceholder(source.url, .url, kind)
        let access = textOrPlaceholder(source.accessDate, .accessDate, kind)

        switch style {
        case .gbt7714:
            if kind == .web {
                return "\(authors). \(title)[EB/OL]. \(container). \(url)（访问：\(access)）."
            }
            var line = "\(authors). \(title)\(typeMark(kind)). \(container), \(year)"
            if !source.edition.isEmpty { line += ", \(source.edition)版" }
            line += "."
            return line
        case .apa:
            if kind == .web {
                return "\(authors). (\(access)). \(title). \(container). \(url)"
            }
            return "\(authors). (\(year)). \(title). \(container)."
        case .mla:
            if kind == .web {
                return "\(authors). \"\(title)\". \(container), \(access), \(url)."
            }
            return "\(authors). \(title). \(container), \(year)."
        case .chicago:
            if kind == .web {
                return "\(authors). \"\(title)\". \(container), \(access). \(url)."
            }
            return "\(authors). \(title). \(container), \(year)."
        }
    }
}
