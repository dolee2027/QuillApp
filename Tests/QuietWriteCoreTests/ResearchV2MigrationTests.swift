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

/// v2 迁移与增量快照回归：用真实 v1 工程包夹具验证「整包备份、幂等、残缺资料（只有 .md / 只有 .qwdoc.json）都能归位」。
@Suite("Research v2 Migration")
struct ResearchV2MigrationTests {
    private func tempRoot() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-v2-migrate-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 把 `Fixtures/V1WorkPackage` 复制到临时目录，返回工程包 URL（测试绝不改动夹具本身）。
    private func copyFixture(into root: URL) throws -> URL {
        let base = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/V1WorkPackage", isDirectory: true)
        let pkg = root.appendingPathComponent("夹具工程.qwproj", isDirectory: true)
        try FileManager.default.copyItem(at: base, to: pkg)
        return pkg
    }

    private func allFiles(under dir: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                result.append(url)
            }
        }
        return result
    }

    @Test func v1FixtureMigratesLosslesslyBacksUpAndIsIdempotent() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pkg = try copyFixture(into: root)
        let layout = LibraryLayout(workPackage: pkg)
        let store = ResearchStore(layout: layout)

        let libraries = try store.loadProjects()
        #expect(libraries.count == 1)
        let library = try #require(libraries.first)
        #expect(library.id == "res_fixture")
        #expect(library.name == "示例资料库")
        #expect(library.schemaVersion == FormatVersion.current)
        // research.json 的裸浮点数日期被正确读入，并以 ISO8601 写回。
        #expect(abs(library.createdAt.timeIntervalSince1970 - 820155370.376429) < 1)

        let libDir = layout.researchProjectDir(library.id)
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("outline.json").path))
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("sections", isDirectory: true).path))
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("assets/cover.png").path))
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("research.json").path))

        // 旧架构的 .md / 旁置 .qwdoc.json / 真实文件夹都已迁走，只剩 v2 骨架。
        let remaining = allFiles(under: libDir).map { $0.path.replacingOccurrences(of: libDir.path + "/", with: "") }
        #expect(remaining.contains { $0.hasSuffix(".md") } == false)
        #expect(remaining.contains { $0.hasSuffix(".qwdoc.json") } == false || remaining.filter { $0.hasPrefix("sections/") && $0.hasSuffix(".qwdoc.json") }.count == 5)
        #expect(remaining.filter { $0.hasPrefix("sections/") && $0.hasSuffix(".qwdoc.json") }.count == 5)

        // 旧资料库整库备份到隐藏迁移目录（.md 原样保留，含孤儿与跨文件夹的半套文件）。
        let migrations = layout.hiddenDir.appendingPathComponent("migrations", isDirectory: true)
        let backupRoots = try FileManager.default.contentsOfDirectory(at: migrations, includingPropertiesForKeys: nil)
        #expect(backupRoots.count == 1)
        let backupLib = backupRoots[0].appendingPathComponent("示例资料库")
        #expect(FileManager.default.fileExists(atPath: backupLib.appendingPathComponent("读书笔记/note_paired.md").path))
        #expect(FileManager.default.fileExists(atPath: backupLib.appendingPathComponent("读书笔记/note_split.md").path))
        #expect(FileManager.default.fileExists(atPath: backupLib.appendingPathComponent("收录/note_split.qwdoc.json").path))
        #expect(FileManager.default.fileExists(atPath: backupLib.appendingPathComponent("note_root_doc.qwdoc.json").path))

        // 全部 5 条资料都可见且归位：成对、只有 .md、只有 .qwdoc.json（含嵌套/根目录）、跨文件夹配对。
        let notes = try store.loadAll()
        #expect(notes.count == 5)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })

        let paired = try #require(byID["note_paired"])
        #expect(paired.title == "深度工作")
        #expect(paired.folder == "读书笔记")
        #expect(paired.bodyText == "配对正文（富文本）")

        let onlyMD = try #require(byID["note_only_md"])
        #expect(onlyMD.title == "只有 md 的资料")
        #expect(onlyMD.folder == "读书笔记")
        #expect(onlyMD.bodyText == "md 正文")

        let split = try #require(byID["note_split"])
        #expect(split.title == "跨文件夹配对")
        #expect(split.folder == "读书笔记")
        #expect(split.bodyText == "收录正文")

        let nested = try #require(byID["note_nested"])
        #expect(nested.title == "嵌套资料标题")
        #expect(nested.folder == "读书笔记/2026年")
        #expect(nested.bodyText == "嵌套资料标题\n第二段")

        let rootDoc = try #require(byID["note_root_doc"])
        #expect(rootDoc.title == "根目录正文")
        #expect(rootDoc.folder == "")
        #expect(rootDoc.bodyText == "根目录正文")

        // 文件夹（含空文件夹）与默认文件夹都在结构树里，且磁盘上没有真实文件夹。
        let folders = store.folders(inProject: library.id)
        #expect(folders.contains("读书笔记"))
        #expect(folders.contains("日常笔记"))
        #expect(folders.contains("收录"))
        #expect(folders.contains("空文件夹"))
        #expect(folders.contains("读书笔记/2026年"))
        #expect(!FileManager.default.fileExists(atPath: libDir.appendingPathComponent("读书笔记", isDirectory: true).path))

        // 真源文件：schemaVersion 2 = { title, doc }。
        let sectionURL = libDir.appendingPathComponent("sections/note_paired.qwdoc.json")
        let wrapper = try JSONCoding.read(ResearchDocumentFile.self, from: sectionURL)
        #expect(wrapper.schemaVersion == FormatVersion.current)
        #expect(wrapper.title == "深度工作")
        #expect(wrapper.doc.plainText == "配对正文（富文本）")

        // 幂等：再次打开不重复迁移、不重复备份、内容不变。
        let outlineDataBefore = try Data(contentsOf: libDir.appendingPathComponent("outline.json"))
        let again = ResearchStore(layout: layout)
        let librariesAgain = try again.loadProjects()
        #expect(librariesAgain.count == 1)
        #expect(try again.loadAll().count == 5)
        let migrationsAfter = try FileManager.default.contentsOfDirectory(at: migrations, includingPropertiesForKeys: nil)
        #expect(migrationsAfter.count == 1)
        #expect(try Data(contentsOf: libDir.appendingPathComponent("outline.json")) == outlineDataBefore)
    }

    @Test func incrementalSnapshotsDeduplicateUnchangedDocs() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = try ProjectStore.create(in: layout, name: "快照去重")
        let outline = try store.loadOutline()
        let sectionID = try #require(OutlineTree.sectionIDs(in: outline).first)
        let v1 = RichDoc.fromPlainText("第一版正文")
        let v2 = RichDoc.fromPlainText("第二版正文")
        try store.saveDoc(v1, sectionID: sectionID)

        let objectsDir = store.snapshotsDir.appendingPathComponent("objects", isDirectory: true)
        func objectCount() -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: objectsDir.path)) ?? []).count
        }

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let firstID = try store.makeSnapshot(outline: outline, date: base)
        #expect(objectCount() == 1)

        // 正文没变：第二份快照不新增内容对象，也不复制 sections/。
        let secondID = try store.makeSnapshot(outline: outline, date: base.addingTimeInterval(1))
        #expect(objectCount() == 1)
        let secondDir = store.snapshotsDir.appendingPathComponent(secondID, isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: secondDir.appendingPathComponent("sections").path))
        let manifest = try JSONCoding.read(SnapshotManifest.self, from: secondDir.appendingPathComponent("manifest.json"))
        #expect(manifest.docs.map { $0.sectionID } == [sectionID])

        // 正文变化：只新增变化后的内容对象。
        try store.saveDoc(v2, sectionID: sectionID)
        let thirdID = try store.makeSnapshot(outline: outline, date: base.addingTimeInterval(2))
        #expect(objectCount() == 2)
        _ = thirdID
        #expect(store.listSnapshots().count == 3)

        // 恢复最早快照：取回第一版正文（即使当前已是第二版、中间快照与它共用对象）。
        try store.restoreSnapshot(id: firstID)
        #expect(store.loadDoc(sectionID: sectionID).plainText == "第一版正文")
        // 恢复前自动拍的安全快照保留第二版。
        let list = store.listSnapshots()
        #expect(list.count == 4)
        _ = secondID

        // 清理旧快照时，仍被保留快照引用的内容对象不会被误删。
        try store.deleteSnapshot(id: list[0].id)
        #expect(store.listSnapshots().count == 3)
    }

    @Test func legacyV1TrashItemRestoresIntoV2() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pkg = try copyFixture(into: root)
        let layout = LibraryLayout(workPackage: pkg)
        let store = ResearchStore(layout: layout)
        _ = try store.loadProjects()

        // 手工造一条旧版 `资料/.trash` 记录（只含 .md 与 .qwdoc.json）。
        let itemID = "20261228-000000-000-note_old_trash"
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)
        let oldDoc = RichDoc.fromPlainText("旧回收站正文")
        try JSONCoding.write(oldDoc, to: filesDir.appendingPathComponent("0-note_old_trash.qwdoc.json"))
        try Note(id: "note_old_trash", title: "旧回收站资料", body: "旧回收站正文")
            .toMarkdown()
            .write(to: filesDir.appendingPathComponent("1-note_old_trash.md"), atomically: true, encoding: .utf8)
        let manifest: [String: Any] = [
            "noteID": "note_old_trash",
            "title": "旧回收站资料",
            "deletedAt": "2026-12-28T02:35:29Z",
            "entries": [
                ["storedName": "0-note_old_trash.qwdoc.json", "originalRelativePath": "res_fixture/收录/note_old_trash.qwdoc.json"],
                ["storedName": "1-note_old_trash.md", "originalRelativePath": "res_fixture/收录/note_old_trash.md"],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest)
        try data.write(to: itemDir.appendingPathComponent("manifest.json"))

        let items = store.trashItems()
        #expect(items.contains(where: { $0.id == itemID && $0.kind == .note }))

        let restored = try #require(try store.restoreFromTrash(itemID: itemID))
        #expect(restored.id == "note_old_trash")
        #expect(restored.title == "旧回收站资料")
        #expect(restored.folder == "收录")
        #expect(restored.bodyText == "旧回收站正文")
        #expect(store.trashItems().contains(where: { $0.id == itemID }) == false)
    }
}
