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

public enum ChatProviderKind: String, Codable, CaseIterable, Sendable {
    case openAICompatible = "openai"
    case anthropic
    case ollama

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容"
        case .anthropic: return "Anthropic"
        case .ollama: return "Ollama 本地"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAICompatible: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .ollama: return "http://127.0.0.1:11434"
        }
    }
}

/// 常见大模型服务预设：选中后自动填好协议、Base URL 与常用模型，用户只需填 API Key。
public struct ChatPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: ChatProviderKind
    public let baseURL: String
    public let models: [String]
    public let needsKey: Bool

    public var needsBaseURL: Bool { id == "custom" }

    public static let customID = "custom"
    public static let ollamaID = "ollama"

    public static let builtIn: [ChatPreset] = [
        ChatPreset(id: "openai", name: "OpenAI", kind: .openAICompatible,
                   baseURL: "https://api.openai.com/v1",
                   models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1", "o3-mini"], needsKey: true),
        ChatPreset(id: "anthropic", name: "Anthropic Claude", kind: .anthropic,
                   baseURL: "https://api.anthropic.com/v1",
                   models: ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest", "claude-3-5-haiku-latest"], needsKey: true),
        ChatPreset(id: "deepseek", name: L("DeepSeek 深度求索"), kind: .openAICompatible,
                   baseURL: "https://api.deepseek.com/v1",
                   models: ["deepseek-chat", "deepseek-reasoner"], needsKey: true),
        ChatPreset(id: "qwen", name: L("通义千问（阿里云百炼）"), kind: .openAICompatible,
                   baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                   models: ["qwen-plus", "qwen-turbo", "qwen-max", "qwen3-32b"], needsKey: true),
        ChatPreset(id: "zhipu", name: L("智谱 GLM"), kind: .openAICompatible,
                   baseURL: "https://open.bigmodel.cn/api/paas/v4",
                   models: ["glm-4-flash", "glm-4-plus", "glm-4.6"], needsKey: true),
        ChatPreset(id: "moonshot", name: L("Kimi（月之暗面）"), kind: .openAICompatible,
                   baseURL: "https://api.moonshot.cn/v1",
                   models: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-k2-0711-preview"], needsKey: true),
        ChatPreset(id: "ark", name: L("豆包（火山方舟）"), kind: .openAICompatible,
                   baseURL: "https://ark.cn-beijing.volces.com/api/v3",
                   models: ["doubao-seed-1-6-250615", "doubao-1-5-pro-32k-250115"], needsKey: true),
        ChatPreset(id: "siliconflow", name: L("硅基流动 SiliconFlow"), kind: .openAICompatible,
                   baseURL: "https://api.siliconflow.cn/v1",
                   models: ["Qwen/Qwen3-32B", "deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1"], needsKey: true),
        ChatPreset(id: "gemini", name: "Google Gemini", kind: .openAICompatible,
                   baseURL: "https://generativelanguage.googleapis.com/v1beta/openai/",
                   models: ["gemini-2.5-flash", "gemini-2.5-pro"], needsKey: true),
        ChatPreset(id: ollamaID, name: L("Ollama 本地模型"), kind: .ollama,
                   baseURL: "http://127.0.0.1:11434",
                   models: ["qwen3:8b", "llama3.2"], needsKey: false),
        ChatPreset(id: customID, name: L("自定义（OpenAI 兼容）"), kind: .openAICompatible,
                   baseURL: "https://api.openai.com/v1",
                   models: [], needsKey: true),
    ]

    public static func match(kind: ChatProviderKind, baseURL: String) -> ChatPreset {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let found = builtIn.first(where: { $0.id != customID && $0.kind == kind && $0.baseURL.lowercased() == normalized }) {
            return found
        }
        return builtIn.first(where: { $0.id == customID })!
    }
}

public struct ChatConfig: Codable, Equatable, Sendable {
    public var kind: ChatProviderKind
    public var baseURL: String
    public var model: String

    public init(kind: ChatProviderKind = .ollama, baseURL: String = ChatProviderKind.ollama.defaultBaseURL, model: String = "") {
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
    }
}

/// 一套已保存的模型配置（服务商 + Base URL + 模型名），对应独立的一条 API Key。
public struct ChatProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var presetID: String
    public var kind: ChatProviderKind
    public var baseURL: String
    public var model: String

    public init(id: String = IDGen.new("model"),
                name: String = "",
                presetID: String = ChatPreset.customID,
                kind: ChatProviderKind = .openAICompatible,
                baseURL: String = ChatProviderKind.openAICompatible.defaultBaseURL,
                model: String = "") {
        self.id = id
        self.name = name
        self.presetID = presetID
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
    }

    public init(config: ChatConfig, presetID: String? = nil, name: String = "") {
        let preset = ChatPreset.match(kind: config.kind, baseURL: config.baseURL)
        self.id = IDGen.new("model")
        self.name = name
        self.presetID = presetID ?? preset.id
        self.kind = config.kind
        self.baseURL = config.baseURL
        self.model = config.model
    }

    public var config: ChatConfig { ChatConfig(kind: kind, baseURL: baseURL, model: model) }

    /// 模型菜单与输入区显示的短名称：优先用户命名的名称，否则显示模型名。
    public var displayName: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedModel.isEmpty ? L("未配置模型") : trimmedModel
    }

    public var providerName: String {
        ChatPreset.builtIn.first(where: { $0.id == presetID })?.name ?? kind.displayName
    }
}

