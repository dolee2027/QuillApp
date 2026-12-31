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

/// 本地密钥文件：搜索服务的 Key 不进 Keychain、不进 UserDefaults、不进 App 包，也不写日志。
/// 读取顺序：进程环境变量 → `~/.quill/secrets.env` → 开发时的仓库根 `.env.local`（已 gitignore）。
public enum LocalSecrets {
    public static let exaKeyName = "EXA_API_KEY"
    public static let tavilyKeyName = "TAVILY_API_KEY"

    /// 固定位置：`~/.quill/secrets.env`。
    public static func userFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".quill", isDirectory: true)
            .appendingPathComponent("secrets.env")
    }

    public static func value(for name: String,
                             environment: [String: String] = ProcessInfo.processInfo.environment,
                             fileManager: FileManager = .default) -> String? {
        if let raw = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        let userURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".quill", isDirectory: true)
            .appendingPathComponent("secrets.env")
        if let value = parse(fileAt: userURL)[name], !value.isEmpty { return value }
        if let dev = devEnvFileURL(fileManager: fileManager),
           let value = parse(fileAt: dev)[name], !value.isEmpty {
            return value
        }
        return nil
    }

    public static func hasValue(for name: String) -> Bool {
        value(for: name) != nil
    }

    /// 开发时的仓库根 `.env.local`：从当前目录与可执行文件位置向上找，最多 8 层。
    public static func devEnvFileURL(fileManager: FileManager = .default) -> URL? {
        var starts: [URL] = [URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)]
        if let executable = Bundle.main.executableURL {
            starts.append(executable.deletingLastPathComponent())
        }
        for start in starts {
            var dir = start.standardizedFileURL
            for _ in 0..<8 {
                let candidate = dir.appendingPathComponent(".env.local")
                if fileManager.fileExists(atPath: candidate.path) { return candidate }
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }
        }
        return nil
    }

    /// 解析 `KEY=VALUE` 形式的文件；忽略空行、注释、`export ` 前缀与首尾引号。
    public static func parse(fileAt url: URL) -> [String: String] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return parse(content)
    }

    public static func parse(_ content: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces) }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            } else if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
                value = String(value.dropFirst().dropLast())
            }
            guard !key.isEmpty else { continue }
            result[key] = value
        }
        return result
    }

    /// 把更新写进 `~/.quill/secrets.env`（不存在则创建，权限 600），保留其他已有的行。
    @discardableResult
    public static func save(_ updates: [String: String], to url: URL? = nil) -> Bool {
        let target = url ?? userFileURL()
        let fm = FileManager.default
        do {
            let dir = target.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
            }
            var lines: [String] = []
            if let existing = try? String(contentsOf: target, encoding: .utf8) {
                lines = existing.components(separatedBy: .newlines).filter { !$0.isEmpty }
            }
            for (key, value) in updates {
                let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                let filtered = lines.filter { line in
                    let noExport = line.hasPrefix("export ") ? String(line.dropFirst("export ".count)) : line
                    guard let eq = noExport.firstIndex(of: "=") else { return true }
                    return String(noExport[..<eq]).trimmingCharacters(in: .whitespaces) != key
                }
                lines = filtered
                if !trimmedValue.isEmpty {
                    lines.append("\(key)=\(trimmedValue)")
                }
            }
            let content = lines.joined(separator: "\n") + "\n"
            try content.write(to: target, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            if let dirAttrs = try? fm.attributesOfItem(atPath: dir.path), (dirAttrs[.posixPermissions] as? Int ?? 0) != 0o700 {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            }
            return true
        } catch {
            return false
        }
    }

    /// 掩码显示：只保留前 4 后 4 位，短 Key 全部隐藏。
    public static func mask(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 12 else { return String(repeating: "•", count: max(4, trimmed.count)) }
        return String(trimmed.prefix(4)) + "…" + String(trimmed.suffix(4))
    }
}
