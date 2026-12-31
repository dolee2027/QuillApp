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

public struct NoteChunk: Equatable, Sendable {
    public var index: Int
    public var text: String
    public var contentHash: String
    /// 来源段落 id（提示用；段落 id 可能随资料重写而变，不作身份）。
    public var paragraphID: String
    /// 相对资料纯文本（`note.doc?.plainText`）的 UTF-16 起始偏移。
    public var charStart: Int
    /// 相对资料纯文本的 UTF-16 结束偏移（不含）。
    public var charEnd: Int
}

public enum NoteChunker {
    public static let maxChars = 520
    public static let overlap = 60

    /// 按资料段落切块，并记录每块对应的段落与原始文本范围。
    public static func chunks(for note: Note) -> [NoteChunk] {
        let paragraphs: [(id: String, text: String)]
        if let doc = note.doc, !doc.paragraphs.isEmpty {
            paragraphs = doc.paragraphs.map { ($0.id, $0.text) }
        } else {
            let body = note.bodyText
            paragraphs = body.isEmpty ? [] : body.components(separatedBy: "\n").map { ("", $0) }
        }
        var result: [NoteChunk] = []
        var paragraphOffset = 0
        for paragraph in paragraphs {
            for piece in split(paragraph.text) {
                result.append(NoteChunk(index: result.count,
                                        text: piece.text,
                                        contentHash: hash(piece.text),
                                        paragraphID: paragraph.id,
                                        charStart: paragraphOffset + piece.start,
                                        charEnd: paragraphOffset + piece.end))
            }
            paragraphOffset += (paragraph.text as NSString).length + 1
        }
        return result
    }

    private static func split(_ text: String) -> [(text: String, start: Int, end: Int)] {
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }
        var prefix = [0]
        prefix.reserveCapacity(chars.count + 1)
        for ch in chars { prefix.append(prefix[prefix.count - 1] + ch.utf16.count) }
        if chars.count <= maxChars {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [(trimmed, 0, prefix[chars.count])]
        }
        var pieces: [(String, Int, Int)] = []
        var start = 0
        while start < chars.count {
            let end = min(start + maxChars, chars.count)
            let trimmed = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                pieces.append((trimmed, prefix[start], prefix[end]))
            }
            if end >= chars.count { break }
            start = max(start + 1, end - overlap)
        }
        return pieces
    }

    private static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct RetrievedSnippet: Identifiable, Equatable, Sendable {
    public var chunkID: Int64
    public var noteID: String
    public var book: String
    public var author: String
    public var page: String
    public var text: String
    /// 相关性总分，0–100。
    public var score: Double
    public var cosine: Double?
    /// 来源段落与原文范围提示（来自索引；可为空）。
    public var paragraphID: String = ""
    public var charStart: Int = 0
    public var charEnd: Int = 0
    /// 命中句及其前后各一句（从分块文本中切出）。
    public var hitSentence: String = ""
    public var contextBefore: String = ""
    public var contextAfter: String = ""
    /// 0–100 分的构成；旧调用方合成片段时为 nil。
    public var breakdown: RelevanceBreakdown? = nil

    public init(chunkID: Int64,
                noteID: String,
                book: String,
                author: String,
                page: String,
                text: String,
                score: Double,
                cosine: Double? = nil,
                paragraphID: String = "",
                charStart: Int = 0,
                charEnd: Int = 0,
                hitSentence: String = "",
                contextBefore: String = "",
                contextAfter: String = "",
                breakdown: RelevanceBreakdown? = nil) {
        self.chunkID = chunkID
        self.noteID = noteID
        self.book = book
        self.author = author
        self.page = page
        self.text = text
        self.score = score
        self.cosine = cosine
        self.paragraphID = paragraphID
        self.charStart = charStart
        self.charEnd = charEnd
        self.hitSentence = hitSentence
        self.contextBefore = contextBefore
        self.contextAfter = contextAfter
        self.breakdown = breakdown
    }

    public var id: Int64 { chunkID }

    public var locator: CitationLocator {
        CitationLocator(paragraphID: paragraphID.isEmpty ? nil : paragraphID,
                        charStart: charStart,
                        charEnd: charEnd)
    }

    public var displayBook: String {
        let trimmed = book.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名书目") : trimmed
    }

    public var displayAuthor: String {
        let trimmed = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("佚名") : trimmed
    }

    public var sourceLine: String {
        let title = displayBook.hasPrefix("《") ? displayBook : "《\(displayBook)》"
        let p = page.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "\(title)\(displayAuthor)" : "\(title)\(displayAuthor)，p.\(p)"
    }
}

