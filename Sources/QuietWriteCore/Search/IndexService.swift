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
}

public enum NoteChunker {
    public static func chunks(for note: Note) -> [NoteChunk] {
        let excerpt = note.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let annotation = note.annotation.trimmingCharacters(in: .whitespacesAndNewlines)
        var combined = excerpt
        if !annotation.isEmpty {
            combined += (combined.isEmpty ? "" : "\n\n") + L("批注：") + annotation
        }
        if combined.isEmpty { return [] }
        let pieces = split(combined, maxChars: 520, overlap: 60)
        return pieces.enumerated().map { index, text in
            NoteChunk(index: index, text: text, contentHash: hash(text))
        }
    }

    private static func split(_ text: String, maxChars: Int, overlap: Int) -> [String] {
        let characters = Array(text)
        if characters.count <= maxChars { return [text] }
        var pieces: [String] = []
        var start = 0
        while start < characters.count {
            let end = min(start + maxChars, characters.count)
            pieces.append(String(characters[start..<end]))
            if end >= characters.count { break }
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
    public var score: Double
    public var cosine: Double?

    public var id: Int64 { chunkID }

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

    public static func search(index: NotesIndex, query: String, queryEmbedding: [Float]?, limit: Int = 4) throws -> [RetrievedSnippet] {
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

        let maxVector = vectorScores.values.max() ?? 0
        let maxLexical = lexicalScores.values.max() ?? 0
        let hasVector = maxVector > 0
        let hasLexical = maxLexical > 0

        var best: [String: RetrievedSnippet] = [:]
        for chunk in chunks {
            let v = vectorScores[chunk.id] ?? 0
            let l = lexicalScores[chunk.id] ?? 0
            var score = 0.0
            if hasVector && hasLexical {
                score = 0.65 * (v / maxVector) + 0.35 * (l / maxLexical)
            } else if hasVector {
                score = v / maxVector
            } else if hasLexical {
                score = l / maxLexical
            }
            guard score > 0 else { continue }
            let snippet = RetrievedSnippet(chunkID: chunk.id,
                                           noteID: chunk.noteID,
                                           book: chunk.book,
                                           author: chunk.author,
                                           page: chunk.page,
                                           text: chunk.text,
                                           score: score,
                                           cosine: vectorScores[chunk.id])
            if let existing = best[chunk.noteID], existing.score >= score { continue }
            best[chunk.noteID] = snippet
        }
        return best.values.sorted { $0.score > $1.score }.prefix(limit).map { $0 }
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
                                  embedModel: vector == nil ? nil : embedder?.modelID)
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
                                          embedModel: embedder.modelID)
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
                                          embedModel: nil)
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
