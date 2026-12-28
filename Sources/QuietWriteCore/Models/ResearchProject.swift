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

/// 资料区里的一个「资料项目」：收纳围绕某本书或某个主题的读书笔记、日常笔记与收录内容。
public struct ResearchProjectInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(id: String = IDGen.new("res"), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L("未命名资料项目") : trimmed
    }
}
