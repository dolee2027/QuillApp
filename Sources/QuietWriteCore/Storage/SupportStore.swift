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

/// 写作支撑文件的读写：`写作/<书名>/support.json`。
/// 文件缺失 = 空数据；读取失败先备份 `.corrupt-*.bak` 再返回空，不覆盖原文件。
public final class SupportStore {
    public let workDir: URL

    public var fileURL: URL { workDir.appendingPathComponent("support.json") }

    public init(workDir: URL) {
        self.workDir = workDir
    }

    public func load() -> (file: WritingSupportFile, issue: StorageIssue?) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (WritingSupportFile(), nil)
        }
        do {
            let decoded = try JSONCoding.read(WritingSupportFile.self, from: fileURL)
            if decoded.schemaVersion > WritingSupportFile.currentSchemaVersion {
                let error = NSError(domain: "Quill.SupportStore",
                                    code: 2,
                                    userInfo: [NSLocalizedDescriptionKey: L("写作支撑文件版本过新")])
                return (WritingSupportFile(), CorruptFileGuard.makeIssue(for: fileURL, error: error))
            }
            return (decoded, nil)
        } catch {
            return (WritingSupportFile(), CorruptFileGuard.makeIssue(for: fileURL, error: error))
        }
    }

    public func save(_ file: WritingSupportFile) throws {
        var copy = file
        copy.schemaVersion = WritingSupportFile.currentSchemaVersion
        try JSONCoding.write(copy, to: fileURL)
    }
}
