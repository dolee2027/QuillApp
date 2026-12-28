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

/// 旧文库 → 工程包迁移的结果。
public struct LibraryMigrationResult: Sendable {
    public let migrated: Bool
    public let work: WorkInfo?
    public let backupURL: URL?
    public let message: String?

    public init(migrated: Bool, work: WorkInfo? = nil, backupURL: URL? = nil, message: String? = nil) {
        self.migrated = migrated
        self.work = work
        self.backupURL = backupURL
        self.message = message
    }
}

/// 把旧版文库（根目录直接放 `Projects/`、`Research/`、`settings.json`、`index.sqlite`）
/// 一次性迁移为默认工程「我的工程」：`我的工程.qwproj/写作/…` 与 `我的工程.qwproj/资料/…`。
/// 迁移前先完整备份到 `文库根/.quietwrite/legacy-backup-<时间戳>/`；任一步失败自动回滚。
public enum LibraryMigrator {
    public static let defaultWorkName = L("我的工程")

    public static func needsMigration(libraryRoot: URL) -> Bool {
        let root = libraryRoot.standardizedFileURL
        let fm = FileManager.default
        let legacyNames = ["Projects", "Research", "settings.json", "index.sqlite"]
        return legacyNames.contains { fm.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    @discardableResult
    public static func migrateIfNeeded(libraryRoot: URL) throws -> LibraryMigrationResult {
        let root = libraryRoot.standardizedFileURL
        guard needsMigration(libraryRoot: root) else {
            return LibraryMigrationResult(migrated: false)
        }
        let fm = FileManager.default
        try LibraryLayout.ensureLibraryRoot(root)
        let stamp = CorruptFileGuard.timestamp()
        let backup = LibraryLayout.hiddenLibraryDir(root).appendingPathComponent("legacy-backup-\(stamp)", isDirectory: true)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)

        // 备份旧数据（移动前先复制，后续任何失败都可以恢复原状）。
        var copied: [String] = []
        for name in ["Projects", "Research", "settings.json", "index.sqlite", "index.sqlite-shm", "index.sqlite-wal"] {
            let src = root.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                do {
                    try fm.copyItem(at: src, to: backup.appendingPathComponent(name))
                    copied.append(name)
                } catch {
                    try? fm.removeItem(at: backup)
                    throw error
                }
            }
        }

        let work: WorkInfo
        do {
            work = try WorkStore.create(in: root, name: defaultWorkName)
        } catch {
            try? fm.removeItem(at: backup)
            throw error
        }
        guard let layout = work.layout else {
            try? fm.removeItem(at: work.packageURL ?? root)
            throw WorkFileError.invalidName
        }

        do {
            // 写作项目：Projects/<proj_id>/ → 写作/<项目名>/（保留 project.json 中的稳定 id）
            let legacyProjects = root.appendingPathComponent("Projects", isDirectory: true)
            if let entries = try? fm.contentsOfDirectory(at: legacyProjects, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    let info = try? JSONCoding.read(ProjectInfo.self, from: dir.appendingPathComponent("project.json"))
                    let name = info?.name ?? dir.lastPathComponent
                    let target = layout.allocateProjectDir(named: name)
                    try fm.moveItem(at: dir, to: target)
                }
            }

            // 资料项目：Research/<res_id>/ → 资料/<资料项目名>/（保留 research.json 中的稳定 id）
            let legacyResearch = root.appendingPathComponent("Research", isDirectory: true)
            if let entries = try? fm.contentsOfDirectory(at: legacyResearch, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    let infoData = try? Data(contentsOf: dir.appendingPathComponent("research.json"))
                    let info = infoData.flatMap { try? JSONDecoder().decode(ResearchProjectInfo.self, from: $0) }
                    let name = info?.name ?? dir.lastPathComponent
                    let target = layout.allocateResearchProjectDir(named: name)
                    try fm.moveItem(at: dir, to: target)
                }
            }
            // 资料回收站：Research/.trash/ → 资料/.trash/
            let legacyTrash = legacyResearch.appendingPathComponent(".trash", isDirectory: true)
            if fm.fileExists(atPath: legacyTrash.path) {
                let destTrash = layout.researchTrashDir
                if fm.fileExists(atPath: destTrash.path) {
                    try fm.createDirectory(at: destTrash, withIntermediateDirectories: true)
                    for item in try fm.contentsOfDirectory(at: legacyTrash, includingPropertiesForKeys: nil) {
                        let target = destTrash.appendingPathComponent(item.lastPathComponent)
                        if fm.fileExists(atPath: target.path) {
                            try? fm.removeItem(at: item)
                        } else {
                            try fm.moveItem(at: item, to: target)
                        }
                    }
                    try? fm.removeItem(at: legacyTrash)
                } else {
                    try fm.moveItem(at: legacyTrash, to: destTrash)
                }
            }

            // 文库级设置：settings.json → .quietwrite/settings.json
            let oldSettings = root.appendingPathComponent("settings.json")
            let newSettings = LibraryLayout.librarySettingsURL(root)
            if fm.fileExists(atPath: oldSettings.path) {
                if fm.fileExists(atPath: newSettings.path) {
                    try? fm.removeItem(at: oldSettings)
                } else {
                    try fm.moveItem(at: oldSettings, to: newSettings)
                }
            }

            // 派生索引丢弃（打开工程后自动重建），旧目录已清空则移除。
            for name in ["index.sqlite", "index.sqlite-shm", "index.sqlite-wal"] {
                let url = root.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
            }
            for name in ["Projects", "Research"] {
                let url = root.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
            }
        } catch {
            // 回滚：用备份还原旧文库，并清理新建的工程包。
            if let packageURL = work.packageURL {
                try? fm.removeItem(at: packageURL)
            }
            restoreFromBackup(root: root, backup: backup, copied: copied)
            throw error
        }

        return LibraryMigrationResult(migrated: true,
                                      work: work,
                                      backupURL: backup,
                                      message: LF("已将旧文库迁移为工程「%@」，原数据备份位于 %@", work.name, backup.path))
    }

    private static func restoreFromBackup(root: URL, backup: URL, copied: [String]) {
        let fm = FileManager.default
        for name in ["Projects", "Research", "settings.json", "index.sqlite", "index.sqlite-shm", "index.sqlite-wal"] {
            let url = root.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
        }
        if copied.contains("settings.json") {
            let hiddenSettings = LibraryLayout.librarySettingsURL(root)
            if fm.fileExists(atPath: hiddenSettings.path) { try? fm.removeItem(at: hiddenSettings) }
        }
        for name in copied {
            let src = backup.appendingPathComponent(name)
            let dst = root.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                try? fm.copyItem(at: src, to: dst)
            }
        }
    }
}
