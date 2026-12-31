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

@Suite("Related query")
struct RelatedQueryTests {

    private func tempIndexURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-related-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("index.sqlite")
    }

    @Test("同一资料的多段可以同时命中")
    func atomicHitsFromSameNote() async throws {
        let url = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: url)
        let note = Note(title: "注意力笔记", body: "注意力是稀缺资源。\n番茄工作法保护注意力。\n无关的一段。")
        _ = try await service.indexNote(note, embedder: nil)
        let hits = try HybridSearch.search(index: service.index, query: "注意力", queryEmbedding: nil, limit: 5)
        let sameNote = hits.filter { $0.noteID == note.id }
        #expect(sameNote.count >= 2)
        #expect(hits.count == sameNote.count)
    }

    @Test("总分在 0 到 100 之间且等于各因子贡献之和")
    func breakdownMatchesTotal() async throws {
        struct KeywordEmbedder: EmbeddingProvider {
            let modelID = "fake:related"
            func embed(texts: [String]) async throws -> [[Float]] {
                texts.map { $0.contains("注意力") ? [1, 0, 0, 0] : [0, 0, 1, 0] }
            }
        }
        let url = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: url)
        let note = Note(title: "注意力", body: "注意力是稀缺资源。注意力需要保护。")
        _ = try await service.indexNote(note, embedder: KeywordEmbedder())
        let vector = try await KeywordEmbedder().embed(texts: ["注意力"])
        let hits = try HybridSearch.search(index: service.index,
                                           query: "注意力",
                                           queryEmbedding: vector[0],
                                           limit: 4,
                                           usageByNote: [note.id: 2])
        let hit = try #require(hits.first)
        #expect(hit.score >= 0 && hit.score <= 100)
        let breakdown = try #require(hit.breakdown)
        let sum = breakdown.factors.reduce(0) { $0 + $1.contribution }
        #expect(abs(sum - hit.score) < 0.001)
        #expect(breakdown.factor(.semantic) != nil)
        #expect(breakdown.factor(.keyword) != nil)
        #expect(breakdown.factor(.usage) != nil)
        #expect(breakdown.factor(.usage)?.raw ?? 0 > 0)
    }

    @Test("不给使用信号时该维度不计入")
    func usageOptional() async throws {
        let url = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: url)
        let note = Note(title: "注意力", body: "注意力是稀缺资源。")
        _ = try await service.indexNote(note, embedder: nil)
        let hit = try #require(try HybridSearch.search(index: service.index, query: "注意力", queryEmbedding: nil).first)
        #expect(hit.breakdown?.factor(.usage) == nil)
        #expect(hit.breakdown?.factor(.semantic) == nil)
        #expect(hit.breakdown?.factor(.keyword) != nil)
    }

    @Test("使用信号影响排序")
    func usageRaisesRanking() async throws {
        let url = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: url)
        let plain = Note(title: "甲", body: "注意力是稀缺资源。")
        let used = Note(title: "乙", body: "注意力是稀缺资源。")
        _ = try await service.indexNote(plain, embedder: nil)
        _ = try await service.indexNote(used, embedder: nil)
        let hits = try HybridSearch.search(index: service.index,
                                           query: "注意力",
                                           queryEmbedding: nil,
                                           limit: 4,
                                           usageByNote: [used.id: 8, plain.id: 0])
        #expect(hits.first?.noteID == used.id)
    }

    @Test("命中句带前后各一句")
    func hitSentenceWithNeighbors() {
        let context = TextSentences.context(in: "第一句无关。注意力是稀缺资源。第三句收尾。", terms: ["注意力"])
        #expect(context.hit == "注意力是稀缺资源。")
        #expect(context.before == "第一句无关。")
        #expect(context.after == "第三句收尾。")
    }

    @Test("句子切分保留标点并处理英文句点")
    func sentenceSplitting() {
        let sentences = TextSentences.split("第一句。第二句！第三句？")
        #expect(sentences == ["第一句。", "第二句！", "第三句？"])
        let latin = TextSentences.split("Hello world. This is fine.")
        #expect(latin.count == 2)
    }

    @Test("查询词相邻时邻近度高于相隔很远时")
    func proximityPrefersAdjacentTerms() throws {
        let terms = ["注意力", "货币"]
        let close = try #require(QueryProximity.score(text: "注意力和货币都稀缺", terms: terms))
        let far = try #require(QueryProximity.score(text: "注意力是一种可以训练的能力，而货币则是交换的媒介，两者常常被拿来比较", terms: terms))
        #expect(close > far)
        #expect(close <= 1 && far >= 0)
        #expect(QueryProximity.score(text: "注意力", terms: ["注意力"]) == nil)
        #expect(QueryProximity.score(text: "注意力", terms: ["注意力", "货币"]) == 0)
    }
}
