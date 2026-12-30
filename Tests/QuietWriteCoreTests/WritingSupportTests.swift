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

@Suite("Writing support and citation sources")
struct WritingSupportTests {
    private func note(_ text: String, title: String = "资料") -> Note {
        Note(title: title, project: ResearchStore.defaultProjectID, folder: "", doc: RichDoc.fromPlainText(text))
    }

    @Test func legacyCitationDecodesWithOnlyNoteIDAndLabel() throws {
        let json = #"{"noteID":"note_1","label":"〔《旧书》〕"}"#
        let decoded = try JSONCoding.decode(CitationRef.self, from: Data(json.utf8))
        #expect(decoded.noteID == "note_1")
        #expect(decoded.label == "〔《旧书》〕")
        #expect(decoded.excerpt == nil)
        #expect(decoded.excerptHash == nil)
        #expect(decoded.locator == nil)
        #expect(decoded.isPending == false)
        // 往返写回仍兼容
        let encoded = try JSONCoding.encode(decoded)
        let roundtrip = try JSONCoding.decode(CitationRef.self, from: encoded)
        #expect(roundtrip == decoded)
    }

    @Test func excerptNormalizationAndHashAreStable() {
        let a = CitationExcerpt.make(from: "  第一句\n\n  第二句   ")
        let b = CitationExcerpt.make(from: "第一句 第二句")
        #expect(a?.excerpt == "第一句 第二句")
        #expect(a?.hash == b?.hash)
        #expect(CitationExcerpt.hash("甲") == CitationExcerpt.hash("甲"))
        #expect(CitationExcerpt.hash("甲") != CitationExcerpt.hash("乙"))
        #expect(CitationExcerpt.make(from: " \n\t ") == nil)
        // 超长截断后仍是一段连续原文
        let long = String(repeating: "字", count: 200)
        let clipped = CitationExcerpt.make(from: long)
        #expect(clipped?.excerpt.count == CitationExcerpt.maxLength)
        #expect(clipped?.hash == CitationExcerpt.hash(clipped!.excerpt))
    }

    @Test func resolverStates() {
        let note = note("第一段讲现金流。\n\n那一年，我越来越不相信报表上的增长。", title: "投资日记")
        let excerpt = "那一年，我越来越不相信报表上的增长"
        let hash = CitationExcerpt.make(from: excerpt)!.hash

        // 定位成功（即使资料里换行/空白不同）
        let located = CitationResolver.resolve(CitationRef(noteID: note.id, label: "〔《投资日记》〕", excerpt: excerpt, excerptHash: hash), note: note)
        #expect(located.status == .located)
        #expect(located.excerpt == excerpt)
        let plain = note.doc!.plainText as NSString
        let range = NSRange(location: located.charStart!, length: located.charEnd! - located.charStart!)
        #expect(plain.substring(with: range) == excerpt)

        // 资料改动后摘录消失 → changed，不自动改连相似段
        let edited = self.note("第一段讲现金流。\n\n那一年，我不太相信报表上的增长。", title: "投资日记")
        let changed = CitationResolver.resolve(CitationRef(noteID: note.id, label: "〔《投资日记》〕", excerpt: excerpt, excerptHash: hash), note: edited)
        #expect(changed.status == .changed)
        #expect(changed.excerpt == excerpt)

        // 资料缺失
        let missing = CitationResolver.resolve(CitationRef(noteID: note.id, label: "〔《投资日记》〕", excerpt: excerpt, excerptHash: hash), note: nil)
        #expect(missing.status == .missingNote)
        #expect(missing.excerpt == excerpt)

        // 旧式整条资料引用
        let legacy = CitationResolver.resolve(CitationRef(noteID: note.id, label: "〔《投资日记》〕"), note: note)
        #expect(legacy.status == .legacy)

        // 待补出处
        let pending = CitationResolver.resolve(CitationResolver.pending(), note: nil)
        #expect(pending.status == .pending)
    }

    @Test func locateHandlesMultipleSpacesAndEmojiOffsets() throws {
        let text = "开头😀 一句话   中间\n\n结束"
        let range = try #require(CitationResolver.locate(excerpt: "一句话 中间 结束", in: text))
        let ns = text as NSString
        #expect(ns.substring(with: range) == "一句话   中间\n\n结束")
        #expect(CitationResolver.locate(excerpt: "不存在", in: text) == nil)
    }