public enum HybridSearch {
    public static let ambientMinCosine: Double = 0.38

    /// 原子级检索：按分块返回最相关的若干条，同一资料可命中多段。每条带 0–100 分与构成。
    /// - Parameter usageByNote: 资料被引用的次数（来自引用仓）；为 nil 时不计「使用信号」维度。
    public static func search(index: NotesIndex,
                              query: String,
                              queryEmbedding: [Float]?,
                              limit: Int = 4,
                              usageByNote: [String: Int]? = nil) throws -> [RetrievedSnippet] {
        let ftsQuery = ChineseTokens.ftsQuery(query)
        let ftsHits = ftsQuery.isEmpty ? [] : try index.ftsSearch(query: ftsQuery, limit: 128)
        var lexicalScores: [Int64: Double] = [:]
        for hit in ftsHits { lexicalScores[hit.chunkID] = max(0, -hit.rank) }

        var vectorScores: [Int64: Double] = [:]
        if let queryEmbedding, !queryEmbedding.isEmpty {
            for row in try index.vectorRows() where row.embedding.count == queryEmbedding.count {
                let cosine = VectorCoding.cosine(queryEmbedding, row.embedding)
                if cosine > 0 { vectorScores[row.id] = cosine }
            }
        }

        let candidateIDs = Set(lexicalScores.keys).union(vectorScores.keys)
        guard !candidateIDs.isEmpty else { return [] }
        let chunks = try index.chunks(ids: candidateIDs)

        let terms = ChineseTokens.searchTerms(query)
        let maxVector = vectorScores.values.max() ?? 0
        let maxLexical = lexicalScores.values.max() ?? 0
        let hasVector = maxVector > 0
        let hasLexical = maxLexical > 0
        guard hasVector || hasLexical else { return [] }

        var results: [RetrievedSnippet] = []
        for chunk in chunks {
            let semantic: Double? = hasVector ? (vectorScores[chunk.id] ?? 0) / maxVector : nil
            let keyword: Double? = hasLexical ? (lexicalScores[chunk.id] ?? 0) / maxLexical : nil
            let proximity: Double? = QueryProximity.score(text: chunk.text, terms: terms)
            var usage: Double? = nil
            if let usageByNote {
                usage = UsageSignal.score(count: usageByNote[chunk.noteID] ?? 0)
            }
            let breakdown = RelevanceBreakdown.make(semantic: semantic, keyword: keyword, proximity: proximity, usage: usage)
            let total = breakdown.total
            guard total > 0 else { continue }
            let context = TextSentences.context(in: chunk.text, terms: terms)
            results.append(RetrievedSnippet(chunkID: chunk.id,
                                            noteID: chunk.noteID,
                                            book: chunk.book,
                                            author: chunk.author,
                                            page: chunk.page,
                                            text: chunk.text,
                                            score: total,
                                            cosine: vectorScores[chunk.id],
                                            paragraphID: chunk.paraID,
                                            charStart: chunk.charStart,
                                            charEnd: chunk.charEnd,
                                            hitSentence: context.hit,
                                            contextBefore: context.before,
                                            contextAfter: context.after,
                                            breakdown: breakdown))
        }
        return results
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
                return lhs.chunkID < rhs.chunkID
            }
            .prefix(limit)
            .map { $0 }
    }
}

public struct IndexStats: Equatable, Sendable {
    public var chunkCount: Int
    public var noteCount: Int
    public var embedModel: String?

