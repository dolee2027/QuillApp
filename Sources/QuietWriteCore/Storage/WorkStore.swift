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
public enum ResearchImportError: LocalizedError {
    case targetAlreadyHasLibrary
    case sourceHasNoLibrary

    public var errorDescription: String? {
        switch self {
        case .targetAlreadyHasLibrary:
            return L("当前工程已有资料，不能再导入另一个资料库")
        case .sourceHasNoLibrary:
            return L("来源工程没有资料库")
        }
    }
}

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
        // 工程名以包内 `work.json` 为准；但为空或仍是创建时的默认占位名时，改用工程包文件名。
        // 这样在 Finder 里改名 / 拷贝工程后，界面能立刻跟上，不再显示「未命名工程」。
        if Self.isUntitledName(info.name) {
            let fileName = packageURL.deletingPathExtension().lastPathComponent
            let sanitized = Self.sanitizeName(fileName)
            if !fileName.isEmpty && sanitized != L("未命名工程") {
                info.name = sanitized
            }
        }
        info.packageURL = packageURL
        return info
    }

    /// 是否仍是创建时的默认占位工程名（中英文环境下创建都可能写进 `work.json`）。
    public static func isUntitledName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == L("未命名工程") || trimmed == "Untitled Work"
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
    /// 一个工程只有一个资料库；`copyResearchFrom` 指定来源工程包时，把它的唯一资料库原样复制到新工程。
    @discardableResult
    public static func create(in libraryRoot: URL,
                              name: String,
                              id: String? = nil,
                              copyResearchFrom source: URL? = nil) throws -> WorkInfo {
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
            if let source {
                let srcURL = source.standardizedFileURL
                let current = packageURL.standardizedFileURL
                if srcURL != current, isWorkPackage(at: srcURL) {
                    let srcLayout = LibraryLayout(workPackage: srcURL)
                    if let dir = primaryResearchDir(in: srcLayout) {
                        let target = layout.allocateResearchProjectDir(named: dir.lastPathComponent)
                        try fm.copyItem(at: dir, to: target)
                    }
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

    // MARK: - 资料库导入

    /// 只读读取某个工程包里的唯一资料库（不建目录、不创建默认资料库、不触发旧版迁移）。
    public static func researchLibrary(inPackage packageURL: URL) -> ResearchProjectInfo? {
        let layout = LibraryLayout(workPackage: packageURL)
        guard let dir = primaryResearchDir(in: layout) else { return nil }
        if let info = researchProjectInfo(in: dir) { return info }
        return ResearchProjectInfo(id: dir.lastPathComponent, name: dir.lastPathComponent)
    }

    /// 把来源工程的唯一资料库复制进目标工程。
    ///
    /// - 目标工程已有资料库内容时拒绝导入，保证一个工程只有一个资料库。
    /// - 原样保留 id 与内容：复制后两边各自独立演化，互不影响。
    public static func importResearchLibrary(from sourcePackage: URL,
                                             into targetLayout: LibraryLayout) throws -> ResearchImportReport {
        let fm = FileManager.default
        let targetDirs = targetLayout.researchProjectDirs()
        if targetDirs.count > 1 || targetDirs.contains(where: libraryHasContent) {
            throw ResearchImportError.targetAlreadyHasLibrary
        }
        let sourceLayout = LibraryLayout(workPackage: sourcePackage)
        guard let sourceDir = primaryResearchDir(in: sourceLayout) else {
            throw ResearchImportError.sourceHasNoLibrary
        }
        for dir in targetDirs {
            try? fm.removeItem(at: dir)
        }
        let target = targetLayout.allocateResearchProjectDir(named: sourceDir.lastPathComponent)
        try fm.copyItem(at: sourceDir, to: target)
        let info = researchProjectInfo(in: target) ?? ResearchProjectInfo(id: target.lastPathComponent, name: target.lastPathComponent)
        return ResearchImportReport(libraryName: info.displayName)
    }

    /// 目标工程的资料库里是否已有用户内容（决定导入走「整体复制」还是「合并挂载」）。
    public static func researchLibraryHasContent(in targetLayout: LibraryLayout) -> Bool {
        targetLayout.researchProjectDirs().contains(where: libraryHasContent)
    }

    /// 选出来源工程的唯一资料库目录：优先默认「我的资料」，否则最早创建的。
    static func primaryResearchDir(in layout: LibraryLayout) -> URL? {
        let dirs = layout.researchProjectDirs()
        guard !dirs.isEmpty else { return nil }
        if let def = dirs.first(where: { researchProjectInfo(in: $0)?.id == ResearchStore.defaultProjectID }) { return def }
        return dirs.min { lhs, rhs in
            let l = researchProjectInfo(in: lhs)?.createdAt ?? .distantFuture
            let r = researchProjectInfo(in: rhs)?.createdAt ?? .distantFuture
            if l == r { return lhs.lastPathComponent < rhs.lastPathComponent }
            return l < r
        }
    }

    /// 资料库里是否已有用户内容：任何资料文件、自定义文件夹都算有内容；默认空文件夹不算。
    private static func libraryHasContent(in dir: URL) -> Bool {
        let fm = FileManager.default
        // v2：以 outline.json 为准，有任意资料条目或非默认文件夹才算有内容。
        let outlineURL = dir.appendingPathComponent("outline.json")
        if fm.fileExists(atPath: outlineURL.path) {
            guard let outline = try? JSONCoding.read([OutlineNode].self, from: outlineURL) else { return false }
            func hasContent(_ nodes: [OutlineNode], atRoot: Bool) -> Bool {
                for node in nodes {
                    if node.kind == .section { return true }
                    if node.kind == .folder {
                        if atRoot && ResearchStore.defaultFolderNames.contains(node.title) {
                            if hasContent(node.children, atRoot: false) { return true }
                        } else {
                            return true
                        }
                    }
                }
                return false
            }
            return hasContent(outline, atRoot: true)
        }
        func walk(_ url: URL, relative: String) -> Bool {
            guard let entries = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return false }
            for entry in entries {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { continue }
                let rel = relative.isEmpty ? entry.lastPathComponent : relative + "/" + entry.lastPathComponent
                if isDir.boolValue {
                    if relative.isEmpty && ResearchStore.defaultFolderNames.contains(rel) {
                        if walk(entry, relative: rel) { return true }
                    } else {
                        return true
                    }
                } else if relative.isEmpty && entry.lastPathComponent == "research.json" {
                    continue
                } else {
                    return true
                }
            }
            return false
        }
        return walk(dir, relative: "")
    }

    /// 读取资料项目目录里 `research.json` 的元信息。
    private static func researchProjectInfo(in dir: URL) -> ResearchProjectInfo? {
        let url = dir.appendingPathComponent("research.json")
        guard let data = try? Data(contentsOf: url),
              var info = try? JSONDecoder().decode(ResearchProjectInfo.self, from: data) else { return nil }
        if info.id.isEmpty { info.id = dir.lastPathComponent }
        return info
    }
}

/// 导入资料库的结果。
public struct ResearchImportReport: Sendable {
    public let libraryName: String

    public init(libraryName: String) {
        self.libraryName = libraryName
    }
}
