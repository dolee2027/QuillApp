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

public struct ProviderError: Error, LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

public enum ChineseTokens {
    /// Character-spaced CJK + lowercased Latin words, used as FTS tokens.
    public static func indexTokens(_ text: String) -> String {
        var tokens: [String] = []
        var latin = ""
        func flushLatin() {
            if !latin.isEmpty {
                tokens.append(latin.lowercased())
                latin = ""
            }
        }
        for scalar in text.unicodeScalars {
            if WordCount.isCJK(scalar) {
                flushLatin()
                tokens.append(String(Character(scalar)))
            } else if CharacterSet.alphanumerics.contains(scalar) {
                latin.unicodeScalars.append(scalar)
            } else {
                flushLatin()
            }
        }
        flushLatin()
        return tokens.joined(separator: " ")
    }

    /// CJK bigrams and Latin words joined with OR, as query terms without FTS5 quoting.
    public static func searchTerms(_ query: String) -> [String] {
        var terms: [String] = []
        var seen = Set<String>()
        func add(_ term: String) {
            let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleaned.isEmpty, cleaned.count <= 40, seen.insert(cleaned).inserted else { return }
            terms.append(cleaned)
        }
        var cjkRun: [Character] = []
        var latin = ""
        func flushLatin() {
            if !latin.isEmpty {
                add(latin)
                latin = ""
            }
        }
        func flushCJK() {
            guard !cjkRun.isEmpty else { return }
            if cjkRun.count == 1 {
                add(String(cjkRun[0]))
            } else {
                for index in 0..<(cjkRun.count - 1) {
                    add(String(cjkRun[index]) + String(cjkRun[index + 1]))
                }
            }
            cjkRun = []
        }
        for character in query {
            if let scalar = character.unicodeScalars.first, WordCount.isCJK(scalar) {
                flushLatin()
                cjkRun.append(character)
            } else if character.isLetter || character.isNumber {
                flushLatin()
                latin.append(character)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()
        return terms
    }

    /// Builds an FTS5 MATCH expression from free text: CJK bigrams and Latin words joined with OR.
    public static func ftsQuery(_ query: String) -> String {
        let terms = searchTerms(query)
        guard !terms.isEmpty else { return "" }
        let quoted = terms.prefix(24).map { term -> String in
            let isCJK = term.unicodeScalars.contains { WordCount.isCJK($0) }
            if isCJK {
                let spaced = term.map { String($0) }.joined(separator: " ")
                return "\"\(spaced)\""
            }
            return "\"\(term)\""
        }
        return "(" + quoted.joined(separator: " OR ") + ")"
    }
}
