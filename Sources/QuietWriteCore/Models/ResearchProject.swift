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

/// 工程包内唯一的「资料库」：收纳读书笔记、日常笔记与收录内容。
public struct ResearchProjectInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var schemaVersion: Int
    public var createdAt: Date

    public init(id: String = IDGen.new("res"), name: String,
                schemaVersion: Int = FormatVersion.current, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, schemaVersion, createdAt
    }

    /// 兼容旧版 `research.json`：缺少 `schemaVersion` 视为版本 1；日期既接受 ISO8601 字符串也接受旧版裸浮点数。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        if let text = try? c.decode(String.self, forKey: .createdAt) {
            createdAt = ISO8601DateFormatter().date(from: text) ?? Date(timeIntervalSince1970: 0)
        } else if let seconds = try? c.decode(Double.self, forKey: .createdAt) {
            createdAt = Date(timeIntervalSince1970: seconds)
        } else {
            createdAt = Date(timeIntervalSince1970: 0)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(createdAt, forKey: .createdAt)
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名资料库") : trimmed
    }
}
