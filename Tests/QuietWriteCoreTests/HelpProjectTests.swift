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

@Suite("Help project v2")
struct HelpProjectTests {

    private func makeLibrary() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qw-help-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: LibraryLayout.hiddenLibraryDir(root), withIntermediateDirectories: true)
        return root
    }

    @Test("帮助工程包含 6 节正文、10 处以上新式引用与完整引用仓数据")
    func blueprintCounts() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let project = ProjectStore(layout: layout, projectID: HelpProject.projectID)
        let outline = try project.loadOutline()
        let sectionIDs = OutlineTree.sectionIDs(in: outline)
        #expect(sectionIDs.count == 6)

        var markerCount = 0
        var pendingCount = 0
        for sid in sectionIDs {
            let doc = try project.loadDoc(sectionID: sid)
            for paragraph in doc.paragraphs {
                for run in paragraph.runs {
                    guard let cite = run.attrs?.citation else { continue }
                    if cite.pending == true {
                        pendingCount += 1
                    } else if !(cite.refID ?? "").isEmpty {
                        markerCount += 1
                    }
                }
            }
        }
        #expect(markerCount >= 10)
        #expect(pendingCount == 1)

        let loaded = CitationStore(layout: layout).load()
        #expect(loaded.issues.isEmpty)
        let workspace = loaded.workspace
        #expect(workspace.atoms.count >= 15)
        #expect(workspace.references.count >= 15)
        #expect(workspace.rules.isEmpty)
        #expect(workspace.rulesText.contains("## 引用"))
        #expect(workspace.rulesText.contains("不编造"))
        #expect(workspace.sources.count == 5)

        // 每个新式引用的 refID 都能在引用仓找到对应引用与原子。
        let refIDs = Set(workspace.references.map(\.id))
        let atomIDs = Set(workspace.atoms.map(\.id))
        for ref in workspace.references {
            #expect(atomIDs.contains(ref.atomID))
        }
        #expect(refIDs.count == workspace.references.count)

        // 至少两条未使用的候选原子。
        var used = Set<String>()
        for sid in sectionIDs {
            let doc = try project.loadDoc(sectionID: sid)
            for paragraph in doc.paragraphs {
                for run in paragraph.runs {
                    if let refID = run.attrs?.citation?.refID { used.insert(refID) }
                }
            }
        }
        let usedAtomIDs = Set(workspace.references.filter { used.contains($0.id) }.map(\.atomID))
        let candidates = workspace.atoms.filter { !usedAtomIDs.contains($0.id) }
        #expect(candidates.count == 2)
        #expect(candidates.allSatisfy { $0.sectionID != nil })

        // 版本标记写入工程包。
        let markerURL = layout.hiddenDir.appendingPathComponent("help-content.json")
        #expect(FileManager.default.fileExists(atPath: markerURL.path))
        #expect(HelpProject.installedVersion(in: root) == HelpProject.contentVersion)
        #expect(!HelpProject.needsUpgrade(in: root))
    }

    @Test("项目正文保持 17 处编号引用、15 个唯一引用与 1 处待补，且全部能在资料里定位")
    func projectCitationCountsAndResolution() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let project = ProjectStore(layout: layout, projectID: HelpProject.projectID)
        let outline = try project.loadOutline()
        let notes = try ResearchStore(layout: layout).loadAll()
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let workspace = CitationStore(layout: layout).load().workspace
        let atomByRef = Dictionary(uniqueKeysWithValues: workspace.references.compactMap { ref in
            workspace.atom(id: ref.atomID).map { (ref.id, $0) }
        })

        var numberedMarkers = 0
        var pendingMarkers = 0
        var uniqueRefs = Set<String>()
        for sid in OutlineTree.sectionIDs(in: outline) {
            let doc = project.loadDoc(sectionID: sid)
            for paragraph in doc.paragraphs {
                let paragraphText = paragraph.runs.map(\.text).joined()
                for run in paragraph.runs {
                    guard let citation = run.attrs?.citation else { continue }
                    if citation.isPending {
                        pendingMarkers += 1
                        continue
                    }
                    if let refID = citation.refID, !refID.isEmpty {
                        numberedMarkers += 1
                        uniqueRefs.insert(refID)
                        // 正常写作：正文先出现被引用的原句，编号紧跟其后。
                        let atom = try #require(atomByRef[refID])
                        #expect(paragraphText.contains(atom.excerpt))
                    }
                    let note = try #require(notesByID[citation.noteID])
                    #expect(CitationResolver.resolve(citation, note: note).status == .located)
                }
            }
        }
        #expect(numberedMarkers == 17)
        #expect(uniqueRefs.count == 15)
        #expect(pendingMarkers == 1)
    }

    @Test("帮助工程里每条引用摘录都真实存在于对应资料，且资料之间也有互相引用")
    func notesCoverCitations() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let notes = try ResearchStore(layout: layout).loadAll()
        #expect(notes.count == 6)
        #expect(notes.allSatisfy { ($0.doc?.paragraphs.count ?? 0) >= 3 })
        let plainByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.doc?.plainText ?? $0.bodyText) })
        let workspace = CitationStore(layout: layout).load().workspace
        var missingExcerpts: [String] = []
        for atom in workspace.atoms {
            guard let plain = plainByID[atom.noteID] else { continue }
            if !plain.contains(atom.excerpt) { missingExcerpts.append(atom.excerpt) }
        }
        #expect(missingExcerpts.isEmpty)

        // 资料笔记内部也有编号引用，且每个编号都指向真实存在的原子与资料原文。
        let refs = Dictionary(uniqueKeysWithValues: workspace.references.map { ($0.id, $0) })
        let atoms = Dictionary(uniqueKeysWithValues: workspace.atoms.map { ($0.id, $0) })
        var noteCitationCount = 0
        for note in notes {
            guard let doc = note.doc else { continue }
            for paragraph in doc.paragraphs {
                for run in paragraph.runs {
                    guard let citation = run.attrs?.citation, let refID = citation.refID else { continue }
                    noteCitationCount += 1
                    let ref = try #require(refs[refID])
                    let atom = try #require(atoms[ref.atomID])
                    #expect(plainByID[atom.noteID]?.contains(atom.excerpt) == true)
                    #expect(run.text == citation.label)
                }
            }
        }
        #expect(noteCitationCount >= 4)
        // 至少两条资料本身带有引用标记（资料之间互相引用）。
        let notesWithCitations = notes.filter { note in
            note.doc?.paragraphs.contains { paragraph in
                paragraph.runs.contains { $0.attrs?.citation != nil }
            } ?? false
        }
        #expect(notesWithCitations.count >= 2)
    }

    @Test("旧版本帮助工程打开时直接升级为最新版，不重复添加")
    func upgradeReplacesOldVersion() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let markerURL = layout.hiddenDir.appendingPathComponent("help-content.json")
        // 模拟旧版本标记（例如 1），再写一条旧的候选原子与旧遗留资料，升级后应被清理。
        let research = ResearchStore(layout: layout)
        _ = try research.save(Note(id: "note_stale_fake", title: "旧版遗留资料", project: HelpProject.researchProjectID, folder: "", body: "旧"))
        try Data("{\"version\":1}".utf8).write(to: markerURL)
        var old = CitationStore(layout: layout).load().workspace
        old.atoms.append(CitationAtom(id: "atom_old_leftover", noteID: "x", excerpt: "旧版本残留"))
        try CitationStore(layout: layout).save(old)
        #expect(HelpProject.needsUpgrade(in: root))

        let upgraded = try HelpProject.installIfNeeded(in: root)
        #expect(upgraded.id == info.id)
        #expect(HelpProject.installedVersion(in: root) == HelpProject.contentVersion)
        #expect(!HelpProject.needsUpgrade(in: root))
        let workspace = CitationStore(layout: layout).load().workspace
        #expect(!workspace.atoms.contains { $0.id == "atom_old_leftover" })
        #expect(workspace.rules.isEmpty)
        #expect(workspace.rulesText.contains("## 通用"))
        #expect(!((try? research.loadAll()) ?? []).contains { $0.id == "note_stale_fake" })

        // 再次调用不改变任何东西。
        let before = workspace
        _ = try HelpProject.installIfNeeded(in: root)
        #expect(CitationStore(layout: layout).load().workspace == before)
    }

    @Test("旧版 v3 帮助正文被清空后，再次打开会重建并恢复实际引用")
    func upgradeRepairsEmptiedHelp() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let project = ProjectStore(layout: layout, projectID: HelpProject.projectID)
        try project.saveDoc(RichDoc(paragraphs: [Paragraph(style: .body, text: "")]), sectionID: "help_cite")
        try project.saveDoc(RichDoc(paragraphs: [Paragraph(style: .body, text: "")]), sectionID: "help_pending")
        try Data("{\"version\":3}".utf8).write(to: layout.hiddenDir.appendingPathComponent("help-content.json"))

        #expect(HelpProject.needsUpgrade(in: root))
        _ = try HelpProject.installIfNeeded(in: root)
        #expect(!HelpProject.needsUpgrade(in: root))
        #expect(HelpProject.installedVersion(in: root) == HelpProject.contentVersion)

        let outline = try project.loadOutline()
        var numbered = 0
        for sid in OutlineTree.sectionIDs(in: outline) {
            let doc = try project.loadDoc(sectionID: sid)
            for paragraph in doc.paragraphs {
                for run in paragraph.runs where !(run.attrs?.citation?.refID ?? "").isEmpty {
                    numbered += 1
                }
            }
        }
        #expect(numbered >= 4)
        #expect(!project.loadDoc(sectionID: "help_cite").plainText.isEmpty)
    }

    @Test("帮助资料可被检索与相关查询命中")
    func helpNotesAreSearchable() async throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let info = try HelpProject.installIfNeeded(in: root)
        let packageURL = try #require(info.packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        let notes = try ResearchStore(layout: layout).loadAll()
        let service = try IndexService(indexURL: layout.indexURL)
        _ = try await service.rebuild(notes: notes, embedder: nil) { _, _ in }
        let hits = try HybridSearch.search(index: service.index, query: "相关查询 命中句 前后文", queryEmbedding: nil, limit: 5)
        #expect(!hits.isEmpty)
        #expect(hits.contains { $0.noteID == HelpProject.noteAttention })
    }
}
