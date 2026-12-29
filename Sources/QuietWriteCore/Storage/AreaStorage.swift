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

/// 读取过程中遇到的损坏 / 不兼容文件记录（供上层统一提示）。
public final class StorageIssueLog {
    public private(set) var issues: [StorageIssue] = []

    public init() {}

    public func reset() { issues.removeAll() }
    public func append(_ issue: StorageIssue) { issues.append(issue) }
}

/// 一个「区域」（写作项目或资料库）在磁盘上的统一布局：
///
/// ```
/// <区域目录>/
/// ├── outline.json            标题与结构（结构树）
/// ├── sections/<id>.qwdoc.json 正文（唯一真源）
/// ├── assets/                 图片
/// ├── snapshots/              快照
/// └── .trash/                 回收站
/// ```
///
/// 写作项目额外有 `project.json`，资料库额外有 `research.json`，其余完全共用。
public struct AreaPaths: Sendable {
    public let dir: URL

    public init(dir: URL) {
        self.dir = dir.standardizedFileURL
    }

    public var outlineURL: URL { dir.appendingPathComponent("outline.json") }
    public var sectionsDir: URL { dir.appendingPathComponent("sections", isDirectory: true) }
    public var assetsDir: URL { dir.appendingPathComponent("assets", isDirectory: true) }
    public var snapshotsDir: URL { dir.appendingPathComponent("snapshots", isDirectory: true) }
    public var trashDir: URL { dir.appendingPathComponent(".trash", isDirectory: true) }
    public func docURL(_ id: String) -> URL { sectionsDir.appendingPathComponent("\(id).qwdoc.json") }
}

/// 结构树 `outline.json` 的读写：写作大纲与资料库结构共用同一格式。
public final class OutlineStore {
    public let paths: AreaPaths
    private let issues: StorageIssueLog

    public init(paths: AreaPaths, issues: StorageIssueLog) {
        self.paths = paths
        self.issues = issues
    }

    public func load() throws -> [OutlineNode] {
        guard FileManager.default.fileExists(atPath: paths.outlineURL.path) else { return [] }
        do {
            return try JSONCoding.read([OutlineNode].self, from: paths.outlineURL)
        } catch {
            issues.append(CorruptFileGuard.makeIssue(for: paths.outlineURL, error: error))
            throw error
        }
    }

    public func save(_ nodes: [OutlineNode]) throws {
        try JSONCoding.write(nodes, to: paths.outlineURL)
    }
}

/// 可以带格式版本号的正文文件（`RichDoc` 与资料库的 `ResearchDocumentFile`）。
public protocol AreaVersionedDocument: Codable {
    var schemaVersion: Int { get }
}

extension RichDoc: AreaVersionedDocument {}

/// 正文文件 `sections/<id>.qwdoc.json` 的读写：写作小节与资料条目共用。
public final class DocumentStore<T: AreaVersionedDocument> {
    public let dir: URL
    private let issues: StorageIssueLog
    private let kindLabel: () -> String

    public init(dir: URL, issues: StorageIssueLog, kindLabel: @escaping () -> String) {
        self.dir = dir
        self.issues = issues
        self.kindLabel = kindLabel
    }

    public func url(_ id: String) -> URL {
        dir.appendingPathComponent("\(id).qwdoc.json")
    }

    public func load(id: String) -> T? {
        let url = url(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value: T
        do {
            let data = try Data(contentsOf: url)
            value = try JSONCoding.decode(T.self, from: data)
        } catch {
            issues.append(CorruptFileGuard.makeIssue(for: url, error: error))
            return nil
        }
        do {
            try FormatVersion.validate(value.schemaVersion, kind: kindLabel())
        } catch {
            // 格式版本不兼容不是文件损坏：只提示，不另存 .corrupt 备份。
            issues.append(StorageIssue(file: url.lastPathComponent,
                                       backup: nil,
                                       reason: error.localizedDescription))
            return nil
        }
        return value
    }

    public func save(_ value: T, id: String) throws {
        try JSONCoding.write(value, to: url(id))
    }

    public func delete(id: String) {
        try? FileManager.default.removeItem(at: url(id))
    }

    /// 列出 sections 目录里现存的正文 id。
    public func existingIDs() -> [String] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasSuffix(".qwdoc.json") else { return nil }
            return String(name.dropLast(".qwdoc.json".count))
        }.sorted()
    }
}

