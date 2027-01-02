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

/// 一个工程只有唯一一个资料库：非空资料库不能被导入替换；旧的多资料项目会合并为唯一资料库。
@Suite("Research Library Import")
struct ResearchImportTests {
    private func tempRoot() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-research-import-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeSource(root: URL) throws -> Source {
        let work = try WorkStore.create(in: root, name: "来源工程")
        let package = try #require(work.packageURL)
        let layout = LibraryLayout(workPackage: package)
        let store = ResearchStore(layout: layout)
        let library = try store.loadLibrary()
        let note = Note(title: "来源书", project: library.id, folder: "读书笔记",
                        body: "摘录正文")
        _ = try store.save(note)
        let doc = RichDoc.fromPlainText("跨工程复制后应原样保留的正文")
        try store.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
        return Source(package: package, store: store, library: library, note: note, doc: doc)
    }

    private struct Source {
        let package: URL
        let store: ResearchStore
        let library: ResearchProjectInfo
        let note: Note
        let doc: RichDoc
    }

    @Test func listingResearchLibraryIsReadOnly() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let work = try WorkStore.create(in: root, name: "空工程")
        let package = try #require(work.packageURL)

        // 只读列举：没有资料库时返回 nil，也不创建目录或写入文件。
        #expect(WorkStore.researchLibrary(inPackage: package) == nil)
        let layout = LibraryLayout(workPackage: package)
        let entries = try FileManager.default.contentsOfDirectory(at: layout.researchDir, includingPropertiesForKeys: nil)
        #expect(entries.isEmpty)
    }

    @Test func newWorkCopiesWholeLibrary() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)

        // 只读列举：来源工程只有一个资料库。
        let listed = WorkStore.researchLibrary(inPackage: source.package)
        #expect(listed?.id == source.library.id)
        #expect(listed?.name == source.library.name)

        // 新建工程时整个资料库原样复制，且只有一个资料库。
        let target = try WorkStore.create(in: root, name: "目标工程", copyResearchFrom: source.package)
        let targetLayout = LibraryLayout(workPackage: try #require(target.packageURL))
        #expect(targetLayout.researchProjectDirs().count == 1)
        let targetResearch = ResearchStore(layout: targetLayout)
        let library = try targetResearch.loadLibrary()
        #expect(library.id == source.library.id)
        let copied = try #require(targetResearch.load(id: source.note.id))
        #expect(copied.id == source.note.id)
        #expect(copied.folder == "读书笔记")
        #expect(copied.title == "来源书")
        #expect(copied.bodyText == source.doc.plainText)
        let copiedDoc = try #require(targetResearch.loadRichDoc(id: source.note.id,
                                                                project: source.library.id,
                                                                folder: "读书笔记"))
        #expect(copiedDoc.plainText == source.doc.plainText)
    }

    @Test func importKeepsIDsAndContentAndStaysIndependent() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)

        let target = try WorkStore.create(in: root, name: "目标工程")
        let targetLayout = LibraryLayout(workPackage: try #require(target.packageURL))
        // 模拟打开工程：默认空资料库已创建。也可以导入。
        _ = try ResearchStore(layout: targetLayout).loadLibrary()

        let report = try WorkStore.importResearchLibrary(from: source.package, into: targetLayout)
        #expect(report.libraryName == source.library.name)
        #expect(targetLayout.researchProjectDirs().count == 1)

        let targetResearch = ResearchStore(layout: targetLayout)
        let library = try targetResearch.loadLibrary()
        #expect(library.id == source.library.id)

        // 原样保留：资料 id、文件夹层级、标签、正文与富文本真源。
        let copied = try #require(targetResearch.load(id: source.note.id))
        #expect(copied.id == source.note.id)
        #expect(copied.folder == "读书笔记")
        #expect(copied.title == "来源书")
        #expect(copied.bodyText == source.doc.plainText)
        let copiedDoc = try #require(targetResearch.loadRichDoc(id: source.note.id,
                                                                project: source.library.id,
                                                                folder: "读书笔记"))
        #expect(copiedDoc.plainText == source.doc.plainText)

        // 已有资料的工程不能再导入另一个资料库。
        #expect(throws: ResearchImportError.self) {
            _ = try WorkStore.importResearchLibrary(from: source.package, into: targetLayout)
        }
        #expect(targetLayout.researchProjectDirs().count == 1)

        // 两边独立演化：改来源不影响目标。
        var edited = source.note
        edited.doc = RichDoc.fromPlainText("来源工程改动后的正文")
        _ = try source.store.save(edited)
        #expect(source.store.load(id: source.note.id)?.bodyText == "来源工程改动后的正文")
        #expect(targetResearch.load(id: source.note.id)?.bodyText == source.doc.plainText)

        // 删目标里的资料，来源不受影响。
        try targetResearch.delete(id: source.note.id)
        #expect(targetResearch.load(id: source.note.id) == nil)
        #expect(source.store.load(id: source.note.id) != nil)
    }

    @Test func importRejectedWhenTargetLibraryHasContent() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)

        let target = try WorkStore.create(in: root, name: "已有资料的工程")
        let targetLayout = LibraryLayout(workPackage: try #require(target.packageURL))
        let targetResearch = ResearchStore(layout: targetLayout)
        let targetLibrary = try targetResearch.loadLibrary()
        let own = Note(title: "自己的资料", project: targetLibrary.id, folder: "日常笔记", body: "已有内容")
        _ = try targetResearch.save(own)

        #expect(throws: ResearchImportError.self) {
            _ = try WorkStore.importResearchLibrary(from: source.package, into: targetLayout)
        }
        #expect(targetResearch.load(id: own.id)?.bodyText == "已有内容")
        #expect(targetResearch.load(id: source.note.id) == nil)
        #expect(targetLayout.researchProjectDirs().count == 1)
    }

    @Test func mergeImportMountsSourceUnderFolderAndKeepsOwnContent() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)

        let target = try WorkStore.create(in: root, name: "已有资料的工程")
        let targetLayout = LibraryLayout(workPackage: try #require(target.packageURL))
        let targetResearch = ResearchStore(layout: targetLayout)
        let targetLibrary = try targetResearch.loadLibrary()
        let own = Note(title: "自己的资料", project: targetLibrary.id, folder: "日常笔记", body: "已有内容")
        _ = try targetResearch.save(own)
        #expect(WorkStore.researchLibraryHasContent(in: targetLayout))

        // 合并导入：外来资料库整体挂到「外脑」下，自己的内容原样保留。
        let mount = try targetResearch.importAndMerge(from: source.package, mountFolderName: "外脑")
        #expect(mount == "外脑")
        #expect(targetResearch.load(id: own.id)?.bodyText == "已有内容")
        let merged = try #require(targetResearch.load(id: source.note.id))
        #expect(merged.folder == "外脑/读书笔记")
        #expect(merged.title == "来源书")
        #expect(merged.bodyText == source.doc.plainText)
        #expect(targetLayout.researchProjectDirs().count == 1)

        // 幂等：重复导入同一个包，同 id 保留当前工程那份，不产生重复资料。
        _ = try targetResearch.importAndMerge(from: source.package, mountFolderName: "外脑")
        let reloaded = try targetResearch.loadAll()
        #expect(reloaded.filter { $0.id == source.note.id }.count == 1)
        #expect(reloaded.contains(where: { $0.id == own.id }))
    }

    @Test func mergeImportTidiesImportedContentByDefaultAndCanOptOut() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(root: root)
        let dirty = "作者：格伦.阿诺德 2016 年9 月6 日1. 序言：? 做企业分析师。（企业视角）? 做功课。2. 投资原则：? 克制感情。"
        try source.store.saveRichDoc(RichDoc.fromPlainText(dirty), id: source.note.id,
                                     project: source.library.id, folder: source.note.folder)

        let target = try WorkStore.create(in: root, name: "整理导入测试")
        let layout = LibraryLayout(workPackage: try #require(target.packageURL))
        let store = ResearchStore(layout: layout)
        let own = Note(title: "原有资料", project: try store.loadLibrary().id,
                       folder: "私人", body: " 保留  原样  ")
        _ = try store.save(own)

        _ = try store.importAndMerge(from: source.package, mountFolderName: "外脑")
        let imported = try #require(store.loadRichDoc(id: source.note.id))
        #expect(!imported.plainText.contains("? "))
        #expect(imported.paragraphs.count == 2)
        #expect(store.load(id: own.id)?.bodyText == "保留  原样")

        let optOut = try WorkStore.create(in: root, name: "不整理测试")
        let optOutLayout = LibraryLayout(workPackage: try #require(optOut.packageURL))
        let optOutStore = ResearchStore(layout: optOutLayout)
        _ = try optOutStore.save(Note(title: "占位", project: try optOutStore.loadLibrary().id,
                                      folder: "", body: "占位"))
        _ = try optOutStore.importAndMerge(from: source.package, mountFolderName: "外脑",
                                           tidyContent: false)
        let untouched = try #require(optOutStore.loadRichDoc(id: source.note.id))
        #expect(untouched.plainText == dirty)
    }

    @Test func consolidatesMultipleLibrariesIntoOneAndBacksUpExtras() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let work = try WorkStore.create(in: root, name: "多资料库工程")
        let package = try #require(work.packageURL)
        let layout = LibraryLayout(workPackage: package)
        let primary = try ResearchStore(layout: layout).loadLibrary()

        // 主资料库里有一条资料（v2：outline + sections）。
        let shared = Note(title: "共享书", project: primary.id, folder: "读书笔记", body: "主线正文")
        let store = ResearchStore(layout: layout)
        _ = try store.save(shared)

        // 手工造出旧机制留下的第二个资料项目：同 id 的 .qwdoc.json 与另一条资料。
        let extraDir = layout.researchDir.appendingPathComponent("写作示例资料", isDirectory: true)
        let extraFolder = extraDir.appendingPathComponent("读书笔记", isDirectory: true)
        try FileManager.default.createDirectory(at: extraFolder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let extraInfo = ResearchProjectInfo(id: "res_sample", name: "写作示例资料")
        try encoder.encode(extraInfo).write(to: extraDir.appendingPathComponent("research.json"))
        try JSONCoding.write(RichDoc.fromPlainText("共享书正文"), to: extraFolder.appendingPathComponent("\(shared.id).qwdoc.json"))
        let extraNote = Note(id: "note_sample_extra", title: "示例资料", project: "res_sample", folder: "",
                             body: "示例正文")
        try extraNote.toMarkdown().write(to: extraFolder.appendingPathComponent("\(extraNote.id).md"),
                                         atomically: true, encoding: .utf8)
        // 旧机制可能把导入的图片写进第二个资料库的 .assets，而正文留在主资料库。
        let extraAssets = extraDir.appendingPathComponent(".assets", isDirectory: true)
        try FileManager.default.createDirectory(at: extraAssets, withIntermediateDirectories: true)
        let orphanImage = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try orphanImage.write(to: extraAssets.appendingPathComponent("img_orphan.png"))

        // 读取时自动合并为唯一资料库。
        let libraries = try ResearchStore(layout: layout).loadProjects()
        #expect(libraries.count == 1)
        #expect(libraries.first?.id == primary.id)
        #expect(layout.researchProjectDirs().count == 1)

        // 多余的旧资料库迁移为 v2 后合并进唯一资料库：另一条资料也搬进来了，同 id 资料保留主资料库那份。
        let primaryDir = layout.researchProjectDir(primary.id)
        #expect(FileManager.default.fileExists(atPath: primaryDir.appendingPathComponent("outline.json").path))
        #expect(FileManager.default.fileExists(atPath: primaryDir.appendingPathComponent("sections/\(shared.id).qwdoc.json").path))
        #expect(!FileManager.default.fileExists(atPath: primaryDir.appendingPathComponent("读书笔记").path))
        let reloaded = try ResearchStore(layout: layout).loadAll()
        #expect(reloaded.contains(where: { $0.id == extraNote.id }))
        #expect(reloaded.contains(where: { $0.id == shared.id }))
        #expect(reloaded.first(where: { $0.id == shared.id })?.bodyText == "主线正文")
        #expect(reloaded.first(where: { $0.id == extraNote.id })?.folder == "读书笔记")
        #expect(FileManager.default.fileExists(atPath: primaryDir.appendingPathComponent("assets/img_orphan.png").path))

        // 多余目录进入隐藏备份，没有丢数据。
        let migrations = layout.hiddenDir.appendingPathComponent("migrations", isDirectory: true)
        let backupRoots = try FileManager.default.contentsOfDirectory(at: migrations, includingPropertiesForKeys: nil)
        #expect(backupRoots.count == 1)
        let backupDir = backupRoots[0].appendingPathComponent("写作示例资料")
        #expect(FileManager.default.fileExists(atPath: backupDir.appendingPathComponent("research.json").path))

        // 幂等：再次读取仍只有一个资料库。
        #expect(try ResearchStore(layout: layout).loadProjects().count == 1)
    }
}
