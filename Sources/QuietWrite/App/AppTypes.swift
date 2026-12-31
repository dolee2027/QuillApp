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
import SwiftUI
import QuietWriteCore

enum WorkspaceMode: Equatable {
    case writing
    case outline
    case note(String)
}

/// 正文标题栏对应的编辑窗格：主窗格或分屏窗格。
enum DocumentPane: Equatable {
    case primary
    case split
}

/// 文档导航历史中的位置（写作小节或资料）。
enum DocumentLocation: Equatable {
    case section(String)
    case note(String)
}

enum MainMode {
    case writing
    case outline
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case project
    case outline
    case research
    case support

    var id: String { rawValue }

    var title: String {
        switch self {
        case .project: return "项目"
        case .outline: return "大纲"
        case .research: return "资料"
        case .support: return "引用"
        }
    }

    /// 读取持久化的标签页；旧版的 "notes"（素材）映射到“资料”。
    static func fromStored(_ raw: String?) -> SidebarTab? {
        guard let raw else { return nil }
        if raw == "notes" { return .research }
        return SidebarTab(rawValue: raw)
    }
}

enum SuggestionStatus: Equatable {
    case pending
    case accepted
    case rejected
    case stale
}

struct Suggestion: Identifiable, Equatable {
    let id = UUID()
    var action: AIAction
    var originalText: String
    var replacement: String
    var usedNoteIDs: [String]
    var explanation: String
    var rangeLocation: Int
    var rangeLength: Int
    var revision: Int
    var sectionIDs: [String]
    var status: SuggestionStatus = .pending
    /// 来自普通对话 / 计划步骤的「替换选区」建议使用自定义标题，不显示动作名。
    var titleOverride: String? = nil
    /// 由「技能」生成的建议记录技能 id，便于重新生成时复用同一技能。
    var skillID: String? = nil
    /// 生成这条建议时实际送出的资料清单；采纳时按它还原引用，而不是按工程现有资料推断。
    var manifest: SentContextManifest? = nil

    var title: String { titleOverride ?? (action.title + L("建议")) }
}

/// 发起对话时捕获的选区 / 光标区间，用于之后把 AI 输出「替换选区」。
struct AICapturedTarget: Codable, Equatable {
    var location: Int
    var length: Int
    var originalText: String
    var revision: Int
    var sectionIDs: [String]
}

/// 上下文 chip 的轻量摘要（用于消息显示与会话持久化）。
struct AIContextChipSummary: Codable, Equatable, Identifiable {
    var id: String = IDGen.new("chip")
    var kind: String
    var title: String
    var symbolName: String
    var truncated: Bool
}

enum AIContextKind: String, Codable, CaseIterable {
    case selection
    case section
    case outlineNode
    case note
    case material
    case file
    case image
    case message
    case clipboard

    var label: String {
        switch self {
        case .selection: return "选区"
        case .section: return "小节"
        case .outlineNode: return "大纲"
        case .note: return "资料"
        case .material: return "材料"
        case .file: return "文件"
        case .image: return "图片"
        case .message: return "AI 回复"
        case .clipboard: return "剪贴板"
        }
    }

    var symbolName: String {
        switch self {
        case .selection: return "text.cursor"
        case .section: return "doc.text"
        case .outlineNode: return "list.bullet.rectangle"
        case .note: return "book.closed"
        case .material: return "quote.opening"
        case .file: return "doc"
        case .image: return "photo"
        case .message: return "sparkles"
        case .clipboard: return "doc.on.clipboard"
        }
    }
}

/// Composer 中的上下文 / 附件条目。
struct AIContextItem: Identifiable, Equatable {
    let id: String
    var kind: AIContextKind
    var title: String
    var subtitle: String = ""
    /// 快照内容（选区 / 文件 / 材料 / 消息）；引用型条目在发送时实时解析。
    var content: String = ""
    /// 附加资料的可引用 noteID。
    var noteID: String? = nil
    /// 引用型条目的来源 id（小节 id、大纲节点 id、资料 id、材料 noteID）。
    var referenceID: String? = nil
    var fileURL: URL? = nil
    var image: ChatImage? = nil
    var thumbnailData: Data? = nil
    var truncated: Bool = false