    @Test func displayLabelSingleFormat() {
        #expect(CitationResolver.displayLabel(title: "书名") == "〔《书名》〕")
        #expect(CitationResolver.displayLabel(title: "《书名》") == "〔《书名》〕")
        #expect(CitationResolver.displayLabel(title: "  ") == "〔《》〕")
        let n = note("正文", title: "投资日记")
        #expect(CitationResolver.displayLabel(for: n) == "〔《投资日记》〕")
        #expect(CitationResolver.titleLabel(for: n) == "《投资日记》")
    }

    @Test func supportFileDecodesMissingFieldsAndScopeCovers() throws {
        let legacy = try JSONCoding.decode(WritingSupportFile.self, from: Data("{}".utf8))
        #expect(legacy.candidates.isEmpty)
        #expect(legacy.conventions.isEmpty)
        #expect(legacy.schemaVersion == WritingSupportFile.currentSchemaVersion)

        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let work = WritingConvention(text: "推测不要写成心理活动", scope: .work, createdAt: fixed)
        let chapter = WritingConvention(text: "先讲当时的想法", scope: .section(nodeID: "sec_1"), createdAt: fixed)
        let disabled = WritingConvention(text: "停用的", scope: .work, isEnabled: false, createdAt: fixed)
        let file = WritingSupportFile(conventions: [work, chapter, disabled])
        let roundtrip = try JSONCoding.decode(WritingSupportFile.self, from: try JSONCoding.encode(file))
        #expect(roundtrip == file)
        #expect(roundtrip.conventions(for: "sec_1").map { $0.text } == ["推测不要写成心理活动", "先讲当时的想法"])
        #expect(roundtrip.conventions(for: "sec_2").map { $0.text } == ["推测不要写成心理活动"])
        #expect(roundtrip.conventions.filter { $0.id == disabled.id }.first?.covers(sectionID: nil) == false)
    }

    @Test func supportStoreRoundtripCorruptionAndVersion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-support-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SupportStore(workDir: dir)

        // 缺失 = 空
        #expect(store.load().file.isEmpty)
        #expect(store.load().issue == nil)

        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let candidate = SupportCandidate(noteID: "n1", excerpt: "片段", sectionID: "sec_1", memo: "理由", createdAt: fixed)
        let conv = WritingConvention(text: "约定", createdAt: fixed)
        try store.save(WritingSupportFile(candidates: [candidate], conventions: [conv]))
        let loaded = store.load()
        #expect(loaded.issue == nil)
        #expect(loaded.file.candidates == [candidate])
        #expect(loaded.file.conventions == [conv])

