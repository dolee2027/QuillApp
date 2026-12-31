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

import SwiftUI
import AppKit
import QuietWriteCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance
    case language
    case chat
    case skills
    case ollama
    case embedding
    case webSearch
    case index
    case projection
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return L("外观与排版")
        case .language: return L("语言")
        case .chat: return L("AI 写作模型")
        case .skills: return L("AI 技能")
        case .ollama: return L("Ollama 本地模型")
        case .embedding: return L("嵌入与检索")
        case .webSearch: return L("联网检索")
        case .index: return L("资料索引")
        case .projection: return L("Markdown 投影")
        case .library: return L("文库位置")
        }
    }

    var symbolName: String {
        switch self {
        case .appearance: return "textformat.size"
        case .language: return "globe"
        case .chat: return "sparkles"
        case .skills: return "wand.and.stars"
        case .ollama: return "server.rack"
        case .embedding: return "magnifyingglass.circle"
        case .webSearch: return "globe"
        case .index: return "internaldrive"
        case .projection: return "doc.text"
        case .library: return "folder"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPage: SettingsPage = .appearance

    @State private var editingProfileID: String? = nil
    @State private var profileName = ""
    @State private var chatKind: ChatProviderKind = .ollama
    @State private var chatBaseURL = ""
    @State private var chatModel = ""
    @State private var chatKey = ""
    @State private var chatPresetID = ChatPreset.customID
    @State private var selectedChatModel = ""
    @State private var customChatModel = false
    @State private var testingChat = false
    @State private var chatTestResult: String?
    @State private var embedKind: EmbeddingProviderKind = .ollama
    @State private var embedBaseURL = ""
    @State private var embedModel = ""
    @State private var embedKey = ""
    @State private var customModelName = ""
    @State private var exaKeyInput = ""
    @State private var tavilyKeyInput = ""
    @State private var didLoad = false
    @State private var showNewSkillSheet = false

    private struct EmbeddingPreset {
        let name: String
        let language: String
        let size: String
        let note: String
    }

    /// 默认一个都不装：只有用户点「下载」才会通过 Ollama 拉取。体积为约数，以 Ollama 实际下载为准。
    private let embeddingPresets: [EmbeddingPreset] = [
        .init(name: "bge-m3", language: L("中文 / 多语言"), size: L("约 1.2 GB"), note: L("中文首选 · 效果最好")),
        .init(name: "nomic-embed-text", language: L("英文"), size: L("约 274 MB"), note: L("英文轻量首选")),
        .init(name: "all-minilm", language: L("英文"), size: L("约 46 MB"), note: L("英文极小 · 最快")),
        .init(name: "snowflake-arctic-embed2", language: L("多语言"), size: L("约 1.2 GB"), note: L("多语言（含中文）")),
        .init(name: "mxbai-embed-large", language: L("英文"), size: L("约 670 MB"), note: L("英文 · 体积稍大")),
    ]

    var body: some View {
        HStack(spacing: 0) {
            settingsSidebar
                .frame(width: 184)
            VLine()
            VStack(spacing: 0) {
                HStack {
                    Text(selectedPage.title)
                        .font(.custom("STSongti-SC-Bold", size: 19))
                        .foregroundColor(model.theme.text)
                    Spacer()
                    IconButton(systemName: "xmark", help: L("关闭设置（Esc）")) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 12)
                HLine()
                ScrollView {
                    Group {
                        switch selectedPage {
                        case .appearance: appearanceSection
                        case .language: languageSection
                        case .chat: chatSection
                        case .skills: skillsSection
                        case .ollama: ollamaSection
                        case .embedding: embeddingSection
                        case .webSearch: webSearchSection
                        case .index: indexSection
                        case .projection: projectionSection
                        case .library: librarySection
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 780, height: 660)
        .background(model.theme.windowBackground)
        .preferredColorScheme(model.theme.colorScheme)
        .sheet(isPresented: $showNewSkillSheet) {
            AISkillEditorSheet(onSave: { name, summary, instruction in
                model.addCustomSkill(name: name, summary: summary, instruction: instruction) != nil
            }, onCancel: {
                showNewSkillSheet = false
            })
            .environmentObject(model)
        }
        .task {
            if let requested = model.requestedSettingsPage {
                selectedPage = requested
                model.requestedSettingsPage = nil
            }
            loadModelFieldsIfNeeded()
            if let active = model.settings.activeChatProfile ?? model.settings.chatProfiles.first {
                loadProfileIntoEditor(active)
            }
            if model.ollamaState == .unknown {
                await model.refreshOllama()
            }
        }
    }

    /// 左侧分类列表：以后新增设置项只需追加一个 SettingsPage。
    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("设置"))
                .font(.custom("STSongti-SC-Bold", size: 19))
                .foregroundColor(model.theme.text)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 14)
            HLine()
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPage.allCases) { page in
                    Button {
                        selectedPage = page
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: page.symbolName)
                                .font(.system(size: 12))
                                .foregroundColor(selectedPage == page ? model.theme.accent : model.theme.secondaryText)
                                .frame(width: 16)
                            Text(page.title)
                                .font(.system(size: 12.5, weight: selectedPage == page ? .medium : .regular))
                                .foregroundColor(selectedPage == page ? model.theme.text : model.theme.secondaryText)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(selectedPage == page ? model.theme.selection.opacity(0.65) : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 12)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(model.theme.sidebarBackground)
    }

    // MARK: - Language

    private var languageSection: some View {
        SettingsSection(title: L("界面语言"),
                        subtitle: L("切换后界面立即生效；已有文稿的名称与内容不会改变；英文模式下 AI 回复、导出与新建条目的默认名称也使用英文。")) {
            HStack(spacing: 10) {
                ForEach(AppLanguage.allCases) { lang in
                    let selected = model.settings.language == lang
                    Button {
                        var s = model.settings
                        s.language = lang
                        model.applySettings(s)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundColor(selected ? model.theme.accent : model.theme.secondaryText)
                                Text(lang.displayName)
                                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                                    .foregroundColor(model.theme.text)
                                Spacer(minLength: 0)
                            }
                            Text(lang == .zh ? L("简体中文字面") : "English interface")
                                .font(.system(size: 11))
                                .foregroundColor(model.theme.secondaryText)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? model.theme.selection.opacity(0.6) : model.theme.fieldBackground.opacity(0.5)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? model.theme.accent.opacity(0.55) : model.theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Appearance

    private var appearanceSection: some View {
        SettingsSection(title: L("外观与排版"), subtitle: L("改动即时生效。")) {
            VStack(alignment: .leading, spacing: 12) {
                themePicker
                HStack(spacing: 12) {
                    Text(L("正文字体"))
                        .font(.system(size: 12.5))
                        .foregroundColor(model.theme.text)
                        .frame(width: 96, alignment: .leading)
                    Picker("", selection: settingBinding(\.fontName)) {
                        ForEach(FontLibrary.choices.indices, id: \.self) { index in
                            Text(FontLibrary.choices[index].title).tag(FontLibrary.choices[index].id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    Spacer(minLength: 0)
                }
                sliderRow(L("字号"), value: settingBinding(\.fontSize), range: 13...24, step: 1, display: "\(Int(model.settings.fontSize)) pt")
                sliderRow(L("行距"), value: settingBinding(\.lineHeight), range: 1.0...2.2, step: 0.05, display: String(format: "%.2f×", model.settings.lineHeight))
                sliderRow(L("段间距"), value: settingBinding(\.paragraphSpacing), range: 0...1.5, step: 0.05, display: String(format: "%.1f pt", model.settings.paragraphSpacing * model.settings.fontSize))
                sliderRow(L("栏宽"), value: settingBinding(\.columnWidth), range: 520...820, step: 20, display: "\(Int(model.settings.columnWidth))")
                Text(L("行距以单倍行高为基准（同 Word）；段间距以字号为单位，有首行缩进时建议 0–0.4，无缩进时建议 0.75–1.0。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 9) {
                    toggleRow(L("首行缩进"), subtitle: L("中文段落首行缩进两字；关闭后建议把段间距调大。"), isOn: settingBinding(\.firstLineIndent))
                    toggleRow(L("打字机滚动"), subtitle: L("内容超过半屏后，输入时让光标所在行保持在屏幕正中。"), isOn: settingBinding(\.typewriterScrolling))
                    toggleRow(L("当前行高亮"), subtitle: L("在正文中淡淡标出光标所在的一行。"), isOn: settingBinding(\.currentLineHighlight))
                    toggleRow(L("顶部栏自动隐藏"), subtitle: L("像 Word 一样，鼠标离开窗口顶部时收起系统菜单栏（Quill / 文件 / 编辑 …）、窗口红绿灯按钮与第一排导航栏（项目菜单 / 视图切换 / 主题 / 专注 / AI / 设置），移回屏幕顶部时恢复；文档工具栏始终保留。"), isOn: Binding(
                        get: { model.settings.autoHideTopBars },
                        set: { value in
                            var s = model.settings
                            s.autoHideTopBars = value
                            model.applySettings(s)
                            if !value { model.topBarVisible = true }
                        }
                    ))
                    toggleRow(L("底部调节条"), subtitle: L("显示缩放刻度与焦点、打字机模式。"), isOn: settingBinding(\.showStatusBar))
                    toggleRow(L("检索资料"), subtitle: L("在你主动请求 AI（AI 栏提问、核出处、找积累）时才从资料中查找可引用的材料；不会在写作时自动打断。关闭后 AI 只依据正文与作者附上的上下文。"), isOn: settingBinding(\.enableRetrieval))
                    toggleRow(L("启用引用"), subtitle: L("在正文里添加出处并自动编号；引用仓随工程保存。关闭后隐藏侧栏「引用」页签、停用新增引用入口（右键、/引用、相关查询里的引用），已有编号仍显示、点击仍可核对来源，数据不删除。左侧栏底部的开关与这里同步。"), isOn: settingBinding(\.enableCitation))
                    toggleRow(L("附带本小节全文"), subtitle: L("AI 请求时附上当前小节全文（更准，但消耗更多 token）。"), isOn: settingBinding(\.includeSectionInContext))
                }
                .padding(.top, 2)
            }
        }
    }

    private var themePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("主题"))
                .font(.system(size: 12.5))
                .foregroundColor(model.theme.text)
                .frame(width: 96, alignment: .leading)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(ThemeName.allCases, id: \.self) { name in
                    let t = AppTheme.named(name)
                    let selected = name == model.settings.theme
                    Button {
                    var s = model.settings
                    s.theme = name
                    model.applySettings(s)
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5).fill(t.editorBackground)
                            Rectangle().fill(t.hairline).frame(width: 8)
                            Text(L("永"))
                                .font(.custom("STSongti-SC-Regular", size: 13))
                                .foregroundColor(t.text)
                        }
                        .frame(width: 44, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.hairline, lineWidth: 1))
                        Text(name.displayName)
                            .font(.system(size: 12, weight: selected ? .medium : .regular))
                            .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(selected ? model.theme.selection.opacity(0.65) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? model.theme.accent : model.theme.hairline, lineWidth: selected ? 1.2 : 1))
                }
                .buttonStyle(.plain)
            }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Chat model

    private var editingProfile: ChatProfile? {
        guard let id = editingProfileID else { return nil }
        return model.settings.chatProfiles.first(where: { $0.id == id })
    }

    private var currentChatPreset: ChatPreset {
        ChatPreset.builtIn.first { $0.id == chatPresetID } ?? ChatPreset.builtIn.last!
    }

    private var chatModelChoices: [String] {
        if chatPresetID == ChatPreset.ollamaID, !model.ollamaModels.isEmpty {
            return model.ollamaModels.map { $0.name }
        }
        return currentChatPreset.models
    }

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            profilesListSection
            profileEditorSection
        }
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSection(title: L("AI 技能"),
                            subtitle: L("在 AI 输入栏的 + → 技能 中选择使用。内置技能开箱可用；自定义技能保存在本机设置里。")) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.allSkills) { skill in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: skill.symbolName)
                                .font(.system(size: 12))
                                .foregroundColor(model.theme.accent)
                                .frame(width: 16)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(skill.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(model.theme.text)
                                    if skill.isBuiltin {
                                        Text(L("内置"))
                                            .font(.system(size: 10))
                                            .foregroundColor(model.theme.secondaryText)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(model.theme.chipFill))
                                    }
                                }
                                if !skill.displaySummary.isEmpty {
                                    Text(skill.displaySummary)
                                        .font(.system(size: 11))
                                        .foregroundColor(model.theme.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 8)
                            if !skill.isBuiltin {
                                SmallActionButton(title: L("删除")) {
                                    model.deleteCustomSkill(id: skill.id)
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground.opacity(0.5)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
                    }
                    HStack(spacing: 8) {
                        SmallActionButton(title: L("新建技能…"), prominent: true) {
                            showNewSkillSheet = true
                        }
                        SmallActionButton(title: L("导入技能文件…")) {
                            model.importSkillFileFromPanel()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 4)
                }
            }
            SettingsSection(title: L("外部技能文件"),
                            subtitle: L("导入 JSON 格式的技能文件（扩展名 .json 或 .qwskill）。至少包含 name 与 instruction（也可以写 prompt），id、summary、symbol 可选。")) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("示例："))
                    Text("""
                    {
                      "name": "整理读书摘录",
                      "summary": "把电子书摘录整理成清晰条目",
                      "instruction": "只整理「目标段落」中已有的文字，修正错字、接上断句、清理多余符号，按条目输出；不得续写或添加原文没有的内容。",
                      "symbol": "text.quote"
                    }
                    """)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(model.theme.text)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
                }
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
            }
        }
    }

    private var profilesListSection: some View {
        SettingsSection(title: L("写作模型"), subtitle: L("为不同写作任务保存多套模型，在 AI 输入栏底部的模型菜单一键切换。每套模型对应独立保存在本机钥匙串的 API Key。")) {
            VStack(alignment: .leading, spacing: 6) {
                if model.settings.chatProfiles.isEmpty {
                    Text(L("还没有模型配置，点击下方「新增模型」开始。"))
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                }
                ForEach(model.settings.chatProfiles) { profile in
                    profileRow(profile)
                }
                Button {
                    let id = model.addChatProfile(presetID: ChatPreset.customID, name: "", model: "", activate: false)
                    if let created = model.settings.chatProfiles.first(where: { $0.id == id }) {
                        loadProfileIntoEditor(created)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(L("新增模型"))
                            .font(.system(size: 12))
                    }
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func profileRow(_ profile: ChatProfile) -> some View {
        let isActive = model.settings.activeChatProfile?.id == profile.id
        let isEditing = editingProfileID == profile.id
        let detail = profile.providerName + (profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L(" · 尚未选择模型") : " · \(profile.model)")
        return HStack(spacing: 8) {
            Button {
                loadProfileIntoEditor(profile)
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(isActive ? model.theme.accent : Color.clear)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(isActive ? model.theme.accent : model.theme.hairline, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(profile.displayName)
                                .font(.system(size: 12.5, weight: isEditing ? .medium : .regular))
                                .foregroundColor(model.theme.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if isActive {
                                Text(L("当前"))
                                    .font(.system(size: 10))
                                    .foregroundColor(model.theme.accent)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(model.theme.accent.opacity(0.12)))
                            }
                        }
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !isActive {
                SmallActionButton(title: L("设为当前")) {
                    model.selectChatProfile(id: profile.id)
                }
            }
            SmallActionButton(title: L("复制")) {
                let id = model.addChatProfile(presetID: profile.presetID,
                                              name: profile.name.isEmpty ? "" : profile.name + L(" 副本"),
                                              kind: profile.kind,
                                              baseURL: profile.baseURL,
                                              model: profile.model,
                                              apiKey: nil,
                                              activate: false)
                if let copy = model.settings.chatProfiles.first(where: { $0.id == id }) {
                    loadProfileIntoEditor(copy)
                }
            }
            SmallActionButton(title: L("删除"), disabled: model.settings.chatProfiles.count <= 1) {
                let wasEditing = editingProfileID == profile.id
                model.deleteChatProfile(id: profile.id)
                if wasEditing, let next = model.settings.activeChatProfile ?? model.settings.chatProfiles.first {
                    loadProfileIntoEditor(next)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(isEditing ? model.theme.selection.opacity(0.55) : model.theme.fieldBackground.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isEditing ? model.theme.accent.opacity(0.5) : model.theme.hairline, lineWidth: 1))
    }

    private var profileEditorSection: some View {
        SettingsSection(title: editingProfile.map { LF("编辑模型：%@", $0.displayName) } ?? L("编辑模型"),
                        subtitle: L("选择厂商后已自动填好服务与常用模型，只需粘贴 API Key。Key 仅保存在本机钥匙串。")) {
            if editingProfile != nil {
                VStack(alignment: .leading, spacing: 10) {
                    fieldRow(L("名称")) {
                        TextField("", text: $profileName, prompt: Text(L("可选 · 例如「精修」「快速问答」")))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundColor(model.theme.text)
                            .qwField()
                    }
                    fieldRow(L("服务")) {
                        Picker("", selection: $chatPresetID) {
                            ForEach(ChatPreset.builtIn) { preset in
                                Text(preset.name).tag(preset.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 260, alignment: .leading)
                        .onChange(of: chatPresetID) { _, new in applyChatPreset(new) }
                    }
                    if currentChatPreset.needsBaseURL {
                        fieldRow("Base URL") {
                            TextField("", text: $chatBaseURL, prompt: Text("https://…/v1"))
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundColor(model.theme.text)
                                .qwField()
                        }
                    }
                    fieldRow(L("模型")) {
                        if customChatModel || chatModelChoices.isEmpty {
                            HStack(spacing: 6) {
                                TextField("", text: $chatModel, prompt: Text(L("输入模型名，例如 gpt-4o-mini、qwen-plus")))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(model.theme.text)
                                    .qwField()
                                if !chatModelChoices.isEmpty {
                                    Button(L("从列表选")) {
                                        customChatModel = false
                                        if let first = chatModelChoices.first {
                                            chatModel = first
                                            selectedChatModel = first
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(model.theme.accent)
                                }
                            }
                        } else {
                            Picker("", selection: $selectedChatModel) {
                                ForEach(chatModelChoices, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                                Text(L("手动输入模型名…")).tag("__manual__")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 300, alignment: .leading)
                            .onChange(of: selectedChatModel) { _, new in
                                if new == "__manual__" {
                                    customChatModel = true
                                } else {
                                    chatModel = new
                                }
                            }
                        }
                    }
                    if currentChatPreset.needsKey {
                        VStack(alignment: .leading, spacing: 5) {
                            fieldRow("API Key") {
                                HStack(spacing: 6) {
                                    SecureField("", text: $chatKey, prompt: Text(chatKey.isEmpty ? L("粘贴服务商提供的 API Key") : L("已填写 · 粘贴新 Key 可替换")))
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(model.theme.text)
                                        .qwField()
                                    if isChatKeySaved {
                                        Button(L("清除")) {
                                            chatKey = ""
                                            saveProfileEdits()
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11))
                                        .foregroundColor(model.theme.secondaryText)
                                        .qwTooltip(L("从本机钥匙串删除这套模型的 API Key"))
                                    }
                                }
                            }
                            keyStatusLabel(saved: isChatKeySaved)
                        }
                    } else {
                        Text(L("Ollama 本地模型无需 API Key，模型名称与本机已安装的模型一致即可。"))
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        SmallActionButton(title: testingChat ? L("测试连接中…") : L("测试连接"), disabled: testingChat || chatModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                            Task { await testChatConnection() }
                        }
                        if let result = chatTestResult {
                            Text(result)
                                .font(.system(size: 11.5))
                                .foregroundColor(result.hasPrefix(L("连接成功")) ? Color(hex: 0x4C8A5C) : Color(hex: 0xB85A48))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: 10) {
                        if !model.modelSettingsMessage.isEmpty {
                            let failed = model.modelSettingsMessage.contains(L("失败"))
                            Text(model.modelSettingsMessage)
                                .font(.system(size: 11.5))
                                .foregroundColor(failed ? Color(hex: model.theme.isDark ? 0xE39A8B : 0xA65343) : model.theme.secondaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        SmallActionButton(title: L("保存此模型"), prominent: true, disabled: editingProfile == nil) {
                            saveProfileEdits()
                        }
                    }
                }
            } else {
                Text(L("在上方选择一套模型或点击「新增模型」开始编辑。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
            }
        }
    }

    private var isChatKeySaved: Bool {
        !chatKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isEmbedKeySaved: Bool {
        !embedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func keyStatusLabel(saved: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: saved ? "checkmark.circle.fill" : "info.circle")
                .font(.system(size: 10))
                .foregroundColor(saved ? Color(hex: 0x4C8A5C) : model.theme.secondaryText)
            Text(saved ? L("已保存 API Key（仅本机钥匙串；修改后点保存生效）") : L("尚未填写 API Key；留空保存将删除已保存的 Key"))
                .font(.system(size: 11))
                .foregroundColor(saved ? Color(hex: 0x4C8A5C) : model.theme.secondaryText)
        }
        .padding(.leading, 84)
    }

    private func applyChatPreset(_ id: String) {
        guard let preset = ChatPreset.builtIn.first(where: { $0.id == id }) else { return }
        chatKind = preset.kind
        if !preset.needsBaseURL {
            chatBaseURL = preset.baseURL
        }
        let choices: [String] = id == ChatPreset.ollamaID && !model.ollamaModels.isEmpty ? model.ollamaModels.map { $0.name } : preset.models
        customChatModel = choices.isEmpty
        if let first = choices.first {
            chatModel = first
            selectedChatModel = first
        } else {
            selectedChatModel = "__manual__"
        }
        chatTestResult = nil
    }

    private func loadProfileIntoEditor(_ profile: ChatProfile) {
        editingProfileID = profile.id
        profileName = profile.name
        chatKind = profile.kind
        let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        chatBaseURL = base.isEmpty ? profile.kind.defaultBaseURL : base
        chatModel = profile.model
        let preset = ChatPreset.match(kind: profile.kind, baseURL: chatBaseURL)
        chatPresetID = preset.id
        let choices: [String] = preset.id == ChatPreset.ollamaID && !model.ollamaModels.isEmpty ? model.ollamaModels.map { $0.name } : preset.models
        if choices.isEmpty || chatModel.isEmpty {
            customChatModel = true
            selectedChatModel = "__manual__"
        } else if choices.contains(chatModel) {
            customChatModel = false
            selectedChatModel = chatModel
        } else {
            customChatModel = true
            selectedChatModel = "__manual__"
        }
        chatKey = model.profileKey(profileID: profile.id)
        chatTestResult = nil
        model.modelSettingsMessage = ""
    }

    private func saveProfileEdits() {
        guard let id = editingProfileID else { return }
        let trimmedName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = model.updateChatProfile(id: id,
                                         name: trimmedName,
                                         presetID: chatPresetID,
                                         kind: chatKind,
                                         baseURL: chatBaseURL,
                                         model: chatModel,
                                         apiKey: chatKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                         activate: false)
        if let updated = model.settings.chatProfiles.first(where: { $0.id == id }) {
            chatBaseURL = updated.baseURL
            chatModel = updated.model
        }
        model.modelSettingsMessage = ok ? LF("模型「%@」已保存", trimmedName.isEmpty ? (editingProfile?.displayName ?? "") : trimmedName) : L("模型设置已保存，但 API Key 写入本机钥匙串失败，请检查钥匙串访问权限后重试")
    }

    private func testChatConnection() async {
        testingChat = true
        chatTestResult = nil
        defer { testingChat = false }
        let trimmedBase = chatBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = ChatConfig(kind: chatKind,
                                baseURL: trimmedBase.isEmpty ? chatKind.defaultBaseURL : trimmedBase,
                                model: chatModel.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let provider = ChatProviderFactory.make(config: config, apiKey: chatKey.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            chatTestResult = L("请先填写模型名称")
            return
        }
        do {
            var reply = ""
            for try await chunk in provider.stream(system: L("只回复 OK 两个字母，不要其它内容。"), messages: [ChatMessage(role: .user, content: L("回复 OK"))]) {
                reply += chunk
                if reply.count > 60 { break }
            }
            let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            chatTestResult = LF("连接成功：%@", text.isEmpty ? "服务已响应" : String(text.prefix(40)))
        } catch {
            chatTestResult = LF("连接失败：%@", error.localizedDescription)
        }
    }

    // MARK: - Ollama

    private var ollamaSection: some View {
        SettingsSection(title: L("Ollama 本地模型"), subtitle: L("适合本机离线使用。嵌入模型也可以直接在这里下载。")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(ollamaDotColor)
                        .frame(width: 7, height: 7)
                    Text(ollamaStatusText)
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    SmallActionButton(title: model.ollamaState == .checking ? L("检测中…") : L("重新检测"), disabled: model.ollamaState == .checking) {
                        Task { await model.refreshOllama() }
                    }
                }
                if model.ollamaState == .available {
                    if model.ollamaModels.isEmpty {
                        Text(L("本机还没有安装模型。可以在下面下载嵌入模型，或在终端运行 ollama pull <模型名>。"))
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(model.ollamaModels) { m in
                                ollamaModelRow(m)
                            }
                        }
                    }
                }
            }
        }
    }

    private var ollamaDotColor: Color {
        switch model.ollamaState {
        case .available: return Color(hex: 0x5E8C61)
        case .checking, .unknown: return model.theme.secondaryText.opacity(0.6)
        case .unavailable: return Color(hex: model.theme.isDark ? 0xE39A8B : 0xA65343)
        }
    }

    private var ollamaStatusText: String {
        switch model.ollamaState {
        case .unknown: return "尚未检测 Ollama"
        case .checking: return "正在检测 Ollama…"
        case .available: return "Ollama 已连接"
        case .unavailable(let message): return "无法连接 Ollama：\(message)"
        }
    }

    private func ollamaModelRow(_ m: OllamaModel) -> some View {
        HStack(spacing: 8) {
            Text(m.name)
                .font(.system(size: 12.5))
                .foregroundColor(model.theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
            if !m.sizeText.isEmpty {
                Text(m.sizeText)
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize()
            }
            Spacer(minLength: 6)
            SmallActionButton(title: chatModel == m.name && chatKind == .ollama ? L("已设为聊天") : L("设为聊天"), disabled: chatModel == m.name && chatKind == .ollama) {
                applyOllamaChat(m.name)
            }
            SmallActionButton(title: embedModel == m.name && embedKind == .ollama ? L("已设为嵌入") : L("设为嵌入"), disabled: embedModel == m.name && embedKind == .ollama) {
                applyOllamaEmbedding(m.name)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground.opacity(0.6)))
    }

    // MARK: - Web search

    private var webSearchSection: some View {
        SettingsSection(title: L("联网检索（Exa + Tavily）"),
                        subtitle: L("AI 对话只在打开输入区的「联网」开关、且问题需要外部信息时才联网检索。Key 只保存在本机 ~/.quill/secrets.env（权限 600），不进钥匙串、不进 App 包；也不用再输密码。")) {
            VStack(alignment: .leading, spacing: 12) {
                toggleRow(L("允许联网检索"),
                          subtitle: L("打开后，AI 输入区的「联网」开关才生效：涉及最新事实、核实来源或带链接的问题会自动检索并标注 [W1] 来源，改写、润色、续写等写作动作不会联网。"),
                          isOn: Binding(get: { model.settings.enableWebSearch }, set: { model.setWebSearchEnabled($0) }))
                webProviderCard(.exa, input: $exaKeyInput)
                webProviderCard(.tavily, input: $tavilyKeyInput)
                fieldRow(L("优先使用")) {
                    Picker("", selection: Binding(get: { model.settings.webSearchPreference }, set: { model.setWebSearchPreference($0) })) {
                        ForEach(WebSearchPreference.allCases) { pref in
                            Text(pref.title).tag(pref)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 300, alignment: .leading)
                }
                HStack(spacing: 8) {
                    SmallActionButton(title: model.webSearchChecking ? L("测试中…") : L("测试连接"), disabled: model.webSearchChecking || !model.hasAnyWebSearchKey) {
                        model.testWebSearchConnections()
                    }
                    if model.hasAnyWebSearchKey {
                        Text(LF("已配置：%@", WebSearchProviderKind.allCases.filter { model.hasWebSearchKey($0) }.map(\.title).joined(separator: "、")))
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                    } else {
                        Text(L("还没有配置任何 Key；未配置时联网开关不会触发检索。"))
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                    }
                }
                if !model.webSearchTestMessage.isEmpty {
                    Text(model.webSearchTestMessage)
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground.opacity(0.5)))
                }
                Text(L("实测（18 条中英文查询）：Exa 更快、来源更权威，默认优先 Exa；Tavily 作为备用（Exa 失败或无结果时自动切换），核出处时会两家并行交叉核对。Tavily 抓取的内容较短、较杂，所以不设为首选，但仍可手动切换。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func webProviderCard(_ kind: WebSearchProviderKind, input: Binding<String>) -> some View {
        let configured = model.hasWebSearchKey(kind)
        let masked = model.maskedWebSearchKey(kind)
        let placeholder = kind == .exa ? "EXA_API_KEY（exa.ai 控制台）" : "tvly-…（tavily.com 控制台）"
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(kind.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                if configured, let masked {
                    Text(LF("已配置 · %@", masked))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(model.theme.accent.opacity(0.10)))
                } else {
                    Text(L("未配置"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                }
                Spacer(minLength: 8)
                if configured {
                    SmallActionButton(title: L("移除")) {
                        model.removeWebSearchKey(kind)
                    }
                }
            }
            HStack(spacing: 8) {
                SecureField("", text: input, prompt: Text(configured ? L("粘贴新 Key 可替换") : placeholder))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.text)
                    .qwField()
                SmallActionButton(title: L("保存 Key"), prominent: true,
                                  disabled: input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    let value = input.wrappedValue
                    if model.saveWebSearchKey(kind, value: value) {
                        input.wrappedValue = ""
                    }
                }
            }
            Text(kind == .exa
                 ? L("Exa：语义检索，返回针对问题挑选的摘录；每月免费额度约 2,500 次 Lite / 1,400 次 Auto。")
                 : L("Tavily：通用网页检索并返回抽取内容；每月免费额度 1,000 credits（basic 1 次 / advanced 2 次）。"))
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
    }

    // MARK: - Embedding

    private var pullingDisabled: Bool {
        model.pullingModel != nil || model.ollamaState != .available
    }

    private var embeddingSection: some View {
        SettingsSection(title: L("嵌入模型与 RAG 检索"), subtitle: L("把资料做成可检索的索引，供「相关查询」与 AI 请求按需查找可引用的片段；不安装嵌入模型时仍可用关键词检索。")) {
            VStack(alignment: .leading, spacing: 10) {
                fieldRow(L("服务")) {
                    Picker("", selection: $embedKind) {
                        ForEach(EmbeddingProviderKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220, alignment: .leading)
                    .onChange(of: embedKind) { old, new in
                        if embedBaseURL.isEmpty || embedBaseURL == old.defaultBaseURL {
                            embedBaseURL = new.defaultBaseURL
                        }
                    }
                }
                fieldRow("Base URL") {
                    TextField("", text: $embedBaseURL, prompt: Text(embedKind.defaultBaseURL))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundColor(model.theme.text)
                        .qwField()
                }
                fieldRow(L("模型")) {
                    TextField("", text: $embedModel, prompt: Text(L("例如 bge-m3（Ollama）或 text-embedding-3-small（OpenAI）")))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundColor(model.theme.text)
                        .qwField()
                }
                if embedKind == .openAICompatible {
                    Text(L("本地 MLX / LM Studio 服务：在对应应用里启动 OpenAI 兼容服务器（例如 http://127.0.0.1:1234/v1），这里选「OpenAI 兼容」并填本机 Base URL 与模型名即可，不需要 API Key；Quill 不捆绑 MLX 运行时。"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 5) {
                        fieldRow("API Key") {
                            HStack(spacing: 6) {
                                SecureField("", text: $embedKey, prompt: Text(isEmbedKeySaved ? L("已填写 · 粘贴新 Key 可替换") : "sk-…"))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(model.theme.text)
                                    .qwField()
                                if isEmbedKeySaved {
                                    Button(L("清除")) {
                                        embedKey = ""
                                        saveEmbeddingSettings()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11))
                                    .foregroundColor(model.theme.secondaryText)
                                    .qwTooltip(L("从本机钥匙串删除嵌入 API Key"))
                                }
                            }
                        }
                        keyStatusLabel(saved: isEmbedKeySaved)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(L("下载嵌入模型"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(model.theme.text)
                            Text(L("需先安装并启动 Ollama。默认不安装任何嵌入模型（不装也能用关键词检索）；点「下载」才会拉取到本机，下载完点「设为嵌入」并保存。"))
                                .font(.system(size: 11))
                                .foregroundColor(model.theme.secondaryText)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 262), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(embeddingPresets, id: \.name) { preset in
                                presetCard(preset)
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("", text: $customModelName, prompt: Text(L("其他模型名称，例如 mxbai-embed-large")))
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundColor(model.theme.text)
                                .qwField()
                            SmallActionButton(title: L("下载"), disabled: pullingDisabled || customModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                                let name = customModelName.trimmingCharacters(in: .whitespacesAndNewlines)
                                Task { await model.pullOllamaModel(name) }
                            }
                        }
                        if model.pullingModel != nil || !model.pullProgressText.isEmpty {
                            pullProgressView
                        }
                    }
                    .padding(.top, 2)
                }
                HStack(spacing: 8) {
                    if !model.modelSettingsMessage.isEmpty {
                        let failed = model.modelSettingsMessage.contains(L("失败"))
                        Text(model.modelSettingsMessage)
                            .font(.system(size: 11.5))
                            .foregroundColor(failed ? Color(hex: model.theme.isDark ? 0xE39A8B : 0xA65343) : model.theme.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    SmallActionButton(title: L("保存嵌入设置"), prominent: true) {
                        saveEmbeddingSettings()
                    }
                }
            }
        }
    }

    private func presetCard(_ preset: EmbeddingPreset) -> some View {
        let installed = model.ollamaModels.contains { $0.name == preset.name || $0.name == preset.name + ":latest" }
        let active = embedModel == preset.name && embedKind == .ollama
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(preset.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(model.theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(preset.language)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(model.theme.accent.opacity(0.11)))
                        .fixedSize()
                }
                Text("\(preset.size) · \(preset.note)")
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                Text(active ? L("状态：已启用为嵌入") : (installed ? L("状态：已下载，未启用") : L("状态：未安装")))
                    .font(.system(size: 9.5))
                    .foregroundColor(active ? model.theme.aiSuccess : model.theme.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if installed {
                SmallActionButton(title: active ? L("已选为嵌入") : L("设为嵌入"), disabled: active) {
                    applyOllamaEmbedding(preset.name)
                }
            } else {
                SmallActionButton(title: L("下载"), disabled: pullingDisabled) {
                    Task { await model.pullOllamaModel(preset.name) }
                }
                .help(model.ollamaState == .available ? LF("通过 Ollama 下载 %@（需先启动 Ollama）", preset.name) : L("需要先启动 Ollama 才能下载"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(active ? model.theme.accent.opacity(0.5) : model.theme.hairline, lineWidth: 1))
    }

    private var pullProgressView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let fraction = model.pullProgressFraction {
                ProgressView(value: min(max(fraction, 0), 1))
                    .tint(model.theme.accent)
            } else if model.pullingModel != nil {
                ProgressView()
                    .controlSize(.small)
            }
            Text(model.pullProgressText)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Index

    private var indexSection: some View {
        SettingsSection(title: L("资料索引"), subtitle: L("索引只是派生数据，可随时重建；正文与资料始终以本地文件为准。")) {
            VStack(alignment: .leading, spacing: 8) {
                if let stats = model.indexStats {
                    HStack(spacing: 8) {
                        statItem("资料", "\(stats.noteCount)")
                        statItem(L("文本块"), "\(stats.chunkCount)")
                        statItem(L("嵌入模型"), stats.embedModel ?? "fts-only")
                        statItem(L("当前嵌入"), model.embedderSignature)
                    }
                }
                if model.indexModelMismatch {
                    hintRow(L("当前嵌入模型与索引使用的模型不一致，建议重建索引。"), warning: true)
                }
                if model.indexing {
                    ProgressView(value: model.indexProgress ?? 0)
                        .tint(model.theme.accent)
                    Text(model.indexMessage)
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                } else if !model.indexMessage.isEmpty {
                    Text(model.indexMessage)
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                }
                if let error = model.lastIndexError {
                    hintRow(error, warning: true)
                }
                HStack(spacing: 4) {
                    Spacer()
                    SmallActionButton(title: model.indexing ? L("正在重建…") : L("重建索引"), prominent: true, disabled: model.indexing) {
                        Task { await model.rebuildIndex() }
                    }
                }
            }
        }
    }

    private func statItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(model.theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minWidth: 72, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground.opacity(0.7)))
    }

    // MARK: - Library

    private var librarySection: some View {
        SettingsSection(title: L("文库位置"), subtitle: L("项目、资料、索引与设置都保存在这里。")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.libraryRoot.path)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
                HStack(spacing: 4) {
                    SmallActionButton(title: L("更改位置…")) {
                        chooseLibraryRoot()
                    }
                    SmallActionButton(title: L("恢复默认位置")) {
                        let root = LibraryLayout.defaultRoot()
                        if root != model.libraryRoot {
                            model.setLibraryRoot(root)
                        }
                    }
                    Spacer()
                    Text(L("更改后会打开新位置里的第一个项目"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                }
            }
        }
    }

    private var projectionSection: some View {
        SettingsSection(title: L("Markdown 投影"),
                        subtitle: L("把工程包内的小节与资料自动镜像为普通 .md 文件，便于 Git 版本控制、外部阅读与格式兜底。正文真源仍是 .qwdoc.json，投影单向输出、绝不反向覆盖。")) {
            VStack(alignment: .leading, spacing: 10) {
                toggleRow(L("自动维护 Markdown 投影"),
                          subtitle: L("保存正文、调整大纲或资料后自动增量更新；内容未变的文件不会重写。"),
                          isOn: projectionBinding(\.enabled))
                toggleRow(L("同时投影资料区"),
                          subtitle: L("资料按资料库与文件夹输出为 .md。"),
                          isOn: projectionBinding(\.includeResearch))
                toggleRow(L("每份文件开头加一级标题"),
                          isOn: projectionBinding(\.includeTitle))
                Divider()
                Text(L("当前投影位置"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                Text(model.projectionRootPath())
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
                HStack(spacing: 6) {
                    SmallActionButton(title: L("选择外部目录…")) {
                        chooseProjectionDirectory()
                    }
                    SmallActionButton(title: L("放回工程包内")) {
                        var p = model.settings.projection
                        p.externalDirectory = nil
                        model.updateProjectionSettings(p)
                    }
                    SmallActionButton(title: L("立即同步")) {
                        model.syncProjectionNow(showFeedback: true)
                    }
                    Spacer()
                }
                Text(L("指向 Git 仓库或 iCloud Drive 目录，即可获得版本历史、多机同步与外部备份；Quill 只管理其中「Quill投影」子目录，不会动你自己的文件。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func projectionBinding<T>(_ keyPath: WritableKeyPath<ProjectionSettings, T>) -> Binding<T> {
        Binding(
            get: { model.settings.projection[keyPath: keyPath] },
            set: { newValue in
                var p = model.settings.projection
                p[keyPath: keyPath] = newValue
                model.updateProjectionSettings(p)
            }
        )
    }

    // MARK: - Helpers

    private func settingBinding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in
                var s = model.settings
                s[keyPath: keyPath] = newValue
                model.applySettings(s)
            }
        )
    }

    private func fieldRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundColor(model.theme.text)
                .frame(width: 72, alignment: .leading)
            content()
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, display: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundColor(model.theme.text)
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .frame(width: 220)
                .tint(model.theme.accent)
            Text(display)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .frame(width: 60, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func toggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(model.theme.accent)
        }
    }

    private func hintRow(_ text: String, warning: Bool) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 11))
                .padding(.top, 1.5)
            Text(text)
                .font(.system(size: 11.5))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(warning ? Color(hex: model.theme.isDark ? 0xE39A8B : 0xA65343) : model.theme.secondaryText)
    }

    private func loadModelFieldsIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        let s = model.settings
        embedKind = s.embedding.kind
        embedBaseURL = s.embedding.baseURL.isEmpty ? s.embedding.kind.defaultBaseURL : s.embedding.baseURL
        embedModel = s.embedding.model
        embedKey = KeychainStore.read(account: KeychainStore.embeddingKeyAccount)
    }

    private func saveEmbeddingSettings() {
        let trimmedEmbedBase = embedBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let embedding = EmbeddingConfig(kind: embedKind,
                                        baseURL: trimmedEmbedBase.isEmpty ? embedKind.defaultBaseURL : trimmedEmbedBase,
                                        model: embedModel.trimmingCharacters(in: .whitespacesAndNewlines))
        model.applyModelSettings(chat: model.activeChatConfig,
                                 chatKey: model.activeChatKey,
                                 embedding: embedding,
                                 embeddingKey: embedKey.trimmingCharacters(in: .whitespacesAndNewlines))
        embedBaseURL = embedding.baseURL
        embedModel = embedding.model
    }

    private func applyOllamaChat(_ name: String) {
        if let existing = model.settings.chatProfiles.first(where: { $0.kind == .ollama && $0.model == name }) {
            model.selectChatProfile(id: existing.id)
            loadProfileIntoEditor(existing)
        } else if let active = model.settings.activeChatProfile, active.kind == .ollama {
            model.updateChatProfile(id: active.id,
                                    name: active.name,
                                    presetID: ChatPreset.ollamaID,
                                    kind: .ollama,
                                    baseURL: ChatProviderKind.ollama.defaultBaseURL,
                                    model: name)
            if let updated = model.settings.chatProfiles.first(where: { $0.id == active.id }) {
                loadProfileIntoEditor(updated)
            }
            model.modelSettingsMessage = LF("已将 Ollama「%@」设为当前写作模型", name)
        } else {
            let id = model.addChatProfile(presetID: ChatPreset.ollamaID, model: name)
            if let created = model.settings.chatProfiles.first(where: { $0.id == id }) {
                loadProfileIntoEditor(created)
            }
            model.modelSettingsMessage = LF("已将 Ollama「%@」设为当前写作模型", name)
        }
    }

    private func applyOllamaEmbedding(_ name: String) {
        embedKind = .ollama
        embedBaseURL = EmbeddingProviderKind.ollama.defaultBaseURL
        embedModel = name
        saveEmbeddingSettings()
    }

    private func chooseLibraryRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("选择")
        panel.message = L("选择一个文件夹作为 Quill 文库的位置")
        panel.directoryURL = model.libraryRoot.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            model.setLibraryRoot(url)
        }
    }

    private func chooseProjectionDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("选择")
        panel.message = L("选择一个外部文件夹存放 Markdown 投影（例如 Git 仓库或 iCloud Drive 目录）")
        if let current = model.settings.projection.externalDirectory {
            panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url {
            var p = model.settings.projection
            p.externalDirectory = url.path
            p.enabled = true
            model.updateProjectionSettings(p)
            model.syncProjectionNow(showFeedback: true)
        }
    }
}

struct SettingsSection<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(model.theme.editorBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(model.theme.hairline, lineWidth: 1))
    }
}
