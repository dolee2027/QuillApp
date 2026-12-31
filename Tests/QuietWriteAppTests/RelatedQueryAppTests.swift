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
        #expect(model.support.candidates.count == 1)
        #expect(model.support.candidates.first?.noteID == "n1")
        #expect(model.support.candidates.first?.excerpt == "注意力是稀缺资源。")
    }
}
