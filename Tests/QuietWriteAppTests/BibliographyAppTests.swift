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
@Suite("Bibliography flow")
struct BibliographyAppTests {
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
            .appendingPathComponent("quill-biblio-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    private func marker(refID: String, excerpt: String, noteID: String = "n1") -> TextRun {
        TextRun(text: "[1]",
                attrs: InlineAttrs(citation: CitationRef(noteID: noteID,
                                                         label: "[1]",
                                                         excerpt: excerpt,
                                                         excerptHash: CitationExcerpt.hash(excerpt),
                                                         refID: refID)))
    }

    @Test func planMergesSourcesInReadingOrderAndReusesConfirmed() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        model.notes = [Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")]
        let atom = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        let ref = model.ensureReference(atomID: atom?.id ?? "")
        model.sectionDocs = [
            "s1": RichDoc(paragraphs: [Paragraph(id: "p1", runs: [marker(refID: ref?.id ?? "", excerpt: "注意力是稀缺资源。")])]),
        ]

        let plan = model.makeBibliographyPlan(for: .sections(["s1"]))
        #expect(plan.sources.count == 1)
        #expect(plan.sources[0].title == "深度工作")
        #expect(plan.sources[0].confirmed == false)
        #expect(plan.entries.first?.number == 1)

        let preview = model.formattedBibliography(plan: plan, style: .gbt7714)
        #expect(preview.count == 1)
        #expect(preview[0].hasPrefix("[1] "))
        #expect(preview[0].contains("深度工作"))
        #expect(preview[0].contains("〔待补：作者〕"))

        // 作者核对并确认后写入来源作品；再次生成复用已确认的记录。
        var confirmed = plan.sources[0]
        confirmed.authors = ["卡尔·纽波特"]
        confirmed.publisher = "江西人民出版社"
        confirmed.year = "2016"
        let saved = model.confirmSource(confirmed)
        #expect(saved.confirmed)
        #expect(model.citations.sources.count == 1)

        let again = model.makeBibliographyPlan(for: .sections(["s1"]))
        #expect(again.sources[0].confirmed == true)
        #expect(again.sources[0].year == "2016")
        #expect(model.formattedBibliography(plan: again, style: .gbt7714)[0] == "[1] 卡尔·纽波特. 深度工作[M]. 江西人民出版社, 2016.")
    }

    @Test func applyAppendsToSingleSectionAndUpdatesBibliographySection() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [
            OutlineNode(id: "s1", title: "第一节", kind: .section),
            OutlineNode(id: "s2", title: "第二节", kind: .section),
        ]
        model.notes = [Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")]
        let atom = model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1")
        let ref = model.ensureReference(atomID: atom?.id ?? "")
        model.sectionDocs = [
            "s1": RichDoc(paragraphs: [
                Paragraph(id: "p1", runs: [TextRun(text: "正文"), marker(refID: ref?.id ?? "", excerpt: "注意力是稀缺资源。")]),
            ]),
            "s2": RichDoc(paragraphs: [Paragraph(id: "p2", runs: [TextRun(text: "另一节")])]),
        ]

        // 单小节插入到文末：追加在该节末尾。
        let singlePlan = model.makeBibliographyPlan(for: .sections(["s1"]))
        let appended = model.applyBibliography(plan: singlePlan, style: .gbt7714, destination: .appendToEnd, target: BibliographyTarget(id: "unused", title: "", detail: "", kind: .newSection))
        #expect(appended == "s1")
        let doc = model.sectionDocs["s1"]
        #expect(doc?.paragraphs.count == 2)
        #expect(doc?.paragraphs.last?.text.contains("深度工作") == true)

        // 多小节：写入末尾的「参考文献」小节，自动新建。
        let projectPlan = model.makeBibliographyPlan(for: .wholeProject)
        #expect(projectPlan.sources.count == 1)
        let created = model.applyBibliography(plan: projectPlan, style: .gbt7714, destination: .appendToEnd, target: BibliographyTarget(id: "unused", title: "", detail: "", kind: .newSection))
        let target = created ?? ""
        #expect(model.node(id: target)?.title == "参考文献")
        let referenceDoc = model.sectionDocs[target]
        #expect(referenceDoc?.paragraphs.first?.text == "参考文献")
        #expect(referenceDoc?.plainText.contains("深度工作") == true)

        // 再次生成到同一目标：写入指定文档会替换内容而不新增小节。
        let before = model.outline.count
        _ = model.applyBibliography(plan: projectPlan, style: .apa, destination: .writeToDocument, target: BibliographyTarget(id: "section:\(target)", title: "参考文献", detail: "", kind: .section(target)))
        #expect(model.outline.count == before)
        #expect(model.sectionDocs[target]?.plainText.contains("(2016)") == true || model.sectionDocs[target]?.plainText.contains("〔待补：年份〕") == true)
    }

