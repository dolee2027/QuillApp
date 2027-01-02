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

/// 资料栏排序字段。只影响资料栏视图中的展示顺序，不修改 outline / 磁盘上的原始顺序。
public enum ResearchSortField: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 自然排序：数字按数值大小（「书札2」在「书札10」之前）。
    case natural
    /// 按文件名（标题字符顺序，数字不按数值转换，「书札10」在「书札2」之前）。
    case name
    /// 按创建时间。
    case created

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .natural: return L("自然排序")
        case .name: return L("按文件名")
        case .created: return L("按创建时间")
        }
    }

    /// 排序面板里的字段图标。
    public var symbolName: String {
        switch self {
        case .natural: return "list.number"
        case .name: return "textformat"
        case .created: return "clock"
        }
    }

    /// 切换到该字段时的默认方向：按创建时间默认最新在前，其余升序。
    public var defaultAscending: Bool {
        switch self {
        case .natural, .name: return true
        case .created: return false
        }
    }

    /// 悬停提示：说明该字段的排列规则，帮用户分辨「自然排序」与「按文件名」。
    public var hint: String {
        switch self {
        case .natural: return L("数字按大小排列，如「书札2」在「书札10」之前")
        case .name: return L("按标题字符顺序排列，如「书札10」在「书札2」之前")
        case .created: return L("按资料的创建时间排列")
        }
    }
}

/// 资料栏同级资料条目的排序比较器。
public enum ResearchSorting {
    /// 对同一文件夹下的资料条目排序；键相等时以 `id` 升序作为稳定 tie-break（不随方向翻转）。
    public static func sortedNotes(_ notes: [Note], field: ResearchSortField, ascending: Bool) -> [Note] {
        notes.sorted { lhs, rhs in
            let order: ComparisonResult
            switch field {
            case .natural:
                order = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle)
            case .name:
                order = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
            case .created:
                if lhs.createdAt == rhs.createdAt {
                    order = .orderedSame
                } else {
                    order = lhs.createdAt < rhs.createdAt ? .orderedAscending : .orderedDescending
                }
            }
            if order == .orderedSame {
                return lhs.id < rhs.id
            }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }
}