        // 损坏：备份 .corrupt-*.bak，返回空，不覆盖原文件
        try Data("{坏数据".utf8).write(to: store.fileURL)
        let broken = store.load()
        #expect(broken.file.isEmpty)
        #expect(broken.issue != nil)
        let backups = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("support.json.corrupt-") && $0.lastPathComponent.hasSuffix(".bak") }
        #expect(backups.count == 1)

        // 版本过新：同样保护
        try store.save(WritingSupportFile(candidates: [candidate]))
        var raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        raw = raw.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 99")
        try Data(raw.utf8).write(to: store.fileURL)
        let tooNew = store.load()
        #expect(tooNew.file.isEmpty)
        #expect(tooNew.issue != nil)
        #expect(try String(contentsOf: store.fileURL, encoding: .utf8) == raw)
    }

    @Test func projectStorePersistsSupportNextToProject() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qw-support-proj-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = try ProjectStore.create(in: layout, name: "测试项目")
        #expect(store.loadSupport().isEmpty)
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let file = WritingSupportFile(
            candidates: [SupportCandidate(noteID: "n", excerpt: "摘录", sectionID: "sec", createdAt: fixed)],
            conventions: [WritingConvention(text: "抽掉形容词", scope: .section(nodeID: "sec"), createdAt: fixed)]
        )
        try store.saveSupport(file)
        #expect(FileManager.default.fileExists(atPath: store.projectDir.appendingPathComponent("support.json").path))
        #expect(store.loadSupport() == file)
    }

    @Test func chunkerRecordsParagraphIDAndUTF16Offsets() {
        let paragraphs = [
            Paragraph(id: "p_first", text: "第一段有😀表情"),
            Paragraph(id: "p_second", text: "第二段讲现金流"),
        ]
        let doc = RichDoc(paragraphs: paragraphs)
        let n = Note(title: "资料", doc: doc)
        let chunks = NoteChunker.chunks(for: n)
        #expect(chunks.count == 2)
        #expect(chunks[0].paragraphID == "p_first")
        #expect(chunks[0].charStart == 0)
        #expect(chunks[0].charEnd == (paragraphs[0].text as NSString).length)
        let secondStart = (paragraphs[0].text as NSString).length + 1
        #expect(chunks[1].paragraphID == "p_second")
        #expect(chunks[1].charStart == secondStart)
        #expect(chunks[1].charEnd == secondStart + (paragraphs[1].text as NSString).length)
        let plain = doc.plainText as NSString
        #expect(plain.substring(with: NSRange(location: chunks[1].charStart, length: chunks[1].charEnd - chunks[1].charStart)) == "第二段讲现金流")
        // 摘录可定位到原段落
        let excerpt = CitationExcerpt.make(from: chunks[1].text)!.excerpt
        #expect(CitationResolver.locate(excerpt: excerpt, in: doc.plainText) != nil)
    }

    @Test func longParagraphChunksKeepLocatableRanges() {
        let text = String(repeating: "一二三四五六七八九十", count: 120) // 1200 字
        let doc = RichDoc(paragraphs: [Paragraph(id: "p_long", text: text)])
        let chunks = NoteChunker.chunks(for: Note(title: "长资料", doc: doc))
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.paragraphID == "p_long" })
        for chunk in chunks {
            #expect(chunk.charStart < chunk.charEnd)
            #expect(chunk.charEnd <= (text as NSString).length)
            let excerpt = CitationExcerpt.make(from: chunk.text)!
            let range = CitationResolver.locate(excerpt: excerpt.excerpt, in: doc.plainText)
            #expect(range != nil)
        }
        // 块之间不越界、按顺序
        for i in 1..<chunks.count {
            #expect(chunks[i].charStart >= chunks[i - 1].charStart)
        }
    }

    @Test func exporterNormalizesCitationLabelsAndKeepsPendingMarker() {
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, runs: [
            TextRun(text: "正文"),
            TextRun(text: "〔《旧名》〕", attrs: InlineAttrs(citation: CitationRef(noteID: "n1", label: "〔《旧名》〕"))),
            TextRun(text: "〔待补出处〕", attrs: InlineAttrs(citation: CitationResolver.pending())),
        ])])
        let merged = Scrivenings.merge([("s1", doc)])
        let bracketed = DocumentExporter.markdown(merged, title: "示例", citationLabels: ["n1": "〔《新名》〕"])
        #expect(bracketed.contains("正文〔《新名》〕〔待补出处〕"))
        #expect(!bracketed.contains("〔〔"))
        let bare = DocumentExporter.markdown(merged, title: "示例", citationLabels: ["n1": "《深度工作》p.87"])
        #expect(bare.contains("〔《深度工作》p.87〕"))
        // 无映射时退回保存的快照标签，不重复加括号
        let fallback = DocumentExporter.plainText(merged, title: "示例", citationLabels: [:])
        #expect(fallback.contains("〔《旧名》〕〔待补出处〕"))
        #expect(!fallback.contains("〔〔"))
    }

    @Test func notesIndexStoresAndReturnsChunkLocator() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("index.sqlite")
        let service = try IndexService(indexURL: url)
        let note = self.note("第一段。\n第二段关于注意力是写作的货币。")
        _ = try await service.indexNote(note, embedder: nil)

        let hits = try HybridSearch.search(index: service.index, query: "注意力 货币", queryEmbedding: nil, limit: 3)
        #expect(hits.count == 1)
        #expect(hits.first?.paragraphID == note.doc!.paragraphs[1].id)
        #expect(hits.first?.charStart == (note.doc!.paragraphs[0].text as NSString).length + 1)
        #expect(hits.first?.locator.paragraphID == note.doc!.paragraphs[1].id)

        // 重建索引后段落定位仍可由摘录恢复（chunkID 变化不影响）
        let beforeChunkID = hits.first?.chunkID
        try service.index.clearAll()
        _ = try await service.rebuild(notes: [note], embedder: nil) { _, _ in }
        let after = try HybridSearch.search(index: service.index, query: "注意力 货币", queryEmbedding: nil, limit: 3)
        #expect(after.count == 1)
        #expect(after.first?.paragraphID == note.doc!.paragraphs[1].id)
        #expect(after.first?.chunkID != beforeChunkID)
    }
}
