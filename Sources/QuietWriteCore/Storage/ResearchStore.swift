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

/// 资料回收站条目的类型。
public enum TrashKind: String, Codable, Sendable {
    case note
    case folder
    case project

    public var label: String {
        switch self {
        case .note: return "资料"
        case .folder: return "文件夹"
        case .project: return "资料库"
        }
    }
}

/// 回收站中的一条已删除资料（或整个文件夹 / 旧版资料项目条目）。
public struct TrashItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let noteID: String
    public let title: String
    public let deletedAt: Date
    public let fileCount: Int
    public let kind: TrashKind
    public let projectID: String?

    public init(id: String, noteID: String, title: String, deletedAt: Date, fileCount: Int,
                kind: TrashKind = .note, projectID: String? = nil) {
        self.id = id
        self.noteID = noteID
        self.title = title
        self.deletedAt = deletedAt
        self.fileCount = fileCount
        self.kind = kind
        self.projectID = projectID
    }
}

public enum TrashError: LocalizedError {
    case projectMissing(String)
    case conflict(String)
    case manifestMissing

    public var errorDescription: String? {
        switch self {
        case .projectMissing(let name):
            return LF("原资料项目「%@」已不存在，无法恢复到原位置", name)
        case .conflict(let name):
            return LF("原位置已有同名文件或文件夹「%@」，未覆盖", name)
        case .manifestMissing:
            return L("回收站记录缺失，无法恢复")
        }
    }
}

/// 旧版（v1）资料回收站清单：`资料/.trash/<id>/manifest.json`。
private struct LegacyTrashManifest: Codable {
    struct Entry: Codable {
        let storedName: String
        let originalRelativePath: String
    }
    let noteID: String
    let title: String?
    let deletedAt: Date?
    let entries: [Entry]
    let kind: TrashKind?
    let projectID: String?
}

/// 资料区存储（v2，与写作区完全对称）：
///
/// ```
/// 资料/<资料库名>/
/// ├── research.json             { id, name, schemaVersion, createdAt }
/// ├── outline.json               结构树：folder 节点 = 文件夹，section 节点 = 资料条目
/// ├── sections/<id>.qwdoc.json   资料正文唯一真源 { schemaVersion, title, doc }
/// ├── assets/                    图片
/// ├── snapshots/                 快照（增量，manifest + hash）
/// └── .trash/                    回收站
/// ```
///
/// 一个工程只有一个资料库；旧版（`.md` + 目录文件夹 + 旁置 `.qwdoc.json`）会在打开工程时
/// 自动合并进唯一资料库并迁移为 v2，原资料库完整备份到 `.quietwrite/migrations/research-v1-<时间>/`。
public final class ResearchStore {
    public let layout: LibraryLayout
    public static let defaultProjectID = "res_default"
    public static let defaultProjectName = "我的资料"
    public static let defaultFolderNames = ["读书笔记", "日常笔记", "收录"]

    private let issuesLog = StorageIssueLog()

    /// 最近一次批量读取时遇到的损坏文件（已另存 `.corrupt-*.bak` 备份）。
    public var loadIssues: [StorageIssue] { issuesLog.issues }

    public init(layout: LibraryLayout) {
        self.layout = layout
    }

    public func resetLoadIssues() {
        issuesLog.reset()
    }

    // MARK: - 存储组件

    private func paths(for dir: URL) -> AreaPaths { AreaPaths(dir: dir) }
    private func outlineStore(for dir: URL) -> OutlineStore { OutlineStore(paths: paths(for: dir), issues: issuesLog) }
    private func docStore(for dir: URL) -> DocumentStore<ResearchDocumentFile> {
        DocumentStore<ResearchDocumentFile>(dir: paths(for: dir).sectionsDir, issues: issuesLog, kindLabel: { L("资料") })
    }
    private func trashStore(for dir: URL) -> NodeTrashStore { NodeTrashStore(paths: paths(for: dir)) }

    private func existingLibraryDir(for projectID: String) -> URL? {
        guard !projectID.isEmpty else { return nil }
        if layout.isWorkPackage {
            return layout.researchProjectDirs().first(where: { (readInfo(at: $0)?.id ?? $0.lastPathComponent) == projectID })
        }
        let dir = layout.researchProjectDir(projectID)
        return FileManager.default.fileExists(atPath: dir.path) ? dir : nil
    }

    // MARK: - Projects（唯一资料库）

    /// 读取唯一资料库；None 时创建默认「我的资料」。
    /// - 若磁盘上残留多个资料项目（旧版机制产生），先合并进唯一资料库，多余目录备份到 `.quietwrite/migrations/`。
    /// - 若资料库仍是 v1 格式（`.md` + 真实文件夹），自动迁移到 v2（outline + sections）并整库备份。
    public func loadProjects() throws -> [ResearchProjectInfo] {
        issuesLog.reset()
        try layout.ensureDirectories()
        var infos = scanProjectInfos()
        if infos.isEmpty {
            let created = try createProject(name: Self.defaultProjectName, id: Self.defaultProjectID)
            infos = [created]
        } else if infos.count > 1 {
            infos = try consolidateLibraries()
        }
        infos.sort { $0.createdAt < $1.createdAt }
        for dir in layout.researchProjectDirs() {
            try migrateLibraryToV2IfNeeded(dir, backup: true)
        }
        let destination = infos.first(where: { $0.id == Self.defaultProjectID })?.id ?? infos[0].id
        try migrateLegacyNotesIfNeeded(destination: destination)
        // 迁移后重新读取元信息（schemaVersion 已被更新）。
        let refreshed = scanProjectInfos()
        return refreshed.isEmpty ? infos : refreshed
    }

    /// 唯一资料库；不存在时创建默认「我的资料」。
    public func loadLibrary() throws -> ResearchProjectInfo {
        guard let info = try loadProjects().first else {
            return try createProject(name: Self.defaultProjectName, id: Self.defaultProjectID)
        }
        return info
    }

