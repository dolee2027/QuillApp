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

import Foundation

/// 写作项目存储：结构与资料库完全对称（`outline.json` + `sections/` + `assets/` + `snapshots/` + `.trash/`），
/// 共用的读写逻辑在 `AreaStorage.swift`。
public final class ProjectStore {
    public let layout: LibraryLayout
    public let projectID: String
    public let projectDir: URL

    private let issuesLog = StorageIssueLog()
    private let paths: AreaPaths
    private let outlineStore: OutlineStore
    private let docStore: DocumentStore<RichDoc>
    private let snapshotStore: SnapshotStore
    private let trashStore: NodeTrashStore
    private let supportStore: SupportStore

    public var infoURL: URL { projectDir.appendingPathComponent("project.json") }
    public var outlineURL: URL { paths.outlineURL }
    public var sectionsDir: URL { paths.sectionsDir }
    public var snapshotsDir: URL { paths.snapshotsDir }
    /// 写作支撑真源（候选片段与写作约定）。
    public var supportURL: URL { supportStore.fileURL }
    /// 正文里插入的图片文件（文档只记录 assets/ 下的文件名）。
    public var assetsDir: URL { paths.assetsDir }

    /// 最近一次批量读取时遇到的损坏文件（已另存 `.corrupt-*.bak` 备份）。
    public var loadIssues: [StorageIssue] { issuesLog.issues }

    public init(layout: LibraryLayout, projectID: String) {
        self.layout = layout
        self.projectID = projectID
        self.projectDir = layout.projectDir(projectID)
        self.paths = AreaPaths(dir: projectDir)
        self.outlineStore = OutlineStore(paths: paths, issues: issuesLog)
        self.docStore = DocumentStore<RichDoc>(dir: paths.sectionsDir, issues: issuesLog, kindLabel: { L("正文") })
        self.snapshotStore = SnapshotStore(paths: paths,
                                           infoURL: projectDir.appendingPathComponent("project.json"),
                                           infoFileName: "project.json")
        self.trashStore = NodeTrashStore(paths: paths)
        self.supportStore = SupportStore(workDir: projectDir)
    }

    private init(layout: LibraryLayout, projectID: String, projectDir: URL) {
        self.layout = layout
        self.projectID = projectID
        self.projectDir = projectDir
        self.paths = AreaPaths(dir: projectDir)
        self.outlineStore = OutlineStore(paths: paths, issues: issuesLog)
        self.docStore = DocumentStore<RichDoc>(dir: paths.sectionsDir, issues: issuesLog, kindLabel: { L("正文") })
        self.snapshotStore = SnapshotStore(paths: paths,
                                           infoURL: projectDir.appendingPathComponent("project.json"),
                                           infoFileName: "project.json")
        self.trashStore = NodeTrashStore(paths: paths)
        self.supportStore = SupportStore(workDir: projectDir)
    }

    public func resetLoadIssues() {
        issuesLog.reset()
    }

    public static func create(in layout: LibraryLayout, name: String, id: String? = nil) throws -> ProjectStore {
        try layout.ensureDirectories()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let info = ProjectInfo(id: id ?? IDGen.new("proj"), name: trimmed.isEmpty ? L("未命名项目") : trimmed)
        // 工程包内使用可读文件夹名（写作/<项目名>/）；旧版布局仍用 proj_id 目录。
        let dir = layout.isWorkPackage ? layout.allocateProjectDir(named: info.name) : layout.projectDir(info.id)
        let store = ProjectStore(layout: layout, projectID: info.id, projectDir: dir)
        try FileManager.default.createDirectory(at: store.sectionsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.assetsDir, withIntermediateDirectories: true)
        try JSONCoding.write(info, to: store.infoURL)
        let section = OutlineNode(title: "第一节", kind: .section)
        let folder = OutlineNode(title: "第一卷", kind: .folder, children: [section])
        try store.saveOutline([folder])
        try store.saveDoc(RichDoc(), sectionID: section.id)
        return store
    }

