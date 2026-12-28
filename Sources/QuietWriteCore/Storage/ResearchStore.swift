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
        case .project: return "资料项目"
        }
    }
}

/// 回收站中的一条已删除资料（或整个文件夹 / 资料项目）。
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

private struct TrashManifest: Codable {
    struct Entry: Codable {
        let storedName: String
        let originalRelativePath: String
    }
    let noteID: String
    let title: String
    let deletedAt: Date
    let entries: [Entry]
    let kind: TrashKind?
    let projectID: String?
}

/// 资料区存储：管理资料项目（Research/<project>/research.json）、项目内的文件夹树与笔记 `.md`。
/// 旧版的扁平 `Notes/*.md` 会一次性迁移到默认资料项目。
public final class ResearchStore {
    public let layout: LibraryLayout
    public static let defaultProjectID = "res_default"
    public static let defaultProjectName = "我的资料"
    public static let defaultFolderNames = ["读书笔记", "日常笔记", "收录"]

    /// 最近一次批量读取时遇到的损坏文件（已另存 `.corrupt-*.bak` 备份）。
    public private(set) var loadIssues: [StorageIssue] = []

    public init(layout: LibraryLayout) {
        self.layout = layout
    }

    public func resetLoadIssues() {
        loadIssues.removeAll()
    }

    // MARK: - Projects

    /// 读取所有资料项目；若一个都没有则创建默认资料项目，并迁移旧版 Notes。
    public func loadProjects() throws -> [ResearchProjectInfo] {
        loadIssues.removeAll()
        try layout.ensureDirectories()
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
                    loadIssues.append(CorruptFileGuard.makeIssue(for: infoURL, error: error))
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
        if infos.isEmpty {
            let created = try createProject(name: Self.defaultProjectName, id: Self.defaultProjectID)
            infos = [created]
        }
        infos.sort { $0.createdAt < $1.createdAt }
        let destination = infos.first(where: { $0.id == Self.defaultProjectID })?.id ?? infos[0].id
        try migrateLegacyNotesIfNeeded(destination: destination)
        return infos
    }