/// 快照存储：内容寻址（manifest + SHA-256），只存正文的变化版本，恢复时可完整回滚。
///
/// ```
/// snapshots/
/// ├── objects/<sha256>                正文内容对象（去重，接近 1 倍体积）
/// └── <timestamp>/
///     ├── manifest.json              记录每个正文 id 的 hash
///     ├── outline.json               结构树副本
///     └── project.json / research.json
/// ```
public struct SnapshotManifest: Codable, Equatable, Sendable {
    public struct DocRef: Codable, Equatable, Sendable {
        public let sectionID: String
        public let hash: String

        public init(sectionID: String, hash: String) {
            self.sectionID = sectionID
            self.hash = hash
        }
    }

    public var schemaVersion: Int
    public var createdAt: Date
    public var infoFileName: String?
    public var outlineHash: String?
    public var docs: [DocRef]

    public init(schemaVersion: Int = 2,
                createdAt: Date,
                infoFileName: String?,
                outlineHash: String?,
                docs: [DocRef]) {
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.infoFileName = infoFileName
        self.outlineHash = outlineHash
        self.docs = docs
    }
}

public final class SnapshotStore {
    public let paths: AreaPaths
    public let infoURL: URL?
    public let infoFileName: String?
    public let objectsDir: URL

    public init(paths: AreaPaths, infoURL: URL?, infoFileName: String?) {
        self.paths = paths
        self.infoURL = infoURL
        self.infoFileName = infoFileName
        self.objectsDir = paths.snapshotsDir.appendingPathComponent("objects", isDirectory: true)
    }