public enum AIInteractionMode: String, Codable, CaseIterable, Sendable {
    case standard
    case plan
    case answerOnly

    public var title: String {
        switch self {
        case .standard: return L("标准")
        case .plan: return L("计划")
        case .answerOnly: return L("仅回答")
        }
    }

    public var symbolName: String {
        switch self {
        case .standard: return "sparkles"
        case .plan: return "list.bullet.clipboard"
        case .answerOnly: return "bubble.left.and.bubble.right"
        }
    }

    public var subtitle: String {
        switch self {
        case .standard: return L("自由对话与改写，可一键插入正文")
        case .plan: return L("先列出步骤，再逐步执行")
        case .answerOnly: return L("只回答问题，不生成改写建议或计划")
        }
    }

    public var help: String {
        switch self {
        case .standard: return L("标准模式：自由对话与改写")
        case .plan: return L("计划模式：先列出步骤，再一步步执行")
        case .answerOnly: return L("仅回答模式：只回答问题，不改写正文，也不生成计划")
        }
    }
}

/// 「焦点」强度：关闭 / 行焦点 / 句焦点 / 段焦点。
public enum FocusHighlight: String, Codable, CaseIterable, Sendable {
    case off
    case line
    case sentence
    case paragraph

    public var title: String {
        switch self {
        case .off: return L("关闭焦点")
        case .line: return L("行焦点")
        case .sentence: return L("句焦点")
        case .paragraph: return L("段焦点")
        }
    }

    public var shortTitle: String {
        switch self {
        case .off: return L("焦点关")
        case .line: return L("行焦点")
        case .sentence: return L("句焦点")
        case .paragraph: return L("段焦点")
        }
    }

    public var symbolName: String {
        switch self {
        case .off: return "eye.slash"
        case .line: return "text.insert"
        case .sentence: return "text.quote"
        case .paragraph: return "paragraph"
        }
    }
}

public enum EmbeddingProviderKind: String, Codable, CaseIterable, Sendable {
    case ollama
    case openAICompatible = "openai"

    public var displayName: String {
        switch self {
        case .ollama: return "Ollama 本地"
        case .openAICompatible: return "OpenAI 兼容"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .ollama: return "http://127.0.0.1:11434"
        case .openAICompatible: return "https://api.openai.com/v1"
        }
    }
}

public struct EmbeddingConfig: Codable, Equatable, Sendable {
    public var kind: EmbeddingProviderKind
    public var baseURL: String
    public var model: String

