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

// MARK: - Sidebar page

/// 侧栏「引用」页：只有四个文件夹与计数，不展开长列表；点击后在主区域管理。
struct CitationSidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if model.currentProject == nil {
                    Text(L("打开一个写作项目后，这里会列出候选、已选用、待解决与规则。"))
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "scope")
                            .font(.system(size: 10))
                        Text(LF("统计范围：%@", model.citationScopeTitle(model.activeCitationScope)))
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(model.theme.secondaryText)
                    .help(L("在项目里选中小节、卷/章或多选时按所选范围统计；在资料里默认看当前资料；在引用面板的筛选栏可切换范围"))
                    Button {
                        model.openBibliographyDialog(scope: model.defaultBibliographyScope)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "text.book.closed")
                                .font(.system(size: 10.5))
                            Text(L("生成参考文献…"))
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.accent.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help(L("根据当前小节的引用生成参考文献列表"))
                    VStack(spacing: 4) {
                        ForEach(CitationCategory.allCases) { category in
                            folderRow(category)
                        }
                    }
                    if !recentCandidates.isEmpty {
                        recentCandidatesSection
                    }
                    Text(L("候选留在这里；引用到正文后才编号。点开任一文件夹，在主区域筛选、搜索与管理。"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText.opacity(0.85))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var recentCandidates: [CitationAtom] {
        model.candidateAtomsInWarehouse
    }

    private var recentCandidatesSection: some View {
        let atoms = recentCandidates
        let total = atoms.count
        let rowHeight: CGFloat = 76
        let spacing: CGFloat = 6
        let visibleRows = min(total, 3)
        let boxHeight = CGFloat(visibleRows) * rowHeight + CGFloat(max(0, visibleRows - 1)) * spacing
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("最近候选"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                Spacer(minLength: 4)
                Text(total > 3 ? LF("共 %d 条 · 可向下滚动", total) : LF("共 %d 条", total))
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText.opacity(0.8))
            }
            .padding(.horizontal, 4)
            if total > 3 {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: spacing) {
                        ForEach(atoms) { atom in
                            recentCandidateCard(atom, height: rowHeight)
                        }
                    }
                    .padding(.trailing, 3)
                }
                .frame(height: boxHeight)
            } else {
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(atoms) { atom in
                        recentCandidateCard(atom, height: rowHeight)
                    }
                }
            }
        }
    }

    private func recentCandidateCard(_ atom: CitationAtom, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(atom.excerpt)
                .font(.custom("STSongti-SC-Regular", size: 11.5))
                .foregroundColor(model.theme.text.opacity(0.94))
                .lineSpacing(2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(model.citationTitle(for: atom.noteID))
                    .font(.system(size: 9.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    model.insertCandidateAtCurrentPosition(atom)
                } label: {
                    Text(L("用于正文"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(model.theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(L("把这条候选的「原句[n]」插入到当前正文或资料的光标处，不切换小节"))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.38)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(model.theme.hairline.opacity(0.7), lineWidth: 1))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(L("引用"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(model.theme.text)
            Spacer(minLength: 4)
            Text(model.currentProject?.name ?? "")
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
        }
    }

    private func folderRow(_ category: CitationCategory) -> some View {
        let counts = model.citationFolderCounts
        let selected = model.citationPanelCategory == category
        return Button {
            model.openCitationPanel(category)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: category.symbol)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundColor(selected ? model.theme.accent : model.theme.secondaryText)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.title)
                        .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                        .foregroundColor(model.theme.text)
                    Text(category.blurb)
                        .font(.system(size: 10))
                        .foregroundColor(model.theme.secondaryText.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                let count = counts.count(for: category)
                Text("\(count)")
                    .font(.system(size: 10.5, weight: count > 0 ? .medium : .regular, design: .rounded))
                    .foregroundColor(count > 0 ? model.theme.text : model.theme.secondaryText.opacity(0.6))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(count > 0 ? model.theme.fieldBackground.opacity(0.9) : Color.clear))
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText.opacity(0.6))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? model.theme.editorBackground : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(selected ? model.theme.hairline : Color.clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Sidebar bottom toggle

/// 左侧栏最下方的「引用」开关：控制显示/隐藏引用栏（侧栏「引用」页签与面板），与设置里的开关同源。
struct CitationSidebarToggleBar: View {
    @EnvironmentObject var model: AppModel
    @State private var hovering = false

    private var isOn: Bool { model.settings.enableCitation }

    var body: some View {
        VStack(spacing: 0) {
            HLine()
            HStack(spacing: 6) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundColor(isOn ? model.theme.accent : model.theme.secondaryText)
                Text(L("引用"))
                    .font(.system(size: 11.5, weight: isOn ? .medium : .regular))
                    .foregroundColor(isOn ? model.theme.text : model.theme.secondaryText)
                Spacer(minLength: 6)
                Button {
                    model.toggleCitationSidebar()
                } label: {
                    ZStack(alignment: isOn ? .trailing : .leading) {
                        Capsule()
                            .fill(isOn ? model.theme.accent : model.theme.fieldBackground)
                            .overlay(Capsule().stroke(isOn ? Color.clear : model.theme.hairline, lineWidth: 0.8))
                            .frame(width: 28, height: 15)
                        Circle()
                            .fill(isOn ? Color.white : model.theme.secondaryText.opacity(0.75))
                            .frame(width: 11, height: 11)
                            .padding(2)
                    }
                    .frame(width: 34, height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOn ? L("隐藏引用栏（已有编号仍显示，可点击核对）") : L("显示引用栏"))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(model.theme.sidebarBackground)
            .onHover { hovering = $0 }
        }
    }
}

// MARK: - Main-area management panel

/// 主区域引用管理面板：按类别、范围、关键词筛选的虚拟化列表。
struct CitationPanelView: View {
    @EnvironmentObject var model: AppModel
    let category: CitationCategory

    @State private var newConventionText = ""
    @State private var newConventionInSection = false

    private var counts: CitationFolderCounts { model.citationFolderCounts }
    private var needle: String { model.citationPanelQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var scope: CitationScope {
        get { model.citationPanelScope }
        nonmutating set { model.citationPanelScope = newValue }
    }
    private var searchText: Binding<String> {
        Binding(get: { model.citationPanelQuery }, set: { model.citationPanelQuery = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            HLine()
            categoryTabs
                .padding(.horizontal, 26)
                .padding(.top, 14)
            if category == .rules {
                rulesContent
            } else {
                filterBar
                    .padding(.horizontal, 26)
                    .padding(.top, 12)
                listContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(model.theme.editorBackground)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                model.closeCitationPanel()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text(L("返回正文"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(model.theme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .help(L("回到原来的正文或资料"))

            VStack(alignment: .leading, spacing: 1) {
                Text(LF("引用 · %@", category.title))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(model.theme.text)
                Text(category.blurb)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            if category != .rules {
                Button {
                    model.openBibliographyDialog(scope: model.defaultBibliographyScope)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.book.closed")
                            .font(.system(size: 10.5))
                        Text(L("生成参考文献…"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.11)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(model.theme.sidebarBackground.opacity(0.55))
    }

    private var categoryTabs: some View {
        HStack(spacing: 6) {
            ForEach(CitationCategory.allCases) { item in
                let selected = item == category
                Button {
                    model.selectCitationPanelCategory(item)
                } label: {
                    HStack(spacing: 4) {
                        Text(item.title)
                            .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                        Text("\(counts.count(for: item))")
                            .font(.system(size: 10, design: .rounded))
                            .foregroundColor(model.theme.secondaryText)
                    }
                    .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? model.theme.fieldBackground.opacity(0.9) : Color.clear))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Filters

    private var availableScopes: [CitationScopeChoice] {
        model.citationScopeChoices
    }

    private var activeScope: CitationScope {
        model.activeCitationScope
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(availableScopes) { choice in
                    let selected = choice.scope == activeScope
                    Button {
                        scope = choice.scope
                    } label: {
                        Text(choice.title)
                            .font(.system(size: 11, weight: selected ? .medium : .regular))
                            .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(selected ? model.theme.editorBackground : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.65)))

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                TextField(L("搜索片段、来源或小节…"), text: searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.text)
                if !model.citationPanelQuery.isEmpty {
                    Button { model.citationPanelQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: 280)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(model.theme.hairline.opacity(0.7), lineWidth: 1))
            Spacer(minLength: 0)
        }
    }

    // MARK: Lists

    @ViewBuilder
    private var listContent: some View {
        let scopeIDs = model.citationScopeSectionIDs(activeScope)
        if let scopeIDs, scopeIDs.isEmpty {
            panelEmptyState(title: L("当前范围还没有正文"),
                            subtitle: L("切到「全项目」，或先在正文里写下一节。"))
        } else {
            switch category {
            case .candidates:
                let atoms = model.filteredCandidateAtoms(scope: activeScope, query: needle)
                if atoms.isEmpty {
                    panelEmptyState(title: needle.isEmpty ? L("这个范围里还没有候选") : L("没有匹配的候选"),
                                    subtitle: needle.isEmpty ? L("做「相关查询」或在资料里选中文字「留作候选」，它们会出现在这里；回到正文在光标处点「用于正文」即可插入引文与编号。") : L("换个关键词或范围试试。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(atoms) { atom in
                                CandidateRow(atom: atom)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 14)
                    }
                }
            case .used:
                let items = model.filteredUsedCitations(scope: activeScope, query: needle)
                if items.isEmpty {
                    panelEmptyState(title: needle.isEmpty ? L("这个范围里还没有引用") : L("没有匹配的引用"),
                                    subtitle: needle.isEmpty ? L("选中正文或资料里的句子、数字，右键「添加出处…」或输入 /引用，编号 [1] 就会落在句末。") : L("换个关键词或范围试试。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(items) { item in
                                UsedCitationRow(item: item)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 14)
                    }
                }
            case .pending:
                let items = model.filteredPendingItems(scope: activeScope, query: needle)
                if items.isEmpty {
                    panelEmptyState(title: L("没有待解决的引用"),
                                    subtitle: L("待补出处、来源已改动或缺失的引用会出现在这里。"))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(items) { item in
                                PendingCitationRow(item: item)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 14)
                    }
                }
            case .rules:
                EmptyView()
            }
        }
    }

    private func panelEmptyState(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.custom("STSongti-SC-Bold", size: 15))
                .foregroundColor(model.theme.text)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(model.theme.fieldBackground.opacity(0.35)))
        .padding(.horizontal, 26)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Rules

    private var rulesContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                rulesSection
                conventionsSection
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("规则"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(model.theme.text)
                    Text(L("整库通用，随每次 AI 请求一起生效；可以用 Markdown 风格的文字自由书写。"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Menu {
                    ForEach(RulePreset.all) { preset in
                        Button {
                            model.insertRulePreset(preset)
                        } label: {
                            Text("\(preset.title) · \(preset.summary)")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.rectangle.on.rectangle")
                            .font(.system(size: 10))
                        Text(L("插入预设"))
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .semibold))
                    }
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.11)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("把预设段落插入到规则末尾，插入后可以继续自由修改"))
            }
            ZStack(alignment: .topLeading) {
                if model.citations.rulesText.isEmpty {
                    Text(L("例如：\n## 引用\n- 只引用真正读过的资料，不编造作者、出版社、年份、页码。\n\n也可以点右上角「插入预设」开始。"))
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .foregroundColor(model.theme.secondaryText.opacity(0.72))
                        .lineSpacing(3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { model.citations.rulesText },
                                         set: { model.updateCitationRulesText($0) }))
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .foregroundColor(model.theme.text)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .frame(minHeight: 220)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.theme.fieldBackground.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
            Text(L("规则是自由文本，会原样交给 AI；只对某一节生效的要求，请在下方「分节写作约定」里添加。"))
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var conventionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("分节写作约定"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(model.theme.text)
            Text(L("只对某一节或全书生效的写法，按条目管理，随请求交给 AI 优先遵守。"))
                .font(.system(size: 11))
                .foregroundColor(model.theme.secondaryText)
            if model.support.conventions.isEmpty {
                Text(L("还没有写作约定。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.8))
                    .padding(.vertical, 4)
            } else {
                ForEach(model.support.conventions) { convention in
                    HStack(alignment: .top, spacing: 8) {
                        Toggle("", isOn: Binding(get: { convention.isEnabled }, set: { value in
                            model.updateConvention(id: convention.id, isEnabled: value)
                        }))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .tint(model.theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(convention.text)
                                .font(.system(size: 12))
                                .foregroundColor(convention.isEnabled ? model.theme.text : model.theme.secondaryText)
                                .strikethrough(!convention.isEnabled, color: model.theme.secondaryText.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(conventionScopeLabel(convention.scope))
                                .font(.system(size: 10))
                                .foregroundColor(model.theme.secondaryText.opacity(0.85))
                        }
                        Spacer(minLength: 8)
                        Button {
                            model.deleteConvention(id: convention.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundColor(model.theme.secondaryText)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help(L("删除约定"))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.4)))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField(L("新增一条写作约定…"), text: $newConventionText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.text)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.55)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
                        .onSubmit { addConvention() }
                    Button(L("添加")) { addConvention() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(newConventionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? model.theme.secondaryText.opacity(0.5) : model.theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.accent.opacity(0.10)))
                        .disabled(newConventionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Toggle(L("只用于当前小节"), isOn: $newConventionInSection)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .disabled(model.currentWritingSectionID == nil)
            }
        }
    }

    private func conventionScopeLabel(_ scope: ConventionScope) -> String {
        switch scope {
        case .work: return L("全书")
        case .section(let nodeID): return LF("仅「%@」", model.supportSectionTitle(for: nodeID))
        }
    }

    private func addConvention() {
        let scope: ConventionScope
        if newConventionInSection, let sid = model.currentWritingSectionID {
            scope = .section(nodeID: sid)
        } else {
            scope = .work
        }
        guard model.addConvention(text: newConventionText, scope: scope) else { return }
        newConventionText = ""
    }
}

// MARK: - Rows

private struct CandidateRow: View {
    @EnvironmentObject var model: AppModel
    let atom: CitationAtom
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.citationTitle(for: atom.noteID))
                        .font(.custom("STSongti-SC-Bold", size: 12.5))
                        .foregroundColor(model.theme.text)
                        .lineLimit(1)
                    if let sid = atom.sectionID, !sid.isEmpty {
                        Text(model.supportSectionTitle(for: sid))
                            .font(.system(size: 10))
                            .foregroundColor(model.theme.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(model.theme.fieldBackground.opacity(0.8)))
                            .lineLimit(1)
                    }
                }
                Text(atom.excerpt)
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .foregroundColor(model.theme.text.opacity(0.92))
                    .lineSpacing(2.5)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Button {
                    model.useCandidateAtom(atom)
                } label: {
                    Text(L("用于正文"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.11)))
                }
                .buttonStyle(.plain)
                .help(L("回到正文，在当前选区末尾或光标处插入原句与编号"))
                Button {
                    model.removeCandidateAtom(atom)
                } label: {
                    Text(L("移除"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? model.theme.fieldBackground.opacity(0.6) : Color.clear))
                }
                .buttonStyle(.plain)
                .help(L("从候选里移除"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
        .onHover { hovering = $0 }
    }
}

private struct UsedCitationRow: View {
    @EnvironmentObject var model: AppModel
    let item: SupportUsedCitation

    private var statusHint: String? {
        switch item.status {
        case .changed: return L("来源已改动，仍保留采用时的摘录")
        case .missingNote: return L("来源已缺失，仍保留采用时的摘录")
        default: return nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(model.citationDisplayLabel(for: item))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(model.theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(model.theme.accent.opacity(0.12)))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.supportNoteTitle(for: item.citation.noteID))
                        .font(.custom("STSongti-SC-Bold", size: 12.5))
                        .foregroundColor(model.theme.text)
                        .lineLimit(1)
                    Text(item.isFromNote ? LF("资料 · %@", item.sectionTitle) : item.sectionTitle)
                        .font(.system(size: 10))
                        .foregroundColor(model.theme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(model.theme.fieldBackground.opacity(0.8)))
                        .lineLimit(1)
                    if item.status == .legacy {
                        Text(L("未编号"))
                            .font(.system(size: 10))
                            .foregroundColor(model.theme.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(model.theme.fieldBackground.opacity(0.8)))
                            .help(L("早期按整篇资料添加的引用，没有具体摘录，所以不参与 [n] 编号；在正文中删除它，再用右键「添加出处…」重新选取句段即可改为编号引用。"))
                    }
                }
                if !item.excerpt.isEmpty {
                    Text(item.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .foregroundColor(model.theme.text.opacity(0.9))
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let hint = statusHint {
                    Text(hint)
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.aiWarning)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                AITextActionButton(title: L("定位到正文")) {
                    model.locateUsedCitation(item)
                }
                AITextActionButton(title: L("看原文"), disabled: item.citation.noteID.isEmpty) {
                    model.openUsedCitationSource(item)
                }
            }
            .padding(.top, 1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
    }
}

private struct PendingCitationRow: View {
    @EnvironmentObject var model: AppModel
    let item: SupportPendingItem

    private var reasonTitle: String {
        switch item.reason {
        case .pending: return L("待补出处")
        case .changed: return L("来源已改动")
        case .missingNote: return L("来源缺失")
        }
    }

    private var reasonColor: Color {
        switch item.reason {
        case .pending: return model.theme.aiWarning
        case .changed: return model.theme.aiWarning
        case .missingNote: return model.theme.recording
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.reason == .pending ? "questionmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundColor(reasonColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(reasonTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(reasonColor)
                    Text(item.isFromNote ? LF("资料 · %@", item.sectionTitle) : item.sectionTitle)
                        .font(.system(size: 10))
                        .foregroundColor(model.theme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(model.theme.fieldBackground.opacity(0.8)))
                        .lineLimit(1)
                    if !item.citation.noteID.isEmpty {
                        Text(model.supportNoteTitle(for: item.citation.noteID))
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                Text(item.excerpt.isEmpty ? item.label : item.excerpt)
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .foregroundColor(model.theme.text.opacity(0.92))
                    .lineSpacing(2.5)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                if item.reason == .pending {
                    AITextActionButton(title: L("补上出处")) {
                        model.resolvePendingItem(item)
                    }
                }
                AITextActionButton(title: L("定位到正文")) {
                    model.locatePendingCitation(item)
                }
                if !item.citation.noteID.isEmpty {
                    AITextActionButton(title: L("看原文")) {
                        model.openCitation(item.citation)
                    }
                }
            }
            .padding(.top, 1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
    }
}