    public func readInfo() throws -> ProjectInfo {
        let info: ProjectInfo
        do {
            info = try JSONCoding.read(ProjectInfo.self, from: infoURL)
        } catch {
            if FileManager.default.fileExists(atPath: infoURL.path) {
                issuesLog.append(CorruptFileGuard.makeIssue(for: infoURL, error: error))
            }
            throw error
        }
        try FormatVersion.validate(info.schemaVersion, kind: L("写作项目"))
        return info
    }

    public func saveInfo(_ info: ProjectInfo) throws {
        try JSONCoding.write(info, to: infoURL)
    }

    public static func listProjects(in layout: LibraryLayout) -> [ProjectInfo] {
        layout.projectDirs().compactMap { dir in
            let url = dir.appendingPathComponent("project.json")
            return try? JSONCoding.read(ProjectInfo.self, from: url)
        }.sorted { $0.createdAt > $1.createdAt }
    }

    public func loadOutline() throws -> [OutlineNode] {
        try outlineStore.load()
    }

    public func saveOutline(_ nodes: [OutlineNode]) throws {
        try outlineStore.save(nodes)
    }

    public func docURL(_ sectionID: String) -> URL {
        docStore.url(sectionID)
    }

    public func loadDoc(sectionID: String) -> RichDoc {
        let url = docURL(sectionID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Self.emptyDoc()
        }
        guard var loaded = docStore.load(id: sectionID) else {
            return Self.emptyDoc()
        }
        if loaded.paragraphs.isEmpty {
            loaded.paragraphs = [Paragraph(style: .body, runs: [TextRun(text: "")])]
        }
        return loaded
    }

    private static func emptyDoc() -> RichDoc {
        RichDoc(paragraphs: [Paragraph(style: .body, runs: [TextRun(text: "")])])
    }

    public func saveDoc(_ doc: RichDoc, sectionID: String) throws {
        try docStore.save(doc, id: sectionID)
    }

    public func deleteDoc(sectionID: String) {
        docStore.delete(id: sectionID)
    }

    /// 读取写作支撑（候选片段、写作约定）；文件损坏时先备份再返回空数据。
    public func loadSupport() -> WritingSupportFile {
        let result = supportStore.load()
        if let issue = result.issue { issuesLog.append(issue) }
        return result.file
    }

    public func saveSupport(_ file: WritingSupportFile) throws {
        try supportStore.save(file)
    }

    public func loadAllDocs(outline: [OutlineNode]) -> [String: RichDoc] {
        resetLoadIssues()
        var result: [String: RichDoc] = [:]
        for id in OutlineTree.sectionIDs(in: outline) {
            result[id] = loadDoc(sectionID: id)
        }
        return result
    }

    /// 拍一份增量快照（manifest + 内容 hash），只存变化的正文版本，保留最新 20 份。
    @discardableResult
    public func makeSnapshot(outline: [OutlineNode], date: Date = Date()) throws -> String {
        try snapshotStore.makeSnapshot(outline: outline, date: date)
    }

    /// 列出可用快照（按时间从新到旧）。
    public func listSnapshots() -> [SnapshotInfo] {
        snapshotStore.listSnapshots()
    }

    /// 恢复到指定快照；恢复前会自动为当前状态再拍一份快照，避免误操作无法挽回。
    public func restoreSnapshot(id: String) throws {
        try snapshotStore.restoreSnapshot(id: id)
        issuesLog.reset()
    }

    public func deleteSnapshot(id: String) throws {
        try snapshotStore.deleteSnapshot(id: id)
    }
}

/// 可供恢复的项目快照信息。
public struct SnapshotInfo: Equatable, Identifiable, Sendable {
    public let id: String
    public let date: Date
    public let sectionCount: Int

    public init(id: String, date: Date, sectionCount: Int) {
        self.id = id
        self.date = date
        self.sectionCount = sectionCount
    }
}

public enum SnapshotError: LocalizedError {
    case invalidID
    case missing(String)

    public var errorDescription: String? {
        switch self {
        case .invalidID: return "快照标识无效"
        case .missing(let id): return "找不到快照「\(id)」"
        }
    }
}

