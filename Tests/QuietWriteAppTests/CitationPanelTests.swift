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
@Suite("Citation panel")
struct CitationPanelTests {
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
            .appendingPathComponent("quill-citation-panel-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    private func numberedMarker(refID: String, label: String = "[1]", noteID: String = "n1", excerpt: String) -> TextRun {
        TextRun(text: label,
                attrs: InlineAttrs(citation: CitationRef(noteID: noteID,
                                                         label: label,
                                                         excerpt: excerpt,
                                                         excerptHash: CitationExcerpt.hash(excerpt),
                                                         refID: refID)))
    }

    @Test func sidebarToggleHidesCitationTabAndKeepsData() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.selectSidebarTab(.support, refresh: false)
        #expect(model.sidebarTab == .support)
        #expect(model.settings.enableCitation)

        model.toggleCitationSidebar()
        #expect(!model.settings.enableCitation)
        #expect(model.sidebarTab == .project)
        #expect(model.citationFolderCounts == CitationFolderCounts())

        model.toggleCitationSidebar()
        #expect(model.settings.enableCitation)
    }

    @Test func folderCountsDeriveFromDocumentsAndWarehouse() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [
            OutlineNode(id: "f1", title: "第一卷", kind: .folder, children: [
                OutlineNode(id: "s1", title: "第一节", kind: .section),
                OutlineNode(id: "s2", title: "第二节", kind: .section),
            ]),
        ]
        let note = Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。另一句。")
        model.notes = [note]

        // 一条已选用引用（新式编号），一条候选（未使用），一条待补出处。
        let usedAtom = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        let usedRef = model.ensureReference(atomID: usedAtom?.id ?? "")
        _ = model.ensureAtom(noteID: "n1", excerpt: "另一句。", sectionID: "s2")
        model.sectionDocs = [
            "s1": RichDoc(paragraphs: [
                Paragraph(id: "p1", runs: [
                    TextRun(text: "正文"),
                    numberedMarker(refID: usedRef?.id ?? "", excerpt: "注意力是稀缺资源。"),
                    TextRun(text: " ", attrs: InlineAttrs(citation: CitationResolver.pending())),
                ]),
            ]),
            "s2": RichDoc(paragraphs: [Paragraph(id: "p2", runs: [TextRun(text: "空白")])]),
        ]

        let counts = model.citationFolderCounts
        #expect(counts.candidates == 1)
        #expect(counts.used == 1)
        #expect(counts.pending == 1)
        #expect(counts.rules == 0)

        let usedItem = model.supportUsedCitations[0]
        #expect(model.citationDisplayLabel(for: usedItem) == "[1]")

        // 候选排除已选用
        #expect(model.candidateAtomsInWarehouse.count == 1)
        #expect(model.candidateAtomsInWarehouse.first?.excerpt == "另一句。")
    }

    @Test func scopeFiltersMapToSections() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [
            OutlineNode(id: "f1", title: "第一卷", kind: .folder, children: [
                OutlineNode(id: "s1", title: "第一节", kind: .section),
                OutlineNode(id: "s2", title: "第二节", kind: .section),
            ]),
            OutlineNode(id: "s3", title: "第二节", kind: .section),
        ]
        model.currentSessionIDs = ["s1"]
        model.selectedNodeID = "s1"
        #expect(model.citationScopeSectionIDs(.currentSection) == ["s1"])
        #expect(model.citationScopeSectionIDs(.project) == nil)

        model.selectedBinderNodes = ["f1"]
        #expect(model.citationScopeSectionIDs(.selection) == ["s1", "s2"])

        model.selectedBinderNodes = ["s1", "s3"]
        #expect(model.citationScopeSectionIDs(.selection) == ["s1", "s3"])
    }

    @Test func candidateFilteringRespectsScopeAndSearch() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [
            OutlineNode(id: "s1", title: "第一节", kind: .section),
            OutlineNode(id: "s2", title: "第二节", kind: .section),
        ]
        model.currentSessionIDs = ["s1"]
        model.selectedNodeID = "s1"
        model.notes = [Note(id: "n1", title: "深度工作", body: "x")]
        _ = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        _ = model.ensureAtom(noteID: "n1", excerpt: "番茄工作法。", sectionID: "s2")

        #expect(model.filteredCandidateAtoms(scope: .currentSection, query: "").map(\.excerpt) == ["注意力是稀缺资源。"])
        #expect(model.filteredCandidateAtoms(scope: .project, query: "").count == 2)
        #expect(model.filteredCandidateAtoms(scope: .project, query: "番茄").map(\.excerpt) == ["番茄工作法。"])
    }

    @Test func folderCountsFollowSelectedSectionChapterAndProject() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [
            OutlineNode(id: "f1", title: "第一章", kind: .folder, children: [
                OutlineNode(id: "s1", title: "第一节", kind: .section),
                OutlineNode(id: "s2", title: "第二节", kind: .section),
            ]),
            OutlineNode(id: "s3", title: "第二章 独节", kind: .section),
        ]
        model.notes = [Note(id: "n1", title: "深度工作", body: "甲。乙。丙。丁。候选一。候选二。")]
        let a1 = try #require(model.ensureAtom(noteID: "n1", excerpt: "甲。", sectionID: "s1"))
        let a2 = try #require(model.ensureAtom(noteID: "n1", excerpt: "乙。", sectionID: "s1"))
        let a3 = try #require(model.ensureAtom(noteID: "n1", excerpt: "丙。", sectionID: "s2"))
        let a4 = try #require(model.ensureAtom(noteID: "n1", excerpt: "丁。", sectionID: "s3"))
        let r1 = try #require(model.ensureReference(atomID: a1.id))
        let r2 = try #require(model.ensureReference(atomID: a2.id))
        let r3 = try #require(model.ensureReference(atomID: a3.id))
        let r4 = try #require(model.ensureReference(atomID: a4.id))
        _ = model.ensureAtom(noteID: "n1", excerpt: "候选一。", sectionID: "s1")
        _ = model.ensureAtom(noteID: "n1", excerpt: "候选二。", sectionID: "s3")

        let pending = TextRun(text: "〔待补〕", attrs: InlineAttrs(citation: CitationResolver.pending()))
        func doc(_ runs: [TextRun]) -> RichDoc {
            RichDoc(paragraphs: [Paragraph(id: "p-\(UUID().uuidString)", runs: runs)])
        }
        model.sectionDocs = [
            "s1": doc([
                numberedMarker(refID: r1.id, label: "[1]", excerpt: "甲。"),
                numberedMarker(refID: r2.id, label: "[2]", excerpt: "乙。"),
            ]),
            "s2": doc([
                numberedMarker(refID: r3.id, label: "[1]", excerpt: "丙。"),
                pending,
            ]),
            "s3": doc([numberedMarker(refID: r4.id, label: "[1]", excerpt: "丁。")]),
        ]

        // 只选中一节：统计只算这一节的 2 条引用、1 条候选，待解决 0。
        model.selectNode("s1")
        model.selectSidebarTab(.project, refresh: false)
        model.selectSidebarTab(.support, refresh: false)
        #expect(model.activeCitationScope == .currentSection)
        #expect(model.citationScopeTitle(model.activeCitationScope) == "所选小节")
        #expect(model.citationScopeSectionIDs(model.activeCitationScope) == ["s1"])
        var counts = model.citationFolderCounts
        #expect(counts.used == 2)
        #expect(counts.candidates == 1)
        #expect(counts.pending == 0)

        // 选中整章（卷/章）：按这一章的小节合计。
        model.selectNode("f1")
        #expect(model.citationScopeSectionIDs(model.activeCitationScope) == ["s1", "s2"])
        #expect(model.citationScopeTitle(model.activeCitationScope) == "所选章节（2 节）")
        counts = model.citationFolderCounts
        #expect(counts.used == 3)
        #expect(counts.candidates == 1)
        #expect(counts.pending == 1)

        // 在面板里切到全项目：按整个项目统计。
        model.citationPanelScope = .project
        #expect(model.activeCitationScope == .project)
        counts = model.citationFolderCounts
        #expect(counts.used == 4)
        #expect(counts.candidates == 2)
        #expect(counts.pending == 1)
    }

    @Test func quoteSelectedNoteTextInsertsQuoteAndNumberIntoBody() async throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let (_, sid) = try openTestProject(host)
        let bodyTV = makeEditorTextView()
        model.sectionDocs[sid] = RichDoc(paragraphs: [Paragraph(style: .body, text: "岳飞写过一句诗：")])
        model.openSession(sectionIDs: [sid], selected: sid)
        model.editor.attach(textView: bodyTV, container: EditorContainerView())
        model.editor.jump(toUTF16: (bodyTV.string as NSString).length)

        let noteDoc = RichDoc(paragraphs: [Paragraph(style: .body, text: "岳飞写过一句诗：三十功名尘与土，八千里路云和月。")])
        model.notes = [Note(id: "n1", title: "岳飞", body: "", doc: noteDoc)]
        let noteTV = makeEditorTextView()
        model.noteEditor.attach(textView: noteTV, container: EditorContainerView())
        model.openNote(id: "n1")
        let noteString = noteTV.string as NSString
        let poemRange = noteString.range(of: "三十功名尘与土，八千里路云和月。")
        #expect(poemRange.location != NSNotFound)
        model.noteEditor.jump(toUTF16: poemRange.location, length: poemRange.length)
        #expect(model.isNoteWorkspace)

        model.quoteSelectedNoteTextToBody()
        for _ in 0..<100 where !bodyTV.string.contains("[1]") {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.workspace == .writing)
        #expect(bodyTV.string.contains("岳飞写过一句诗：三十功名尘与土，八千里路云和月。[1]"))
        let merged = try #require(model.editor.currentMerged())
        let runs = merged.paragraphs.flatMap { $0.paragraph.runs }
        let citation = try #require(runs.compactMap { $0.attrs?.citation }.first)
        #expect(citation.noteID == "n1")
        #expect(citation.excerpt == "三十功名尘与土，八千里路云和月。")
        #expect(citation.isNumbered)
    }

    @Test func noteCitationsHaveOwnScopeAndStaySeparateFromProjectCounts() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        model.notes = [Note(id: "n2", title: "资料乙", body: "被引用的摘录。")]

        let targetAtom = try #require(model.ensureAtom(noteID: "n2", excerpt: "被引用的摘录。", sectionID: "n1"))
        let targetRef = try #require(model.ensureReference(atomID: targetAtom.id))
        let projectAtom = try #require(model.ensureAtom(noteID: "n2", excerpt: "项目里的摘录。", sectionID: "s1"))
        let projectRef = try #require(model.ensureReference(atomID: projectAtom.id))

        model.sectionDocs = ["s1": RichDoc(paragraphs: [Paragraph(id: "p1", runs: [
            numberedMarker(refID: projectRef.id, label: "[1]", noteID: "n2", excerpt: "项目里的摘录。"),
        ])])]
        let noteDoc = RichDoc(paragraphs: [Paragraph(id: "np1", runs: [
            TextRun(text: "资料正文"),
            numberedMarker(refID: targetRef.id, label: "[1]", noteID: "n2", excerpt: "被引用的摘录。"),
        ])])
        model.notes.insert(Note(id: "n1", title: "资料甲", body: "", doc: noteDoc), at: 0)
        model.workspace = .note("n1")
        model.selectedNoteID = "n1"
        model.noteDraft = model.notes[0]

        model.selectSidebarTab(.research, refresh: false)
        model.selectSidebarTab(.support, refresh: false)
        #expect(model.activeCitationScope == .currentSection)
        #expect(model.citationScopeTitle(model.activeCitationScope) == L("当前资料"))
        let used = model.filteredUsedCitations(scope: .currentSection, query: "")
        #expect(used.count == 1)
        #expect(used.first?.isFromNote == true)
        #expect(used.first?.sectionID == "n1")
        #expect(model.citationDisplayLabel(for: try #require(used.first)) == "[1]")
        #expect(model.citationFolderCounts.used == 1)
        #expect(model.citationFolderCounts(in: .allNotes).used == 1)
        #expect(model.citationFolderCounts(in: .project).used == 1)
        #expect(model.supportUsedCitations.count == 2)
        // 项目全项目统计不把资料里的引用算进去（帮助工程的项目引用数量保持不变）。
        #expect(model.filteredUsedCitations(scope: .project, query: "").allSatisfy { !$0.isFromNote })
    }

    @Test func rulesTextAcceptsPresetsAndCountsLines() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.updateCitationRulesText("## 引用\n- 只引已出版资料")
        #expect(model.citationRuleLineCount == 1)
        #expect(model.citationFolderCounts.rules == 1)

        model.insertRulePreset(RulePreset.all[0])
        #expect(model.citations.rulesText.contains("## 通用"))
        #expect(model.citations.rulesText.contains("- 只引已出版资料"))
        #expect(model.citationRuleLineCount == 4)
        #expect(model.citations.rules.isEmpty)

        model.updateCitationRulesText("")
        #expect(model.citationRuleLineCount == 0)
        #expect(model.citations.rulesText.isEmpty)
    }

    private func makeEditorTextView() -> CompositionTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 500, height: 10_000))
        layout.addTextContainer(textContainer)
        return CompositionTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 800), textContainer: textContainer)
    }

    private func openTestProject(_ host: TempHost) throws -> (projectID: String, sectionID: String) {
        let info = try WorkStore.create(in: host.root, name: "测试工程")
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let store = try ProjectStore.create(in: layout, name: "测试书稿")
        host.model.openWork(at: packageURL)
        host.model.openProject(id: store.projectID)
        let outline = try store.loadOutline()
        let sid = try #require(OutlineTree.sectionIDs(in: outline).first)
        return (store.projectID, sid)
    }

    @Test func rulesTextIsInjectedIntoRequestContext() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.updateCitationRulesText("## 引用\n- 只引真正读过的资料")
        let built = await model.buildRequestContext(action: .chat,
                                                    userText: "你依据什么规则？",
                                                    targetRange: NSRange(location: 0, length: 0),
                                                    attachments: [],
                                                    includeAutoContext: false)
        #expect(built.contextMarkdown.contains("### 作者规则（整库通用，长期生效，优先遵守）"))
        #expect(built.contextMarkdown.contains("- 只引真正读过的资料"))
    }

    @Test func citationPanelJumpsSuspendAndReturnWithState() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let (_, sid) = try openTestProject(host)
        model.selectSection(sid)
        let note = Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")
        model.notes = [note]
        let atom = try #require(model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: sid))
        let ref = try #require(model.ensureReference(atomID: atom.id))
        model.sectionDocs[sid] = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [
                TextRun(text: "正文"),
                numberedMarker(refID: ref.id, excerpt: "注意力是稀缺资源。"),
            ]),
        ])
        model.openSession(sectionIDs: [sid], selected: sid)

        model.selectSidebarTab(.support, refresh: false)
        model.citationPanelScope = .project
        model.citationPanelQuery = "注意力"
        model.openCitationPanel(.used)
        #expect(model.citationPanelCategory == .used)
        #expect(model.citationPanelOrigin != nil)

        let item = try #require(model.supportUsedCitations.first)
        model.locateUsedCitation(item)
        #expect(model.citationPanelCategory == nil)
        #expect(model.citationSuspendedCategory == .used)

        model.returnToCitationPanel()
        #expect(model.citationPanelCategory == .used)
        #expect(model.citationSuspendedCategory == nil)
        #expect(model.citationPanelScope == .project)
        #expect(model.citationPanelQuery == "注意力")

        model.closeCitationPanel()
        #expect(model.citationPanelCategory == nil)
        #expect(model.workspace == .writing)
        #expect(model.currentSessionIDs == [sid])
    }

    @Test func viewingSourceFromPanelCanReturnToPanelAndThenOrigin() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let (_, sid) = try openTestProject(host)
        model.selectSection(sid)
        let note = Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")
        model.notes = [note]
        let atom = try #require(model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: sid))
        let ref = try #require(model.ensureReference(atomID: atom.id))
        model.sectionDocs[sid] = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [
                TextRun(text: "正文"),
                numberedMarker(refID: ref.id, excerpt: "注意力是稀缺资源。"),
            ]),
        ])
        model.openSession(sectionIDs: [sid], selected: sid)

        model.openCitationPanel(.used)
        let item = try #require(model.supportUsedCitations.first)
        model.openUsedCitationSource(item)
        #expect(model.citationSuspendedCategory == .used)
        #expect(model.workspace == .note("n1"))

        model.returnToCitationPanel()
        #expect(model.citationPanelCategory == .used)
        #expect(model.workspace == .note("n1"))

        model.closeCitationPanel()
        #expect(model.citationPanelCategory == nil)
        #expect(model.workspace == .writing)
        #expect(model.currentSessionIDs == [sid])
    }
}