    public init(kind: EmbeddingProviderKind = .ollama, baseURL: String = EmbeddingProviderKind.ollama.defaultBaseURL, model: String = "") {
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
    }
}

public enum ThemeName: String, Codable, CaseIterable, Sendable {
    case paper
    case snow
    case ink
    case celadon
    case ziye
    case juanben
    case xingkong
    case qingniao

    public var displayName: String {
        switch self {
        case .paper: return "素笺"
        case .snow: return "雪白"
        case .ink: return "夜墨"
        case .celadon: return "青瓷"
        case .ziye: return "子夜"
        case .juanben: return "绢本"
        case .xingkong: return "星空"
        case .qingniao: return "青鸟"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    /// 专注模式底部调节条回默认值的基准（缩放以 17pt 为 100%，纸宽 620，淡化 0）。
    public static let defaultFontSize: Double = 17
    public static let defaultColumnWidth: Double = 620
    /// 行高：单倍行高的倍数（与 Word 的「多倍行距」一致），默认约等于字号的 2 倍。
    public static let defaultLineHeight: Double = 1.5
    /// 段间距：字号的倍数（0 = 无段间距）。
    public static let defaultParagraphSpacing: Double = 0.3
    /// 行高语义版本：旧版是「字号倍数」（CSS 语义），v2 起改为「单倍行高倍数」。
    public static let currentLineHeightScaleVersion: Int = 2
    /// 宋体自然行高约为字号的 1.41 倍，用于把旧版行高换算为等效的新值。
    private static let legacyLineHeightRatio: Double = 1.41
    public static let defaultFocusDimLevel: Double = 0
    /// 从「关闭焦点」切换到行 / 句 / 段焦点时的默认淡化强度，保证焦点立即可见。
    public static let defaultFocusDimWhenHighlighting: Double = 0.6
    public var theme: ThemeName = .paper
    public var language: AppLanguage = .zh
    public var fontName: String = "Songti SC"
    public var fontSize: Double = AppSettings.defaultFontSize
    public var lineHeight: Double = AppSettings.defaultLineHeight
    /// 旧版保存的 lineHeight（× 字号）自动等价换算为「× 单倍行高」，并记为当前版本。
    public var lineHeightScaleVersion: Int = AppSettings.currentLineHeightScaleVersion
    public var paragraphSpacing: Double = AppSettings.defaultParagraphSpacing
    public var columnWidth: Double = AppSettings.defaultColumnWidth
    public var firstLineIndent: Bool = true
    public var typewriterScrolling: Bool = true
    public var currentLineHighlight: Bool = true
    public var autoHideTopBars: Bool = true
    public var showStatusBar: Bool = true
    /// 当前段之外的淡化程度（0 = 不淡化，1 = 最强）。
    public var focusDimLevel: Double = AppSettings.defaultFocusDimLevel
    /// 焦点模式：只亮起光标所在的行 / 句 / 段，其余文字淡化。
    public var focusHighlight: FocusHighlight = .off
    public var cooperativeMode: Bool = true
    public var enableRetrieval: Bool = true
    /// 引用：关闭后隐藏侧栏「引用」页签并停用新增引用入口，已有编号仍显示可核对。
    public var enableCitation: Bool = true
    /// 联网：打开后 AI 对话会按问题需要自动联网检索（只在需要时，不是每条都搜）。
    public var enableWebSearch: Bool = false
    public var webSearchPreference: WebSearchPreference = .automatic
    public var includeSectionInContext: Bool = false
    public var chat: ChatConfig = ChatConfig()
    /// 已保存的多套模型配置；`activeChatProfileID` 指向当前使用的一套，`chat` 始终与其同步（兼容旧逻辑）。
    public var chatProfiles: [ChatProfile] = []
    public var activeChatProfileID: String? = nil
    public var aiMode: AIInteractionMode = .standard
    /// 用户新建或导入的 AI 技能（内置技能见 `AISkillCatalog.builtIn`）。
    public var customSkills: [AISkill] = []
    public var embedding: EmbeddingConfig = EmbeddingConfig()
    public var lastWorkID: String? = nil
    public var lastProjectID: String? = nil
    public var lastResearchProjectID: String? = nil
    public var lastSidebarTab: String? = nil
    /// 最近打开的工程包路径（含文库外打开的工程），首页可快速再次打开。
    public var recentWorkPaths: [String] = []
    /// 每个工程内项目的最近使用顺序（workID → 最近打开的项目 ID，新→旧，上限 12 条），
    /// 供左上角菜单「项目」列表按最近使用排序。
    public var recentProjectIDs: [String: [String]] = [:]
    /// 可拖动面板宽度（默认值与 UIAssets 常量一致）。
    public var sidebarWidth: Double = 248
    /// 资料栏排序字段与方向（仅影响显示顺序）。
    public var researchSortField: ResearchSortField = .natural
    public var researchSortAscending: Bool = true
    public var aiPanelWidth: Double = 356
    /// AI 输入区高度（拖动输入区上边缘调整，双击恢复默认）。
    public var aiComposerHeight: Double = 176
    /// 上次导出目录，供 NSSavePanel 记忆位置。
    public var lastExportDirectory: String? = nil
    /// Markdown 投影（单向只读镜像，供 Git / 外部阅读 / 格式兜底）。
    public var projection: ProjectionSettings = ProjectionSettings()

    public init() {}

    /// 切换焦点模式；开启行 / 句 / 段焦点且当前淡化值为 0 时自动补上默认淡化，避免看不出效果。
    public mutating func setFocusHighlight(_ mode: FocusHighlight) {
        focusHighlight = mode
        if mode != .off && focusDimLevel <= 0.01 {
            focusDimLevel = Self.defaultFocusDimWhenHighlighting
        }
    }

    /// 把旧版「× 字号」的行高换算为「× 单倍行高」，并保留 0.05 精度。
    public static func lineHeightFromLegacyFontSizeMultiple(_ value: Double) -> Double {
        let converted = value / legacyLineHeightRatio
        return (converted * 20).rounded() / 20
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(ThemeName.self, forKey: .theme) ?? .paper
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zh
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? "Songti SC"
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? Self.defaultFontSize
        let lineHeightVersion = try c.decodeIfPresent(Int.self, forKey: .lineHeightScaleVersion) ?? 1
        if let savedLineHeight = try c.decodeIfPresent(Double.self, forKey: .lineHeight) {
            // 旧设置的行高是「字号倍数」：自动等价换算，保持原有视觉行距。
            lineHeight = lineHeightVersion < Self.currentLineHeightScaleVersion
                ? Self.lineHeightFromLegacyFontSizeMultiple(savedLineHeight)
                : savedLineHeight
        } else {
            lineHeight = Self.defaultLineHeight
        }
        lineHeightScaleVersion = Self.currentLineHeightScaleVersion
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing) ?? Self.defaultParagraphSpacing
        columnWidth = try c.decodeIfPresent(Double.self, forKey: .columnWidth) ?? Self.defaultColumnWidth
        firstLineIndent = try c.decodeIfPresent(Bool.self, forKey: .firstLineIndent) ?? true
        typewriterScrolling = try c.decodeIfPresent(Bool.self, forKey: .typewriterScrolling) ?? true
        currentLineHighlight = try c.decodeIfPresent(Bool.self, forKey: .currentLineHighlight) ?? true
        autoHideTopBars = try c.decodeIfPresent(Bool.self, forKey: .autoHideTopBars) ?? true
        showStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showStatusBar) ?? true
        let savedDim = try c.decodeIfPresent(Double.self, forKey: .focusDimLevel) ?? Self.defaultFocusDimLevel
        focusDimLevel = savedDim
        // 旧设置只有淡化值、没有焦点模式：等价迁移为「段焦点」，保留原有淡化行为。
        focusHighlight = try c.decodeIfPresent(FocusHighlight.self, forKey: .focusHighlight)
            ?? (savedDim > 0.01 ? .paragraph : .off)
        cooperativeMode = try c.decodeIfPresent(Bool.self, forKey: .cooperativeMode) ?? true
        enableRetrieval = try c.decodeIfPresent(Bool.self, forKey: .enableRetrieval) ?? true
        enableCitation = try c.decodeIfPresent(Bool.self, forKey: .enableCitation) ?? true
        enableWebSearch = try c.decodeIfPresent(Bool.self, forKey: .enableWebSearch) ?? false
        webSearchPreference = try c.decodeIfPresent(WebSearchPreference.self, forKey: .webSearchPreference) ?? .automatic
        includeSectionInContext = try c.decodeIfPresent(Bool.self, forKey: .includeSectionInContext) ?? false
        chat = try c.decodeIfPresent(ChatConfig.self, forKey: .chat) ?? ChatConfig()
        chatProfiles = try c.decodeIfPresent([ChatProfile].self, forKey: .chatProfiles) ?? []
        activeChatProfileID = try c.decodeIfPresent(String.self, forKey: .activeChatProfileID)
        aiMode = try c.decodeIfPresent(AIInteractionMode.self, forKey: .aiMode) ?? .standard
        customSkills = try c.decodeIfPresent([AISkill].self, forKey: .customSkills) ?? []
        embedding = try c.decodeIfPresent(EmbeddingConfig.self, forKey: .embedding) ?? EmbeddingConfig()
        // 旧设置没有 profile 列表：若曾配置过模型，自动生成一套配置并设为当前。
        if chatProfiles.isEmpty, !chat.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let profile = ChatProfile(config: chat)
            chatProfiles = [profile]
            activeChatProfileID = profile.id
        }
        if activeChatProfileID == nil || !chatProfiles.contains(where: { $0.id == activeChatProfileID }) {
            activeChatProfileID = chatProfiles.first?.id
        }
        lastWorkID = try c.decodeIfPresent(String.self, forKey: .lastWorkID)
        lastProjectID = try c.decodeIfPresent(String.self, forKey: .lastProjectID)
        lastResearchProjectID = try c.decodeIfPresent(String.self, forKey: .lastResearchProjectID)
        lastSidebarTab = try c.decodeIfPresent(String.self, forKey: .lastSidebarTab)
        recentWorkPaths = try c.decodeIfPresent([String].self, forKey: .recentWorkPaths) ?? []
        recentProjectIDs = try c.decodeIfPresent([String: [String]].self, forKey: .recentProjectIDs) ?? [:]
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 248
        researchSortField = try c.decodeIfPresent(ResearchSortField.self, forKey: .researchSortField) ?? .natural
        researchSortAscending = try c.decodeIfPresent(Bool.self, forKey: .researchSortAscending) ?? true
        aiPanelWidth = try c.decodeIfPresent(Double.self, forKey: .aiPanelWidth) ?? 356
        aiComposerHeight = try c.decodeIfPresent(Double.self, forKey: .aiComposerHeight) ?? 176
        lastExportDirectory = try c.decodeIfPresent(String.self, forKey: .lastExportDirectory)
        projection = try c.decodeIfPresent(ProjectionSettings.self, forKey: .projection) ?? ProjectionSettings()
    }

    public var activeChatProfile: ChatProfile? {
        if let id = activeChatProfileID, let found = chatProfiles.first(where: { $0.id == id }) {
            return found
        }
        return chatProfiles.first
    }

    /// 把当前 profile 写回旧版 `chat` 字段，保证只读取 `chat` 的旧逻辑与测试仍一致。
    public mutating func syncChatFromActiveProfile() {
        if let profile = activeChatProfile {
            chat = profile.config
        }
    }
}

public final class SettingsStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: url), let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save(_ settings: AppSettings) throws {
        let data = try JSONEncoder().encode(settings)
        try AtomicFile.write(data, to: url)
    }
}
