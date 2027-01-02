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

/// 导入外部 Markdown 文件夹：目录结构映射、混合图片写法解析、frontmatter 与幂等、缺失图报告。
@Suite("Markdown Folder Import")
struct MarkdownFolderImportTests {
    /// 1×1 的最小合法 PNG。
    private static let pngBytes = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ])

    private func tempRoot(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-md-folder-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeTarget(root: URL) throws -> (store: ResearchStore, layout: LibraryLayout, library: ResearchProjectInfo) {
        let work = try WorkStore.create(in: root, name: "目标工程")
        let layout = LibraryLayout(workPackage: try #require(work.packageURL))
        let store = ResearchStore(layout: layout)
        let library = try store.loadLibrary()
        return (store, layout, library)
    }

    @Test func folderStructureMapsToOutlineTree() throws {
        let root = tempRoot("structure")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, layout, _) = try makeTarget(root: root)

        let folder = root.appendingPathComponent("导入源", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("2015/读书笔记"),
                                                withIntermediateDirectories: true)
        try "# 总览\n\n根级笔记正文".write(to: folder.appendingPathComponent("总览.md"),
                                          atomically: true, encoding: .utf8)
        try """
        ---
        id: "note_fm_001"
        title: "概率论笔记"
        created: "2015-06-01T08:00:00Z"
        ---

        ## 第一节

        正文内容。
        """.write(to: folder.appendingPathComponent("2015/读书笔记/概率论.md"),
                  atomically: true, encoding: .utf8)

        let report = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")

        #expect(report.imported == 2)
        #expect(report.skippedExisting == 0)

        let fm = try #require(store.load(id: "note_fm_001"))
        #expect(fm.folder == "外脑/2015/读书笔记")
        #expect(fm.title == "概率论笔记")
        #expect(fm.bodyText.contains("正文内容"))

        // 根级文件：无 frontmatter → 文件名做标题；有 H1 → H1 做标题
        let all = try store.loadAll()
        let rootNote = try #require(all.first { $0.folder == "外脑" })
        #expect(rootNote.title == "总览")
        #expect(rootNote.bodyText.contains("根级笔记正文"))
        #expect(all.count == 2)
    }

    @Test func imageReferencesResolveAcrossMixedStyles() throws {
        let root = tempRoot("images")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, layout, _) = try makeTarget(root: root)

        let folder = root.appendingPathComponent("导入源", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("images"),
                                                withIntermediateDirectories: true)
        try Self.pngBytes.write(to: folder.appendingPathComponent("images/a.png"))
        try Self.pngBytes.write(to: folder.appendingPathComponent("b.png"))
        try Self.pngBytes.write(to: folder.appendingPathComponent("images/c.png"))
        try Self.pngBytes.write(to: folder.appendingPathComponent("a b.png"))

        // 同一文件混用四种写法：标准相对、Obsidian wiki（不带扩展名）、百分号编码、反斜杠
        let md = """
        混合图片写法测试

        ![A](images/a.png)

        ![[b]]

        ![编码](a%20b.png)

        ![反斜杠](images\\c.png)
        """
        try md.write(to: folder.appendingPathComponent("混排.md"), atomically: true, encoding: .utf8)

        let report = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")

        #expect(report.imported == 1)
        #expect(report.missingImages.isEmpty)
        // 四处引用、内容完全相同 → 哈希去重后 assets 只有一张
        #expect(report.imagesCollected == 1)
        let assets = try #require(try? FileManager.default.contentsOfDirectory(
            at: layout.researchProjectDir(libraryID(store)).appendingPathComponent("assets"),
            includingPropertiesForKeys: nil))
        #expect(assets.count == 1)

        let note = try #require(store.loadAll().first { $0.folder == "外脑" })
        let doc = try #require(store.loadRichDoc(id: note.id))
        let imageParagraphs = doc.paragraphs.filter { $0.image != nil }
        #expect(imageParagraphs.count == 4)
        #expect(imageParagraphs.allSatisfy { $0.image?.naturalWidth == 1 && $0.image?.naturalHeight == 1 })
        #expect(Set(imageParagraphs.compactMap { $0.image?.filename }).count == 1)
    }

    @Test func missingImageBecomesPlaceholderAndIsReported() throws {
        let root = tempRoot("missing")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, _, _) = try makeTarget(root: root)

        let folder = root.appendingPathComponent("导入源", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "正文\n\n![丢了的图](images/gone.png)\n".write(
            to: folder.appendingPathComponent("带缺图.md"), atomically: true, encoding: .utf8)

        let report = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")

        #expect(report.imported == 1)
        #expect(report.imagesCollected == 0)
        #expect(report.missingImages.count == 1)
        #expect(report.missingImages[0].contains("gone.png"))
        let note = try #require(store.loadAll().first)
        let doc = try #require(store.loadRichDoc(id: note.id))
        #expect(doc.plainText.contains(L("【缺失图片：%@】").replacingOccurrences(of: "%@", with: "images/gone.png")))
        #expect(doc.paragraphs.allSatisfy { $0.image == nil })
    }

    @Test func frontmatterDuplicateIDIsSkippedOnReimport() throws {
        let root = tempRoot("idempotent")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, _, _) = try makeTarget(root: root)

        let folder = root.appendingPathComponent("导入源", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = """
        ---
        id: "note_fixed_001"
        title: "固定编号的笔记"
        ---

        第一版正文
        """
        try text.write(to: folder.appendingPathComponent("固定.md"), atomically: true, encoding: .utf8)

        let first = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")
        #expect(first.imported == 1)
        #expect(first.skippedExisting == 0)

        let second = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")
        #expect(second.imported == 0)
        #expect(second.skippedExisting == 1)
        #expect(try store.loadAll().filter { $0.id == "note_fixed_001" }.count == 1)
        #expect(store.load(id: "note_fixed_001")?.title == "固定编号的笔记")
    }

    @Test func nonMarkdownFilesAreCountedAndSkipped() throws {
        let root = tempRoot("skip")
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, _, _) = try makeTarget(root: root)

        let folder = root.appendingPathComponent("导入源", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".obsidian"),
                                                withIntermediateDirectories: true)
        try "配置".write(to: folder.appendingPathComponent(".obsidian/config.json"),
                         atomically: true, encoding: .utf8)
        try "pdf 内容".write(to: folder.appendingPathComponent("书.pdf"), atomically: true, encoding: .utf8)
        try "txt 内容".write(to: folder.appendingPathComponent("说明.txt"), atomically: true, encoding: .utf8)
        try "真正的笔记".write(to: folder.appendingPathComponent("笔记.md"), atomically: true, encoding: .utf8)

        let report = try store.importMarkdownFolder(from: folder, mountFolderName: "外脑")

        #expect(report.imported == 1)
        #expect(report.skippedFiles == 2)  // .pdf 与 .txt 计数；.obsidian 隐藏目录整个跳过
    }

    /// 取唯一资料库 id 的辅助（避免在测试里拼字符串）。
    private func libraryID(_ store: ResearchStore) -> String {
        // loadLibrary() 保证唯一资料库存在；直接取 projects 第一个即可。
        (try? store.loadProjects().first?.id) ?? ""
    }
}
