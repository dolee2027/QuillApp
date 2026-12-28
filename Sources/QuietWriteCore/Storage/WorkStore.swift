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

/// 一个 Quill「工程」（`.qwproj` 工程包）的元信息。
/// 工程包内含写作项目（`写作/`）与资料区（`资料/`），所有内部 ID 保持稳定。
public struct WorkInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var schemaVersion: Int
    public var createdAt: Date
    /// 工程包在磁盘上的位置；不写入 `work.json`（由 `WorkStore` 列出时注入）。
    public var packageURL: URL?

    public init(id: String = IDGen.new("work"),
                name: String,
                schemaVersion: Int = FormatVersion.current,
                createdAt: Date = Date(),
                packageURL: URL? = nil) {
        self.id = id
        self.name = name
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.packageURL = packageURL
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名工程") : trimmed
    }

    /// 当前工程对应的目录布局（工程包模式）。
    public var layout: LibraryLayout? {
        packageURL.map { LibraryLayout(workPackage: $0) }
    }
}

public enum WorkFileError: LocalizedError {
    case missingPackage(String)
    case invalidName
    case workJSONUnreadable(String)

    public var errorDescription: String? {
        switch self {
        case .missingPackage(let path):
            return LF("找不到工程包（缺少 work.json）：%@", path)
        case .invalidName:
            return L("工程名称无效")
        case .workJSONUnreadable(let reason):
            return LF("工程信息无法读取：%@", reason)
        }
    }
}

/// 工程包存储：`<文库根>/<工程名>.qwproj/`（Finder 中显示为单个工程文件）。
/// 包内结构：`work.json`、`写作/`、`资料/`、`.quietwrite/`。
public final class WorkStore {
    public static let packageExtension = "qwproj"
    public static let metadataFileName = "work.json"

    public let packageURL: URL
    public let layout: LibraryLayout

    public init(packageURL: URL) {
        let url = packageURL.standardizedFileURL
        self.packageURL = url
        self.layout = LibraryLayout(workPackage: url)
    }

    public var infoURL: URL { packageURL.appendingPathComponent(Self.metadataFileName) }

    public func readInfo() throws -> WorkInfo {
        let fm = FileManager.default
        guard fm.fileExists(atPath: infoURL.path) else {
            throw WorkFileError.missingPackage(packageURL.path)
        }
        var info: WorkInfo
        do {
            info = try JSONCoding.read(WorkInfo.self, from: infoURL)
        } catch {
            throw WorkFileError.workJSONUnreadable(error.localizedDescription)
        }
        // 格式版本来自更新版本的 Quill 时直接拒绝打开，避免旧版写坏新格式。
        try FormatVersion.validate(info.schemaVersion, kind: L("工程包"))
        if info.id.isEmpty { info.id = IDGen.new("work") }
        if info.name.isEmpty { info.name = packageURL.deletingPathExtension().lastPathComponent }
        info.packageURL = packageURL
        return info
    }

    public func saveInfo(_ info: WorkInfo) throws {
        var stored = info
        stored.packageURL = nil
        try JSONCoding.write(stored, to: infoURL)
    }

    // MARK: - Package helpers

    public static func isWorkPackage(at url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let package = url.standardizedFileURL
        return fm.fileExists(atPath: package.appendingPathComponent(metadataFileName).path, isDirectory: &isDir)
    }

    /// 清洗工程 / 项目名称作为文件夹显示名：去掉路径分隔符、首尾空白与开头的点。
    public static func sanitizeName(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmed = trimmed.replacingOccurrences(of: "/", with: "／")
        trimmed = trimmed.replacingOccurrences(of: ":", with: "：")
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名工程") : trimmed
    }

