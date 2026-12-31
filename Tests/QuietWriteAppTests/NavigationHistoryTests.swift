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
@Suite("Navigation history")
struct NavigationHistoryTests {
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
            .appendingPathComponent("quill-history-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    @Test func switchingProjectsClearsBackAndForwardHistory() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model

        let info = try WorkStore.create(in: host.root, name: "测试工程")
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)

        let storeA = try ProjectStore.create(in: layout, name: "书A")
        let a1 = OutlineNode(title: "A1", kind: .section)
        let a2 = OutlineNode(title: "A2", kind: .section)
        try storeA.saveOutline([a1, a2])

        let storeB = try ProjectStore.create(in: layout, name: "书B")
        let b1 = OutlineNode(title: "B1", kind: .section)
        try storeB.saveOutline([b1])

        model.openWork(at: packageURL)
        model.openProject(id: storeA.projectID)
        model.selectSection(a2.id)
        #expect(model.canGoBack)
        model.goBack()
        #expect(model.canGoForward)

        model.openProject(id: storeB.projectID)
        #expect(model.canGoBack == false)
        #expect(model.canGoForward == false)
        #expect(model.currentProject?.id == storeB.projectID)
        #expect(model.currentSessionIDs == [b1.id])

        model.goBack()
        #expect(model.currentProject?.id == storeB.projectID)
        #expect(model.currentSessionIDs == [b1.id])
    }

    @Test func openingAnotherWorkClearsHistory() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model

        let infoA = try WorkStore.create(in: host.root, name: "工程甲")
        let urlA = try #require(infoA.packageURL)
        let layoutA = LibraryLayout(workPackage: urlA)
        let storeA = try ProjectStore.create(in: layoutA, name: "甲书")
        let a1 = OutlineNode(title: "甲一", kind: .section)
        let a2 = OutlineNode(title: "甲二", kind: .section)
        try storeA.saveOutline([a1, a2])

        let infoB = try WorkStore.create(in: host.root, name: "工程乙")
        let urlB = try #require(infoB.packageURL)
        let layoutB = LibraryLayout(workPackage: urlB)
        let storeB = try ProjectStore.create(in: layoutB, name: "乙书")
        let b1 = OutlineNode(title: "乙一", kind: .section)
        try storeB.saveOutline([b1])

        model.openWork(at: urlA)
        model.openProject(id: storeA.projectID)
        model.selectSection(a2.id)
        #expect(model.canGoBack)

        model.openWork(at: urlB)
        #expect(model.canGoBack == false)
        #expect(model.canGoForward == false)
        #expect(model.currentWork?.id == infoB.id)
        #expect(model.currentProject?.id == storeB.projectID)
        #expect(model.currentSessionIDs == [b1.id])

        model.goBack()
        #expect(model.currentWork?.id == infoB.id)
        #expect(model.currentProject?.id == storeB.projectID)
    }

    @Test func switchingWorkReplacesAttachedEditorContent() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model

        let infoA = try WorkStore.create(in: host.root, name: "工程甲")
        let urlA = try #require(infoA.packageURL)
        let layoutA = LibraryLayout(workPackage: urlA)
        let storeA = try ProjectStore.create(in: layoutA, name: "甲书")
        let a1 = OutlineNode(title: "甲一", kind: .section)
        try storeA.saveOutline([a1])
        try storeA.saveDoc(RichDoc(paragraphs: [Paragraph(style: .h1, text: "甲工程的旧正文")]), sectionID: a1.id)

        let infoB = try WorkStore.create(in: host.root, name: "工程乙")
        let urlB = try #require(infoB.packageURL)
        let layoutB = LibraryLayout(workPackage: urlB)
        let storeB = try ProjectStore.create(in: layoutB, name: "乙书")
        let b1 = OutlineNode(title: "乙一", kind: .section)
        try storeB.saveOutline([b1])
        try storeB.saveDoc(RichDoc(paragraphs: [Paragraph(style: .h1, text: "乙工程的新正文")]), sectionID: b1.id)

        model.openWork(at: urlA)
        model.openProject(id: storeA.projectID)

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 500, height: 10_000))
        layout.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 800), textContainer: textContainer)
        model.editor.attach(textView: tv, container: EditorContainerView())
        #expect(tv.string.contains("甲工程的旧正文"))

        // 视图仍挂在界面上（SwiftUI 不会立刻重建）时切换工程：内容必须换成新工程正文。
        model.openWork(at: urlB)
        #expect(model.currentProject?.id == storeB.projectID)
        #expect(model.editor.textView === tv)
        #expect(tv.string.contains("乙工程的新正文"))
        #expect(!tv.string.contains("甲工程的旧正文"))
    }
}
