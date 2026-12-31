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

public struct LibraryLayout: Sendable {
    public static let defaultsKey = "QuietWrite.libraryRoot"

    /// 目录根：旧版文库根，或工程包目录（`.qwproj`）。
    public let root: URL
    /// true 表示 `root` 是一个工程包：项目在 `写作/`、资料在 `资料/`、隐藏实现真源在 `.quietwrite/`。
    /// false 为旧版直接以文库根组织 `Projects/` 与 `Research/`（保留给迁移与既有测试）。
    public let isWorkPackage: Bool

    public init(root: URL) {
        self.root = root.standardizedFileURL
        self.isWorkPackage = false
    }

    public init(workPackage root: URL) {
        self.root = root.standardizedFileURL
        self.isWorkPackage = true
    }

    public static func open(_ root: URL) -> LibraryLayout {
        let fm = FileManager.default
        let url = root.standardizedFileURL
        if fm.fileExists(atPath: url.appendingPathComponent("work.json").path) {
            return LibraryLayout(workPackage: url)
        }
        return LibraryLayout(root: url)
    }

    public static func hiddenLibraryDir(_ libraryRoot: URL) -> URL {
        libraryRoot.standardizedFileURL.appendingPathComponent(".quietwrite", isDirectory: true)
    }

    /// 文库级设置保存在 `文库根/.quietwrite/settings.json`，与具体工程解耦（关闭工程后仍可读取主题等设置）。
    public static func librarySettingsURL(_ libraryRoot: URL) -> URL {
        hiddenLibraryDir(libraryRoot).appendingPathComponent("settings.json")
    }

    public static func ensureLibraryRoot(_ libraryRoot: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: libraryRoot.standardizedFileURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: hiddenLibraryDir(libraryRoot), withIntermediateDirectories: true)
    }

    public static func defaultRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("静写文库", isDirectory: true)
    }

    public static func resolvedRoot() -> URL {
        if let path = UserDefaults.standard.string(forKey: defaultsKey), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return defaultRoot()
    }

    public static func setResolvedRoot(_ url: URL) {
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: defaultsKey)
    }

    /// 工程包内的隐藏实现目录。
    public var hiddenDir: URL { root.appendingPathComponent(".quietwrite", isDirectory: true) }

    public var projectsDir: URL {
        isWorkPackage ? root.appendingPathComponent("写作", isDirectory: true)
                      : root.appendingPathComponent("Projects", isDirectory: true)
    }
    /// 资料区：工程包内为 `资料/`，旧版为 `Research/`（每个资料项目一个文件夹）。
    public var researchDir: URL {
        isWorkPackage ? root.appendingPathComponent("资料", isDirectory: true)
                      : root.appendingPathComponent("Research", isDirectory: true)
    }
    /// 旧版扁平笔记目录，仅用于一次性迁移到研究区。
    public var legacyNotesDir: URL { root.appendingPathComponent("Notes", isDirectory: true) }
    public var indexURL: URL {
        isWorkPackage ? hiddenDir.appendingPathComponent("index.sqlite")
                      : root.appendingPathComponent("index.sqlite")
    }
    public var settingsURL: URL { root.appendingPathComponent("settings.json") }
    /// 库级引用仓：写作项目与资料库共用，与具体工程解耦。
    public var citationDir: URL { root.appendingPathComponent("引用", isDirectory: true) }

    /// 写作项目目录。工程包内项目文件夹使用可读名称，按 `project.json` 中的稳定 id 反向定位。
    public func projectDir(_ id: String) -> URL {
        if isWorkPackage {
            for dir in projectDirs() {
                let url = dir.appendingPathComponent("project.json")
                if let info = try? JSONCoding.read(ProjectInfo.self, from: url), info.id == id {
                    return dir
                }
            }
        }
        return projectsDir.appendingPathComponent(id, isDirectory: true)
    }

    /// 资料项目目录。工程包内资料项目文件夹使用可读名称，按 `research.json` 中的稳定 id 反向定位。
    public func researchProjectDir(_ id: String) -> URL {
        if isWorkPackage {
            for dir in researchProjectDirs() {
                let url = dir.appendingPathComponent("research.json")
                // research.json 由 ResearchStore 以默认日期编码写入；解码方式与其保持一致。
                if let data = try? Data(contentsOf: url),
                   let info = try? JSONDecoder().decode(ResearchProjectInfo.self, from: data),
                   info.id == id {
                    return dir
                }
            }
        }
        return researchDir.appendingPathComponent(id, isDirectory: true)
    }

    /// 在写作区为新项目分配一个不冲突的可读文件夹 URL（尚未创建）。
    public func allocateProjectDir(named name: String) -> URL {
        allocateUniqueDirectory(in: projectsDir, base: ResearchStore.sanitizeSegment(name))
    }

    /// 在资料区为新资料项目分配一个不冲突的可读文件夹 URL（尚未创建）。
    public func allocateResearchProjectDir(named name: String) -> URL {
        allocateUniqueDirectory(in: researchDir, base: ResearchStore.sanitizeSegment(name))
    }

    private func allocateUniqueDirectory(in parent: URL, base: String) -> URL {
        let fm = FileManager.default
        var candidate = base
        var suffix = 2
        var url = parent.appendingPathComponent(candidate, isDirectory: true)
        while fm.fileExists(atPath: url.path) {
            candidate = "\(base) \(suffix)"
            suffix += 1
            url = parent.appendingPathComponent(candidate, isDirectory: true)
        }
        return url
    }

    public func noteURL(projectID: String, noteID: String) -> URL {
        researchProjectDir(projectID).appendingPathComponent("\(noteID).md")
    }

    /// 资料库内的图片附件目录：与写作区一致，统一为 `assets/`。
    public func researchAssetsDir(_ projectID: String) -> URL {
        researchProjectDir(projectID).appendingPathComponent("assets", isDirectory: true)
    }

    /// v2 资料库的回收站位于资料库目录内：`资料/<资料库名>/.trash/`。
    public func researchLibraryTrashDir(_ projectID: String) -> URL {
        researchProjectDir(projectID).appendingPathComponent(".trash", isDirectory: true)
    }

    /// 资料回收站：Research/.trash/<时间>-<资料id>/（隐藏目录，不计入资料项目与文件夹树）。
    public var researchTrashDir: URL {
        researchDir.appendingPathComponent(".trash", isDirectory: true)
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: researchDir, withIntermediateDirectories: true)
        if isWorkPackage {
            try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        }
    }

    public func projectDirs() -> [URL] {
        directoryURLs(in: projectsDir)
    }

    public func researchProjectDirs() -> [URL] {
        directoryURLs(in: researchDir)
    }

    private func directoryURLs(in parent: URL) -> [URL] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls.filter { url in
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue
        }
    }
}
