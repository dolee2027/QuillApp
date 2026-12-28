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

public final class ProjectStore {
    public let layout: LibraryLayout
    public let projectID: String
    public let projectDir: URL

    public var infoURL: URL { projectDir.appendingPathComponent("project.json") }
    public var outlineURL: URL { projectDir.appendingPathComponent("outline.json") }
    public var sectionsDir: URL { projectDir.appendingPathComponent("sections", isDirectory: true) }
    public var snapshotsDir: URL { projectDir.appendingPathComponent("snapshots", isDirectory: true) }
    /// 正文里插入的图片文件（文档只记录 assets/ 下的文件名）。
    public var assetsDir: URL { projectDir.appendingPathComponent("assets", isDirectory: true) }

    /// 最近一次批量读取时遇到的损坏文件（已另存 `.corrupt-*.bak` 备份）。
    public private(set) var loadIssues: [StorageIssue] = []

    public init(layout: LibraryLayout, projectID: String) {
        self.layout = layout
        self.projectID = projectID
        self.projectDir = layout.projectDir(projectID)
    }

    private init(layout: LibraryLayout, projectID: String, projectDir: URL) {
        self.layout = layout
        self.projectID = projectID
        self.projectDir = projectDir
    }

    public func resetLoadIssues() {
        loadIssues.removeAll()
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
                loadIssues.append(CorruptFileGuard.makeIssue(for: infoURL, error: error))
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
        guard FileManager.default.fileExists(atPath: outlineURL.path) else { return [] }
        do {
            return try JSONCoding.read([OutlineNode].self, from: outlineURL)
        } catch {
            loadIssues.append(CorruptFileGuard.makeIssue(for: outlineURL, error: error))
            throw error
        }
    }

    public func saveOutline(_ nodes: [OutlineNode]) throws {
        try JSONCoding.write(nodes, to: outlineURL)
    }

    public func docURL(_ sectionID: String) -> URL {
        sectionsDir.appendingPathComponent("\(sectionID).qwdoc.json")
    }

    public func loadDoc(sectionID: String) -> RichDoc {
        let url = docURL(sectionID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Self.emptyDoc()
        }
        let doc: RichDoc
        do {
            let data = try Data(contentsOf: url)
            doc = try JSONCoding.decode(RichDoc.self, from: data)
        } catch {
            loadIssues.append(CorruptFileGuard.makeIssue(for: url, error: error))
            return Self.emptyDoc()
        }
        do {
            try FormatVersion.validate(doc.schemaVersion, kind: L("正文"))
        } catch {
            // 格式版本不兼容不是文件损坏：只提示，不另存 .corrupt 备份，避免制造多余副本。
            loadIssues.append(StorageIssue(file: url.lastPathComponent,
                                           backup: nil,
                                           reason: error.localizedDescription))
            return Self.emptyDoc()
        }
        var loaded = doc
        if loaded.paragraphs.isEmpty {
            loaded.paragraphs = [Paragraph(style: .body, runs: [TextRun(text: "")])]
        }
        return loaded
    }

    private static func emptyDoc() -> RichDoc {
        RichDoc(paragraphs: [Paragraph(style: .body, runs: [TextRun(text: "")])])
    }

    public func saveDoc(_ doc: RichDoc, sectionID: String) throws {
        try JSONCoding.write(doc, to: docURL(sectionID))
    }

    public func deleteDoc(sectionID: String) {
        try? FileManager.default.removeItem(at: docURL(sectionID))
    }

    public func loadAllDocs(outline: [OutlineNode]) -> [String: RichDoc] {
        resetLoadIssues()
        var result: [String: RichDoc] = [:]
        for id in OutlineTree.sectionIDs(in: outline) {
            result[id] = loadDoc(sectionID: id)
        }
        return result
    }

