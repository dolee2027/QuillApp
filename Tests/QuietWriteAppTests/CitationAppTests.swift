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
@Suite("Citation workspace state")
struct CitationAppTests {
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
            .appendingPathComponent("quill-citation-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    @Test func atomAndReferenceAreReusedForTheSameExcerpt() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let first = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        let second = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        #expect(first != nil)
        #expect(first?.id == second?.id)
        #expect(model.citations.atoms.count == 1)

        let refA = model.ensureReference(atomID: first?.id ?? "")
        let refB = model.ensureReference(atomID: first?.id ?? "")
        #expect(refA?.id == refB?.id)
        #expect(model.citations.references.count == 1)

        let other = model.ensureAtom(noteID: "n1", excerpt: "另一段完全不同的原文。", sectionID: "s1")
        #expect(other?.id != first?.id)
        #expect(model.citations.atoms.count == 2)
    }

    @Test func insertingCitationOutsideWritingIsRejected() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        #expect(model.insertCitationReference(noteID: "n1", excerpt: "注意力是稀缺资源。", locator: nil) == false)
        #expect(model.citations.references.isEmpty)
    }
}