    public func createProject(name: String, id: String? = nil) throws -> ResearchProjectInfo {
        try layout.ensureDirectories()
        let fm = FileManager.default
        let normalizedName = Self.normalizedName(name)
        if let id {
            let existingDir = layout.researchProjectDir(id)
            if fm.fileExists(atPath: existingDir.path) {
                if let existing = readInfo(projectID: id) { return existing }
                let info = ResearchProjectInfo(id: id, name: normalizedName)
                try writeInfo(info, directory: existingDir)
                return info
            }
            let info = ResearchProjectInfo(id: id, name: normalizedName, createdAt: Date())
            // 工程包内使用可读文件夹名（资料/<资料项目名>/），旧版仍为 res_id 目录。
            let dir = layout.isWorkPackage ? layout.allocateResearchProjectDir(named: normalizedName) : existingDir
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try writeInfo(info, directory: dir)
            try seedDefaultFolders(projectID: id)
            return info
        }
        var info = ResearchProjectInfo(id: IDGen.new("res"), name: normalizedName, createdAt: Date())
        if !layout.isWorkPackage {
            while fm.fileExists(atPath: layout.researchProjectDir(info.id).path) {
                info.id = IDGen.new("res")
            }
        }
        let dir = layout.isWorkPackage ? layout.allocateResearchProjectDir(named: normalizedName)
                                       : layout.researchProjectDir(info.id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeInfo(info, directory: dir)
        try seedDefaultFolders(projectID: info.id)
        return info
    }

    private func seedDefaultFolders(projectID: String) throws {
        let root = layout.researchProjectDir(projectID)
        for name in Self.defaultFolderNames {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    public func renameProject(id: String, name: String) throws {
        guard var info = readInfo(projectID: id) else { return }
        info.name = Self.normalizedName(name)
        try writeInfo(info)
    }

    public func deleteProject(id: String) throws {
        let dir = layout.researchProjectDir(id)
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
    }

    public func readInfo(projectID: String) -> ResearchProjectInfo? {
        let infoURL = layout.researchProjectDir(projectID).appendingPathComponent("research.json")
        guard let data = try? Data(contentsOf: infoURL) else { return nil }
        var info = try? JSONDecoder().decode(ResearchProjectInfo.self, from: data)
        info?.id = projectID
        return info
    }

    private func writeInfo(_ info: ResearchProjectInfo, directory: URL? = nil) throws {
        let dir = directory ?? layout.researchProjectDir(info.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AtomicFile.write(try encoder.encode(info), to: dir.appendingPathComponent("research.json"))
    }

    /// 读取指定资料项目文件夹的元信息（不依赖目录名）。
    private func readInfo(at dir: URL) -> ResearchProjectInfo? {
        let url = dir.appendingPathComponent("research.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ResearchProjectInfo.self, from: data)
    }

    /// 资料项目文件夹对应的稳定项目 id：工程包内取 research.json 的 id，旧版取目录名。
    private func projectID(forDirectory dir: URL) -> String {
        if layout.isWorkPackage, let info = readInfo(at: dir), !info.id.isEmpty {
            return info.id
        }
        return dir.lastPathComponent
    }

    private static func normalizedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名资料项目") : trimmed
    }

    // MARK: - Folders

    /// 资料项目内的全部文件夹（相对路径，按名称排序）。
    public func folders(inProject projectID: String) -> [String] {
        relativeFolders(in: layout.researchProjectDir(projectID))
    }

    private func relativeFolders(in projectDir: URL) -> [String] {
        let fm = FileManager.default
        var result: [String] = []
        func walk(_ dir: URL, prefix: String) {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for entry in entries {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let rel = prefix.isEmpty ? entry.lastPathComponent : prefix + "/" + entry.lastPathComponent
                result.append(rel)
                walk(entry, prefix: rel)
            }
        }
        walk(projectDir, prefix: "")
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

    private func folderURL(projectID: String, folder: String) -> URL {
        let root = layout.researchProjectDir(projectID)
        let path = Self.sanitizeFolderPath(folder)
        guard !path.isEmpty else { return root }
        var url = root
        for component in path.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: true)
        }
        return url
    }

    /// 在资料项目的指定文件夹下新建文件夹，返回相对路径。
    @discardableResult
    public func createFolder(projectID: String, parentFolder: String = "", name: String) throws -> String {
        let fm = FileManager.default
        let parentPath = Self.sanitizeFolderPath(parentFolder)
        let baseName = Self.sanitizeSegment(name)
        let parentURL = folderURL(projectID: projectID, folder: parentPath)
        try fm.createDirectory(at: parentURL, withIntermediateDirectories: true)
        var candidate = baseName
        var suffix = 2
        while fm.fileExists(atPath: parentURL.appendingPathComponent(candidate, isDirectory: true).path) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }
        try fm.createDirectory(at: parentURL.appendingPathComponent(candidate, isDirectory: true), withIntermediateDirectories: true)
        return parentPath.isEmpty ? candidate : parentPath + "/" + candidate
    }

    /// 重命名（或移动）文件夹，返回新的相对路径。
    @discardableResult
    public func renameFolder(projectID: String, path: String, newName: String) throws -> String {
        let fm = FileManager.default
        let oldPath = Self.sanitizeFolderPath(path)
        guard !oldPath.isEmpty else { return "" }
        let oldURL = folderURL(projectID: projectID, folder: oldPath)
        guard fm.fileExists(atPath: oldURL.path) else { return oldPath }
        let components = oldPath.split(separator: "/").map(String.init)
        let parentPath = components.dropLast().joined(separator: "/")
        let parentURL = folderURL(projectID: projectID, folder: parentPath)
        let baseName = Self.sanitizeSegment(newName)
        var candidate = baseName
        var suffix = 2
        var newURL = parentURL.appendingPathComponent(candidate, isDirectory: true)
        while candidate != components.last && fm.fileExists(atPath: newURL.path) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
            newURL = parentURL.appendingPathComponent(candidate, isDirectory: true)
        }
        if newURL.path == oldURL.path { return oldPath }
        try fm.moveItem(at: oldURL, to: newURL)
        return parentPath.isEmpty ? candidate : parentPath + "/" + candidate
    }

    /// 删除文件夹及其内部所有笔记。
    public func deleteFolder(projectID: String, path: String) throws {
        let sanitized = Self.sanitizeFolderPath(path)
        guard !sanitized.isEmpty else { return }
        let url = folderURL(projectID: projectID, folder: sanitized)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    // MARK: - Notes

    /// 读取资料区里的全部笔记，`project` 与 `folder` 以实际所在目录为准。
    /// 大文库启动优化：默认 lazy 模式只读 `.md` 摘要，不把所有 `.qwdoc.json` 载入内存。
    public func loadAll(includeRichDocs: Bool = false) throws -> [Note] {
        loadIssues.removeAll()
        _ = try? loadProjects()
        let fm = FileManager.default
        var notes: [Note] = []
        for projectDir in layout.researchProjectDirs() {
            let projectID = projectID(forDirectory: projectDir)
            func walk(_ dir: URL, folderPath: String) {
                let entries: [URL]
                do {
                    entries = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                } catch {
                    loadIssues.append(StorageIssue(file: dir.lastPathComponent, backup: nil, reason: error.localizedDescription))
                    return
                }
                for entry in entries {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
                    if isDir.boolValue {
                        let rel = folderPath.isEmpty ? entry.lastPathComponent : folderPath + "/" + entry.lastPathComponent
                        walk(entry, folderPath: rel)
                    } else if entry.pathExtension.lowercased() == "md" {
                        do {
                            let text = try String(contentsOf: entry, encoding: .utf8)
                            guard var note = Note.parseMarkdown(text) else {
                                let backup = CorruptFileGuard.backupCorruptCopy(at: entry)
                                loadIssues.append(StorageIssue(file: entry.lastPathComponent,
                                                               backup: backup?.lastPathComponent,
                                                               reason: L("资料元数据格式无法解析")))
                                continue
                            }
                            if note.id.isEmpty {
                                note.id = entry.deletingPathExtension().lastPathComponent
                            }
                            note.project = projectID
                            note.folder = folderPath
                            if includeRichDocs {
                                note.doc = loadRichDoc(id: note.id, project: projectID, folder: folderPath)
                            }
                            notes.append(note)
                        } catch {
                            loadIssues.append(CorruptFileGuard.makeIssue(for: entry, error: error))
                        }
                    }
                }
            }
            walk(projectDir, folderPath: "")
        }
        return notes.sorted { $0.createdAt > $1.createdAt }
    }

    public func load(id: String) -> Note? {
        for projectDir in layout.researchProjectDirs() {
            let projectID = projectID(forDirectory: projectDir)
            if let found = findNoteFile(id: id, in: projectDir) {
                do {
                    let text = try String(contentsOf: found.url, encoding: .utf8)
                    guard var note = Note.parseMarkdown(text) else {
                        let backup = CorruptFileGuard.backupCorruptCopy(at: found.url)
                        loadIssues.append(StorageIssue(file: found.url.lastPathComponent,
                                                       backup: backup?.lastPathComponent,
                                                       reason: L("资料元数据格式无法解析")))
                        return nil
                    }
                    if note.id.isEmpty { note.id = id }
                    note.project = projectID
                    note.folder = found.folder
                    note.doc = loadRichDoc(id: note.id, project: projectID, folder: found.folder)
                    return note
                } catch {
                    loadIssues.append(CorruptFileGuard.makeIssue(for: found.url, error: error))
                    return nil
                }
            }
        }
        return nil
    }

    private func findNoteFile(id: String, suffix: String = ".md", in projectDir: URL) -> (url: URL, folder: String)? {
        let fm = FileManager.default
        func walk(_ dir: URL, folderPath: String) -> (URL, String)? {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
            for entry in entries {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    let rel = folderPath.isEmpty ? entry.lastPathComponent : folderPath + "/" + entry.lastPathComponent
                    if let found = walk(entry, folderPath: rel) { return found }
                } else if entry.lastPathComponent == id + suffix {
                    return (entry, folderPath)
                }
            }
            return nil
        }
        return walk(projectDir, folderPath: "")
    }

    /// 保存笔记到 `project` / `folder` 对应的位置；同一 id 的旧文件若在其他位置会被移走。
    @discardableResult
    public func save(_ note: Note) throws -> Note {
        try layout.ensureDirectories()
        let fm = FileManager.default
        var normalized = note
        let projects = try loadProjects()
        if normalized.project.isEmpty || !projects.contains(where: { $0.id == normalized.project }) {
            let fallback = projects.first(where: { $0.id == Self.defaultProjectID }) ?? projects[0]
            normalized.project = fallback.id
        }
        normalized.folder = Self.sanitizeFolderPath(normalized.folder)
        let targetDir = folderURL(projectID: normalized.project, folder: normalized.folder)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let target = targetDir.appendingPathComponent("\(normalized.id).md")
        try AtomicFile.writeString(normalized.toMarkdown(), to: target)
        let targetPath = target.resolvingSymlinksInPath().standardizedFileURL.path
        for projectDir in layout.researchProjectDirs() {
            removeOtherCopies(ofID: normalized.id, in: projectDir, keeping: targetPath, ext: "md")
        }
        return normalized
    }

    /// 资料富文本真源：与 `.md` 同目录保存为 `<id>.qwdoc.json`。
    public func loadRichDoc(id: String, project: String = "", folder: String = "") -> RichDoc? {
        let fm = FileManager.default
        if !project.isEmpty {
            let url = folderURL(projectID: project, folder: folder).appendingPathComponent("\(id).qwdoc.json")
            if fm.fileExists(atPath: url.path) {
                return loadRichDocFile(at: url)
            }
        }
        for projectDir in layout.researchProjectDirs() {
            if let found = findNoteFile(id: id, suffix: ".qwdoc.json", in: projectDir) {
                return loadRichDocFile(at: found.url)
            }
        }
        return nil
    }

    /// 读取资料正文；格式版本不兼容时只提示，不另存 .corrupt 备份。
    private func loadRichDocFile(at url: URL) -> RichDoc? {
        let doc: RichDoc
        do {
            let data = try Data(contentsOf: url)
            doc = try JSONCoding.decode(RichDoc.self, from: data)
        } catch {
            loadIssues.append(CorruptFileGuard.makeIssue(for: url, error: error))
            return nil
        }
        do {
            try FormatVersion.validate(doc.schemaVersion, kind: L("资料"))
        } catch {
            loadIssues.append(StorageIssue(file: url.lastPathComponent,
                                           backup: nil,
                                           reason: error.localizedDescription))
            return nil
        }
        return doc
    }

    @discardableResult
    public func saveRichDoc(_ doc: RichDoc, id: String, project: String, folder: String) throws -> URL {
        try layout.ensureDirectories()
        let fm = FileManager.default
        var normalizedProject = project
        let projects = try loadProjects()
        if normalizedProject.isEmpty || !projects.contains(where: { $0.id == normalizedProject }) {
            normalizedProject = projects.first(where: { $0.id == Self.defaultProjectID })?.id ?? projects[0].id
        }
        let targetDir = folderURL(projectID: normalizedProject, folder: Self.sanitizeFolderPath(folder))
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let target = targetDir.appendingPathComponent("\(id).qwdoc.json")
        try JSONCoding.write(doc, to: target)
        let targetPath = target.resolvingSymlinksInPath().standardizedFileURL.path
        for projectDir in layout.researchProjectDirs() {
            removeOtherCopies(ofID: id, in: projectDir, keeping: targetPath, ext: "qwdoc.json")
        }
        return target
    }

    /// 递归删除同一 id 在其他位置（其他项目或旧文件夹）留下的同类型副本，只保留刚写入的目标文件。
    private func removeOtherCopies(ofID id: String, in dir: URL, keeping targetPath: String, ext: String) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                removeOtherCopies(ofID: id, in: entry, keeping: targetPath, ext: ext)
            } else if entry.lastPathComponent == "\(id).\(ext)",
                      entry.resolvingSymlinksInPath().standardizedFileURL.path != targetPath {
                try? fm.removeItem(at: entry)
            }
        }
    }

    public func delete(id: String) throws {
        let fm = FileManager.default
        for projectDir in layout.researchProjectDirs() {
            while let found = findNoteFile(id: id, suffix: ".md", in: projectDir) {
                try? fm.removeItem(at: found.url)
            }
            while let found = findNoteFile(id: id, suffix: ".qwdoc.json", in: projectDir) {
                try? fm.removeItem(at: found.url)
            }
        }
    }

    // MARK: - Trash（最近删除）

    /// 把一条资料（`<id>.md` 与 `<id>.qwdoc.json`）连同原路径记录移入回收站；删除可撤销。
    @discardableResult
    public func moveToTrash(id: String, title: String) throws -> TrashItem? {
        try layout.ensureDirectories()
        let fm = FileManager.default
        let matches = collectNoteFiles(id: id)
        guard !matches.isEmpty else { return nil }
        let itemID = "\(CorruptFileGuard.timestamp())-\(id)"
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        var entries: [TrashManifest.Entry] = []
        for (index, url) in matches.enumerated() {
            let storedName = "\(index)-\(url.lastPathComponent)"
            try fm.moveItem(at: url, to: filesDir.appendingPathComponent(storedName))
            entries.append(TrashManifest.Entry(storedName: storedName,
                                               originalRelativePath: relativePath(from: layout.researchDir, to: url)))
        }
        let manifest = TrashManifest(noteID: id, title: title, deletedAt: Date(), entries: entries, kind: .note, projectID: nil)
        try JSONCoding.write(manifest, to: itemDir.appendingPathComponent("manifest.json"))
        return TrashItem(id: itemID, noteID: id, title: title, deletedAt: manifest.deletedAt, fileCount: entries.count)
    }

    public func trashItems() -> [TrashItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: layout.researchTrashDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var items: [TrashItem] = []
        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue,
                  let manifest = readManifest(from: entry) else { continue }
            items.append(TrashItem(id: entry.lastPathComponent,
                                   noteID: manifest.noteID,
                                   title: manifest.title,
                                   deletedAt: manifest.deletedAt,
                                   fileCount: manifest.entries.count,
                                   kind: manifest.kind ?? .note,
                                   projectID: manifest.projectID))
        }
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 从回收站恢复一条资料到原位置；原位置已有同名文件时不覆盖并抛错。
    @discardableResult
    public func restoreFromTrash(itemID: String) throws -> Note? {
        let fm = FileManager.default
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        guard let manifest = readManifest(from: itemDir) else { throw TrashError.manifestMissing }
        // 整个资料项目被删除时它本身就是缺失的那个目录，其余类型要求原项目文件夹仍然存在。
        if (manifest.kind ?? .note) != .project,
           let firstComponent = manifest.entries.compactMap({ $0.originalRelativePath.split(separator: "/").first.map(String.init) }).first,
           !fm.fileExists(atPath: layout.researchDir.appendingPathComponent(firstComponent, isDirectory: true).path) {
            throw TrashError.projectMissing(firstComponent)
        }
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        var prepared: [(source: URL, target: URL)] = []
        for entry in manifest.entries {
            let source = filesDir.appendingPathComponent(entry.storedName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = layout.researchDir.appendingPathComponent(entry.originalRelativePath)
            guard !fm.fileExists(atPath: target.path) else { throw TrashError.conflict(target.lastPathComponent) }
            prepared.append((source, target))
        }
        for item in prepared {
            try fm.createDirectory(at: item.target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: item.source, to: item.target)
        }
        try? fm.removeItem(at: itemDir)
        return (manifest.kind ?? .note) == .note ? load(id: manifest.noteID) : nil
    }

    /// 把整个资料文件夹移入资料回收站，可原地恢复。
    @discardableResult
    public func moveFolderToTrash(projectID: String, path: String, title: String) throws -> TrashItem? {
        let sanitized = Self.sanitizeFolderPath(path)
        guard !sanitized.isEmpty else { return nil }
        let fm = FileManager.default
        let url = folderURL(projectID: projectID, folder: sanitized)
        guard fm.fileExists(atPath: url.path) else { return nil }
        try layout.ensureDirectories()
        let itemID = makeTrashItemID(suffix: "folder-\(projectID)")
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        let storedName = "folder"
        let original = relativePath(from: layout.researchDir, to: url)
        let count = Self.fileCount(in: url)
        do {
            try fm.moveItem(at: url, to: filesDir.appendingPathComponent(storedName))
            let manifest = TrashManifest(noteID: "", title: title, deletedAt: Date(),
                                         entries: [TrashManifest.Entry(storedName: storedName, originalRelativePath: original)],
                                         kind: .folder, projectID: projectID)
            try JSONCoding.write(manifest, to: itemDir.appendingPathComponent("manifest.json"))
            return TrashItem(id: itemID, noteID: "", title: title, deletedAt: manifest.deletedAt,
                             fileCount: count, kind: .folder, projectID: projectID)
        } catch {
            try? fm.removeItem(at: itemDir)
            throw error
        }
    }

    /// 把整个资料项目（含文件夹、资料与附件）移入资料回收站，可原地恢复。
    @discardableResult
    public func moveProjectToTrash(id: String, name: String) throws -> TrashItem? {
        let fm = FileManager.default
        let dir = layout.researchProjectDir(id)
        guard !id.isEmpty, fm.fileExists(atPath: dir.path) else { return nil }
        try layout.ensureDirectories()
        let itemID = makeTrashItemID(suffix: "project-\(id)")
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        let filesDir = itemDir.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        let storedName = "project"
        let original = relativePath(from: layout.researchDir, to: dir)
        let count = Self.fileCount(in: dir)
        do {
            try fm.moveItem(at: dir, to: filesDir.appendingPathComponent(storedName))
            let manifest = TrashManifest(noteID: id, title: name, deletedAt: Date(),
                                         entries: [TrashManifest.Entry(storedName: storedName, originalRelativePath: original)],
                                         kind: .project, projectID: id)
            try JSONCoding.write(manifest, to: itemDir.appendingPathComponent("manifest.json"))
            return TrashItem(id: itemID, noteID: id, title: name, deletedAt: manifest.deletedAt,
                             fileCount: count, kind: .project, projectID: id)
        } catch {
            try? fm.removeItem(at: itemDir)
            throw error
        }
    }

    private func makeTrashItemID(suffix: String) -> String {
        let fm = FileManager.default
        let base = "\(CorruptFileGuard.timestamp())-\(suffix)"
        var itemID = base
        var serial = 2
        while fm.fileExists(atPath: layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true).path) {
            itemID = "\(base)-\(serial)"
            serial += 1
        }
        return itemID
    }

    private static func fileCount(in dir: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
        var count = 0
        for case let url as URL in enumerator {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                count += 1
            }
        }
        return count
    }

    public func deleteTrashItem(itemID: String) throws {
        let itemDir = layout.researchTrashDir.appendingPathComponent(itemID, isDirectory: true)
        if FileManager.default.fileExists(atPath: itemDir.path) {
            try FileManager.default.removeItem(at: itemDir)
        }
    }

    public func emptyTrash() throws {
        let dir = layout.researchTrashDir
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    private func collectNoteFiles(id: String) -> [URL] {
        let fm = FileManager.default
        var result: [URL] = []
        func walk(_ dir: URL) {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for entry in entries {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    walk(entry)
                } else {
                    let name = entry.lastPathComponent
                    if name == "\(id).md" || name == "\(id).qwdoc.json" { result.append(entry) }
                }
            }
        }
        walk(layout.researchDir)
        return result
    }

    private func relativePath(from base: URL, to url: URL) -> String {
        let baseComps = Self.comparablePathComponents(base)
        let fullComps = Self.comparablePathComponents(url)
        if fullComps.count > baseComps.count, Array(fullComps.prefix(baseComps.count)) == baseComps {
            return fullComps.dropFirst(baseComps.count).joined(separator: "/")
        }
        return url.lastPathComponent
    }

    /// 统一 /var 与 /private/var 等符号链接前缀差异，便于计算相对路径。
    private static func comparablePathComponents(_ url: URL) -> [String] {
        var comps = url.standardizedFileURL.pathComponents
        if comps.first == "/" { comps.removeFirst() }
        if comps.first == "private" { comps.removeFirst() }
        return comps
    }

    private func readManifest(from dir: URL) -> TrashManifest? {
        try? JSONCoding.read(TrashManifest.self, from: dir.appendingPathComponent("manifest.json"))
    }

    // MARK: - Legacy migration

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
        // 旧版笔记都是读书笔记，迁移到默认资料项目的「读书笔记」文件夹下。
        let destinationDir = folderURL(projectID: projectID, folder: "读书笔记")
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        for file in markdownFiles {
            let target = destinationDir.appendingPathComponent(file.lastPathComponent)
            guard !fm.fileExists(atPath: target.path) else { continue }
            try fm.moveItem(at: file, to: target)
        }
        if let remaining = try? fm.contentsOfDirectory(atPath: legacy.path), remaining.isEmpty {
            try? fm.removeItem(at: legacy)
        }
    }
}