    /// Copies outline + project.json + sections into snapshots/<timestamp>/ and keeps the newest 20.
    /// 图片资产按 id 不可变，无需复制，避免快照体积膨胀。
    @discardableResult
    public func makeSnapshot(outline: [OutlineNode], date: Date = Date()) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: snapshotsDir, withIntermediateDirectories: true)
        try saveOutline(outline)
        let baseID = CorruptFileGuard.timestamp(date)
        var snapshotID = baseID
        var suffix = 2
        while fm.fileExists(atPath: snapshotsDir.appendingPathComponent(snapshotID, isDirectory: true).path) {
            snapshotID = "\(baseID)-\(suffix)"
            suffix += 1
        }
        let target = snapshotsDir.appendingPathComponent(snapshotID, isDirectory: true)
        let targetSections = target.appendingPathComponent("sections", isDirectory: true)
        try fm.createDirectory(at: targetSections, withIntermediateDirectories: true)
        try fm.copyItem(at: outlineURL, to: target.appendingPathComponent("outline.json"))
        if fm.fileExists(atPath: infoURL.path) {
            try fm.copyItem(at: infoURL, to: target.appendingPathComponent("project.json"))
        }
        if fm.fileExists(atPath: sectionsDir.path) {
            let files = try fm.contentsOfDirectory(at: sectionsDir, includingPropertiesForKeys: nil)
            for file in files where !file.lastPathComponent.contains(".tmp") && file.pathExtension == "json" {
                try fm.copyItem(at: file, to: targetSections.appendingPathComponent(file.lastPathComponent))
            }
        }
        pruneSnapshots(keeping: 20)
        return snapshotID
    }

    private func pruneSnapshots(keeping limit: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: snapshotsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        let sorted = entries.filter { url in
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        if sorted.count > limit {
            for old in sorted.dropFirst(limit) {
                try? fm.removeItem(at: old)
            }
        }
    }

    /// 列出可用快照（按时间从新到旧）。
    public func listSnapshots() -> [SnapshotInfo] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: snapshotsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        let items: [SnapshotInfo] = entries.compactMap { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let id = url.lastPathComponent
            let date = Self.parseSnapshotDate(id)
                ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? Date.distantPast
            let sectionsURL = url.appendingPathComponent("sections", isDirectory: true)
            let sectionCount = (try? fm.contentsOfDirectory(atPath: sectionsURL.path))?
                .filter { $0.hasSuffix(".qwdoc.json") }.count ?? 0
            return SnapshotInfo(id: id, date: date, sectionCount: sectionCount)
        }
        return items.sorted { lhs, rhs in
            if lhs.date == rhs.date { return lhs.id > rhs.id }
            return lhs.date > rhs.date
        }
    }

    /// 恢复到指定快照；恢复前会自动为当前状态再拍一份快照，避免误操作无法挽回。
    public func restoreSnapshot(id: String) throws {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { throw SnapshotError.invalidID }
        let fm = FileManager.default
        let source = snapshotsDir.appendingPathComponent(id, isDirectory: true)
        let sourceOutline = source.appendingPathComponent("outline.json")
        guard fm.fileExists(atPath: sourceOutline.path) else { throw SnapshotError.missing(id) }
        let restoredOutline = try JSONCoding.read([OutlineNode].self, from: sourceOutline)
        let safetyOutline = (try? loadOutline()) ?? []
        _ = try makeSnapshot(outline: safetyOutline)
        try saveOutline(restoredOutline)
        let sourceInfo = source.appendingPathComponent("project.json")
        if fm.fileExists(atPath: sourceInfo.path) {
            try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: infoURL.path) { try fm.removeItem(at: infoURL) }
            try fm.copyItem(at: sourceInfo, to: infoURL)
        }
        let sourceSections = source.appendingPathComponent("sections", isDirectory: true)
        try fm.createDirectory(at: sectionsDir, withIntermediateDirectories: true)
        if let existing = try? fm.contentsOfDirectory(at: sectionsDir, includingPropertiesForKeys: nil) {
            for file in existing where file.pathExtension == "json" {
                try fm.removeItem(at: file)
            }
        }
        if let files = try? fm.contentsOfDirectory(at: sourceSections, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" {
                try fm.copyItem(at: file, to: sectionsDir.appendingPathComponent(file.lastPathComponent))
            }
        }
        loadIssues.removeAll()
    }

    public func deleteSnapshot(id: String) throws {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { throw SnapshotError.invalidID }
        let url = snapshotsDir.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func parseSnapshotDate(_ id: String) -> Date? {
        let parts = id.split(separator: "-")
        guard parts.count >= 2 else { return nil }
        let stamp = String(parts[0]) + "-" + String(parts[1])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.date(from: stamp)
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

private struct ProjectTrashManifest: Codable {
    struct DocRef: Codable {
        let sectionID: String
        let storedName: String
    }
    let node: OutlineNode
    let parentID: String?
    let parentTitle: String?
    let index: Int
    let deletedAt: Date
    let docs: [DocRef]
}

extension ProjectStore {
    /// 项目回收站目录：`<项目>/.trash/<时间戳>-<节点id>/`（隐藏目录，不进快照与大纲）。
    public var trashDir: URL {
        projectDir.appendingPathComponent(".trash", isDirectory: true)
    }

    /// 把一个小节或整棵卷 / 章子树（连同各小节正文）移入项目回收站，可原位恢复。
    @discardableResult
    public func moveToTrash(node: OutlineNode,
                            parentID: String?,
                            parentTitle: String?,
                            index: Int,
                            docs: [String: RichDoc]) throws -> ProjectTrashItem {
        let fm = FileManager.default
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let baseID = "\(CorruptFileGuard.timestamp())-\(node.id)"
        var itemID = baseID
        var suffix = 2
        while fm.fileExists(atPath: trashDir.appendingPathComponent(itemID, isDirectory: true).path) {
            itemID = "\(baseID)-\(suffix)"
            suffix += 1
        }
        let itemDir = trashDir.appendingPathComponent(itemID, isDirectory: true)
        let docsDir = itemDir.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)

        let sectionIDs = OutlineTree.sectionIDs(in: [node])
        var refs: [ProjectTrashManifest.DocRef] = []
        var originalsToRemove: [URL] = []
        do {
            for sid in sectionIDs {
                let storedName = "\(sid).qwdoc.json"
                let target = docsDir.appendingPathComponent(storedName)
                let source = docURL(sid)
                if let doc = docs[sid] {
                    try JSONCoding.write(doc, to: target)
                    if fm.fileExists(atPath: source.path) { originalsToRemove.append(source) }
                } else if fm.fileExists(atPath: source.path) {
                    try fm.copyItem(at: source, to: target)
                    originalsToRemove.append(source)
                } else {
                    continue
                }
                refs.append(.init(sectionID: sid, storedName: storedName))
            }
            let manifest = ProjectTrashManifest(node: node,
                                                parentID: parentID,
                                                parentTitle: parentTitle,
                                                index: index,
                                                deletedAt: Date(),
                                                docs: refs)
            try JSONCoding.write(manifest, to: itemDir.appendingPathComponent("manifest.json"))
        } catch {
            try? fm.removeItem(at: itemDir)
            throw error
        }
        for url in originalsToRemove {
            try? fm.removeItem(at: url)
        }
        let manifestDate = (try? JSONCoding.read(ProjectTrashManifest.self, from: itemDir.appendingPathComponent("manifest.json")))?.deletedAt ?? Date()
        return ProjectTrashItem(id: itemID,
                                nodeID: node.id,
                                title: node.title,
                                isFolder: node.kind == .folder,
                                deletedAt: manifestDate,
                                sectionCount: sectionIDs.count,
                                parentTitle: parentTitle)
    }

    /// 列出当前项目回收站中的条目（按删除时间从新到旧）。
    public func trashItems() -> [ProjectTrashItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var items: [ProjectTrashItem] = []
        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue,
                  let manifest = try? JSONCoding.read(ProjectTrashManifest.self, from: entry.appendingPathComponent("manifest.json")) else { continue }
            items.append(ProjectTrashItem(id: entry.lastPathComponent,
                                          nodeID: manifest.node.id,
                                          title: manifest.node.title,
                                          isFolder: manifest.node.kind == .folder,
                                          deletedAt: manifest.deletedAt,
                                          sectionCount: OutlineTree.sectionIDs(in: [manifest.node]).count,
                                          parentTitle: manifest.parentTitle))
        }
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 把回收站条目的小节正文写回 sections/ 并返回节点与原位置信息；调用方负责插回大纲。
    public func restoreFromTrash(itemID: String) throws -> ProjectTrashRestore {
        guard !itemID.isEmpty, !itemID.contains("/"), itemID != ".", itemID != ".." else { throw ProjectTrashError.invalidID }
        let fm = FileManager.default
        let itemDir = trashDir.appendingPathComponent(itemID, isDirectory: true)
        let manifestURL = itemDir.appendingPathComponent("manifest.json")
        guard let manifest = try? JSONCoding.read(ProjectTrashManifest.self, from: manifestURL) else {
            throw ProjectTrashError.manifestMissing
        }
        let docsDir = itemDir.appendingPathComponent("docs", isDirectory: true)
        var prepared: [(source: URL, target: URL)] = []
        for ref in manifest.docs {
            let source = docsDir.appendingPathComponent(ref.storedName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = docURL(ref.sectionID)
            if fm.fileExists(atPath: target.path) {
                throw ProjectTrashError.conflict(ref.sectionID)
            }
            prepared.append((source, target))
        }
        try fm.createDirectory(at: sectionsDir, withIntermediateDirectories: true)
        for item in prepared {
            try fm.moveItem(at: item.source, to: item.target)
        }
        try? fm.removeItem(at: itemDir)
        return ProjectTrashRestore(node: manifest.node, parentID: manifest.parentID, index: manifest.index)
    }

    public func deleteTrashItem(itemID: String) throws {
        guard !itemID.isEmpty, !itemID.contains("/"), itemID != ".", itemID != ".." else { throw ProjectTrashError.invalidID }
        let itemDir = trashDir.appendingPathComponent(itemID, isDirectory: true)
        if FileManager.default.fileExists(atPath: itemDir.path) {
            try FileManager.default.removeItem(at: itemDir)
        }
    }

    public func emptyTrash() throws {
        let dir = trashDir
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }
}