    @Test func regeneratingSingleSectionReplacesBibliographyWithoutDuplicates() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        model.notes = [Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")]
        let atom = try #require(model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1"))
        let ref = try #require(model.ensureReference(atomID: atom.id))
        model.sectionDocs = [
            "s1": RichDoc(paragraphs: [
                Paragraph(id: "p1", runs: [TextRun(text: "正文"), marker(refID: ref.id, excerpt: "注意力是稀缺资源。")]),
                Paragraph(id: "old1", style: .body, runs: [TextRun(text: "[1] 旧条目一")]),
                Paragraph(id: "old2", style: .body, runs: [TextRun(text: "[2] 旧条目二")]),
                Paragraph(id: "blank", style: .body, text: ""),
                Paragraph(id: "dup1", style: .body, runs: [TextRun(text: "[1,3] 旧条目三")]),
                Paragraph(id: "dup2", style: .body, runs: [TextRun(text: "[2] 旧条目四")]),
            ]),
        ]
        let plan = model.makeBibliographyPlan(for: .sections(["s1"]))
        let target = BibliographyTarget(id: "unused", title: "", detail: "", kind: .newSection)

        // 第一次生成：清掉末尾旧条目，只保留一组新的参考文献。
        #expect(model.applyBibliography(plan: plan, style: .gbt7714, destination: .appendToEnd, target: target) == "s1")
        let first = try #require(model.sectionDocs["s1"])
        #expect(!first.plainText.contains("旧条目"))
        #expect(first.paragraphs.count == 2)
        #expect(first.paragraphs.filter { $0.runs.map(\.text).joined().contains("深度工作") }.count == 1)

        // 再次生成：原位更新末尾参考文献，不会追加出重复列表。
        #expect(model.applyBibliography(plan: plan, style: .gbt7714, destination: .appendToEnd, target: target) == "s1")
        let second = try #require(model.sectionDocs["s1"])
        #expect(second.paragraphs.count == 2)
        #expect(second.paragraphs.filter { $0.runs.map(\.text).joined().contains("深度工作") }.count == 1)
        #expect(second.paragraphs.first?.runs.map(\.text).joined().contains("正文") == true)
    }

    @Test func numberedBibliographyKeepsEveryNumberWhenOneSourceHasMultipleCitations() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        model.notes = [
            Note(id: "n1", title: "深度工作", body: "甲句。乙句。"),
            Note(id: "n2", title: "娱乐至死", body: "丙句。"),
        ]
        let a1 = model.ensureAtom(noteID: "n1", excerpt: "甲句。", sectionID: "s1")
        let a2 = model.ensureAtom(noteID: "n1", excerpt: "乙句。", sectionID: "s1")
        let a3 = model.ensureAtom(noteID: "n2", excerpt: "丙句。", sectionID: "s1")
        let r1 = model.ensureReference(atomID: a1?.id ?? "")
        let r2 = model.ensureReference(atomID: a2?.id ?? "")
        let r3 = model.ensureReference(atomID: a3?.id ?? "")
        // 阅读顺序：n1（[1]）、n2（[2]）、n1 的另一段摘录（[3]）。
        model.sectionDocs = [
            "s1": RichDoc(paragraphs: [
                Paragraph(id: "p1", runs: [marker(refID: r1?.id ?? "", excerpt: "甲句。", noteID: "n1")]),
                Paragraph(id: "p2", runs: [marker(refID: r3?.id ?? "", excerpt: "丙句。", noteID: "n2")]),
                Paragraph(id: "p3", runs: [marker(refID: r2?.id ?? "", excerpt: "乙句。", noteID: "n1")]),
            ]),
        ]

