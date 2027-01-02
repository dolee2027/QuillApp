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
import CryptoKit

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

/// 「导入 Markdown 文件夹」的结果报告。
public struct MarkdownFolderImportReport: Sendable {
    /// 成功导入的资料条数。
    public var imported: Int = 0
    /// frontmatter 带 id 且库内已存在同 id 而跳过的条数。
    public var skippedExisting: Int = 0
    /// 跳过的非 .md / 不可读文件数。
    public var skippedFiles: Int = 0
    /// 收进 assets/ 的图片张数（按内容哈希去重后）。
    public var imagesCollected: Int = 0
    /// 未能落地的图片引用（格式：`<md 相对路径> → <引用原文>`）。
    public var missingImages: [String] = []

    public init() {}
}

/// 支持收进资料库 assets/ 的图片扩展名。
let MarkdownImportImageExtensions = ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "heic"]

/// 逐条解析 md 里的图片引用并收纳进 assets/。同一文件内允许混合写法；
/// 找不到的引用记入 missingImages（绝不静默丢）。
private final class MarkdownImageCollector {
    let root: URL
    let assetsDir: URL
    private(set) var collected = 0
    private(set) var missing: [String] = []
    private var hashToFilename: [String: String] = [:]
    private var counter = 0
    private var nameIndex: [String: [URL]] = [:]
    private var stemIndex: [String: [URL]] = [:]
    private let fm = FileManager.default

    init(root: URL, assetsDir: URL) {
        self.root = root.standardizedFileURL
        self.assetsDir = assetsDir
        indexDirectory(root)
    }

