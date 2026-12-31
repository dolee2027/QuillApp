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
import AppKit
@testable import QuietWrite
import QuietWriteCore

@MainActor
@Suite("Related query state")
struct RelatedQueryAppTests {
    private struct TempHost {
        let model: AppModel
        let root: URL
        let previousRoot: String?

        func cleanup() {
            if let previousRoot {
                UserDefaults.standard.set(previousRoot, forKey: LibraryLayout.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LibraryLayout.defaultsKey)
            }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeHost() -> TempHost {
        // 测试进程不访问系统钥匙串，避免 swift test 弹出密码授权框。
        KeychainStore.enableInMemoryStoreForTesting()
        _ = NSApplication.shared
        let previous = UserDefaults.standard.string(forKey: LibraryLayout.defaultsKey)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-related-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    private func waitForQuery(_ model: AppModel) async {
        for _ in 0..<100 where model.relatedQueryLoading {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @Test func relatedQueryWithoutIndexShowsNoticeAndRevealsPanel() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.runRelatedQuery("注意力是稀缺资源")
        #expect(model.relatedQueryText == "注意力是稀缺资源")
        #expect(model.hasRelatedQuery)
        await waitForQuery(model)
        #expect(!model.relatedQueryLoading)
        #expect(model.relatedResults.isEmpty)
        #expect(model.relatedNotice != nil)
        #expect(model.aiPanelVisible)

        model.clearRelatedQuery()
        #expect(!model.hasRelatedQuery)
        #expect(model.relatedNotice == nil)
    }

    @Test func viewingHitTracksActiveCardAndReturnsToOriginalSession() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        model.currentSessionIDs = ["s1"]
        model.selectedNodeID = "s1"
        model.workspace = .writing
        model.notes = [Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")]

        let hit = RetrievedSnippet(chunkID: 1,
                                   noteID: "n1",
                                   book: "深度工作",
                                   author: "Cal Newport",
                                   page: "87",
                                   text: "注意力是稀缺资源。",
                                   score: 82,
                                   hitSentence: "注意力是稀缺资源。")
        model.openHitSource(hit)
        #expect(model.relatedActiveHitID == hit.id)
        #expect(model.relatedReturnContext != nil)
        #expect(model.workspace == .note("n1"))

        model.returnFromRelatedSource()
        #expect(model.relatedActiveHitID == nil)
        #expect(model.relatedReturnContext == nil)
        #expect(model.workspace == .writing)
        #expect(model.currentSessionIDs == ["s1"])
    }

    @Test func savingTheSameHitTwiceKeepsOneCandidate() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let snippet = RetrievedSnippet(chunkID: 1,
                                       noteID: "n1",
                                       book: "深度工作",
                                       author: "Cal Newport",
                                       page: "87",
                                       text: "注意力是稀缺资源。需要保护。",
                                       score: 82,
                                       hitSentence: "注意力是稀缺资源。",
                                       contextBefore: "",
                                       contextAfter: "需要保护。")
        model.saveRelatedCandidate(snippet)
        model.saveRelatedCandidate(snippet)
        #expect(model.citations.atoms.count == 1)
        #expect(model.citations.atoms.first?.noteID == "n1")
        #expect(model.citations.atoms.first?.excerpt == "注意力是稀缺资源。")
    }
}