    /// 列出文库根目录下的全部工程包（跳过隐藏目录），按创建时间从新到旧排序。
    public static func listWorks(in libraryRoot: URL) -> [WorkInfo] {
        let fm = FileManager.default
        let root = libraryRoot.standardizedFileURL
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var works: [WorkInfo] = []
        for entry in entries where entry.pathExtension.lowercased() == packageExtension {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let store = WorkStore(packageURL: entry)
            guard let info = try? store.readInfo() else { continue }
            works.append(info)
        }
        return works.sorted { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.name < rhs.name }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// 新建工程包并初始化 `写作/`、`资料/`、`.quietwrite/`。
    /// `copyResearchFrom` 中的其他工程包会复制其全部资料项目到新工程的 `资料/` 中。
    @discardableResult
    public static func create(in libraryRoot: URL,
                              name: String,
                              id: String? = nil,
                              copyResearchFrom sources: [URL] = []) throws -> WorkInfo {
        let fm = FileManager.default
        let root = libraryRoot.standardizedFileURL
        try LibraryLayout.ensureLibraryRoot(root)
        let base = sanitizeName(name)
        var candidate = base
        var suffix = 2
        var packageURL = root.appendingPathComponent("\(candidate).\(packageExtension)", isDirectory: true)
        while fm.fileExists(atPath: packageURL.path) {
            candidate = "\(base) \(suffix)"
            suffix += 1
            packageURL = root.appendingPathComponent("\(candidate).\(packageExtension)", isDirectory: true)
        }
        let info = WorkInfo(id: id ?? IDGen.new("work"), name: candidate, packageURL: packageURL)
        let layout = LibraryLayout(workPackage: packageURL)
        do {
            try layout.ensureDirectories()
            try WorkStore(packageURL: packageURL).saveInfo(info)
            let current = packageURL.standardizedFileURL
            for source in sources {
                let srcURL = source.standardizedFileURL
                guard srcURL != current, isWorkPackage(at: srcURL) else { continue }
                let srcLayout = LibraryLayout(workPackage: srcURL)
                for dir in srcLayout.researchProjectDirs() {
                    let target = layout.allocateResearchProjectDir(named: dir.lastPathComponent)
                    try fm.copyItem(at: dir, to: target)
                }
            }
        } catch {
            try? fm.removeItem(at: packageURL)
            throw error
        }
        return info
    }

    /// 重命名工程：同步修改 `work.json` 与工程包文件名（同目录内）。
    @discardableResult
    public func rename(to newName: String) throws -> WorkInfo {
        var info = try readInfo()
        let fm = FileManager.default
        let base = Self.sanitizeName(newName)
        let parent = packageURL.deletingLastPathComponent()
        var candidate = base
        var suffix = 2
        var newURL = parent.appendingPathComponent("\(candidate).\(Self.packageExtension)", isDirectory: true)
        while newURL.standardizedFileURL != packageURL && fm.fileExists(atPath: newURL.path) {
            candidate = "\(base) \(suffix)"
            suffix += 1
            newURL = parent.appendingPathComponent("\(candidate).\(Self.packageExtension)", isDirectory: true)
        }
        newURL = newURL.standardizedFileURL
        info.name = candidate
        if newURL != packageURL {
            try fm.moveItem(at: packageURL, to: newURL)
            do {
                let moved = WorkStore(packageURL: newURL)
                try moved.saveInfo(info)
            } catch {
                try? fm.moveItem(at: newURL, to: packageURL)
                throw error
            }
            info.packageURL = newURL
        } else {
            try saveInfo(info)
            info.packageURL = packageURL
        }
        return info
    }

    /// 把工程包移入文库隐藏回收目录（`文库根/.quietwrite/trash/`），不会立即销毁数据。
    public func moveToLibraryTrash(libraryRoot: URL) throws -> URL {
        let fm = FileManager.default
        let root = libraryRoot.standardizedFileURL
        let trashDir = LibraryLayout.hiddenLibraryDir(root).appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let base = "\(CorruptFileGuard.timestamp())-\(packageURL.lastPathComponent)"
        var target = trashDir.appendingPathComponent(base, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: target.path) {
            target = trashDir.appendingPathComponent("\(base) \(suffix)", isDirectory: true)
            suffix += 1
        }
        try fm.moveItem(at: packageURL, to: target)
        return target
    }
}
