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

/// 侧栏「支撑」页：作者留给作品的东西与正文引用现状。
/// 候选与约定来自 `support.json`；「已用」「待解决」由正文引用只读派生。
struct SupportPanelView: View {
    @EnvironmentObject var model: AppModel
    @State private var editingConventionID: String? = nil
    @State private var editingText: String = ""
    @State private var newConventionText: String = ""
    @State private var newConventionInSection: Bool = false

    private var used: [SupportUsedCitation] { model.supportUsedCitations }
    private var pending: [SupportPendingItem] { model.supportPendingItems }
    private var candidates: [SupportCandidate] {
        model.support.candidates.sorted { $0.createdAt > $1.createdAt }
    }
    private var conventions: [WritingConvention] { model.support.conventions }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.currentProject == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("还没有打开作品"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(model.theme.secondaryText)
                        Text(L("写作支撑随写作项目保存；打开一个项目后，这里会列出候选、已用引用、待解决项与写作约定。"))
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 8)
                } else {
                    header
                    candidatesSection
                    usedSection
                    pendingSection
                    conventionsSection
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(L("写作支撑"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(model.theme.text)
            Spacer(minLength: 4)
            Text(model.currentProject?.name ?? "")
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
        }
    }

    // MARK: - 候选

    private var candidatesSection: some View {
        section(title: L("候选"), count: candidates.count) {
            if candidates.isEmpty {
                emptyHint(L("还没有留给本节的候选。在正文选区按 ⌘U → 找积累 → ⌥↵ 留给本节。"))
            } else {
                ForEach(candidates) { candidate in
                    candidateRow(candidate)
                }
            }
        }
    }

    private func candidateRow(_ candidate: SupportCandidate) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                model.openCitation(model.citation(for: candidate))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(candidate.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 12))
                        .lineSpacing(2)
                        .foregroundColor(model.theme.text)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        Text("《\(model.supportNoteTitle(for: candidate.noteID))》")
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText)
                            .lineLimit(1)
                        if !candidate.sectionID.isEmpty {
                            Text("·").font(.system(size: 10.5)).foregroundColor(model.theme.secondaryText.opacity(0.6))
                            Text(model.supportSectionTitle(for: candidate.sectionID))
                                .font(.system(size: 10.5))
                                .foregroundColor(model.theme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(L("看原文并定位到摘录所在段落"))
            Button {
                model.removeSupportCandidate(id: candidate.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("移除候选"))
        }
        .padding(8)
        .background(cardBackground)
    }

    // MARK: - 已用

    private var usedSection: some View {
        section(title: L("已用"), count: used.count) {
            if used.isEmpty {
                emptyHint(L("正文里还没有引用资料。在选区按 ⌘U → 找积累或核出处，回车即可插入引用。"))
            } else {
                ForEach(used) { item in
                    usedRow(item)
                }
            }
        }
    }

    private func usedRow(_ item: SupportUsedCitation) -> some View {
        Button {
            model.jumpToSupportLocation(sectionID: item.sectionID, utf16Location: item.utf16Location)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(item.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(model.theme.text)
                        .lineLimit(1)
                    statusBadge(item.status)
                    Spacer(minLength: 0)
                }
                if !item.excerpt.isEmpty {
                    Text(item.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 11.5))
                        .lineSpacing(2)
                        .foregroundColor(model.theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(item.sectionTitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(cardBackground)
        }
        .buttonStyle(.plain)
        .help(L("跳到正文中的这一处引用"))
    }

    @ViewBuilder
    private func statusBadge(_ status: CitationStatus) -> some View {
        switch status {
        case .located, .pending:
            EmptyView()
        case .changed:
            badge(L("来源已改动"), color: model.theme.aiWarning)
        case .missingNote:
            badge(L("来源已缺失"), color: model.theme.aiWarning)
        case .legacy:
            badge(L("旧式引用"), color: model.theme.secondaryText)
        }
    }

    // MARK: - 待解决

    private var pendingSection: some View {
        section(title: L("待解决"), count: pending.count) {
            if pending.isEmpty {
                emptyHint(L("没有待补的出处，引用都能核对到原文。"))
            } else {
                ForEach(pending) { item in
                    pendingRow(item)
                }
            }
        }
    }

    private func pendingRow(_ item: SupportPendingItem) -> some View {
        Button {
            model.jumpToSupportLocation(sectionID: item.sectionID, utf16Location: item.utf16Location)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: item.reason == .pending ? "questionmark.circle" : "exclamationmark.triangle")
                        .font(.system(size: 10.5))
                    Text(pendingTitle(item))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundColor(item.reason == .pending ? model.theme.accent : model.theme.aiWarning)
                if !item.excerpt.isEmpty {
                    Text(item.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 11.5))
                        .lineSpacing(2)
                        .foregroundColor(model.theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(LF("%@ · 点击跳到正文", item.sectionTitle))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(cardBackground)
        }
        .buttonStyle(.plain)
        .help(L("跳到正文中的这一处"))
    }

    private func pendingTitle(_ item: SupportPendingItem) -> String {
        switch item.reason {
        case .pending:
            return L("〔待补出处〕")
        case .changed:
            return LF("摘录已改动：%@", item.label)
        case .missingNote:
            return LF("来源已缺失：%@", item.label)
        }
    }

    // MARK: - 写作约定

    private var conventionsSection: some View {
        section(title: L("写作约定"), count: conventions.count) {
            conventionComposer
            if conventions.isEmpty {
                emptyHint(L("还没有写作约定。只有你明确写下的约定会在之后的 AI 请求里一并交给模型。"))
            } else {
                ForEach(conventions) { convention in
                    conventionRow(convention)
                }
            }
        }
    }

    private var conventionComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField(L("写一条约定，例如：少用形容词，多用具体名词…"), text: $newConventionText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 0.5))
                    .onSubmit { commitNewConvention() }
                Button {
                    commitNewConvention()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 14))
                        .foregroundColor(trimmedNew.isEmpty ? model.theme.secondaryText.opacity(0.45) : model.theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(trimmedNew.isEmpty)
                .help(L("添加约定"))
            }
            HStack(spacing: 5) {
                Text(L("适用范围"))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                scopeChip(L("全书"), selected: !newConventionInSection, small: true) {
                    newConventionInSection = false
                }
                if let sectionID = model.currentWritingSectionID {
                    scopeChip(shortSectionTitle(sectionID), selected: newConventionInSection, small: true) {
                        newConventionInSection = true
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var trimmedNew: String {
        newConventionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commitNewConvention() {
        guard !trimmedNew.isEmpty else { return }
        let scope: ConventionScope
        if newConventionInSection, let sectionID = model.currentWritingSectionID {
            scope = .section(nodeID: sectionID)
        } else {
            scope = .work
        }
        if model.addConvention(text: trimmedNew, scope: scope) {
            newConventionText = ""
        }
    }

    private func shortSectionTitle(_ id: String) -> String {
        let title = model.supportSectionTitle(for: id)
        return title.count > 8 ? String(title.prefix(8)) + "…" : title
    }

    private func conventionRow(_ convention: WritingConvention) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Button {
                model.updateConvention(id: convention.id, isEnabled: !convention.isEnabled)
            } label: {
                Image(systemName: convention.isEnabled ? "circle.fill" : "circle")
                    .font(.system(size: 9.5))
                    .foregroundColor(convention.isEnabled ? model.theme.accent : model.theme.secondaryText.opacity(0.6))
                    .padding(.top, 3)
            }
            .buttonStyle(.plain)
            .help(convention.isEnabled ? L("停用这条约定") : L("启用这条约定"))

            VStack(alignment: .leading, spacing: 5) {
                if editingConventionID == convention.id {
                    TextField("", text: $editingText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.text)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(model.theme.editorBackground))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(model.theme.accent.opacity(0.5), lineWidth: 0.5))
                        .onSubmit { commitConventionEdit(convention) }
                } else {
                    Text(convention.text)
                        .font(.system(size: 12))
                        .foregroundColor(convention.isEnabled ? model.theme.text : model.theme.secondaryText.opacity(0.75))
                        .strikethrough(!convention.isEnabled, color: model.theme.secondaryText.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                        .onTapGesture(count: 2) {
                            editingConventionID = convention.id
                            editingText = convention.text
                        }
                }
                HStack(spacing: 5) {
                    scopeChip(L("全书"), selected: convention.scope == .work, small: true) {
                        model.updateConvention(id: convention.id, scope: .work)
                    }
                    if let scopeSection = convention.scope.sectionID {
                        scopeChip(shortSectionTitle(scopeSection), selected: true, small: true) {
                            if let current = model.currentWritingSectionID, current != scopeSection {
                                model.updateConvention(id: convention.id, scope: .section(nodeID: current))
                            }
                        }
                    } else if let current = model.currentWritingSectionID {
                        scopeChip(shortSectionTitle(current), selected: false, small: true) {
                            model.updateConvention(id: convention.id, scope: .section(nodeID: current))
                        }
                    }
                    Spacer(minLength: 0)
                    if editingConventionID == convention.id {
                        rowIconButton("checkmark", help: L("保存")) {
                            commitConventionEdit(convention)
                        }
                    } else {
                        rowIconButton("pencil", help: L("编辑")) {
                            editingConventionID = convention.id
                            editingText = convention.text
                        }
                    }
                    rowIconButton("trash", help: L("删除约定")) {
                        if editingConventionID == convention.id { editingConventionID = nil }
                        model.deleteConvention(id: convention.id)
                    }
                }
            }
        }
        .padding(8)
        .background(cardBackground.opacity(convention.isEnabled ? 1 : 0.6))
    }

    private func commitConventionEdit(_ convention: WritingConvention) {
        let trimmed = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            model.updateConvention(id: convention.id, text: trimmed)
        }
        editingConventionID = nil
        editingText = ""
    }

    private func rowIconButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText.opacity(0.8))
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Shared pieces

    private func section<Content: View>(title: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(model.theme.secondaryText)
                Text("\(count)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(model.theme.secondaryText.opacity(0.8))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(model.theme.fieldBackground))
                    .overlay(Capsule().stroke(model.theme.hairline, lineWidth: 0.5))
                Spacer(minLength: 0)
            }
            content()
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(model.theme.secondaryText.opacity(0.85))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 2)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(model.theme.fieldBackground.opacity(0.65))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline.opacity(0.8), lineWidth: 0.5))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.12)))
            .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 0.5))
    }

    private func scopeChip(_ text: String, selected: Bool, small: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: small ? 10 : 10.5, weight: selected ? .medium : .regular))
                .foregroundColor(selected ? model.theme.accent : model.theme.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, small ? 1.5 : 2.5)
                .background(RoundedRectangle(cornerRadius: 5).fill(selected ? model.theme.accent.opacity(0.12) : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? model.theme.accent.opacity(0.45) : model.theme.hairline.opacity(0.8), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}
