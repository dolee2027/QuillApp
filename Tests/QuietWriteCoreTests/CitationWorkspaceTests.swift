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

@Suite("Citation workspace")
struct CitationWorkspaceTests {

    private func marker(_ refID: String, label: String = "[0]", noteID: String = "n1", excerpt: String = "注意力是稀缺资源。") -> TextRun {
        TextRun(text: label,
                attrs: InlineAttrs(citation: CitationRef(noteID: noteID,
                                                         label: label,
                                                         excerpt: excerpt,
                                                         refID: refID)))
    }

    private func merged(_ doc: RichDoc) -> MergedDoc {
        Scrivenings.merge([("s1", doc)])
    }

    @Test("编号按阅读顺序派生，同一引用复用同号，未使用的不编号")
    func numberingFollowsReadingOrder() {
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [TextRun(text: "甲"), marker("refA")]),
            Paragraph(id: "p2", runs: [TextRun(text: "乙"), marker("refB"), TextRun(text: "丙"), marker("refA")]),
            Paragraph(id: "p3", runs: [TextRun(text: "丁"), TextRun(text: "〔《旧书》〕", attrs: InlineAttrs(citation: CitationRef(noteID: "n2", label: "〔《旧书》〕")))]),
        ])
        let numbering = CitationProjection.numbering(in: merged(doc))
        #expect(numbering.number(for: "refA") == 1)
        #expect(numbering.number(for: "refB") == 2)
        #expect(numbering.orderedReferenceIDs == ["refA", "refB"])
        #expect(numbering.number(for: "refC") == nil)
        #expect(numbering.label(for: "refB") == "[2]")
    }

    @Test("投影把新式标记改写成 [n]，保留引用载荷；重复投影不变")
    func projectionRewritesMarkerText() {
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [marker("refA"), TextRun(text: " 和 "), marker("refB")]),
        ])
        let numbering = CitationProjection.numbering(in: merged(doc))
        let projected = CitationProjection.applying(numbering, to: merged(doc))
        let runs = projected.paragraphs[0].paragraph.runs
        #expect(runs[0].text == "[1]")
        #expect(runs[0].attrs?.citation?.label == "[1]")
        #expect(runs[0].attrs?.citation?.refID == "refA")
        #expect(runs[2].text == "[2]")
        #expect(CitationProjection.applying(numbering, to: projected) == projected)
    }

    @Test("删除前面的引用后，后面的引用自动变成 [1]")
    func renumbersAfterRemoval() {
        let before = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [marker("refA"), marker("refB")]),
        ])
        let after = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [marker("refB")]),
        ])
        let numberingBefore = CitationProjection.numbering(in: merged(before))
        #expect(numberingBefore.number(for: "refB") == 2)
        let numberingAfter = CitationProjection.numbering(in: merged(after))
        #expect(numberingAfter.number(for: "refB") == 1)
        let projected = CitationProjection.applying(numberingAfter, to: merged(after))
        #expect(projected.paragraphs[0].paragraph.runs[0].text == "[1]")
    }

    @Test("多份文档连起来编号")
    func numberingAcrossDocuments() {
        let docA = RichDoc(paragraphs: [Paragraph(id: "p1", runs: [marker("refA")])])
        let docB = RichDoc(paragraphs: [Paragraph(id: "p2", runs: [marker("refB")])])
        let numbering = CitationProjection.numbering(in: [merged(docA), merged(docB)])
        #expect(numbering.number(for: "refA") == 1)
        #expect(numbering.number(for: "refB") == 2)
    }

    @Test("引用仓按文件往返读写")
    func storeRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-citations-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CitationStore(dir: dir)
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        let atom = CitationAtom(noteID: "n1", excerpt: "注意力是稀缺资源。", sectionID: "s1", createdAt: fixed)
        let reference = CitationReference(atomID: atom.id, createdAt: fixed)
        let ruleText = "## 引用\n- 只引已出版资料"
        let source = SourceWork(noteIDs: ["n1"], title: "深度工作", authors: ["Cal Newport"], year: "2016", confirmed: true, updatedAt: fixed)
        let workspace = CitationWorkspace(atoms: [atom],
                                          references: [reference],
                                          rulesText: ruleText,
                                          sources: [source],
                                          upgradedProjectIDs: ["p1"])
        try store.save(workspace)
        let loaded = store.load()
        #expect(loaded.issues.isEmpty)
        #expect(loaded.workspace == workspace)
        #expect(FileManager.default.fileExists(atPath: store.atomsURL.path))
        #expect(FileManager.default.fileExists(atPath: store.referencesURL.path))
        #expect(FileManager.default.fileExists(atPath: store.rulesURL.path))
        #expect(FileManager.default.fileExists(atPath: store.sourcesURL.path))
    }

    @Test("旧条目式引用规则读入时并成规则文本，清空后不会被重新迁移回来")
    func legacyRulesMigrateToText() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-rules-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CitationStore(dir: dir)
        let legacy = """
        {"schemaVersion":1,"rules":[{"id":"r1","text":"只引已出版资料","isEnabled":true,"createdAt":"2026-01-01T00:00:00Z"},{"id":"r2","text":"书目缺项先列待补","isEnabled":false,"createdAt":"2026-01-01T00:00:00Z"}]}
        """
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(legacy.utf8).write(to: store.rulesURL)
        let loaded = store.load()
        #expect(loaded.workspace.rulesText == "- 只引已出版资料\n- 书目缺项先列待补")
        #expect(loaded.workspace.rules.isEmpty)

        var cleared = loaded.workspace
        cleared.rulesText = ""
        try store.save(cleared)
        #expect(store.load().workspace.rulesText.isEmpty)
    }

    @Test("损坏的引用文件会另存备份并给出问题提示")
    func corruptFileIsBackedUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-citations-bad-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = CitationStore(dir: dir)
        try Data("not json".utf8).write(to: store.atomsURL)
        let loaded = store.load()
        #expect(loaded.workspace.atoms.isEmpty)
        #expect(!loaded.issues.isEmpty)
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries.contains { $0.contains("atoms.json.corrupt-") && $0.hasSuffix(".bak") })
    }

    @Test("旧式引用与写作支撑候选迁移为原子和引用，且只升级一次")
    func migrationFromLegacy() {
        let legacy = CitationRef(noteID: "n1", label: "〔《深度工作》〕", excerpt: "注意力是稀缺资源。", excerptHash: CitationExcerpt.hash("注意力是稀缺资源。"))
        let pending = CitationResolver.pending()
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", runs: [
                TextRun(text: "正文"),
                TextRun(text: legacy.label, attrs: InlineAttrs(citation: legacy)),
                TextRun(text: pending.label, attrs: InlineAttrs(citation: pending)),
            ]),
        ])
        var docs = ["s1": doc]
        var workspace = CitationWorkspace()
        var support = WritingSupportFile()
        support.candidates = [SupportCandidate(noteID: "n2",
                                               excerpt: "另一段候选摘录。",
                                               sectionID: "s1")]
        let changed = CitationMigration.migrateProject(support: support,
                                                       docs: &docs,
                                                       sectionIDs: ["s1"],
                                                       projectID: "proj-1",
                                                       workspace: &workspace)
        #expect(changed == ["s1"])
        #expect(workspace.atoms.count == 2)
        #expect(workspace.references.count == 1)
        #expect(workspace.upgradedProjectIDs == ["proj-1"])
        let runs = docs["s1"]!.paragraphs[0].runs
        let refID = runs[1].attrs?.citation?.refID
        #expect(refID != nil)
        #expect(workspace.references.first?.id == refID)
        #expect(runs[2].attrs?.citation?.isPending == true)
        #expect(runs[2].attrs?.citation?.refID == nil)

        let numbering = CitationProjection.numbering(in: merged(docs["s1"]!))
        #expect(numbering.number(for: refID ?? "") == 1)

        let again = CitationMigration.migrateProject(support: support,
                                                     docs: &docs,
                                                     sectionIDs: ["s1"],
                                                     projectID: "proj-1",
                                                     workspace: &workspace)
        #expect(again.isEmpty)
        #expect(workspace.atoms.count == 2)
        #expect(workspace.references.count == 1)
    }

    @Test("引用同一原子复用同一条引用")
    func atomAndReferenceReuse() {
        var workspace = CitationWorkspace()
        let atom = CitationAtom(noteID: "n1", excerpt: "同一段原文。")
        workspace.atoms.append(atom)
        workspace.references.append(CitationReference(atomID: atom.id))
        #expect(workspace.atom(forNoteID: "n1", excerpt: "同一段原文。")?.id == atom.id)
        #expect(workspace.reference(forAtomID: atom.id)?.id == workspace.references.first?.id)
        #expect(workspace.references(forAtomID: atom.id).count == 1)
    }
}