    private func indexDirectory(_ dir: URL) {
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory {
                indexDirectory(entry)
            } else if MarkdownImportImageExtensions.contains(entry.pathExtension.lowercased()) {
                nameIndex[entry.lastPathComponent.lowercased(), default: []].append(entry.standardizedFileURL)
                stemIndex[entry.deletingPathExtension().lastPathComponent.lowercased(), default: []].append(entry.standardizedFileURL)
            }
        }
    }

    /// 解析一条图片引用；返回 nil 表示找不到（调用方渲染占位段落）。
    func resolve(_ raw: String, mdFile: URL, noteID: String) -> ImageRef? {
        var token = raw.trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { return nil }

        // base64 内嵌图：data:image/<ext>;base64,<payload>
        if token.hasPrefix("data:image/") {
            guard let comma = token.range(of: "base64,") else { return nil }
            let mime = String(token[token.index(token.startIndex, offsetBy: "data:image/".count)..<comma.lowerBound])
            let ext = mime.split(separator: ";").first.map(String.init) ?? "png"
            guard let data = Data(base64Encoded: String(token[comma.upperBound...])) else { return nil }
            return store(data: data, ext: ext, noteID: noteID)
        }

        // file:// 绝对路径
        if token.hasPrefix("file://"), let url = URL(string: token), fm.isReadableFile(atPath: url.path) {
            return store(fileAt: url, noteID: noteID)
        }

        // 归一：百分号解码、反斜杠转正斜杠、去掉 ./ 前缀
        if let decoded = token.removingPercentEncoding { token = decoded }
        token = token.replacingOccurrences(of: "\\", with: "/")
        while token.hasPrefix("./") { token = String(token.dropFirst(2)) }

        // 系统绝对路径
        if token.hasPrefix("/"), fm.isReadableFile(atPath: token) {
            return store(fileAt: URL(fileURLWithPath: token), noteID: noteID)
        }

        // 1) 相对 md 文件所在目录；2) 相对导入根（"/"开头视为根相对）
        let relative = token.hasPrefix("/") ? String(token.dropFirst()) : token
        for base in [mdFile.deletingLastPathComponent(), root] {
            let candidate = base.appendingPathComponent(relative).standardizedFileURL
            if fm.isReadableFile(atPath: candidate.path) { return store(fileAt: candidate, noteID: noteID) }
        }

        // 3) 按文件名 / 去扩展名在整个导入文件夹里不区分大小写模糊匹配
        let base = (relative as NSString).lastPathComponent.lowercased()
        let stem = (base as NSString).deletingPathExtension
        for index in [nameIndex, stemIndex] {
            let candidates = (index[base] ?? (base == stem ? nil : index[stem])) ?? []
            if let hit = nearest(candidates, to: mdFile) {
                return store(fileAt: hit, noteID: noteID)
            }
        }
        return nil
    }

    /// 记录缺失引用（md 相对路径 + 引用原文）。
    func recordMissing(_ raw: String, mdFile: URL, root: URL) {
        let filePath = (mdFile.path as NSString).resolvingSymlinksInPath
        let rootPath = (root.path as NSString).resolvingSymlinksInPath
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let rel = filePath.hasPrefix(prefix) ? String(filePath.dropFirst(prefix.count)) : mdFile.lastPathComponent
        missing.append("\(rel) → \(raw)")
    }

    private func nearest(_ urls: [URL], to mdFile: URL) -> URL? {
        let mdDir = mdFile.deletingLastPathComponent().standardizedFileURL.path
        return urls.min { lhs, rhs in
            let lSame = lhs.deletingLastPathComponent().standardizedFileURL.path == mdDir
            let rSame = rhs.deletingLastPathComponent().standardizedFileURL.path == mdDir
            if lSame != rSame { return lSame }
            return lhs.path.components(separatedBy: "/").count < rhs.path.components(separatedBy: "/").count
        }
    }

    private func store(fileAt url: URL, noteID: String) -> ImageRef? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var ext = url.pathExtension.lowercased()
        if !MarkdownImportImageExtensions.contains(ext) { ext = "png" }
        return store(data: data, ext: ext, noteID: noteID)
    }

    private func store(data: Data, ext: String, noteID: String) -> ImageRef? {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let filename: String
        if let existing = hashToFilename[hash] {
            filename = existing  // 内容去重：同一张图只存一份
        } else {
            counter += 1
            filename = "img_\(noteID)_\(counter).\(ext)"
            do {
                try data.write(to: assetsDir.appendingPathComponent(filename), options: .atomic)
            } catch {
                return nil
            }
            hashToFilename[hash] = filename
            collected += 1
        }
        let dims = ImageDimensions.pixelInfo(at: assetsDir.appendingPathComponent(filename))
        let dpi = Double(dims?.dpi ?? 72)
        let pixelW = Double(dims?.pixelWidth ?? 0), pixelH = Double(dims?.pixelHeight ?? 0)
        return ImageRef(id: IDGen.new("img"),
                        filename: filename,
                        scale: 1,
                        naturalWidth: pixelW * 72 / dpi,
                        naturalHeight: pixelH * 72 / dpi,
                        pixelWidth: pixelW,
                        pixelHeight: pixelH)
    }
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
    /// - Parameter mountFolder: 非空时，外来资料库的整棵树挂到这个文件夹下（如「外脑」），保持顶层整洁。
    private func mergeV2Library(from source: URL, into primary: URL, mountFolder: String = "",
                                tidyContent: Bool = true) throws {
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
                        if tidyContent {
                            let cleaned = ContentCleaner.tidy(file.doc, action: .tidyAll)
                            let prepared = cleaned.changed
                                ? ResearchDocumentFile(title: file.title, doc: cleaned.doc)
                                : file
                            try primaryDocs.save(prepared, id: node.id)
                        } else {
                            try primaryDocs.save(file, id: node.id)
                        }
                    }
                    insertLeaf(into: &primaryOutline, folderPath: folderPath, leaf: node)
                }
            }
        }
        try merge(nodes: sourceOutline, folderPath: mountFolder)
        try outlineStore(for: primary).save(primaryOutline)
    }

    /// 把另一个工程包的资料库合并进当前工程的唯一资料库（导入已有工程的资料包）。
    ///
    /// 外来资料库的整棵树挂到 `mountFolderName` 文件夹下（默认「外脑」），导入后用户可再改名。
    /// 文件夹按路径合并，同 id 资料保留当前工程那份，附件按文件名去重；重复导入同一个包是幂等的。
    /// 来源包原样不动：先复制到隐藏暂存区并迁移为 v2，再合并。
    /// - Returns: 实际使用的挂载文件夹名。
    @discardableResult
    public func importAndMerge(from sourcePackage: URL, mountFolderName rawName: String,
                               tidyContent: Bool = true) throws -> String {
        let fm = FileManager.default
        let sourceLayout = LibraryLayout(workPackage: sourcePackage)
        guard let sourceDir = WorkStore.primaryResearchDir(in: sourceLayout) else {
            throw ResearchImportError.sourceHasNoLibrary
        }
        let mountFolder = Self.sanitizeMountFolderName(rawName)

        try layout.ensureDirectories()
        guard let primary = primaryResearchDir(in: layout.researchProjectDirs()) else {
            throw ResearchImportError.targetAlreadyHasLibrary
        }
        try migrateLibraryToV2IfNeeded(primary, backup: true)

        let stagingRoot = layout.hiddenDir
            .appendingPathComponent("migrations", isDirectory: true)
            .appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        let staging = stagingRoot.appendingPathComponent(sourceDir.lastPathComponent, isDirectory: true)
        try fm.copyItem(at: sourceDir, to: staging)
        try migrateLibraryToV2IfNeeded(staging, backup: false)
        try mergeV2Library(from: staging, into: primary, mountFolder: mountFolder, tidyContent: tidyContent)
        return mountFolder
    }

    /// 对指定资料库目录里所有资料正文执行一次「一键基础整理」，返回实际改动条数。
    /// 用于整体复制导入资料包后的导入期整理，只作用于目标目录，来源工程包不受影响。
    @discardableResult
    public func tidyLibraryContent(in dir: URL) -> Int {
        let store = docStore(for: dir)
        var changed = 0
        for id in store.existingIDs() {
            guard let file = store.load(id: id) else { continue }
            let result = ContentCleaner.tidy(file.doc, action: .tidyAll)
            guard result.changed else { continue }
            try? store.save(ResearchDocumentFile(title: file.title, doc: result.doc), id: id)
            changed += 1
        }
        return changed
    }

    /// 挂载文件夹名净化：`/` 与 `:` 替换为全角，空白裁剪，空则用「外脑」。
    static func sanitizeMountFolderName(_ rawName: String) -> String {
        let sanitized = rawName
            .replacingOccurrences(of: "/", with: "／")
            .replacingOccurrences(of: ":", with: "：")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? L("外脑") : sanitized
    }

    /// 把一个外部文件夹里的 .md 文件导入当前资料库：目录结构原样映射为文件夹树，
    /// 整体挂到 `mountFolderName`（默认「外脑」）下。
    ///
    /// - 每个 .md 一条资料；frontmatter（App 11 键风格）可选，缺省用文件名做标题、文件修改时间做创建时间。
    /// - 图片逐条引用单独解析（同一文件允许混合写法）：标准 `![](...)`、Obsidian `![[...]]`、`<img>`、
    ///   `data:` URI；路径百分号解码、反斜杠归一；查找顺序：相对 md 文件 → 相对导入根 → 按文件名模糊匹配。
    /// - 图片复制进 assets/（按内容哈希去重），资料从此自包含；找不到的引用留占位段落并进报告。
    /// - frontmatter 带 id 且库内已存在同 id → 跳过（重复导入幂等）；非 .md 文件跳过并计数。
    @discardableResult
    public func importMarkdownFolder(from folder: URL, mountFolderName rawName: String) throws -> MarkdownFolderImportReport {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder.path])
        }
        let root = folder.standardizedFileURL
        // /var、/tmp 等是符号链接：枚举出的文件路径可能带 /private 前缀，先解析符号链接再算相对路径。
        let rootPath = (root.path as NSString).resolvingSymlinksInPath
        let mountFolder = Self.sanitizeMountFolderName(rawName)
        let library = try loadLibrary()
        try fm.createDirectory(at: paths(for: layout.researchProjectDir(library.id)).assetsDir, withIntermediateDirectories: true)

        // 枚举全部 .md（跳过隐藏目录如 .obsidian），按相对路径排序保证稳定顺序。
        var mdFiles: [URL] = []
        var nonMarkdownCount = 0
        func walk(_ dir: URL) {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDirectory {
                    walk(entry)
                } else if entry.pathExtension.lowercased() == "md" {
                    mdFiles.append(entry)
                } else {
                    nonMarkdownCount += 1
                }
            }
        }
        walk(root)

        let collector = MarkdownImageCollector(root: root, assetsDir: paths(for: layout.researchProjectDir(library.id)).assetsDir)
        var report = MarkdownFolderImportReport()
        report.skippedFiles = nonMarkdownCount
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "yyyy-MM-dd"
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")

        for file in mdFiles.sorted(by: { $0.path < $1.path }) {
            let text: String
            do {
                text = try MarkdownImporter.readText(at: file)
            } catch {
                report.skippedFiles += 1
                continue
            }
            let parsed = Frontmatter.parse(text)
            let fields = parsed?.fields ?? [:]
            let body = parsed?.body ?? text

            // id：frontmatter 可选；同 id 已存在 → 跳过（幂等）
            let noteID: String
            if let rawID = fields["id"], !rawID.isEmpty {
                let clean = rawID.replacingOccurrences(of: "/", with: "_")
                if load(id: clean) != nil {
                    report.skippedExisting += 1
                    continue
                }
                noteID = clean
            } else {
                noteID = IDGen.new("note")
            }

            // created：frontmatter → 文件修改时间
            var created = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            if let iso = fields["created"], !iso.isEmpty,
               let parsedDate = ISO8601DateFormatter().date(from: iso) ?? dayFormatter.date(from: iso) {
                created = parsedDate
            }

            // folder：挂载名 + md 相对子目录（逐级净化组件）
            let filePath = (file.path as NSString).resolvingSymlinksInPath
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let relPath = filePath.hasPrefix(prefix) ? String(filePath.dropFirst(prefix.count)) : file.lastPathComponent
            let relDir = (relPath as NSString).deletingLastPathComponent
            var subComponents: [String] = []
            if relDir != "." {
                for component in relDir.split(separator: "/") {
                    subComponents.append(String(component).replacingOccurrences(of: "/", with: "／"))
                }
            }
            let folderPath = Self.sanitizeFolderPath(([mountFolder] + subComponents).joined(separator: "/"))

            // 图片解析：逐条引用独立处理
            let resolver: MarkdownImporter.ImageResolver = { raw in
                if let ref = collector.resolve(raw, mdFile: file, noteID: noteID) {
                    return ref
                }
                collector.recordMissing(raw, mdFile: file, root: root)
                return nil
            }
            let result = MarkdownImporter.importDocument(text: body, fileName: file.lastPathComponent,
                                                         imageResolver: resolver)

            // 标题：frontmatter.title > 第一个 H1 > 文件名去扩展名（由 MarkdownImporter 决定后两级）
            let fmTitle = fields["title"].map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let title = fmTitle.isEmpty ? result.title : fmTitle
            _ = try saveRichDoc(result.doc, id: noteID, project: library.id, folder: folderPath,
                                createdAt: created, title: title)
            report.imported += 1
        }
        report.imagesCollected = collector.collected
        report.missingImages = collector.missing
        return report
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

    /// 移动文件夹（连同其中的子文件夹与全部资料）到另一个文件夹下；`toParent` 为空表示根目录。
    /// 返回移动后的新路径；目标非法或无需移动时返回原路径。
    @discardableResult
    public func moveFolder(projectID: String, path: String, toParent parentPath: String) throws -> String {
        let oldPath = Self.sanitizeFolderPath(path)
        let targetPath = Self.sanitizeFolderPath(parentPath)
        guard !oldPath.isEmpty else { return "" }
        if targetPath == oldPath || targetPath.hasPrefix(oldPath + "/") {
            return oldPath
        }
        let components = oldPath.split(separator: "/").map(String.init)
        let currentParentPath = components.dropLast().joined(separator: "/")
        if currentParentPath == targetPath {
            return oldPath
        }
        let (_, dir) = try resolveLibraryForWrite(project: projectID)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        guard let found = findFolderNode(in: outline, path: oldPath) else { return oldPath }
        let targetParentID: String?
        if targetPath.isEmpty {
            targetParentID = nil
        } else {
            if findFolderNode(in: outline, path: targetPath) == nil {
                ensureFolderPath(targetPath, in: &outline)
            }
            targetParentID = findFolderNode(in: outline, path: targetPath)?.node.id
        }
        let siblings: [OutlineNode]
        if let targetParentID, let parent = OutlineTree.node(in: outline, id: targetParentID) {
            siblings = parent.children
        } else {
            siblings = outline
        }
        var finalTitle = found.node.title
        if siblings.contains(where: { $0.kind == .folder && $0.title == finalTitle && $0.id != found.node.id }) {
            let base = finalTitle
            var suffix = 2
            while siblings.contains(where: { $0.kind == .folder && $0.title == "\(base) \(suffix)" }) {
                suffix += 1
            }
            finalTitle = "\(base) \(suffix)"
        }
        if finalTitle != found.node.title {
            OutlineTree.update(&outline, id: found.node.id) { $0.title = finalTitle }
        }
        guard OutlineTree.move(&outline, nodeID: found.node.id, toParentID: targetParentID, at: nil) else {
            return oldPath
        }
        try store.save(outline)
        return targetPath.isEmpty ? finalTitle : targetPath + "/" + finalTitle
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

    /// 保存资料正文真源；若资料还没有结构树节点则补建。
    /// - Parameters:
    ///   - createdAt: 新建节点时的创建时间（如按文件修改时间导入）；缺省为当前时间。
    ///   - title: 显式标题；缺省沿用已有节点标题或正文首行。
    @discardableResult
    public func saveRichDoc(_ doc: RichDoc, id: String, project: String, folder: String,
                            createdAt: Date? = nil, title explicitTitle: String? = nil) throws -> URL {
        try layout.ensureDirectories()
        let (projectID, dir) = try resolveLibraryForWrite(project: project)
        let store = outlineStore(for: dir)
        var outline = try store.load()
        let docs = docStore(for: dir)
        let existingNode = findLeafNode(id: id, in: outline)
        let existingFile = docs.load(id: id)
        var title = explicitTitle ?? existingNode?.title ?? existingFile?.title ?? ""
        if title.trimmedForNote.isEmpty {
            let firstLine = doc.plainText.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
            title = firstLine.isEmpty ? L("未命名资料") : String(firstLine.prefix(80))
        }
        try docs.save(ResearchDocumentFile(title: title, doc: doc), id: id)
        if existingNode == nil {
            let folderPath = Self.sanitizeFolderPath(folder)
            let leaf = OutlineNode(id: id, title: title, kind: .section,
                                   createdAt: createdAt ?? Date(), children: [])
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