        let plan = model.makeBibliographyPlan(for: .sections(["s1"]))
        #expect(plan.entries.compactMap(\.number) == [1, 2, 3])
        let lines = model.formattedBibliography(plan: plan, style: .gbt7714)
        #expect(lines.count == 2)
        // 同一来源的两条引用编号合并显示，不能丢掉 [3]。
        #expect(lines[0].hasPrefix("[1,3] "))
        #expect(lines[0].contains("深度工作"))
        #expect(lines[1].hasPrefix("[2] "))
        #expect(lines[1].contains("娱乐至死"))
    }

    @Test func applyBibliographyUpdatesOpenEditorInsteadOfBeingOverwrittenByStaleText() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let info = try WorkStore.create(in: host.root, name: "测试工程")
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let store = try ProjectStore.create(in: layout, name: "测试书稿")
        model.openWork(at: packageURL)
        model.openProject(id: store.projectID)
        let outline = try store.loadOutline()
        let sid = try #require(OutlineTree.sectionIDs(in: outline).first)
        model.notes = [Note(id: "n1", title: "深度工作", body: "注意力是稀缺资源。")]
        let atom = try #require(model.ensureAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: sid))
        let ref = try #require(model.ensureReference(atomID: atom.id))
        model.sectionDocs[sid] = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [TextRun(text: "正文"), marker(refID: ref.id, excerpt: "注意力是稀缺资源。")]),
        ])
        model.openSession(sectionIDs: [sid], selected: sid)
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: NSSize(width: 500, height: 10_000))
        layoutManager.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 800), textContainer: textContainer)
        model.editor.attach(textView: tv, container: EditorContainerView())
        #expect(tv.string.contains("正文"))

        // 在打开的小节里点「插入到文末」：编辑器、内存与磁盘都要出现生成的参考文献，不能被旧正文覆盖。
        let plan = model.makeBibliographyPlan(for: .sections([sid]))
        let result = model.applyBibliography(plan: plan, style: .gbt7714, destination: .appendToEnd,
                                             target: BibliographyTarget(id: "unused", title: "", detail: "", kind: .newSection))
        #expect(result == sid)
        #expect(tv.string.contains("深度工作"))
        #expect(model.editor.currentMerged()?.flattened.plainText.contains("深度工作") == true)
        #expect(store.loadDoc(sectionID: sid).plainText.contains("深度工作"))
    }

    @Test func modelVerificationFillsDraftButDoesNotWriteWithoutConfirmation() async {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let json = #"{"title":"深度工作","authors":["卡尔·纽波特"],"publisher":"江西人民出版社","year":"2016","kind":"book"}"#
        model.chatProviderOverride = MockChatProvider(responses: [[json]])
        let source = SourceWork(noteIDs: ["n1"], title: "深度工作", authors: [], kind: .book)
        let result = await model.verifySourceWithModel(source)
        let draft = result.draft
        #expect(draft?.authors == ["卡尔·纽波特"])
        #expect(draft?.publisher == "江西人民出版社")
        #expect(draft?.confirmed == false)
        // 没有作者确认之前，引用仓里没有任何来源作品。
        #expect(model.citations.sources.isEmpty)
    }

    @Test func targetDetailsReportExistingContent() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let filled = RichDoc(paragraphs: [Paragraph(style: .body, text: "已有文字")])
        model.sectionDocs = ["s1": filled]
        let target = BibliographyTarget(id: "section:s1", title: "一节", detail: "", kind: .section("s1"))
        #expect(model.bibliographyTargetHasContent(target))
        let newTarget = BibliographyTarget(id: "new:section", title: "新建", detail: "", kind: .newSection)
        #expect(model.bibliographyTargetHasContent(newTarget) == false)
    }

    /// 复用手边文献测试宿主：打开真实工程与编辑器，并写入「正文」二字。
    private func makeExternalCitationHost() throws -> (TempHost, String, CompositionTextView) {
        let host = makeHost()
        let model = host.model
        let info = try WorkStore.create(in: host.root, name: "测试工程")
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let store = try ProjectStore.create(in: layout, name: "测试书稿")
        model.openWork(at: packageURL)
        model.openProject(id: store.projectID)
        let outline = try store.loadOutline()
        let sid = try #require(OutlineTree.sectionIDs(in: outline).first)
        model.sectionDocs[sid] = RichDoc(paragraphs: [Paragraph(id: "p1", runs: [TextRun(text: "正文")])])
        model.openSession(sectionIDs: [sid], selected: sid)
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: NSSize(width: 500, height: 10_000))
        layoutManager.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 800), textContainer: textContainer)
        model.editor.attach(textView: tv, container: EditorContainerView())
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        return (host, sid, tv)
    }

    @Test func externalSourceCitationNeedsNoNoteAndAppearsInBibliography() throws {
        let (host, sid, tv) = try makeExternalCitationHost()
        defer { host.cleanup() }
        let model = host.model

        let ok = model.confirmExternalCitation(
            excerpt: "媒介的形式会塑造我们思考的方式。",
            page: "42",
            title: "娱乐至死",
            authors: ["尼尔·波兹曼"],
            publisher: "中信出版社",
            year: "2015",
            isbn: "",
            doi: "",
            kind: .book,
            alsoSaveAsNote: false
        )
        #expect(ok)
        #expect(tv.string.contains("[1]"))
        #expect(model.notes.isEmpty)
        #expect(model.citations.sources.count == 1)
        let source = try #require(model.citations.sources.first)
        #expect(source.title == "娱乐至死")
        #expect(source.confirmed)
        #expect(source.noteIDs.isEmpty)
        let atom = try #require(model.citations.atoms.first)
        #expect(atom.noteID.isEmpty)
        #expect(atom.sourceID == source.id)
        #expect(atom.locator?.page == "42")

        let merged = try #require(model.editor.currentMerged())
        let cite = merged.paragraphs.flatMap { $0.paragraph.runs }.compactMap { $0.attrs?.citation }.first
        #expect(cite?.sourceID == source.id)
        #expect(cite?.noteID.isEmpty == true)
        #expect(cite?.locator?.page == "42")

        let plan = model.makeBibliographyPlan(for: .sections([sid]))
        #expect(plan.sources.map(\.title) == ["娱乐至死"])
        #expect(plan.entries.count == 1)
        #expect(plan.entries.first?.number == 1)
        let lines = model.formattedBibliography(plan: plan, style: .gbt7714)
        #expect(lines.count == 1)
        #expect(lines.first?.contains("[1] 尼尔·波兹曼. 娱乐至死") == true)

        model.openCitation(try #require(cite))
        #expect(model.externalCitationDetail?.sourceID == source.id)
        #expect(model.externalCitationDetail?.page == "42")
    }

    @Test func externalCitationSurvivesDragMoveAndCopyPaste() throws {
        let (host, sid, tv) = try makeExternalCitationHost()
        defer { host.cleanup() }
        let model = host.model
        #expect(model.confirmExternalCitation(
            excerpt: "媒介的形式会塑造我们思考的方式。",
            page: "42",
            title: "娱乐至死",
            authors: ["尼尔·波兹曼"],
            publisher: "中信出版社",
            year: "2015",
            isbn: "",
            doi: "",
            kind: .book,
            alsoSaveAsNote: false
        ))
        let sourceID = try #require(model.citations.sources.first?.id)
        let start = (tv.string as NSString).range(of: "[1]")
        #expect(start.location == 2)

        // 拖动移动编号到开头，载荷与来源仍然保留。
        tv.setSelectedRange(start)
        #expect(tv.moveSelection(toUTF16: 0))
        #expect(tv.string.hasPrefix("[1]"))
        let moved = try #require(model.editor.currentMerged())
        let movedCite = moved.paragraphs.flatMap { $0.paragraph.runs }.compactMap { $0.attrs?.citation }.first
        #expect(movedCite?.sourceID == sourceID)
        #expect(movedCite?.refID == model.citations.references.first?.id)

        // 复制该编号时，富文本片段仍带引用载荷与 sourceID。
        let copied = tv.textStorage!.attributedSubstring(from: NSRange(location: 0, length: 3))
        let segments = CompositionTextView.segments(from: copied)
        #expect(segments.count == 1)
        if case .citation(let citation) = segments.first {
            #expect(citation.sourceID == sourceID)
        } else {
            #expect(Bool(false))
        }

        // 参考文献仍能识别到这条直引。
        let plan = model.makeBibliographyPlan(for: .sections([sid]))
        #expect(plan.entries.count == 1)
        #expect(plan.sources.first?.title == "娱乐至死")
    }
}