    init(id: String = IDGen.new("ctx"),
         kind: AIContextKind,
         title: String,
         subtitle: String = "",
         content: String = "",
         noteID: String? = nil,
         referenceID: String? = nil,
         fileURL: URL? = nil,
         image: ChatImage? = nil,
         thumbnailData: Data? = nil,
         truncated: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.content = content
        self.noteID = noteID
        self.referenceID = referenceID
        self.fileURL = fileURL
        self.image = image
        self.thumbnailData = thumbnailData
        self.truncated = truncated
    }

    var isReference: Bool {
        kind == .section || kind == .outlineNode || kind == .note
    }

    var summary: AIContextChipSummary {
        AIContextChipSummary(kind: kind.label, title: title, symbolName: kind.symbolName, truncated: truncated || content.count > Self.previewLimit)
    }

    static let previewLimit = 60
}

enum AIPlanStepStatus: String, Codable, Equatable {
    case pending
    case running
    case done
    case failed
    case skipped
}

struct AIPlanStep: Identifiable, Equatable {
    var id: String = IDGen.new("step")
    var title: String
    var detail: String
    var kind: AIPlanStepKind
    var selected: Bool = true
    var status: AIPlanStepStatus = .pending
    var output: String = ""
    var errorText: String? = nil
}

enum AIPlanState: String, Codable, Equatable {
    case ready
    case running
    case done
    case stopped
}

struct AIPlan: Identifiable, Equatable {
    var id: String = IDGen.new("plan")
    var title: String
    var intro: String
    var steps: [AIPlanStep]
    var state: AIPlanState = .ready
    var userRequest: String = ""
    /// 计划生成时的上下文快照，执行步骤时复用；从历史会话恢复后为空，执行时会按当前上下文重建。
    var contextMarkdown: String = ""
    var target: AICapturedTarget? = nil

    var completedCount: Int {
        steps.filter { $0.status == .done }.count
    }

    var selectedCount: Int {
        steps.filter { $0.selected }.count
    }
}

/// 一条 AI 消息这次是否用过联网检索、结果如何。
enum WebUsageState: String, Codable, Equatable {
    case none
    case searching
    case used
    case failed
}

struct AIMessage: Identifiable, Equatable {
    let id: String
    var role: ChatMessage.Role
    var text: String
    var action: AIAction?
    var suggestion: Suggestion?
    var isStreaming: Bool = false
    var errorText: String? = nil
    var mode: AIInteractionMode? = nil
    var contextChips: [AIContextChipSummary] = []
    /// 普通对话 / 计划步骤输出可替换的发起时选区。
    var capturedTarget: AICapturedTarget? = nil
    var plan: AIPlan? = nil
    /// 普通对话的简短错误重试信息（记录原请求，便于重试）。
    var retryRequest: String? = nil
    var retryMode: AIInteractionMode? = nil
    /// 这条回答参考过的网络来源（编号 [W1]… 与数组顺序一致）。
    var webSources: [WebSource] = []
    var webState: WebUsageState = .none
    /// 给用户看的一行联网状态（已联网 · N 个来源 / 失败原因），不暴露 Key。
    var webNote: String? = nil

    init(id: String = IDGen.new("ai"),
         role: ChatMessage.Role,
         text: String,
         action: AIAction? = nil,
         isStreaming: Bool = false,
         errorText: String? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.action = action
        self.isStreaming = isStreaming
        self.errorText = errorText
    }
}

/// AI 会话的作用域：记录会话发生在哪个区域（写作 / 资料）与哪个节点上。
struct AIConversationScope: Codable, Equatable, Sendable {
    var area: String
    var nodeID: String?
}

/// 会话记录（当前会话与历史会话统一格式，供持久化与会话切换）。
struct AIConversation: Identifiable, Equatable {
    var id: String
    var title: String
    var updatedAt: Date
    var messages: [AIMessage]
    var scope: AIConversationScope?

    init(id: String = IDGen.new("conv"), title: String = L("新对话"), updatedAt: Date = Date(), messages: [AIMessage] = [], scope: AIConversationScope? = nil) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.messages = messages
        self.scope = scope
    }
}

struct OutlineRow: Identifiable {
    let node: OutlineNode
    let depth: Int
    let path: [String]
    var id: String { node.id }
}

/// 轻量状态提示条：保存/操作成功短时显示，错误常驻直到下一次成功或手动关闭。
struct StatusToast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct BacklinkItem: Identifiable, Equatable {
    let sectionID: String
    let title: String
    var id: String { sectionID }
}

enum OllamaState: Equatable {
    case unknown
    case checking
    case available
    case unavailable(String)
}
