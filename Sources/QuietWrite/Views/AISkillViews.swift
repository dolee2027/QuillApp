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
import QuietWriteCore

// MARK: - Plus menu

/// AI 输入栏左下角 + 菜单：第一层是「@ 添加上下文」与「技能」；技能页带搜索框、新建与导入入口。
struct AIPlusMenuView: View {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    var onRefocus: () -> Void
    var onNewSkill: () -> Void

    private enum Page {
        case root
        case context
        case skills
    }

    @State private var page: Page = .root
    @State private var skillQuery = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch page {
            case .root:
                rootPage
            case .context:
                contextPage
            case .skills:
                skillsPage
            }
        }
        .padding(6)
        .frame(width: 268)
        .background(RoundedRectangle(cornerRadius: 12).fill(model.theme.composerFill))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.theme.composerStroke, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.38 : 0.14), radius: 12, y: 4)
    }

    // MARK: Root

    private var rootPage: some View {
        VStack(spacing: 2) {
            AIPlusMenuRow(symbol: "at",
                          title: "@ 添加上下文",
                          showsChevron: true) {
                page = .context
            }
            AIPlusMenuRow(symbol: "wand.and.stars",
                          title: L("技能"),
                          showsChevron: true) {
                page = .skills
                DispatchQueue.main.async { searchFocused = true }
            }
        }
    }

    // MARK: Context

    private var contextPage: some View {
        VStack(alignment: .leading, spacing: 2) {
            pageHeader(L("@ 添加上下文")) {
                page = .root
            }
            let ed = model.activeEditor
            let hasEditor = ed.textView != nil
            let hasSelection = hasEditor && ed.selectionLength > 0
            AIPlusMenuRow(symbol: "text.cursor",
                          title: hasSelection ? LF("当前选区（%d 字）", ed.selectionLength) : L("当前选区（未选中，使用当前段落）"),
                          enabled: hasEditor) {
                model.addSelectionContext()
                finish()
            }
            if hasSelection {
                AIPlusMenuRow(symbol: "text.alignleft", title: L("当前段落")) {
                    model.addCurrentParagraphContext()
                    finish()
                }
            }
            AIPlusMenuRow(symbol: "doc.text", title: sectionContextTitle, enabled: hasEditor) {
                model.addCurrentSectionContext()
                finish()
            }
            Divider().padding(.vertical, 3)
            AIPlusMenuRow(symbol: "paperclip", title: L("添加文件或图片…")) {
                finish()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    model.importFilesFromComposer()
                }
            }
            AIPlusMenuRow(symbol: "doc.on.clipboard", title: L("从剪贴板添加")) {
                model.addClipboardContext()
                finish()
            }
        }
    }

    private var sectionContextTitle: String {
        if model.isNoteWorkspace {
            if let note = model.noteDraft {
                return LF("当前资料 · %@", note.displayTitle)
            }
            return L("当前资料")
        }
        return model.currentSectionTitle.isEmpty ? L("当前小节") : LF("当前小节 · %@", model.currentSectionTitle)
    }

    // MARK: Skills

    private var filteredSkills: [AISkill] {
        let query = skillQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return model.allSkills }
        return model.allSkills.filter { skill in
            skill.displayName.lowercased().contains(query)
                || skill.displaySummary.lowercased().contains(query)
        }
    }

    private var skillsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader(L("技能")) {
                skillQuery = ""
                page = .root
            }
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                TextField("", text: $skillQuery, prompt: Text(L("搜索技能…")))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
                    .focused($searchFocused)
                if !skillQuery.isEmpty {
                    Button {
                        skillQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))
            .padding(.horizontal, 2)
            .padding(.bottom, 6)

            let skills = filteredSkills
            ScrollView {
                VStack(spacing: 2) {
                    if skills.isEmpty {
                        Text(L("没有匹配的技能"))
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else {
                        ForEach(skills) { skill in
                            AIPlusSkillRow(skill: skill, isActive: model.activeSkillID == skill.id) {
                                model.setActiveSkill(id: skill.id)
                                finish()
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxHeight: 224)

            Divider().padding(.vertical, 4)
            AIPlusMenuRow(symbol: "plus.circle", title: L("新建技能…")) {
                isPresented = false
                onNewSkill()
            }
            AIPlusMenuRow(symbol: "square.and.arrow.down", title: L("导入外部技能…")) {
                finish()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    model.importSkillFileFromPanel()
                    onRefocus()
                }
            }
            AIPlusMenuRow(symbol: "slider.horizontal.3", title: L("管理技能…")) {
                isPresented = false
                model.openSettings(page: .skills)
            }
        }
    }

    private func pageHeader(_ title: String, back: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("返回"))
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(model.theme.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }

    private func finish() {
        isPresented = false
        onRefocus()
    }
}

private struct AIPlusMenuRow: View {
    @EnvironmentObject var model: AppModel
    let symbol: String
    let title: String
    var showsChevron: Bool = false
    var enabled: Bool = true
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundColor(enabled ? model.theme.accent : model.theme.secondaryText.opacity(0.5))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(enabled ? model.theme.text : model.theme.secondaryText.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(model.theme.secondaryText.opacity(0.8))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering && enabled ? model.theme.selection.opacity(0.55) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
    }
}

private struct AIPlusSkillRow: View {
    @EnvironmentObject var model: AppModel
    let skill: AISkill
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: skill.symbolName)
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.accent)
                    .frame(width: 16)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(skill.displayName)
                            .font(.system(size: 12, weight: isActive ? .medium : .regular))
                            .foregroundColor(model.theme.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if skill.isBuiltin {
                            Text(L("内置"))
                                .font(.system(size: 9))
                                .foregroundColor(model.theme.secondaryText)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(model.theme.chipFill))
                        }
                    }
                    if !skill.displaySummary.isEmpty {
                        Text(skill.displaySummary)
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(model.theme.accent)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? model.theme.selection.opacity(0.55) : (isActive ? model.theme.selection.opacity(0.28) : Color.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - New skill sheet

struct AISkillEditorSheet: View {
    @EnvironmentObject var model: AppModel
    var onSave: (_ name: String, _ summary: String, _ instruction: String) -> Bool
    var onCancel: () -> Void

    @State private var name = ""
    @State private var summary = ""
    @State private var instruction = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("新建技能"))
                .font(.custom("STSongti-SC-Bold", size: 19))
                .foregroundColor(model.theme.text)

            VStack(alignment: .leading, spacing: 5) {
                Text(L("名称"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                TextField("", text: $name, prompt: Text(L("例如「整理读书摘录」")))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.text)
                    .qwField()
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(L("简介"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                TextField("", text: $summary, prompt: Text(L("可选 · 一句话说明这个技能的用途")))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.text)
                    .qwField()
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(L("指令"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                TextEditor(text: $instruction)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.text)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 160)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
            }

            Text(L("指令会随请求发给 AI；可以写明“只整理、不续写”等要求。"))
                .font(.system(size: 11))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button(L("取消")) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    if onSave(name, summary, instruction) {
                        onCancel()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(model.theme.windowBackground)
        .preferredColorScheme(model.theme.colorScheme)
    }
}