// MARK: - Project Trash（项目回收站）

/// 项目回收站中的一条记录：被删除的小节或卷 / 章（含整棵子树与正文）。
public struct ProjectTrashItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let nodeID: String
    public let title: String
    public let isFolder: Bool
    public let deletedAt: Date
    public let sectionCount: Int
    public let parentTitle: String?

    public init(id: String, nodeID: String, title: String, isFolder: Bool, deletedAt: Date, sectionCount: Int, parentTitle: String?) {
        self.id = id
        self.nodeID = nodeID
        self.title = title
        self.isFolder = isFolder
        self.deletedAt = deletedAt
        self.sectionCount = sectionCount
        self.parentTitle = parentTitle
    }

    public var kindLabel: String { isFolder ? L("卷 / 章") : L("小节") }
}

/// 恢复项目回收站条目后需要放回大纲的位置与节点内容。
public struct ProjectTrashRestore: Sendable {
    public let node: OutlineNode
    public let parentID: String?
    public let index: Int

    public init(node: OutlineNode, parentID: String?, index: Int) {
        self.node = node
        self.parentID = parentID
        self.index = index
    }
}

public enum ProjectTrashError: LocalizedError {
    case invalidID
    case manifestMissing
    case conflict(String)

    public var errorDescription: String? {
        switch self {
        case .invalidID: return "回收站记录标识无效"
        case .manifestMissing: return "回收站记录缺失，无法恢复"
        case .conflict(let sectionID): return "原小节正文「\(sectionID)」仍然存在，未覆盖"
        }
    }
}

extension ProjectStore {
    /// 项目回收站目录：`<项目>/.trash/<时间戳>-<节点id>/`（隐藏目录，不进快照与大纲）。
    public var trashDir: URL { paths.trashDir }

    /// 把一个小节或整棵卷 / 章子树（连同各小节正文）移入项目回收站，可原位恢复。
    @discardableResult
    public func moveToTrash(node: OutlineNode,
                            parentID: String?,
                            parentTitle: String?,
                            index: Int,
                            docs: [String: RichDoc]) throws -> ProjectTrashItem {
        do {
            let item = try trashStore.moveToTrash(node: node, parentID: parentID, parentTitle: parentTitle, index: index, docs: docs)
            return ProjectTrashItem(id: item.id, nodeID: item.nodeID, title: item.title, isFolder: item.isFolder,
                                    deletedAt: item.deletedAt, sectionCount: item.sectionCount, parentTitle: item.parentTitle)
        } catch let error as AreaTrashError {
            throw Self.projectTrashError(error)
        }
    }

    /// 列出当前项目回收站中的条目（按删除时间从新到旧）。
    public func trashItems() -> [ProjectTrashItem] {
        trashStore.trashItems().map {
            ProjectTrashItem(id: $0.id, nodeID: $0.nodeID, title: $0.title, isFolder: $0.isFolder,
                             deletedAt: $0.deletedAt, sectionCount: $0.sectionCount, parentTitle: $0.parentTitle)
        }
    }

    /// 把回收站条目的小节正文写回 sections/ 并返回节点与原位置信息；调用方负责插回大纲。
    public func restoreFromTrash(itemID: String) throws -> ProjectTrashRestore {
        do {
            let restore = try trashStore.restoreFromTrash(itemID: itemID)
            return ProjectTrashRestore(node: restore.node, parentID: restore.parentID, index: restore.index)
        } catch let error as AreaTrashError {
            throw Self.projectTrashError(error)
        }
    }

    public func deleteTrashItem(itemID: String) throws {
        do {
            try trashStore.deleteTrashItem(itemID: itemID)
        } catch let error as AreaTrashError {
            throw Self.projectTrashError(error)
        }
    }

    public func emptyTrash() throws {
        try trashStore.emptyTrash()
    }

    private static func projectTrashError(_ error: AreaTrashError) -> ProjectTrashError {
        switch error {
        case .invalidID: return .invalidID
        case .manifestMissing: return .manifestMissing
        case .conflict(let id): return .conflict(id)
        }
    }
}