    public init(chunkCount: Int, noteCount: Int, embedModel: String?) {
        self.chunkCount = chunkCount
        self.noteCount = noteCount
        self.embedModel = embedModel
    }
}

public final class IndexService {
    public let index: NotesIndex

    public init(indexURL: URL) throws {
        self.index = try NotesIndex(url: indexURL)
    }

    public static func signature(embedder: EmbeddingProvider?) -> String {
        embedder?.modelID ?? "fts-only"
    }

    @discardableResult
    public func indexNote(_ note: Note, embedder: EmbeddingProvider?) async throws -> Int {
        let chunks = NoteChunker.chunks(for: note)
        var vectors: [[Float]] = []
        if let embedder, !chunks.isEmpty {
            vectors = try await embedder.embed(texts: chunks.map { $0.text })
            guard vectors.count == chunks.count else {
                throw ProviderError(L("嵌入服务返回的数量与文本数量不一致"))
            }
        }
        try index.deleteNote(note.id)
        for (i, chunk) in chunks.enumerated() {
            let vector = i < vectors.count ? vectors[i] : nil
            try index.insertChunk(noteID: note.id,
                                  chunkIndex: i,
                                  book: note.displayTitle,
                                  author: note.referenceByline,
                                  page: note.referencePage,
                                  text: chunk.text,
                                  contentHash: chunk.contentHash,
                                  embedding: vector,
                                  embedModel: vector == nil ? nil : embedder?.modelID,
                                  paragraphID: chunk.paragraphID,
                                  charStart: chunk.charStart,
                                  charEnd: chunk.charEnd)
        }
        if embedder != nil {
            try index.setMeta(Self.signature(embedder: embedder), forKey: "embed_model")
        }
        return chunks.count
    }

    public func deleteNote(id: String) throws {
        try index.deleteNote(id)
    }

    @discardableResult
    public func rebuild(notes: [Note], embedder: EmbeddingProvider?, progress: @escaping (Int, Int) -> Void) async throws -> Int {
        try index.clearAll()
        try index.setMeta(Self.signature(embedder: embedder), forKey: "embed_model")
        let total = notes.count
        var processed = 0
        for note in notes {
            let chunks = NoteChunker.chunks(for: note)
            if let embedder, !chunks.isEmpty {
                let vectors = try await embedder.embed(texts: chunks.map { $0.text })
                guard vectors.count == chunks.count else {
                    throw ProviderError(L("嵌入服务返回的数量与文本数量不一致"))
                }
                try index.deleteNote(note.id)
                for (i, chunk) in chunks.enumerated() {
                    try index.insertChunk(noteID: note.id,
                                          chunkIndex: i,
                                          book: note.displayTitle,
                                          author: note.referenceByline,
                                          page: note.referencePage,
                                          text: chunk.text,
                                          contentHash: chunk.contentHash,
                                          embedding: vectors[i],
                                          embedModel: embedder.modelID,
                                          paragraphID: chunk.paragraphID,
                                          charStart: chunk.charStart,
                                          charEnd: chunk.charEnd)
                }
            } else {
                try index.deleteNote(note.id)
                for (i, chunk) in chunks.enumerated() {
                    try index.insertChunk(noteID: note.id,
                                          chunkIndex: i,
                                          book: note.displayTitle,
                                          author: note.referenceByline,
                                          page: note.referencePage,
                                          text: chunk.text,
                                          contentHash: chunk.contentHash,
                                          embedding: nil,
                                          embedModel: nil,
                                          paragraphID: chunk.paragraphID,
                                          charStart: chunk.charStart,
                                          charEnd: chunk.charEnd)
                }
            }
            processed += 1
            progress(processed, total)
        }
        return try index.countChunks()
    }

    public func stats() throws -> IndexStats {
        IndexStats(chunkCount: try index.countChunks(),
                   noteCount: try index.countNotes(),
                   embedModel: try index.meta("embed_model"))
    }

    public func currentModelSignature() throws -> String? {
        try index.meta("embed_model")
    }
}