    private func copyInfo(to target: URL) throws {
        guard let infoURL, let infoFileName,
              FileManager.default.fileExists(atPath: infoURL.path) else { return }
        try FileManager.default.copyItem(at: infoURL, to: target.appendingPathComponent(infoFileName))
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func objectURL(_ hash: String) -> URL {
        objectsDir.appendingPathComponent(hash)
    }

    /// 拍一份增量快照：正文按内容 hash 去重存进 `objects/`，manifest 记录引用关系。
    @discardableResult
    public func makeSnapshot(outline: [OutlineNode], date: Date = Date()) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.snapshotsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: objectsDir, withIntermediateDirectories: true)
        try JSONCoding.write(outline, to: paths.outlineURL)
        let baseID = CorruptFileGuard.timestamp(date)
        var snapshotID = baseID
        var suffix = 2
        while fm.fileExists(atPath: paths.snapshotsDir.appendingPathComponent(snapshotID, isDirectory: true).path) {
            snapshotID = "\(baseID)-\(suffix)"
            suffix += 1
        }
        let target = paths.snapshotsDir.appendingPathComponent(snapshotID, isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.copyItem(at: paths.outlineURL, to: target.appendingPathComponent("outline.json"))
        try copyInfo(to: target)
        let outlineData = (try? Data(contentsOf: paths.outlineURL)) ?? Data()
        var refs: [SnapshotManifest.DocRef] = []
        if let files = try? fm.contentsOfDirectory(at: paths.sectionsDir, includingPropertiesForKeys: nil) {
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = file.lastPathComponent
                guard name.hasSuffix(".qwdoc.json") else { continue }
                guard let data = try? Data(contentsOf: file) else { continue }
                let digest = Self.hash(data)
                let object = objectURL(digest)
                if !fm.fileExists(atPath: object.path) {
                    try AtomicFile.write(data, to: object)
                }
                let sectionID = String(name.dropLast(".qwdoc.json".count))
                refs.append(SnapshotManifest.DocRef(sectionID: sectionID, hash: digest))
            }
        }
        let manifest = SnapshotManifest(createdAt: date,
                                        infoFileName: infoURL != nil ? infoFileName : nil,
                                        outlineHash: Self.hash(outlineData),
                                        docs: refs)
        try JSONCoding.write(manifest, to: target.appendingPathComponent("manifest.json"))
        pruneSnapshots(keeping: 20)
        return snapshotID
    }

    private func pruneSnapshots(keeping limit: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: paths.snapshotsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        let sorted = entries.filter { url in
            guard url.lastPathComponent != "objects" else { return false }
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        if sorted.count > limit {
            for old in sorted.dropFirst(limit) {
                try? fm.removeItem(at: old)
            }
        }
        collectGarbage()
    }

    /// 清理没有任何快照引用的内容对象。
    private func collectGarbage() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: paths.snapshotsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        var referenced = Set<String>()
        for entry in entries {
            guard entry.lastPathComponent != "objects" else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let manifest = try? JSONCoding.read(SnapshotManifest.self, from: entry.appendingPathComponent("manifest.json")) else { continue }
            for ref in manifest.docs { referenced.insert(ref.hash) }
        }
        guard let objects = try? fm.contentsOfDirectory(at: objectsDir, includingPropertiesForKeys: nil) else { return }
        for object in objects where !referenced.contains(object.lastPathComponent) {
            try? fm.removeItem(at: object)
        }
    }

    public func listSnapshots() -> [SnapshotInfo] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: paths.snapshotsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        let items: [SnapshotInfo] = entries.compactMap { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let id = url.lastPathComponent
            guard id != "objects" else { return nil }
            if let manifest = try? JSONCoding.read(SnapshotManifest.self, from: url.appendingPathComponent("manifest.json")) {
                return SnapshotInfo(id: id, date: manifest.createdAt, sectionCount: manifest.docs.count)
            }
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
        let source = paths.snapshotsDir.appendingPathComponent(id, isDirectory: true)
        let sourceOutline = source.appendingPathComponent("outline.json")
        guard fm.fileExists(atPath: sourceOutline.path) else { throw SnapshotError.missing(id) }
        let restoredOutline = try JSONCoding.read([OutlineNode].self, from: sourceOutline)
        let safetyOutline = (try? JSONCoding.read([OutlineNode].self, from: paths.outlineURL)) ?? []
        _ = try makeSnapshot(outline: safetyOutline)

        // 先准备要恢复的正文数据，再动磁盘。
        var restoredDocs: [(id: String, data: Data)] = []
        let sectionsDir = paths.sectionsDir
        if let manifest = try? JSONCoding.read(SnapshotManifest.self, from: source.appendingPathComponent("manifest.json")) {
            for ref in manifest.docs {
                let object = objectURL(ref.hash)
                if let data = try? Data(contentsOf: object) {
                    restoredDocs.append((ref.sectionID, data))
                } else if let data = try? Data(contentsOf: sectionsDir.appendingPathComponent("\(ref.sectionID).qwdoc.json")),
                          Self.hash(data) == ref.hash {
                    restoredDocs.append((ref.sectionID, data))
                } else {
                    throw SnapshotError.missing(id)
                }
            }
        } else {
            // 兼容旧版全量快照：sections/ 下的文件全部恢复。
            let sourceSections = source.appendingPathComponent("sections", isDirectory: true)
            if let files = try? fm.contentsOfDirectory(at: sourceSections, includingPropertiesForKeys: nil) {
                for file in files where file.pathExtension == "json" {
                    let name = file.lastPathComponent
                    guard name.hasSuffix(".qwdoc.json") else { continue }
                    if let data = try? Data(contentsOf: file) {
                        restoredDocs.append((String(name.dropLast(".qwdoc.json".count)), data))
                    }
                }
            }
        }

        try AtomicFile.write(JSONCoding.encode(restoredOutline), to: paths.outlineURL)
        let infoName = infoFileName ?? "project.json"
        let sourceInfo = source.appendingPathComponent(infoName)
        if fm.fileExists(atPath: sourceInfo.path), let infoURL {
            try fm.createDirectory(at: paths.dir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: infoURL.path) { try fm.removeItem(at: infoURL) }
            try fm.copyItem(at: sourceInfo, to: infoURL)
        }
        try fm.createDirectory(at: sectionsDir, withIntermediateDirectories: true)
        if let existing = try? fm.contentsOfDirectory(at: sectionsDir, includingPropertiesForKeys: nil) {
            for file in existing where file.pathExtension == "json" {
                try fm.removeItem(at: file)
            }
        }
        for item in restoredDocs {
            try AtomicFile.write(item.data, to: sectionsDir.appendingPathComponent("\(item.id).qwdoc.json"))
        }
    }

    public func deleteSnapshot(id: String) throws {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { throw SnapshotError.invalidID }
        let url = paths.snapshotsDir.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        collectGarbage()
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

// MARK: - 节点回收站（写作项目与资料库共用）

/// 回收站中的一条记录：被删除的节点（含整棵子树与正文）。
public struct AreaTrashItem: Equatable, Identifiable, Sendable {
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
}

public struct AreaTrashRestore: Sendable {
    public let node: OutlineNode
    public let parentID: String?
    public let index: Int

    public init(node: OutlineNode, parentID: String?, index: Int) {
        self.node = node
        self.parentID = parentID
        self.index = index
    }
}

public enum AreaTrashError: LocalizedError {
    case invalidID
    case manifestMissing
    case conflict(String)

    public var errorDescription: String? {
        switch self {
        case .invalidID: return "回收站记录标识无效"
        case .manifestMissing: return "回收站记录缺失，无法恢复"
        case .conflict(let sectionID): return "正文「\(sectionID)」仍然存在，未覆盖"
        }
    }
}

private struct AreaTrashManifest: Codable {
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

/// 节点级回收站：`<区域>/.trash/<时间戳>-<节点id>/`（隐藏目录，不进快照与大纲）。
public final class NodeTrashStore {
    public let paths: AreaPaths

    public init(paths: AreaPaths) {
        self.paths = paths
    }

    /// 把一个小节 / 文件夹子树（连同各叶节点正文）移入回收站，可原位恢复。
    /// `docs` 里给出的正文会按当前内存内容写入回收站；未给出的读取磁盘上的 `sections/<id>.qwdoc.json`。
    @discardableResult
    public func moveToTrash(node: OutlineNode,
                            parentID: String?,
                            parentTitle: String?,
                            index: Int,
                            docs: [String: RichDoc]) throws -> AreaTrashItem {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.trashDir, withIntermediateDirectories: true)
        let baseID = "\(CorruptFileGuard.timestamp())-\(node.id)"
        var itemID = baseID
        var suffix = 2
        while fm.fileExists(atPath: paths.trashDir.appendingPathComponent(itemID, isDirectory: true).path) {
            itemID = "\(baseID)-\(suffix)"
            suffix += 1
        }
        let itemDir = paths.trashDir.appendingPathComponent(itemID, isDirectory: true)
        let docsDir = itemDir.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)

        let sectionIDs = OutlineTree.sectionIDs(in: [node])
        var refs: [AreaTrashManifest.DocRef] = []
        var originalsToRemove: [URL] = []
        do {
            for sid in sectionIDs {
                let storedName = "\(sid).qwdoc.json"
                let target = docsDir.appendingPathComponent(storedName)
                let source = paths.docURL(sid)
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
            let manifest = AreaTrashManifest(node: node,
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
        let manifestDate = (try? JSONCoding.read(AreaTrashManifest.self, from: itemDir.appendingPathComponent("manifest.json")))?.deletedAt ?? Date()
        return AreaTrashItem(id: itemID,
                             nodeID: node.id,
                             title: node.title,
                             isFolder: node.kind == .folder,
                             deletedAt: manifestDate,
                             sectionCount: sectionIDs.count,
                             parentTitle: parentTitle)
    }

    public func trashItems() -> [AreaTrashItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: paths.trashDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var items: [AreaTrashItem] = []
        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue,
                  let manifest = try? JSONCoding.read(AreaTrashManifest.self, from: entry.appendingPathComponent("manifest.json")) else { continue }
            items.append(AreaTrashItem(id: entry.lastPathComponent,
                                       nodeID: manifest.node.id,
                                       title: manifest.node.title,
                                       isFolder: manifest.node.kind == .folder,
                                       deletedAt: manifest.deletedAt,
                                       sectionCount: OutlineTree.sectionIDs(in: [manifest.node]).count,
                                       parentTitle: manifest.parentTitle))
        }
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    public func restoreFromTrash(itemID: String) throws -> AreaTrashRestore {
        guard !itemID.isEmpty, !itemID.contains("/"), itemID != ".", itemID != ".." else { throw AreaTrashError.invalidID }
        let fm = FileManager.default
        let itemDir = paths.trashDir.appendingPathComponent(itemID, isDirectory: true)
        let manifestURL = itemDir.appendingPathComponent("manifest.json")
        guard let manifest = try? JSONCoding.read(AreaTrashManifest.self, from: manifestURL) else {
            throw AreaTrashError.manifestMissing
        }
        let docsDir = itemDir.appendingPathComponent("docs", isDirectory: true)
        var prepared: [(source: URL, target: URL)] = []
        for ref in manifest.docs {
            let source = docsDir.appendingPathComponent(ref.storedName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = paths.docURL(ref.sectionID)
            if fm.fileExists(atPath: target.path) {
                throw AreaTrashError.conflict(ref.sectionID)
            }
            prepared.append((source, target))
        }
        try fm.createDirectory(at: paths.sectionsDir, withIntermediateDirectories: true)
        for item in prepared {
            try fm.moveItem(at: item.source, to: item.target)
        }
        try? fm.removeItem(at: itemDir)
        return AreaTrashRestore(node: manifest.node, parentID: manifest.parentID, index: manifest.index)
    }

    public func deleteTrashItem(itemID: String) throws {
        guard !itemID.isEmpty, !itemID.contains("/"), itemID != ".", itemID != ".." else { throw AreaTrashError.invalidID }
        let itemDir = paths.trashDir.appendingPathComponent(itemID, isDirectory: true)
        if FileManager.default.fileExists(atPath: itemDir.path) {
            try FileManager.default.removeItem(at: itemDir)
        }
    }

    public func emptyTrash() throws {
        if FileManager.default.fileExists(atPath: paths.trashDir.path) {
            try FileManager.default.removeItem(at: paths.trashDir)
        }
    }
}
