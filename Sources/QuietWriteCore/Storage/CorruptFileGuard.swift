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

/// 读取失败的记录：原文件已另存为同目录下的 `.corrupt-<timestamp>.bak`，避免被空文档覆盖。
public struct StorageIssue: Equatable, Sendable {
    public let file: String
    public let backup: String?
    public let reason: String

    public init(file: String, backup: String?, reason: String) {
        self.file = file
        self.backup = backup
        self.reason = reason
    }

    public var summary: String {
        if let backup {
            return LF("%@ 无法读取（%@），已另存备份 %@", file, reason, backup)
        }
        return LF("%@ 无法读取（%@）", file, reason)
    }
}

/// 损坏文件保护：读取或解码失败前，先把原文件复制一份 `.bak`，保证原始数据不丢。
public enum CorruptFileGuard {
    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: date)
    }

    /// 在损坏文件同目录创建备份；如果已有备份则直接返回已有备份路径，不重复复制。
    public static func backupCorruptCopy(at url: URL, date: Date = Date()) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let dir = url.deletingLastPathComponent()
        let base = url.lastPathComponent
        let prefix = base + ".corrupt-"
        if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
           let existing = entries.first(where: { $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent.hasSuffix(".bak") }) {
            return existing
        }
        let backup = dir.appendingPathComponent("\(prefix)\(timestamp(date)).bak")
        do {
            try fm.copyItem(at: url, to: backup)
            return backup
        } catch {
            return nil
        }
    }

    public static func makeIssue(for url: URL, error: Error, date: Date = Date()) -> StorageIssue {
        let backup = backupCorruptCopy(at: url, date: date)
        return StorageIssue(file: url.lastPathComponent,
                            backup: backup?.lastPathComponent,
                            reason: error.localizedDescription)
    }
}
