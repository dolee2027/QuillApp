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
import SQLite3

private let QW_SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct IndexError: Error, LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) {
        self.message = message
    }
}

public struct ChunkRecord: Equatable, Sendable {
    public var id: Int64
    public var noteID: String
    public var chunkIndex: Int
    public var book: String
    public var author: String
    public var page: String
    public var text: String
    public var contentHash: String
    public var embedding: [Float]?
    public var embedModel: String?
    public var dim: Int?
    public var paraID: String = ""
    public var charStart: Int = 0
    public var charEnd: Int = 0
}

public final class NotesIndex {
    private var db: OpaquePointer?
    public let url: URL

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? L("无法打开索引数据库")
            sqlite3_close(db)
            db = nil
            throw IndexError(message)
        }
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=NORMAL;")
        try execute("PRAGMA busy_timeout=5000;")
        try execute("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);")
        let needsRebuild = !chunksTableHasLocator()
        if needsRebuild {
            try execute("DROP TABLE IF EXISTS chunks_fts; DROP TABLE IF EXISTS chunks;")
        }
        try execute("""
        CREATE TABLE IF NOT EXISTS chunks(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id TEXT NOT NULL,
            chunk_index INTEGER NOT NULL DEFAULT 0,
            book TEXT NOT NULL DEFAULT '',
            author TEXT NOT NULL DEFAULT '',
            page TEXT NOT NULL DEFAULT '',
            text TEXT NOT NULL,
            content_hash TEXT NOT NULL,
            embedding BLOB,
            embed_model TEXT,
            dim INTEGER,
            para_id TEXT NOT NULL DEFAULT '',
            char_start INTEGER NOT NULL DEFAULT 0,
            char_end INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_chunks_note ON chunks(note_id);
        CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(tokens, tokenize='unicode61');
        """)
        let currentSchema = try meta("index_schema")
        if needsRebuild || currentSchema != String(Self.schemaVersion) {
            try execute("DELETE FROM chunks; DELETE FROM chunks_fts;")
            try setMeta(String(Self.schemaVersion), forKey: "index_schema")
        }
    }

    private static let schemaVersion = 2

    private func chunksTableHasLocator() -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(chunks);", -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        var found = false
        while sqlite3_step(stmt) == SQLITE_ROW {
            if columnText(stmt, 1) == "para_id" { found = true }
        }
        return found
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    // MARK: - Helpers

    private func lastError() -> String {
        guard let db else { return L("数据库已关闭") }
        return String(cString: sqlite3_errmsg(db))
    }

    private func execute(_ sql: String) throws {
        guard let db else { throw IndexError(L("数据库已关闭")) }
        var errmsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errmsg) != SQLITE_OK {
            let message = errmsg.map { String(cString: $0) } ?? lastError()
            if let errmsg { sqlite3_free(errmsg) }
            throw IndexError(message)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw IndexError(L("数据库已关闭")) }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK || stmt == nil {
            throw IndexError(lastError())
        }
        return stmt!
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, QW_SQLITE_TRANSIENT)
    }

    private func bindOptionalText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            bindText(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalBlob(_ stmt: OpaquePointer, _ index: Int32, _ data: Data?) {
        if let data, !data.isEmpty {
            _ = data.withUnsafeBytes { raw -> Int32 in
                sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(data.count), QW_SQLITE_TRANSIENT)
            }
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: pointer)
    }

    private func columnBlob(_ stmt: OpaquePointer, _ index: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(stmt, index) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, index))
        guard count > 0 else { return nil }
        return Data(bytes: bytes, count: count)
    }

    // MARK: - Meta

    public func meta(_ key: String) throws -> String? {
        let stmt = try prepare("SELECT value FROM meta WHERE key = ? LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return columnText(stmt, 0)
        }
        return nil
    }

    public func setMeta(_ value: String, forKey key: String) throws {
        let stmt = try prepare("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, value)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw IndexError(lastError()) }
    }

    // MARK: - Writes

    public func clearAll() throws {
        try execute("DELETE FROM chunks; DELETE FROM chunks_fts; DELETE FROM meta WHERE key != 'index_schema';")
    }

    public func deleteNote(_ noteID: String) throws {
        let ids = try chunkIDs(forNote: noteID)
        guard !ids.isEmpty else { return }
        try execute("BEGIN IMMEDIATE;")
        do {
            let deleteChunk = try prepare("DELETE FROM chunks WHERE id = ?;")
            let deleteFTS = try prepare("DELETE FROM chunks_fts WHERE rowid = ?;")
            defer {
                sqlite3_finalize(deleteChunk)
                sqlite3_finalize(deleteFTS)
            }
            for id in ids {
                sqlite3_reset(deleteChunk)
                sqlite3_clear_bindings(deleteChunk)
                sqlite3_bind_int64(deleteChunk, 1, id)
                guard sqlite3_step(deleteChunk) == SQLITE_DONE else { throw IndexError(lastError()) }
                sqlite3_reset(deleteFTS)
                sqlite3_clear_bindings(deleteFTS)
                sqlite3_bind_int64(deleteFTS, 1, id)
                guard sqlite3_step(deleteFTS) == SQLITE_DONE else { throw IndexError(lastError()) }
            }
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    @discardableResult
    public func insertChunk(noteID: String,
                            chunkIndex: Int,
                            book: String,
                            author: String,
                            page: String,
                            text: String,
                            contentHash: String,
                            embedding: [Float]?,
                            embedModel: String? = nil,
                            paragraphID: String = "",
                            charStart: Int = 0,
                            charEnd: Int = 0) throws -> Int64 {
        try execute("BEGIN IMMEDIATE;")
        do {
            let sql = """
            INSERT INTO chunks(note_id, chunk_index, book, author, page, text, content_hash, embedding, embed_model, dim, para_id, char_start, char_end)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, noteID)
            sqlite3_bind_int64(stmt, 2, Int64(chunkIndex))
            bindText(stmt, 3, book)
            bindText(stmt, 4, author)
            bindText(stmt, 5, page)
            bindText(stmt, 6, text)
            bindText(stmt, 7, contentHash)
            bindOptionalBlob(stmt, 8, embedding.map { VectorCoding.data(from: $0) })
            bindOptionalText(stmt, 9, embedding == nil ? nil : embedModel)
            if let embedding {
                sqlite3_bind_int64(stmt, 10, Int64(embedding.count))
            } else {
                sqlite3_bind_null(stmt, 10)
            }
            bindText(stmt, 11, paragraphID)
            sqlite3_bind_int64(stmt, 12, Int64(charStart))
            sqlite3_bind_int64(stmt, 13, Int64(charEnd))
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw IndexError(lastError()) }
            let rowID = sqlite3_last_insert_rowid(db)

            let ftsStmt = try prepare("INSERT INTO chunks_fts(rowid, tokens) VALUES(?, ?);")
            defer { sqlite3_finalize(ftsStmt) }
            sqlite3_bind_int64(ftsStmt, 1, rowID)
            bindText(ftsStmt, 2, ChineseTokens.indexTokens(text))
            guard sqlite3_step(ftsStmt) == SQLITE_DONE else { throw IndexError(lastError()) }
            try execute("COMMIT;")
            return rowID
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Reads

    public func chunkIDs(forNote noteID: String) throws -> [Int64] {
        let stmt = try prepare("SELECT id FROM chunks WHERE note_id = ? ORDER BY chunk_index;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, noteID)
        var ids: [Int64] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            ids.append(sqlite3_column_int64(stmt, 0))
        }
        return ids
    }

    public func allChunks() throws -> [ChunkRecord] {
        let sql = """
        SELECT id, note_id, chunk_index, book, author, page, text, content_hash, embedding, embed_model, dim, para_id, char_start, char_end
        FROM chunks ORDER BY id;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var records: [ChunkRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let blob = columnBlob(stmt, 8)
            let dim = sqlite3_column_type(stmt, 10) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 10))
            var embedding: [Float]? = nil
            if let blob { embedding = VectorCoding.floats(from: blob) }
            let model = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : columnText(stmt, 9)
            records.append(ChunkRecord(id: sqlite3_column_int64(stmt, 0),
                                       noteID: columnText(stmt, 1),
                                       chunkIndex: Int(sqlite3_column_int64(stmt, 2)),
                                       book: columnText(stmt, 3),
                                       author: columnText(stmt, 4),
                                       page: columnText(stmt, 5),
                                       text: columnText(stmt, 6),
                                       contentHash: columnText(stmt, 7),
                                       embedding: embedding,
                                       embedModel: model,
                                       dim: dim,
                                       paraID: columnText(stmt, 11),
                                       charStart: Int(sqlite3_column_int64(stmt, 12)),
                                       charEnd: Int(sqlite3_column_int64(stmt, 13))))
        }
        return records
    }

    /// 只读取 id 与向量 BLOB，不把正文文本全部载入内存；用于大文库的混合检索。
    public func vectorRows() throws -> [(id: Int64, embedding: [Float])] {
        let stmt = try prepare("SELECT id, embedding FROM chunks WHERE embedding IS NOT NULL;")
        defer { sqlite3_finalize(stmt) }
        var rows: [(Int64, [Float])] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let blob = columnBlob(stmt, 1) else { continue }
            rows.append((sqlite3_column_int64(stmt, 0), VectorCoding.floats(from: blob)))
        }
        return rows
    }

    /// 仅按候选 id 读取块记录，避免每次检索都扫描全表正文。
    public func chunks(ids: Set<Int64>) throws -> [ChunkRecord] {
        guard !ids.isEmpty else { return [] }
        let sorted = ids.sorted()
        let placeholders = Array(repeating: "?", count: sorted.count).joined(separator: ",")
        let sql = """
        SELECT id, note_id, chunk_index, book, author, page, text, content_hash, embedding, embed_model, dim, para_id, char_start, char_end
        FROM chunks WHERE id IN (\(placeholders)) ORDER BY id;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        for (i, id) in sorted.enumerated() { sqlite3_bind_int64(stmt, Int32(i + 1), id) }
        var records: [ChunkRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let blob = columnBlob(stmt, 8)
            let dim = sqlite3_column_type(stmt, 10) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 10))
            var embedding: [Float]? = nil
            if let blob { embedding = VectorCoding.floats(from: blob) }
            let model = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : columnText(stmt, 9)
            records.append(ChunkRecord(id: sqlite3_column_int64(stmt, 0),
                                       noteID: columnText(stmt, 1),
                                       chunkIndex: Int(sqlite3_column_int64(stmt, 2)),
                                       book: columnText(stmt, 3),
                                       author: columnText(stmt, 4),
                                       page: columnText(stmt, 5),
                                       text: columnText(stmt, 6),
                                       contentHash: columnText(stmt, 7),
                                       embedding: embedding,
                                       embedModel: model,
                                       dim: dim,
                                       paraID: columnText(stmt, 11),
                                       charStart: Int(sqlite3_column_int64(stmt, 12)),
                                       charEnd: Int(sqlite3_column_int64(stmt, 13))))
        }
        return records
    }

    public func countChunks() throws -> Int {
        let stmt = try prepare("SELECT COUNT(*) FROM chunks;")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public func countNotes() throws -> Int {
        let stmt = try prepare("SELECT COUNT(DISTINCT note_id) FROM chunks;")
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// Returns chunk rowids with raw FTS bm25 rank (smaller is better).
    public func ftsSearch(query: String, limit: Int = 64) throws -> [(chunkID: Int64, rank: Double)] {
        guard !query.isEmpty else { return [] }
        let stmt = try prepare("SELECT rowid, bm25(chunks_fts) FROM chunks_fts WHERE tokens MATCH ? ORDER BY bm25(chunks_fts) LIMIT ?;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, query)
        sqlite3_bind_int64(stmt, 2, Int64(limit))
        var hits: [(Int64, Double)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            hits.append((sqlite3_column_int64(stmt, 0), sqlite3_column_double(stmt, 1)))
        }
        return hits
    }
}