    private func scanProjectInfos() -> [ResearchProjectInfo] {
        var infos: [ResearchProjectInfo] = []
        let fm = FileManager.default
        for dir in layout.researchProjectDirs().sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let dirName = dir.lastPathComponent
            let infoURL = dir.appendingPathComponent("research.json")
            if fm.fileExists(atPath: infoURL.path) {
                do {
                    let data = try Data(contentsOf: infoURL)
                    var decoded = try JSONDecoder().decode(ResearchProjectInfo.self, from: data)
                    // 工程包内文件夹是可读名称，稳定 id 以 research.json 为准；旧版继续以目录名为 id。
                    if layout.isWorkPackage {
                        if decoded.id.isEmpty { decoded.id = dirName }
                    } else {
                        decoded.id = dirName
                    }
                    infos.append(decoded)
                } catch {
                    // 不覆盖写回损坏的 research.json：先留备份，内存中按目录名兜底显示。
                    issuesLog.append(CorruptFileGuard.makeIssue(for: infoURL, error: error))
                    let name = (!layout.isWorkPackage && dirName == Self.defaultProjectID) ? Self.defaultProjectName : dirName
                    infos.append(ResearchProjectInfo(id: dirName, name: name))
                }
            } else {
                let name = (!layout.isWorkPackage && dirName == Self.defaultProjectID) ? Self.defaultProjectName : dirName
                let info = ResearchProjectInfo(id: dirName, name: name)
                try? writeInfo(info, directory: dir)
                infos.append(info)
            }
        }
        return infos
    }

    /// 选出唯一资料库目录：优先默认「我的资料」，否则最早创建的；其余目录合并后移入隐藏备份。
    private func primaryResearchDir(in dirs: [URL], preferredID: String? = nil) -> URL? {
        guard !dirs.isEmpty else { return nil }
        if let preferredID, let match = dirs.first(where: { readInfo(at: $0)?.id == preferredID }) { return match }
        if let def = dirs.first(where: { readInfo(at: $0)?.id == Self.defaultProjectID }) { return def }
        return dirs.min { lhs, rhs in
            let l = readInfo(at: lhs)?.createdAt ?? .distantFuture
            let r = readInfo(at: rhs)?.createdAt ?? .distantFuture
            if l == r { return lhs.lastPathComponent < rhs.lastPathComponent }
            return l < r
        }
    }

    private func consolidateLibraries() throws -> [ResearchProjectInfo] {
        let fm = FileManager.default
        let dirs = layout.researchProjectDirs()
        guard dirs.count > 1, let primary = primaryResearchDir(in: dirs) else {
            return scanProjectInfos()
        }
        var primaryInfo = readInfo(at: primary) ?? ResearchProjectInfo(id: primary.lastPathComponent, name: primary.lastPathComponent)
        if primaryInfo.id.isEmpty { primaryInfo.id = primary.lastPathComponent }
        try writeInfo(primaryInfo, directory: primary)
        try migrateLibraryToV2IfNeeded(primary, backup: true)
        let backupRoot = layout.hiddenDir
            .appendingPathComponent("migrations", isDirectory: true)
            .appendingPathComponent("research-\(CorruptFileGuard.timestamp())", isDirectory: true)
        try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        let stagingRoot = layout.hiddenDir
            .appendingPathComponent("migrations", isDirectory: true)
            .appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        for dir in dirs where dir.standardizedFileURL != primary.standardizedFileURL {
            // 先把原目录原样复制到备份与临时工作区；原目录保持不动直到合并成功。
            let backupDest = backupRoot.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
            try fm.copyItem(at: dir, to: backupDest)
            let staging = stagingRoot.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
            try fm.copyItem(at: dir, to: staging)
            try migrateLibraryToV2IfNeeded(staging, backup: false)
            try mergeV2Library(from: staging, into: primary)
            try? fm.removeItem(at: dir)
        }
        return [primaryInfo]
    }

    /// 把已迁移为 v2 的另一个资料库合并进主资料库：文件夹按路径合并，同 id 资料保留主资料库那份。
    private func mergeV2Library(from source: URL, into primary: URL) throws {
        let fm = FileManager.default
        // 先合并附件：即使另一个资料库没有资料条目，也可能保存着导入过的图片。
        let srcAssets = paths(for: source).assetsDir
        if fm.fileExists(atPath: srcAssets.path) {
            let dstAssets = paths(for: primary).assetsDir
            try fm.createDirectory(at: dstAssets, withIntermediateDirectories: true)
            if let entries = try? fm.contentsOfDirectory(at: srcAssets, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for entry in entries {
                    let target = dstAssets.appendingPathComponent(entry.lastPathComponent)
                    if !fm.fileExists(atPath: target.path) {
                        try fm.copyItem(at: entry, to: target)
                    }
                }
            }
        }

        guard let sourceOutline = try? outlineStore(for: source).load(), !sourceOutline.isEmpty else { return }
        var primaryOutline = try outlineStore(for: primary).load()
        let sourceDocs = docStore(for: source)
        let primaryDocs = docStore(for: primary)

        func merge(nodes: [OutlineNode], folderPath: String) throws {
            for node in nodes {
                if node.kind == .folder {
                    let childPath = folderPath.isEmpty ? node.title : folderPath + "/" + node.title
                    try merge(nodes: node.children, folderPath: childPath)
                } else {
                    if findLeafNode(id: node.id, in: primaryOutline) != nil { continue }
                    try ensureFolderPath(folderPath, in: &primaryOutline)
                    if let file = sourceDocs.load(id: node.id) {
                        try primaryDocs.save(file, id: node.id)
                    }
                    insertLeaf(into: &primaryOutline, folderPath: folderPath, leaf: node)
                }
            }
        }
        try merge(nodes: sourceOutline, folderPath: "")
        try outlineStore(for: primary).save(primaryOutline)
    }

    /// 工程内只有唯一资料库：已有资料库时直接返回它，绝不再创建第二个项目。
    public func createProject(name: String, id: String? = nil) throws -> ResearchProjectInfo {
        try layout.ensureDirectories()
        let fm = FileManager.default
        let normalizedName = Self.normalizedName(name)
        let existingDirs = layout.researchProjectDirs()
        if !existingDirs.isEmpty {
            let primary = primaryResearchDir(in: existingDirs, preferredID: id) ?? existingDirs[0]
            try migrateLibraryToV2IfNeeded(primary, backup: true)
            if let existing = readInfo(at: primary) {
                var info = existing
                if info.id.isEmpty { info.id = id ?? primary.lastPathComponent }
                if info.schemaVersion < FormatVersion.current {
                    info.schemaVersion = FormatVersion.current
                    try writeInfo(info, directory: primary)
                }
                return info
            }
            let info = ResearchProjectInfo(id: id ?? primary.lastPathComponent, name: normalizedName,
                                           schemaVersion: FormatVersion.current, createdAt: Date())
            try writeInfo(info, directory: primary)
            try migrateLibraryToV2IfNeeded(primary, backup: false)
            return info
        }
        let newID = id ?? IDGen.new("res")
        let info = ResearchProjectInfo(id: newID, name: normalizedName, schemaVersion: FormatVersion.current)
        // 工程包内使用可读文件夹名（资料/<资料库名>/），旧版仍为 res_id 目录。
        let dir = layout.isWorkPackage ? layout.allocateResearchProjectDir(named: normalizedName)
                                       : layout.researchProjectDir(newID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeInfo(info, directory: dir)
        try seedV2Library(at: dir)
        return info
    }

    /// 初始化 v2 资料库骨架：默认文件夹节点 + sections/assets/snapshots。
    private func seedV2Library(at dir: URL) throws {
        let fm = FileManager.default
        let paths = paths(for: dir)
        try fm.createDirectory(at: paths.sectionsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.assetsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.snapshotsDir, withIntermediateDirectories: true)
        let outline = Self.defaultFolderNames.map { OutlineNode(id: IDGen.new("folder"), title: $0, kind: .folder) }
        try outlineStore(for: dir).save(outline)
    }

    public func renameProject(id: String, name: String) throws {
        guard let dir = existingLibraryDir(for: id), var info = readInfo(at: dir) else { return }
        info.name = Self.normalizedName(name)
        try writeInfo(info, directory: dir)
    }

    public func readInfo(projectID: String) -> ResearchProjectInfo? {
        guard let dir = existingLibraryDir(for: projectID) else { return nil }
        var info = readInfo(at: dir)
        info?.id = projectID
        return info
    }

    private func writeInfo(_ info: ResearchProjectInfo, directory dir: URL? = nil) throws {
        let dir = dir ?? layout.researchProjectDir(info.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONCoding.write(info, to: dir.appendingPathComponent("research.json"))
    }

    /// 读取指定资料库文件夹的元信息（不依赖目录名）。
    private func readInfo(at dir: URL) -> ResearchProjectInfo? {
        let url = dir.appendingPathComponent("research.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ResearchProjectInfo.self, from: data)
    }

    /// 资料库文件夹对应的稳定项目 id：工程包内取 research.json 的 id，旧版取目录名。
    private func projectID(forDirectory dir: URL) -> String {
        if layout.isWorkPackage, let info = readInfo(at: dir), !info.id.isEmpty {
            return info.id
        }
        return dir.lastPathComponent
    }

    private static func normalizedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名资料库") : trimmed
    }

    // MARK: - 写入时定位唯一资料库

    private func resolveLibraryForWrite(project: String) throws -> (id: String, dir: URL) {
        if !project.isEmpty, let dir = existingLibraryDir(for: project) {
            try migrateLibraryToV2IfNeeded(dir, backup: true)
            return (readInfo(at: dir)?.id ?? project, dir)
        }
        let dirs = layout.researchProjectDirs()
        if let primary = primaryResearchDir(in: dirs) {
            try migrateLibraryToV2IfNeeded(primary, backup: true)
            return (readInfo(at: primary)?.id ?? primary.lastPathComponent, primary)
        }
        let created = try createProject(name: Self.defaultProjectName, id: Self.defaultProjectID)
        let dir = existingLibraryDir(for: created.id) ?? layout.researchProjectDir(created.id)
        return (created.id, dir)
    }

    // MARK: - Folders（outline 里的 folder 节点）

    /// 资料库内的全部文件夹（相对路径，按名称排序）。
    public func folders(inProject projectID: String) -> [String] {
        guard let dir = existingLibraryDir(for: projectID) ?? primaryResearchDir(in: layout.researchProjectDirs()),
              let outline = try? outlineStore(for: dir).load() else { return [] }
        var result: [String] = []
        func walk(_ nodes: [OutlineNode], prefix: String) {
            for node in nodes where node.kind == .folder {
                let rel = prefix.isEmpty ? node.title : prefix + "/" + node.title
                result.append(rel)
                walk(node.children, prefix: rel)
            }
        }
        walk(outline, prefix: "")
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 清理文件夹 / 文件路径片段：去掉空白与路径分隔符，避免逃出资料目录。
    public static func sanitizeSegment(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmed = trimmed.replacingOccurrences(of: "/", with: "／")
        trimmed = trimmed.replacingOccurrences(of: ":", with: "：")
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名" : trimmed
    }

    private static func sanitizeFolderPath(_ raw: String) -> String {
        raw.split(separator: "/")
            .map { sanitizeSegment(String($0)) }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    private func folderComponents(_ path: String) -> [String] {
        Self.sanitizeFolderPath(path).split(separator: "/").map(String.init)
    }

    private func findFolderNode(in nodes: [OutlineNode], path: String) -> (node: OutlineNode, parentID: String?, index: Int)? {
        let components = folderComponents(path)
        guard !components.isEmpty else { return nil }
        func walk(_ list: [OutlineNode], parentID: String?, depth: Int) -> (OutlineNode, String?, Int)? {
            for (i, node) in list.enumerated() where node.kind == .folder && node.title == components[depth] {
                if depth == components.count - 1 { return (node, parentID, i) }
                if let found = walk(node.children, parentID: node.id, depth: depth + 1) { return found }
            }
            return nil
        }
        return walk(nodes, parentID: nil, depth: 0)
    }

    private func findLeafNode(id: String, in nodes: [OutlineNode]) -> OutlineNode? {
        for node in nodes {
            if node.kind == .section && node.id == id { return node }
            if node.kind == .folder, let found = findLeafNode(id: id, in: node.children) { return found }
        }
        return nil
    }

    private func folderPath(ofLeafID id: String, in nodes: [OutlineNode]) -> String? {
        func walk(_ list: [OutlineNode], prefix: String) -> String? {
            for node in list {
                if node.kind == .section && node.id == id { return prefix }
                if node.kind == .folder {
                    let childPath = prefix.isEmpty ? node.title : prefix + "/" + node.title
                    if let found = walk(node.children, prefix: childPath) { return found }
                }
            }
            return nil
        }
        return walk(nodes, prefix: "")
    }

    /// 逐级确保文件夹节点存在（不存在则创建），返回最末级文件夹节点 id。
    @discardableResult
    private func ensureFolderPath(_ path: String, in nodes: inout [OutlineNode]) -> String {
        let components = folderComponents(path)
        guard !components.isEmpty else { return "" }
        func ensure(_ comps: ArraySlice<String>, in list: inout [OutlineNode]) -> String {
            guard let first = comps.first else { return "" }
            let rest = comps.dropFirst()
            if let idx = list.firstIndex(where: { $0.kind == .folder && $0.title == first }) {
                if rest.isEmpty { return list[idx].id }
                var child = list[idx].children
                let result = ensure(rest, in: &child)
                list[idx].children = child
                return result
            }
            let folder = OutlineNode(id: IDGen.new("folder"), title: first, kind: .folder)
            list.append(folder)
            let createdIdx = list.count - 1
            if rest.isEmpty { return list[createdIdx].id }
            var child: [OutlineNode] = []
            let result = ensure(rest, in: &child)
            list[createdIdx].children = child
            return result
        }
        return ensure(components[...], in: &nodes)
    }

    @discardableResult
    private func appendChild(_ node: OutlineNode, toParent parentID: String, in nodes: inout [OutlineNode]) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == parentID {
                nodes[i].children.append(node)
                return true
            }
            var child = nodes[i].children
            if appendChild(node, toParent: parentID, in: &child) {
                nodes[i].children = child
                return true
            }
        }
        return false
    }

    private func insertLeaf(into nodes: inout [OutlineNode], folderPath: String, leaf: OutlineNode) {
        let components = folderComponents(folderPath)
        if components.isEmpty {
            nodes.append(leaf)
            return
        }
        let folderID = ensureFolderPath(folderPath, in: &nodes)
        appendChild(leaf, toParent: folderID, in: &nodes)
    }

    /// 删除指定 id 的叶节点（返回被删节点）。
    private func removeLeaf(id: String, in nodes: inout [OutlineNode], folder: String = "", parentID: String? = nil) -> (node: OutlineNode, folder: String, parentID: String?, index: Int)? {
        for i in nodes.indices {
            if nodes[i].kind == .section && nodes[i].id == id {
                let removed = nodes.remove(at: i)
                return (removed, folder, parentID, i)
            }
            if nodes[i].kind == .folder {
                let childFolder = folder.isEmpty ? nodes[i].title : folder + "/" + nodes[i].title
                let childID = nodes[i].id
                if let found = removeLeaf(id: id, in: &nodes[i].children, folder: childFolder, parentID: childID) {
                    return found
                }
            }
        }
        return nil
    }

    /// 在资料库的指定文件夹下新建文件夹，返回相对路径。
    @discardableResult
    public func createFolder(projectID: String, parentFolder: String = "", name: String) throws -> String {
        let (_, dir) = try resolveLibraryForWrite(project: projectID)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        let parentPath = Self.sanitizeFolderPath(parentFolder)
        if !parentPath.isEmpty {
            ensureFolderPath(parentPath, in: &outline)
        }
        let baseName = Self.sanitizeSegment(name)
        let parentID: String? = parentPath.isEmpty ? nil : findFolderNode(in: outline, path: parentPath)?.node.id
        var candidate = baseName
        var suffix = 2
        while folderTitleExists(in: outline, parentID: parentID, title: candidate) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }
        let folder = OutlineNode(id: IDGen.new("folder"), title: candidate, kind: .folder)
        if let parentID {
            appendChild(folder, toParent: parentID, in: &outline)
        } else {
            outline.append(folder)
        }
        try store.save(outline)
        return parentPath.isEmpty ? candidate : parentPath + "/" + candidate
    }

    private func folderTitleExists(in nodes: [OutlineNode], parentID: String?, title: String) -> Bool {
        let siblings: [OutlineNode]
        if let parentID {
            guard let parent = OutlineTree.node(in: nodes, id: parentID) else { return false }
            siblings = parent.children
        } else {
            siblings = nodes
        }
        return siblings.contains { $0.kind == .folder && $0.title == title }
    }

    /// 重命名（或移动）文件夹，返回新的相对路径。
    @discardableResult
    public func renameFolder(projectID: String, path: String, newName: String) throws -> String {
        let oldPath = Self.sanitizeFolderPath(path)
        guard !oldPath.isEmpty else { return "" }
        let (_, dir) = try resolveLibraryForWrite(project: projectID)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        guard let found = findFolderNode(in: outline, path: oldPath) else { return oldPath }
        let components = oldPath.split(separator: "/").map(String.init)
        let parentPath = components.dropLast().joined(separator: "/")
        let baseName = Self.sanitizeSegment(newName)
        var candidate = baseName
        var suffix = 2
        while candidate != found.node.title && folderTitleExists(in: outline, parentID: found.parentID, title: candidate) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }
        OutlineTree.update(&outline, id: found.node.id) { $0.title = candidate }
        try store.save(outline)
        return parentPath.isEmpty ? candidate : parentPath + "/" + candidate
    }

    /// 删除文件夹及其内部所有资料（正文一并删除）。
    public func deleteFolder(projectID: String, path: String) throws {
        let sanitized = Self.sanitizeFolderPath(path)
        guard !sanitized.isEmpty else { return }
        let (_, dir) = try resolveLibraryForWrite(project: projectID)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        guard let found = findFolderNode(in: outline, path: sanitized) else { return }
        let sectionIDs = OutlineTree.sectionIDs(in: [found.node])
        OutlineTree.remove(&outline, id: found.node.id)
        try store.save(outline)
        let docs = docStore(for: dir)
        for sid in sectionIDs {
            docs.delete(id: sid)
        }
    }

    // MARK: - Notes（outline 叶节点 + sections/<id>.qwdoc.json）

    /// 读取资料区里的全部资料（连带正文，用于预览与检索）。`project` 与 `folder` 以结构树为准。
    public func loadAll(includeRichDocs: Bool = false) throws -> [Note] {
        issuesLog.reset()
        _ = try? loadProjects()
        var notes: [Note] = []
        for dir in layout.researchProjectDirs() {
            let projectID = projectID(forDirectory: dir)
            guard let outline = try? outlineStore(for: dir).load() else { continue }
            let docs = docStore(for: dir)
            func walk(_ nodes: [OutlineNode], folder: String) {
                for node in nodes {
                    if node.kind == .folder {
                        let childFolder = folder.isEmpty ? node.title : folder + "/" + node.title
                        walk(node.children, folder: childFolder)
                    } else {
                        let file = docs.load(id: node.id)
                        let title = (file?.title ?? "").trimmedForNote.isEmpty ? node.title : (file?.title ?? node.title)
                        let note = Note(id: node.id,
                                        title: title,
                                        project: projectID,
                                        folder: folder,
                                        createdAt: node.createdAt ?? Date(timeIntervalSince1970: 0),
                                        doc: file?.doc)
                        notes.append(note)
                    }
                }
            }
            walk(outline, folder: "")
        }
        return notes.sorted { $0.createdAt > $1.createdAt }
    }

    public func load(id: String) -> Note? {
        for dir in layout.researchProjectDirs() {
            let projectID = projectID(forDirectory: dir)
            guard let outline = try? outlineStore(for: dir).load(),
                  let node = findLeafNode(id: id, in: outline) else { continue }
            let folder = folderPath(ofLeafID: id, in: outline) ?? ""
            let file = docStore(for: dir).load(id: id)
            let title = (file?.title ?? "").trimmedForNote.isEmpty ? node.title : (file?.title ?? node.title)
            return Note(id: node.id,
                        title: title,
                        project: projectID,
                        folder: folder,
                        createdAt: node.createdAt ?? Date(timeIntervalSince1970: 0),
                        doc: file?.doc)
        }
        return nil
    }

    /// 保存资料（标题与正文真源一起写回 `sections/<id>.qwdoc.json` 并更新 `outline.json` 的位置）。
    @discardableResult
    public func save(_ note: Note) throws -> Note {
        try layout.ensureDirectories()
        let (projectID, dir) = try resolveLibraryForWrite(project: note.project)
        var normalized = note
        normalized.project = projectID
        let folderPath = Self.sanitizeFolderPath(normalized.folder)
        normalized.folder = folderPath
        let store = outlineStore(for: dir)
        var outline = try store.load()
        let docs = docStore(for: dir)

        let title = normalized.displayTitle
        let existingFile = docs.load(id: normalized.id)
        let doc = normalized.doc ?? existingFile?.doc ?? RichDoc()
        try docs.save(ResearchDocumentFile(title: title, doc: doc), id: normalized.id)

        // 同一个 id 只应出现在一个位置：先移除旧节点，再插到新的文件夹下。
        _ = removeLeaf(id: normalized.id, in: &outline)
        let leaf = OutlineNode(id: normalized.id,
                               title: title,
                               kind: .section,
                               createdAt: normalized.createdAt,
                               children: [])
        insertLeaf(into: &outline, folderPath: folderPath, leaf: leaf)
        try store.save(outline)
        return normalized
    }

    /// 资料富文本真源：读取 `sections/<id>.qwdoc.json` 里的 `doc`。
    public func loadRichDoc(id: String, project: String = "", folder: String = "") -> RichDoc? {
        if !project.isEmpty, let dir = existingLibraryDir(for: project) {
            return docStore(for: dir).load(id: id)?.doc
        }
        for dir in layout.researchProjectDirs() {
            if let file = docStore(for: dir).load(id: id)?.doc { return file }
        }
        return nil
    }

    /// 保存资料正文真源；若资料还没有结构树节点则补建，标题沿用已有节点的标题。
    @discardableResult
    public func saveRichDoc(_ doc: RichDoc, id: String, project: String, folder: String) throws -> URL {
        try layout.ensureDirectories()
        let (projectID, dir) = try resolveLibraryForWrite(project: project)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        let docs = docStore(for: dir)
        let existingNode = findLeafNode(id: id, in: outline)
        let existingFile = docs.load(id: id)
        var title = existingNode?.title ?? existingFile?.title ?? ""
        if title.trimmedForNote.isEmpty {
            let firstLine = doc.plainText.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
            title = firstLine.isEmpty ? L("未命名资料") : String(firstLine.prefix(80))
        }
        try docs.save(ResearchDocumentFile(title: title, doc: doc), id: id)
        if existingNode == nil {
            let folderPath = Self.sanitizeFolderPath(folder)
            let leaf = OutlineNode(id: id, title: title, kind: .section, createdAt: Date(), children: [])
            insertLeaf(into: &outline, folderPath: folderPath, leaf: leaf)
            try store.save(outline)
        } else if var node = existingNode, node.title != title {
            OutlineTree.update(&outline, id: id) { $0.title = title }
            try store.save(outline)
        }
        _ = projectID
        return docs.url(id)
    }

    public func delete(id: String) throws {
        for dir in layout.researchProjectDirs() {
            let store = outlineStore(for: dir)
            guard var outline = try? store.load() else { continue }
            if removeLeaf(id: id, in: &outline) != nil {
                try? store.save(outline)
            }
            docStore(for: dir).delete(id: id)
        }
    }

    // MARK: - Trash（回收站：v2 在各资料库 .trash/，兼容旧版 资料/.trash/）

    /// 把一条资料移入资料回收站（结构树节点与正文一起可恢复）。
    @discardableResult
    public func moveToTrash(id: String, title: String) throws -> TrashItem? {
        try layout.ensureDirectories()
        for dir in layout.researchProjectDirs() {
            let store = outlineStore(for: dir)
            guard var outline = try? store.load(),
                  let found = removeLeaf(id: id, in: &outline) else { continue }
            let projectID = projectID(forDirectory: dir)
            let item = try trashStore(for: dir).moveToTrash(node: found.node,
                                                           parentID: found.parentID,
                                                           parentTitle: found.parentID.flatMap { OutlineTree.node(in: outline, id: $0)?.title },
                                                           index: found.index,
                                                           docs: [:])
            try store.save(outline)
            return TrashItem(id: item.id,
                             noteID: found.node.id,
                             title: title.trimmedForNote.isEmpty ? found.node.title : title,
                             deletedAt: item.deletedAt,
                             fileCount: max(item.sectionCount, 1),
                             kind: .note,
                             projectID: projectID)
        }
        return nil
    }

    public func trashItems() -> [TrashItem] {
        var items: [TrashItem] = []
        for dir in layout.researchProjectDirs() {
            let projectID = projectID(forDirectory: dir)
            for item in trashStore(for: dir).trashItems() {
                items.append(TrashItem(id: item.id,
                                       noteID: item.isFolder ? "" : item.nodeID,
                                       title: item.title,
                                       deletedAt: item.deletedAt,
                                       fileCount: max(item.sectionCount, 1),
                                       kind: item.isFolder ? .folder : .note,
                                       projectID: projectID))
            }
        }
        // 兼容旧版回收站（资料/.trash，按文件保存的清单）。
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(at: layout.researchTrashDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for entry in entries {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue,
                      let manifest = readLegacyManifest(from: entry) else { continue }
                items.append(TrashItem(id: entry.lastPathComponent,
                                       noteID: manifest.noteID,
                                       title: manifest.title ?? L("未命名资料"),
                                       deletedAt: manifest.deletedAt ?? Date(),
                                       fileCount: manifest.entries.count,
                                       kind: manifest.kind ?? .note,
                                       projectID: manifest.projectID))
            }
        }
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 从回收站恢复（资料条目回到结构树原位置；文件夹连同其子树与正文一起恢复）。
    @discardableResult
    public func restoreFromTrash(itemID: String) throws -> Note? {
        // v2：优先在各资料库的 .trash 中查找。
        for dir in layout.researchProjectDirs() {
            let trashDir = paths(for: dir).trashDir.appendingPathComponent(itemID, isDirectory: true)
            if FileManager.default.fileExists(atPath: trashDir.path) {
                let restore = try trashStore(for: dir).restoreFromTrash(itemID: itemID)
                let store = outlineStore(for: dir)
                var outline = try store.load()
                var parentID = restore.parentID
                if let pid = parentID, OutlineTree.node(in: outline, id: pid) == nil {
                    parentID = nil
                }
                let ok = OutlineTree.insert(&outline, restore.node, parentID: parentID, at: restore.index)
                if !ok {
                    outline.append(restore.node)
                }
                try store.save(outline)
                return restore.node.kind == .section ? load(id: restore.node.id) : nil
            }
        }
        // 旧版回收站：把旧的 .md / .qwdoc.json 资料导入为 v2 资料。
        return try restoreLegacyTrashItem(itemID: itemID)
    }

    /// 把整个资料文件夹移入资料回收站，可原地恢复。
    @discardableResult
    public func moveFolderToTrash(projectID: String, path: String, title: String) throws -> TrashItem? {
        let sanitized = Self.sanitizeFolderPath(path)
        guard !sanitized.isEmpty else { return nil }
        let (resolvedID, dir) = try resolveLibraryForWrite(project: projectID)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        guard let found = findFolderNode(in: outline, path: sanitized) else { return nil }
        let parentTitle = found.parentID.flatMap { OutlineTree.node(in: outline, id: $0)?.title }
        let item = try trashStore(for: dir).moveToTrash(node: found.node,
                                                       parentID: found.parentID,
                                                       parentTitle: parentTitle,
                                                       index: found.index,
                                                       docs: [:])
        OutlineTree.remove(&outline, id: found.node.id)
        try store.save(outline)
        return TrashItem(id: item.id,
                         noteID: "",
                         title: title.trimmedForNote.isEmpty ? found.node.title : title,
                         deletedAt: item.deletedAt,
                         fileCount: max(item.sectionCount, 1),
                         kind: .folder,
                         projectID: resolvedID)
    }

    public func deleteTrashItem(itemID: String) throws {
        for dir in layout.researchProjectDirs() {
            if FileManager.default.fileExists(atPath: paths(for: dir).trashDir.appendingPathComponent(itemID, isDirectory: true).path) {
                try trashStore(for: dir).deleteTrashItem(itemID: itemID)
            }
        }
        let legacyDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        if FileManager.default.fileExists(atPath: legacyDir.path) {
            try FileManager.default.removeItem(at: legacyDir)
        }
    }

    public func emptyTrash() throws {
        for dir in layout.researchProjectDirs() {
            try? trashStore(for: dir).emptyTrash()
        }
        let dir = layout.researchTrashDir
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    private func readLegacyManifest(from dir: URL) -> LegacyTrashManifest? {
        try? JSONCoding.read(LegacyTrashManifest.self, from: dir.appendingPathComponent("manifest.json"))
    }

    private func restoreLegacyTrashItem(itemID: String) throws -> Note? {
        guard !itemID.isEmpty, !itemID.contains("/"), itemID != ".", itemID != ".." else { return nil }
        let fm = FileManager.default
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        guard fm.fileExists(atPath: itemDir.path), let manifest = readLegacyManifest(from: itemDir) else { return nil }
        // 旧版的文件夹 / 整个资料项目回收站条目结构不同，保持原样等待人工处理，不冒险导入。
        if let kind = manifest.kind, kind != .note { return nil }
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        var mdNote: Note?
        var doc: RichDoc?
        for entry in manifest.entries {
            let file = filesDir.appendingPathComponent(entry.storedName)
            guard fm.fileExists(atPath: file.path) else { continue }
            if entry.storedName.hasSuffix(".md") {
                if let text = try? String(contentsOf: file, encoding: .utf8) {
                    mdNote = Note.parseMarkdown(text)
                }
            } else if entry.storedName.hasSuffix(".qwdoc.json") {
                if let data = try? Data(contentsOf: file) {
                    if let rich = try? JSONCoding.decode(RichDoc.self, from: data) {
                        doc = rich
                    } else if let wrapped = try? JSONCoding.decode(ResearchDocumentFile.self, from: data) {
                        doc = wrapped.doc
                    }
                }
            }
        }
        let noteID = manifest.noteID.trimmedForNote.isEmpty ? (mdNote?.id ?? IDGen.new("note")) : manifest.noteID
        let folder: String = {
            guard let rel = manifest.entries.first?.originalRelativePath else { return "" }
            var components = rel.split(separator: "/").map(String.init)
            // 旧路径形如 `res_default/读书笔记/xxx.md`：去掉资料库目录与文件名，剩下的是文件夹路径。
            if components.count >= 2 { components.removeLast() }
            if !components.isEmpty { components.removeFirst() }
            return Self.sanitizeFolderPath(components.joined(separator: "/"))
        }()
        let title: String = {
            let fromMD = mdNote?.title.trimmedForNote ?? ""
            if !fromMD.isEmpty { return fromMD }
            if let first = doc?.plainText.components(separatedBy: .newlines)
                .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                return String(first.prefix(80))
            }
            let fromManifest = (manifest.title ?? "").trimmedForNote
            return fromManifest.isEmpty ? L("未命名资料") : fromManifest
        }()
        let library = try resolveLibraryForWrite(project: "")
        var note = Note(id: noteID,
                        title: title,
                        project: library.id,
                        folder: folder,
                        createdAt: mdNote?.createdAt ?? manifest.deletedAt ?? Date(),
                        doc: doc ?? mdNote?.doc ?? RichDoc())
        // 防止与现存资料 id 撞车。
        if load(id: note.id) != nil { note.id = IDGen.new("note") }
        let saved = try save(note)
        try? fm.removeItem(at: itemDir)
        return load(id: saved.id)
    }

    // MARK: - Legacy migration（v1 资料库 → v2；旧版 Notes/*.md）

    /// 把仍是 v1 形态的资料库目录迁移为 v2：`.md` + 旁置 `.qwdoc.json` + 真实文件夹
    /// → `outline.json`（folder / section 节点）+ `sections/<id>.qwdoc.json`（`{ title, doc }`）。
    /// 迁移前可选整库备份；写入幂等（已有 outline.json 时直接返回）。
    private func migrateLibraryToV2IfNeeded(_ dir: URL, backup: Bool) throws {
        let fm = FileManager.default
        let paths = paths(for: dir)
        let hasOutline = fm.fileExists(atPath: paths.outlineURL.path)
        var info = readInfo(at: dir) ?? ResearchProjectInfo(id: dir.lastPathComponent, name: dir.lastPathComponent)
        if info.id.isEmpty { info.id = dir.lastPathComponent }

        if hasOutline {
            try fm.createDirectory(at: paths.sectionsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: paths.assetsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: paths.snapshotsDir, withIntermediateDirectories: true)
            if info.schemaVersion < FormatVersion.current {
                info.schemaVersion = FormatVersion.current
                try writeInfo(info, directory: dir)
            }
            return
        }

        // 收集 v1 文件：.md 提供标题与纯文本兜底，.qwdoc.json 提供富文本真源。
        struct MDRecord { let folder: String; let note: Note }
        struct DocRecord { let folder: String; let doc: RichDoc; let createdAt: Date }
        var mdByID: [String: MDRecord] = [:]
        var docByID: [String: DocRecord] = [:]
        var folderPaths = Set<String>()
        var hasLegacyContent = false

        func walk(_ url: URL, folder: String) {
            guard let entries = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey], options: [.skipsHiddenFiles]) else { return }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
                let name = entry.lastPathComponent
                if isDir.boolValue {
                    if folder.isEmpty && ["sections", "assets", "snapshots"].contains(name) { continue }
                    let rel = folder.isEmpty ? name : folder + "/" + name
                    folderPaths.insert(rel)
                    hasLegacyContent = true
                    walk(entry, folder: rel)
                } else {
                    if folder.isEmpty && (name == "research.json" || name == "outline.json") { continue }
                    hasLegacyContent = true
                    let created = (try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                    if name.hasSuffix(".qwdoc.json") {
                        let id = String(name.dropLast(".qwdoc.json".count))
                        guard docByID[id] == nil else { return }
                        if let data = try? Data(contentsOf: entry) {
                            if let wrapped = try? JSONCoding.decode(ResearchDocumentFile.self, from: data) {
                                docByID[id] = DocRecord(folder: folder, doc: wrapped.doc, createdAt: created)
                            } else if let rich = try? JSONCoding.decode(RichDoc.self, from: data) {
                                docByID[id] = DocRecord(folder: folder, doc: rich, createdAt: created)
                            } else {
                                issuesLog.append(CorruptFileGuard.makeIssue(for: entry, error: CocoaError(.fileReadCorruptFile)))
                            }
                        }
                    } else if name.hasSuffix(".md") {
                        guard let text = try? String(contentsOf: entry, encoding: .utf8) else { return }
                        if let parsed = Note.parseMarkdown(text) {
                            let id = parsed.id.isEmpty ? String(name.dropLast(3)) : parsed.id
                            guard mdByID[id] == nil else { return }
                            var note = parsed
                            note.id = id
                            mdByID[id] = MDRecord(folder: folder, note: note)
                        }
                    }
                }
            }
        }
        walk(dir, folder: "")

        // 迁移前整库备份（v1 原样保留，含所有 .md / 旁置正文 / .assets）。
        if backup, hasLegacyContent {
            let backupRoot = layout.hiddenDir
                .appendingPathComponent("migrations", isDirectory: true)
                .appendingPathComponent("research-v1-\(CorruptFileGuard.timestamp())", isDirectory: true)
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
            let dest = backupRoot.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
            try fm.copyItem(at: dir, to: dest)
        }

        try fm.createDirectory(at: paths.sectionsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.assetsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.snapshotsDir, withIntermediateDirectories: true)

        // 配对同一 id 的 .md 与 .qwdoc.json（即使旧 bug 把它们留在了不同文件夹）。
        let ids = Set(mdByID.keys).union(docByID.keys).sorted()
        var leaves: [(id: String, title: String, createdAt: Date, folder: String)] = []
        let docs = docStore(for: dir)
        for id in ids {
            let md = mdByID[id]
            let dv = docByID[id]
            let folder = Self.sanitizeFolderPath(md?.folder ?? dv?.folder ?? "")
            let doc = dv?.doc ?? md?.note.doc ?? RichDoc()
            let mdTitle = md?.note.title.trimmedForNote ?? ""
            let title: String = {
                if !mdTitle.isEmpty { return mdTitle }
                if let first = doc.plainText.components(separatedBy: .newlines)
                    .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
                    return String(first.prefix(80))
                }
                return L("未命名资料")
            }()
            let createdAt = md?.note.createdAt ?? dv?.createdAt ?? Date(timeIntervalSince1970: 0)
            try docs.save(ResearchDocumentFile(title: title, doc: doc), id: id)
            leaves.append((id, title, createdAt, folder))
        }

        // 结构树：默认文件夹 + 旧目录里的全部文件夹（含空文件夹）+ 资料条目。
        var outline: [OutlineNode] = Self.defaultFolderNames.map {
            OutlineNode(id: IDGen.new("folder"), title: $0, kind: .folder)
        }
        for path in folderPaths.sorted() {
            ensureFolderPath(path, in: &outline)
        }
        for leaf in leaves.sorted(by: { lhs, rhs in
            if lhs.folder == rhs.folder { return lhs.createdAt < rhs.createdAt }
            return lhs.folder < rhs.folder
        }) {
            let node = OutlineNode(id: leaf.id, title: leaf.title, kind: .section, createdAt: leaf.createdAt, children: [])
            insertLeaf(into: &outline, folderPath: leaf.folder, leaf: node)
        }
        try outlineStore(for: dir).save(outline)

        // 图片附件：旧 `.assets/` → 新 `assets/`。
        let oldAssets = dir.appendingPathComponent(".assets", isDirectory: true)
        if fm.fileExists(atPath: oldAssets.path),
           let entries = try? fm.contentsOfDirectory(at: oldAssets, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for entry in entries {
                let target = paths.assetsDir.appendingPathComponent(entry.lastPathComponent)
                if !fm.fileExists(atPath: target.path) {
                    try? fm.copyItem(at: entry, to: target)
                }
            }
        }

        // 删除旧架构的文件夹与文件（备份已保留原样，outline 已原子写入）。
        if hasLegacyContent,
           let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            let keep: Set<String> = ["research.json", "outline.json", "sections", "assets", "snapshots", ".trash"]
            for entry in entries where !keep.contains(entry.lastPathComponent) {
                try? fm.removeItem(at: entry)
            }
        }

        info.schemaVersion = FormatVersion.current
        try writeInfo(info, directory: dir)
    }

    public func migrateLegacyNotesIfNeeded(destination projectID: String) throws {
        let fm = FileManager.default
        let legacy = layout.legacyNotesDir
        guard let files = try? fm.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        let markdownFiles = files.filter { $0.pathExtension.lowercased() == "md" }
        guard !markdownFiles.isEmpty else {
            if let remaining = try? fm.contentsOfDirectory(atPath: legacy.path), remaining.isEmpty {
                try? fm.removeItem(at: legacy)
            }
            return
        }
        let library = try resolveLibraryForWrite(project: projectID)
        for file in markdownFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  var note = Note.parseMarkdown(text) else { continue }
            // 旧版笔记都是读书笔记，迁移到默认资料库的「读书笔记」文件夹下。
            note.project = library.id
            note.folder = "读书笔记"
            if load(id: note.id) != nil { note.id = IDGen.new("note") }
            _ = try save(note)
            try? fm.removeItem(at: file)
        }
        if let remaining = try? fm.contentsOfDirectory(atPath: legacy.path), remaining.isEmpty {
            try? fm.removeItem(at: legacy)
        }
    }
}
