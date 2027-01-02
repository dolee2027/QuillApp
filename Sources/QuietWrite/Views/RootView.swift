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

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            model.theme.windowBackground.ignoresSafeArea()
            if model.showWelcome && model.currentProject == nil {
                WelcomeView()
            } else {
                MainWorkspaceView()
            }
        }
        .preferredColorScheme(model.theme.colorScheme)
        .sheet(isPresented: Binding(get: { model.settingsVisible }, set: { model.settingsVisible = $0 })) {
            SettingsView().environmentObject(model)
        }
        .sheet(item: $model.imageEditorRef) { ref in
            ImageEditorSheet(ref: ref).environmentObject(model)
        }
        .sheet(isPresented: $model.trashPanelVisible) {
            TrashPanelView().environmentObject(model)
        }
        .sheet(isPresented: $model.snapshotPanelVisible) {
            SnapshotPanelView().environmentObject(model)
        }
        .sheet(isPresented: $model.newWorkSheetVisible) {
            NewWorkView().environmentObject(model)
        }
        .sheet(isPresented: $model.importResearchSheetVisible) {
            ImportResearchView().environmentObject(model)
        }
        .sheet(item: $model.citationPickerRequest) { request in
            CitationPickerView(request: request).environmentObject(model)
        }
        .sheet(item: $model.bibliographyRequest) { request in
            BibliographyDialog(request: request).environmentObject(model)
        }
        .sheet(isPresented: $model.externalCitationSheetVisible) {
            ExternalCitationSheet().environmentObject(model)
        }
        .sheet(item: $model.externalCitationDetail) { detail in
            ExternalCitationDetailView(detail: detail).environmentObject(model)
        }
        .overlay(alignment: .topLeading) {
            if let tip = model.hoverTip {
                Text(tip.text)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: 0xF7F4EE))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x2A2825).opacity(0.95)))
                    .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                    .fixedSize()
                    .position(x: tip.x, y: tip.y)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.statusToast {
                StatusToastView(toast: toast)
                    .padding(.horizontal, 24)
                    .padding(.bottom, model.isFocusMode ? 96 : 22)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.statusToast)
        .background(WindowAccessor { window in model.configure(window: window) })
        .task { await model.start() }
    }
}

/// 轻量状态提示：成功短时淡出，错误常驻并带关闭按钮。
struct StatusToastView: View {
    @EnvironmentObject var model: AppModel
    let toast: StatusToast

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(toast.isError ? Color(hex: model.theme.isDark ? 0xE39A8B : 0x9C4B3E) : model.theme.accent)
                .padding(.top, 1)
            Text(toast.text)
                .font(.system(size: 12))
                .foregroundColor(model.theme.text)
                .lineLimit(6)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if toast.isError {
                Button { model.dismissStatusToast() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .qwTooltip(L("关闭提示"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 560, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(model.theme.floatingBackground.opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(model.theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.35 : 0.12), radius: 10, y: 3)
    }
}

/// 顶部状态胶囊：常态显示保存状态、字数与历史快照数，点击展开常用入口与进度。
struct StatusIslandView: View {
    @EnvironmentObject var model: AppModel
    @State private var expanded = false

    private var saveInfo: (text: String, color: Color) {
        if model.noteDraftDirty || model.statusText == L("正在保存…") {
            return (L("正在保存…"), model.theme.accent)
        }
        if model.statusText.hasPrefix(L("保存失败")) || model.statusText.hasPrefix(L("已保存（快照失败")) {
            return (L("保存异常"), model.theme.aiWarning)
        }
        return (L("已自动保存"), model.theme.aiSuccess)
    }

    private var busyText: String? {
        if model.isStreamingAI { return L("AI 生成中…") }
        if model.indexing { return L("正在重建索引…") }
        if model.relatedQueryLoading { return L("正在检索资料…") }
        return nil
    }

    private var historyCount: Int { model.snapshots.count }
    private var wordCount: Int { model.activeEditor.wordCount }

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() }
        } label: {
            HStack(spacing: 5) {
                if let busyText {
                    ProgressView()
                        .controlSize(.small)
                    Text(busyText)
                } else {
                    Circle()
                        .fill(saveInfo.color)
                        .frame(width: 6, height: 6)
                    Text(saveInfo.text)
                    Text("·").foregroundColor(model.theme.secondaryText.opacity(0.55))
                    Text(LF("%d 字", wordCount))
                    if !model.isNoteWorkspace {
                        Text("·").foregroundColor(model.theme.secondaryText.opacity(0.55))
                        Text(LF("历史 %d", historyCount))
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .medium))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .font(.system(size: 11))
            .foregroundColor(model.theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(model.theme.floatingBackground.opacity(0.96)))
            .overlay(Capsule().stroke(model.theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .qwTooltip(L("状态与快捷入口"))
        .overlay(alignment: .topTrailing) {
            if expanded {
                islandPanel
                    .offset(y: 32)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topTrailing)))
            }
        }
        .onKeyPress(.escape) {
            if expanded {
                withAnimation(.easeOut(duration: 0.16)) { expanded = false }
                return .handled
            }
            return .ignored
        }
        .zIndex(expanded ? 5 : 0)
    }

    private var islandPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle()
                    .fill(saveInfo.color)
                    .frame(width: 7, height: 7)
                Text(saveInfo.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer()
                Text(LF("%d 字", wordCount))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { expanded = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .qwTooltip(L("关闭状态面板"))
            }

            if !model.isNoteWorkspace,
               let target = model.selectedNodeID.flatMap({ model.node(id: $0)?.wordTarget }), target > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(LF("本节目标 %d 字", target))
                        Spacer()
                        Text(LF("%d%%", min(100, Int(Double(wordCount) * 100 / Double(target)))))
                    }
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(model.theme.progressTrack)
                            Capsule()
                                .fill(model.theme.accent)
                                .frame(width: g.size.width * min(1, Double(wordCount) / Double(target)))
                        }
                    }
                    .frame(height: 4)
                }
            }

            Divider()

            VStack(spacing: 2) {
                islandAction(
                    system: "clock.arrow.circlepath",
                    title: L("历史快照"),
                    detail: LF("%d 份", historyCount)
                ) { model.openSnapshotPanel() }

                if model.settings.enableCitation {
                    islandAction(
                        system: "quote.bubble",
                        title: L("引用面板"),
                        detail: LF("%d 已选用", model.citationFolderCounts.used)
                    ) { model.openCitationPanel(.used) }
                }

                if model.isStreamingAI {
                    islandAction(
                        system: "stop.circle",
                        title: L("停止生成"),
                        detail: nil,
                        tint: model.theme.aiWarning
                    ) { model.stopStreaming() }
                } else {
                    islandAction(
                        system: "text.bubble",
                        title: L("AI 协作"),
                        detail: model.aiPanelVisible ? L("收起") : L("展开")
                    ) { model.toggleAIPanel() }
                }

                islandAction(
                    system: model.isFocusMode ? "rectangle.arrowtriangle.2.inward" : "arrow.up.left.and.arrow.down.right",
                    title: model.isFocusMode ? L("退出专注") : L("专注模式"),
                    detail: nil
                ) { model.toggleFocus() }
            }
        }
        .padding(12)
        .frame(width: 252, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(model.theme.floatingBackground.opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(model.theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.4 : 0.14), radius: 12, y: 4)
    }

    private func islandAction(
        system: String,
        title: String,
        detail: String?,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) { expanded = false }
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: system)
                    .font(.system(size: 12))
                    .foregroundColor(tint ?? model.theme.accent)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundColor(tint ?? model.theme.text)
                Spacer()
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct MainWorkspaceView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let sidebarShown = !model.isFocusMode && model.sidebarVisible
            let aiShown = !model.isFocusMode && model.aiPanelVisible
            let widths = PaneMetrics.effective(
                sidebar: model.settings.sidebarWidth,
                ai: model.settings.aiPanelWidth,
                sidebarVisible: sidebarShown,
                aiVisible: aiShown,
                available: Double(geo.size.width)
            )
            VStack(spacing: 0) {
                if !model.isFocusMode && model.topBarVisible {
                    TopBar(sidebarWidth: widths.sidebar)
                        .frame(height: UIAssets.topBarHeight)
                    HLine()
                }
                HStack(spacing: 0) {
                    if sidebarShown {
                        SidebarView()
                            .frame(width: widths.sidebar)
                        ResizableDivider(side: .left, width: widths.sidebar,
                                         onResize: { value, persist in
                                            let maxW = PaneMetrics.maxSidebarWidth(available: Double(geo.size.width), ai: widths.ai)
                                            model.setSidebarWidth(PaneMetrics.clamp(value, min: PaneMetrics.minSidebarWidth, max: maxW), persist: persist)
                                         },
                                         onReset: {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                model.setSidebarWidth(PaneMetrics.defaultSidebarWidth, persist: true)
                                            }
                                         })
                    }
                    VStack(spacing: 0) {
                        if !model.isFocusMode && ((model.workspace == .writing && model.hasActiveSession) || model.isNoteWorkspace) {
                            DocumentToolbar(editor: model.activeEditor)
                                .frame(height: 38)
                            HLine()
                        }
                        CenterPane()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if aiShown {
                        ResizableDivider(side: .right, width: widths.ai,
                                         onResize: { value, persist in
                                            let maxW = PaneMetrics.maxAIWidth(available: Double(geo.size.width), sidebar: widths.sidebar)
                                            model.setAIWidth(PaneMetrics.clamp(value, min: PaneMetrics.minAIWidth, max: maxW), persist: persist)
                                         },
                                         onReset: {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                model.setAIWidth(PaneMetrics.defaultAIWidth, persist: true)
                                            }
                                         })
                        AIPanelView()
                            .frame(width: widths.ai)
                    }
                }
            }
        }
        .background(model.theme.windowBackground)
    }
}

struct TopBar: View {
    @EnvironmentObject var model: AppModel
    var sidebarWidth: CGFloat = UIAssets.sidebarWidth

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebarVisible {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 66)
                    HStack(spacing: 0) {
                        workProjectTitleBar
                        projectMenu
                            .frame(width: 34)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: sidebarWidth)
                ZStack {
                    Rectangle().fill(model.theme.hairline).frame(width: 1)
                }
                .frame(width: 8)
            }
            HStack(spacing: 8) {
                IconButton(systemName: "sidebar.left", help: L("显示 / 隐藏侧栏"), active: model.sidebarVisible) {
                    model.toggleSidebar()
                }
                if model.isNoteWorkspace {
                    Button { model.returnToWriting() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .medium))
                            Text(L("返回创作")).font(.system(size: 12))
                        }
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 6)
                        .frame(height: 26)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .qwTooltip(L("返回创作视图"))
                }

                Spacer()

                HStack(spacing: 2) {
                    modeButton("写作", mode: .writing)
                    modeButton(L("结构"), mode: .outline)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground.opacity(0.75)))

                HStack(spacing: 2) {
                    IconButton(systemName: model.settings.theme == .ink ? "moon" : "circle.lefthalf.filled", help: LF("切换主题：%@", model.settings.theme.displayName)) {
                        model.clearHoverTip()
                        model.cycleTheme()
                    }
                    IconButton(systemName: "arrow.up.left.and.arrow.down.right", help: L("专注模式（⌥⌘F）")) {
                        model.clearHoverTip()
                        model.toggleFocus()
                    }
                    .disabled(!model.canEnterFocus)
                    IconButton(systemName: "text.bubble", help: L("AI 协作"), active: model.aiPanelVisible) {
                        model.clearHoverTip()
                        model.toggleAIPanel()
                    }
                    IconButton(systemName: "gearshape", help: L("设置")) {
                        model.clearHoverTip()
                        model.topBarVisible = true
                        model.settingsVisible = true
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                WindowDragView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(model.theme.windowBackground)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.theme.windowBackground)
    }

    /// 左上角标题：`工程名/项目名`，把「工程 ⊃ 写作项目」的层级直接显示出来；无项目时只显示工程名。
    private var workProjectTitle: String {
        let work = model.currentWork?.displayName
        switch (work, model.currentProject?.name) {
        case (let work?, let project?): return "\(work)/\(project)"
        case (let work?, nil): return work
        default: return L("未选择工程")
        }
    }

    /// 当前创作项目名放在侧栏顶部，与项目根节点一致；点击可切换或新建项目。
    private var projectMenu: some View {
        Menu {
            Section(L("工程")) {
                Menu {
                    ForEach(model.worksByRecentUse) { work in
                        Button {
                            model.openWork(id: work.id)
                        } label: {
                            if work.id == model.currentWork?.id {
                                Label(work.name, systemImage: "checkmark")
                            } else {
                                Text(work.name)
                            }
                        }
                    }
                } label: {
                    Text(L("最近工程"))
                }
                .disabled(model.works.isEmpty)
                Button(L("新建工程…")) { model.newWorkSheetVisible = true }
                Button(L("打开工程…")) { model.openWorkFromPanel() }
                Button(L("重命名当前工程…")) { model.promptRenameCurrentWork() }
                    .disabled(model.currentWork == nil)
                Button(L("在 Finder 中显示工程")) { model.revealCurrentWorkInFinder() }
                    .disabled(model.currentWork == nil)
                Button(L("导入资料库…")) { model.importResearchSheetVisible = true }
                    .disabled(model.currentWork == nil)
                Button(L("关闭工程")) { model.closeWork() }
                    .disabled(model.currentWork == nil)
            }
            Section(L("项目")) {
                Menu {
                    ForEach(model.projectsByRecentUse) { project in
                        Button {
                            model.openProject(id: project.id)
                        } label: {
                            if project.id == model.currentProject?.id {
                                Label(project.name, systemImage: "checkmark")
                            } else {
                                Text(project.name)
                            }
                        }
                    }
                } label: {
                    Text(L("最近项目"))
                }
                .disabled(model.projects.isEmpty)
                Button(L("新建项目")) { _ = model.createProject(name: L("未命名项目")) }
                    .disabled(model.currentWork == nil)
                Button(L("重命名当前项目…")) { model.promptRenameCurrentProject() }
                    .disabled(model.currentProject == nil)
                Button(L("项目回收站…")) { model.openTrashPanel(tab: .project) }
                    .disabled(model.currentProject == nil)
            }
            Button(L("载入示例工程")) { Task { await model.loadSampleProject() } }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .qwTooltip(L("切换工程 / 写作项目（新建、打开、关闭工程）；「项目」里可重命名当前项目"))
        .accessibilityLabel(L("切换工程 / 写作项目"))
    }

    /// 左上角标题：点击直接进入行内改名（重命名当前写作项目）。
    @State private var renamingProjectInPlace = false
    @State private var projectRenameText = ""
    @FocusState private var projectRenameFocused: Bool

    private var workProjectTitleBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 12))
                .foregroundColor(model.theme.accent)
            if renamingProjectInPlace {
                TextField("", text: $projectRenameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .focused($projectRenameFocused)
                    .onAppear { projectRenameFocused = true }
                    .onSubmit { commitProjectRename() }
                    .onChange(of: projectRenameFocused) { _, focused in
                        if !focused { commitProjectRename() }
                    }
                    .commitOnOutsideClick(isActive: renamingProjectInPlace) { commitProjectRename() }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.fieldBackground))
            } else {
                Text(workProjectTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 2)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !renamingProjectInPlace, model.currentProject != nil else { return }
            projectRenameText = model.currentProject?.name ?? ""
            renamingProjectInPlace = true
        }
        .qwTooltip(L("点击项目名可直接重命名；右侧箭头切换工程 / 项目"))
        .accessibilityLabel(L("工程 / 项目标题"))
    }

    private func commitProjectRename() {
        guard renamingProjectInPlace else { return }
        renamingProjectInPlace = false
        model.renameCurrentProject(to: projectRenameText)
    }

    private func modeButton(_ title: String, mode: MainMode) -> some View {
        let selected: Bool
        switch (mode, model.workspace) {
        case (.writing, .writing): selected = true
        case (.outline, .outline): selected = true
        default: selected = false
        }
        return Button {
            model.switchMainMode(mode)
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(selected ? model.theme.editorBackground : Color.clear))
        }
        .buttonStyle(.plain)
        .qwTooltip(mode == .writing ? L("切换到写作视图") : L("切换到结构视图"))
        .accessibilityLabel(mode == .writing ? L("写作视图") : L("结构视图"))
    }
}

/// 文档工具栏：与下方编辑区精确对齐。
/// Word 式一体框：样式直接以真实字形预览排列，其余功能用清晰图标 + 悬停提示。
struct DocumentToolbar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var editor: EditorController
    @State private var hoveredIcon: String?
    @State private var hoveredStyle: ParagraphStyle?

    private var currentStyle: ParagraphStyle {
        editor.textView?.currentParagraphStyle ?? .body
    }

    private var fontTitle: String {
        FontLibrary.choices.first(where: { $0.id == model.settings.fontName })?.title ?? model.settings.fontName
    }

    private var hasImage: Bool { editor.textView?.currentImageRef != nil }
    private var currentImageAlignment: ParagraphAlignment {
        editor.textView?.currentImageAlignment ?? .center
    }

    var body: some View {
        HStack(spacing: 12) {
            // 统一的一体圆角框：Word 式样式预览下拉、列表、字体排印、行内格式、插入与图片命令
            HStack(spacing: 0) {
                styleMenu

                boxSeparator

                listMenu

                boxSeparator

                Menu {
                    ForEach(FontLibrary.choices, id: \.id) { choice in
                        Button {
                            updateSettings { $0.fontName = choice.id }
                        } label: {
                            Text(choice.title).font(.custom(choice.id, size: 13))
                        }
                    }
                } label: {
                    toolbarChip(fontTitle, width: 66, customFont: model.settings.fontName)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .qwTooltip(L("正文字体"))
                .accessibilityLabel(L("正文字体"))

                Menu {
                    ForEach(13...24, id: \.self) { size in
                        Button {
                            updateSettings { $0.fontSize = Double(size) }
                        } label: {
                            Text("\(size) pt").font(.system(size: min(20, CGFloat(size))))
                        }
                    }
                } label: {
                    toolbarChip("\(Int(model.settings.fontSize)) pt", width: 44)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .qwTooltip(L("正文字号"))
                .accessibilityLabel(L("正文字号"))

                boxSeparator

                toolbarIcon("bold", help: L("粗体（⌘B）"), active: editor.textView?.isBoldActive ?? false) {
                    editor.textView?.performBold()
                    editor.makeFirstResponder()
                }
                toolbarIcon("italic", help: L("斜体（⌘I）"), active: editor.textView?.isItalicActive ?? false) {
                    editor.textView?.performItalic()
                    editor.makeFirstResponder()
                }

                boxSeparator

                Menu {
                    ForEach([1.1, 1.2, 1.3, 1.4, 1.5, 2.0], id: \.self) { value in
                        Button {
                            updateSettings { $0.lineHeight = value }
                        } label: {
                            Text(String(format: L("%.1f 倍行距"), value))
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "textformat.size")
                            .font(.system(size: 10))
                            .foregroundColor(model.theme.secondaryText)
                        Text(String(format: "%.1f", model.settings.lineHeight))
                            .font(.system(size: 11))
                    }
                    .foregroundColor(model.theme.text.opacity(0.9))
                    .frame(width: 44)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .qwTooltip(L("正文行距"))
                .accessibilityLabel(L("正文行距"))

                boxSeparator

                toolbarIcon("photo", help: L("插入图片（⌥⌘I）")) { model.insertImageFromPanel() }
                Menu {
                    Button(L("2 行 × 2 列")) { model.insertTable(rows: 2, columns: 2) }
                    Button(L("2 行 × 3 列")) { model.insertTable(rows: 2, columns: 3) }
                    Button(L("3 行 × 3 列")) { model.insertTable(rows: 3, columns: 3) }
                    Button(L("3 行 × 4 列")) { model.insertTable(rows: 3, columns: 4) }
                    Button(L("4 行 × 4 列")) { model.insertTable(rows: 4, columns: 4) }
                } label: {
                    toolbarIconContent("tablecells")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .qwTooltip(L("插入表格"))
                .accessibilityLabel(L("插入表格"))

                if hasImage {
                    boxSeparator

                    toolbarIcon("alignleft", help: L("图片靠左"), active: currentImageAlignment == .left) {
                        model.applyImageAlignment(.left)
                    }
                    toolbarIcon("aligncenter", help: L("图片居中"), active: currentImageAlignment == .center) {
                        model.applyImageAlignment(.center)
                    }
                    toolbarIcon("alignright", help: L("图片靠右"), active: currentImageAlignment == .right) {
                        model.applyImageAlignment(.right)
                    }

                    Menu {
                        Button(L("适应栏宽")) { model.applyImageScale(.fitWidth) }
                        Button(L("原始大小")) { model.applyImageScale(.actualSize) }
                        Divider()
                        Button("75%") { model.applyImageScale(.percent(0.75)) }
                        Button("50%") { model.applyImageScale(.percent(0.5)) }
                        Divider()
                        Button(L("放大 10%")) { model.applyImageScale(.enlarge) }
                        Button(L("缩小 10%")) { model.applyImageScale(.shrink) }
                        Divider()
                        Button(L("编辑图像…")) { openImageEditor() }
                    } label: {
                        toolbarIconContent("slider.horizontal.3")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .qwTooltip(L("图片大小与编辑图像"))
                    .accessibilityLabel(L("图片大小与编辑图像"))
                }

                boxSeparator

                toolbarIcon("square.and.arrow.up", help: L("导出…")) {
                    model.exportCurrentDocument()
                }
                toolbarIcon("printer", help: L("打印（⌘P）")) {
                    model.printCurrentDocument()
                }
            }
            .frame(height: 30)
            .layoutPriority(1)
            .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if model.isNoteWorkspace, !model.isNoteGroupSession {
                    noteLinksMenu
                }
                StatusIslandView()
                if model.isNoteWorkspace, !model.isNoteGroupSession {
                    Button {
                        if let id = model.noteDraft?.id { model.deleteNote(noteID: id) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundColor(model.theme.secondaryText)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .qwTooltip(L("删除这条资料"))
                    .accessibilityLabel(L("删除这条资料"))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            WindowDragView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(model.theme.windowBackground)
        )
    }

    @ViewBuilder private var noteLinksMenu: some View {
        if let draft = model.noteDraft {
            let links = model.backlinks(for: draft.id)
            if !links.isEmpty {
                Menu {
                    ForEach(links) { link in
                        Button(link.title) { model.selectSection(link.sectionID) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "link").font(.system(size: 9.5))
                        Text(LF("被引用于 %d", links.count)).font(.system(size: 11))
                    }
                    .foregroundColor(model.theme.accent)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .qwTooltip(L("正文里引用这条资料的位置，点击可跳转"))
            }
        }
    }

    /// Word 式样式下拉：菜单内按真实字形预览各段落样式，而非只显示文字。
    private var styleMenu: some View {
        let options: [ParagraphStyle] = [.body, .h1, .h2, .h3, .quote]
        let label = currentStyle.isList ? (currentStyle.listSymbol ?? L("列表")) : currentStyle.displayName
        return Menu {
            ForEach(options, id: \.self) { style in
                Button { applyStyle(style) } label: { styleMenuLabel(style) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 12, weight: currentStyle.isHeading ? .semibold : .regular))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.horizontal, 8)
            .frame(width: 86, height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .qwTooltip(LF("段落样式：%@", currentStyle.displayName))
        .accessibilityLabel(L("段落样式"))
    }

    @ViewBuilder
    private func styleMenuLabel(_ style: ParagraphStyle) -> some View {
        let selected = currentStyle == style
        let spec = stylePreview(style)
        HStack(spacing: 8) {
            Image(systemName: selected ? "checkmark" : "circle")
                .font(.system(size: 9))
                .foregroundColor(model.theme.accent)
                .frame(width: 12)
            Text(spec.text)
                .font(.system(size: spec.size, weight: spec.weight))
                .italic(spec.italic)
                .foregroundColor(model.theme.text)
            if let shortcut = styleShortcut(style) {
                Text(shortcut).font(.system(size: 10)).foregroundColor(model.theme.secondaryText)
            }
        }
    }

    /// 列表样式下拉：无 / 实心 / 空心 / 方块 / 短横 / 勾选 / 编号 / 字母 / 罗马数字。
    private var listMenu: some View {
        let listStyles: [ParagraphStyle] = [.bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
                                            .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower]
        return Menu {
            Button {
                applyStyle(.body)
            } label: {
                HStack {
                    Image(systemName: currentStyle == .body ? "checkmark" : "circle").font(.system(size: 9))
                    Text(L("无"))
                }
            }
            Divider()
            ForEach(listStyles, id: \.self) { style in
                Button { applyStyle(style) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: currentStyle == style ? "checkmark" : "circle")
                            .font(.system(size: 9))
                            .foregroundColor(model.theme.accent)
                            .frame(width: 12)
                        Text(style.listSymbol ?? "")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 64, alignment: .leading)
                        Text(style.displayName)
                            .font(.system(size: 11.5))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11))
                    .foregroundColor(currentStyle.isList ? model.theme.accent : model.theme.secondaryText)
                Text(currentStyle.isList ? (currentStyle.listSymbol ?? L("列表")) : L("列表"))
                    .font(.system(size: 11))
                    .foregroundColor(currentStyle.isList ? model.theme.accent : model.theme.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .qwTooltip(L("列表样式"))
        .accessibilityLabel(L("列表样式"))
    }

    private func stylePreview(_ style: ParagraphStyle) -> (text: String, size: CGFloat, weight: Font.Weight, italic: Bool) {
        switch style {
        case .body: return ("正文", 12.5, .regular, false)
        case .h1: return ("标题 1", 16, .bold, false)
        case .h2: return ("标题 2", 14, .bold, false)
        case .h3: return ("标题 3", 13, .semibold, false)
        case .quote: return ("引用", 12.5, .regular, true)
        case .check: return ("✓ 勾选列表", 12.5, .regular, false)
        default: return (LF("%@ 列表", style.listSymbol ?? ""), 12.5, .regular, false)
        }
    }

    private func styleShortcut(_ style: ParagraphStyle) -> String? {
        switch style {
        case .body: return "⌥⌘0"
        case .h1: return "⌥⌘1"
        case .h2: return "⌥⌘2"
        case .h3: return "⌥⌘3"
        case .quote: return "⌥⌘Q"
        default: return nil
        }
    }

    private var boxSeparator: some View {
        Rectangle()
            .fill(model.theme.hairline)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private func toolbarChip(_ title: String, width: CGFloat, customFont: String? = nil) -> some View {
        let font: Font = customFont.map { Font.custom($0, size: 11.5) } ?? .system(size: 11.5)
        return HStack(spacing: 4) {
            Text(title)
                .font(font)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 7.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
        }
        .foregroundColor(model.theme.text.opacity(0.9))
        .frame(width: width)
        .padding(.horizontal, 7)
        .frame(height: 30)
        .contentShape(Rectangle())
    }

    private func toolbarIconContent(_ name: String, active: Bool = false) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(active ? model.theme.accent : (hoveredIcon == name ? model.theme.text : model.theme.secondaryText))
            .frame(width: 28, height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(
                active ? model.theme.accent.opacity(0.13) : (hoveredIcon == name ? model.theme.selection.opacity(0.55) : Color.clear)
            ))
            .contentShape(Rectangle())
    }

    private func toolbarIcon(_ name: String, help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolbarIconContent(name, active: active) }
            .buttonStyle(.plain)
            .qwTooltip(help)
            .accessibilityLabel(help)
            .onHover { hoveredIcon = $0 ? name : (hoveredIcon == name ? nil : hoveredIcon) }
    }

    private func applyStyle(_ style: ParagraphStyle) {
        editor.textView?.applyParagraphStyle(style)
        editor.makeFirstResponder()
    }

    private func openImageEditor() {
        if let ref = editor.textView?.currentImageRef {
            model.imageEditorMaxWidth = CGFloat(model.settings.columnWidth)
            model.imageEditorRef = ref
        }
    }

    private func updateSettings(_ transform: (inout AppSettings) -> Void) {
        var settings = model.settings
        transform(&settings)
        model.applySettings(settings)
    }
}

/// 带默认值刻度、可选刻度尺、支持双击恢复默认的轻量 NSSlider。
private struct DefaultValueSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let defaultValue: Double
    let tickColor: NSColor
    var rulerTickCount: Int = 0
    var rulerMajorEvery: Int = 4
    var rulerColor: NSColor = .tertiaryLabelColor

    final class Coordinator: NSObject {
        var parent: DefaultValueSlider

        init(_ parent: DefaultValueSlider) {
            self.parent = parent
        }

        @objc func changed(_ sender: NSSlider) {
            let snapped = (sender.doubleValue / parent.step).rounded() * parent.step
            let clamped = min(parent.range.upperBound, max(parent.range.lowerBound, snapped))
            if abs(parent.value - clamped) > 1e-6 {
                parent.value = clamped
            }
        }

        func reset() {
            if abs(parent.value - parent.defaultValue) > 1e-6 {
                parent.value = parent.defaultValue
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> DoubleClickSlider {
        let slider = DoubleClickSlider()
        slider.controlSize = .small
        slider.isContinuous = true
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.doubleValue = value
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.onDoubleClick = { [weak coordinator = context.coordinator] in coordinator?.reset() }
        slider.tickColor = tickColor
        slider.rulerTickCount = rulerTickCount
        slider.rulerMajorEvery = rulerMajorEvery
        slider.rulerColor = rulerColor
        return slider
    }

    func updateNSView(_ slider: DoubleClickSlider, context: Context) {
        context.coordinator.parent = self
        slider.tickColor = tickColor
        slider.rulerTickCount = rulerTickCount
        slider.rulerMajorEvery = rulerMajorEvery
        slider.rulerColor = rulerColor
        slider.onDoubleClick = { [weak coordinator = context.coordinator] in coordinator?.reset() }
        if abs(slider.doubleValue - value) > 1e-6 {
            slider.doubleValue = value
        }
        let span = range.upperBound - range.lowerBound
        let isDefault = abs(value - defaultValue) < step / 2
        slider.defaultFraction = (span > 0 && !isDefault) ? CGFloat((defaultValue - range.lowerBound) / span) : nil
    }
}

final class DoubleClickSlider: NSSlider {
    var onDoubleClick: (() -> Void)?
    var tickColor: NSColor = .controlAccentColor
    /// 缩放刻度线的间隔数（0 表示不绘制刻度尺）。
    var rulerTickCount: Int = 0 {
        didSet { if oldValue != rulerTickCount { needsDisplay = true } }
    }
    var rulerMajorEvery: Int = 4 {
        didSet { if oldValue != rulerMajorEvery { needsDisplay = true } }
    }
    var rulerColor: NSColor = .tertiaryLabelColor {
        didSet { if oldValue != rulerColor { needsDisplay = true } }
    }
    var defaultFraction: CGFloat? {
        didSet { if oldValue != defaultFraction { needsDisplay = true } }
    }

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick {
            onDoubleClick()
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let knob = (cell as? NSSliderCell)?.knobThickness ?? 16
        let inset = knob / 2 + 1
        let trackWidth = max(0, bounds.width - 2 * inset)

        if rulerTickCount > 0 {
            let ruler = NSBezierPath()
            for i in 0...rulerTickCount {
                let x = inset + CGFloat(i) / CGFloat(rulerTickCount) * trackWidth
                let major = rulerMajorEvery > 0 && i % rulerMajorEvery == 0
                let top = bounds.maxY - 1
                let bottom = top - (major ? 7 : 4)
                ruler.move(to: NSPoint(x: x, y: bottom))
                ruler.line(to: NSPoint(x: x, y: top))
            }
            ruler.lineWidth = 1
            rulerColor.withAlphaComponent(0.55).setStroke()
            ruler.stroke()
        }

        guard let fraction = defaultFraction else { return }
        let x = inset + fraction * trackWidth
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: x, y: bounds.midY - 5))
        tick.line(to: NSPoint(x: x, y: bounds.midY + 5))
        tick.lineWidth = 1.5
        tick.lineCapStyle = .round
        tickColor.withAlphaComponent(0.75).setStroke()
        tick.stroke()
    }
}

/// 找到最近的 AppKit 控件并禁止其成为第一响应者，避免专注态点底栏按钮后光标消失。
private struct RefuseFirstResponderGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let anchor = NSView(frame: .zero)
        DispatchQueue.main.async {
            var node: NSView? = anchor.superview
            while let current = node {
                if let control = current as? NSControl {
                    control.refusesFirstResponder = true
                    break
                }
                node = current.superview
            }
        }
        return anchor
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Focus 菜单：自己控制的 AppKit 按钮弹出 NSMenu，按钮明确拒绝第一响应者，
/// 选完焦点后正文编辑器保持焦点，光标不消失、可直接继续打字。
private struct FocusMenuControl: NSViewRepresentable {
    let selection: FocusHighlight
    let accent: NSColor
    let secondary: NSColor
    let onSelect: (FocusHighlight) -> Void

    final class Coordinator: NSObject {
        var parent: FocusMenuControl

        init(_ parent: FocusMenuControl) {
            self.parent = parent
        }

        @objc func showMenu(_ sender: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, mode) in FocusHighlight.allCases.enumerated() {
                if index == 1 { menu.addItem(.separator()) }
                let item = NSMenuItem(title: mode.shortTitle, action: #selector(select(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = mode.rawValue
                item.state = (mode == parent.selection) ? .on : .off
                menu.addItem(item)
            }
            let previous = sender.window?.firstResponder
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
            // 菜单关闭后把第一响应者还给打开菜单前的对象（通常是正文编辑器）。
            if let previous, previous !== sender, let window = sender.window {
                window.makeFirstResponder(previous)
            }
        }

        @objc func select(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String,
                  let mode = FocusHighlight(rawValue: raw) else { return }
            parent.onSelect(mode)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 48, height: 34))
        button.isBordered = false
        button.refusesFirstResponder = true
        button.imagePosition = .imageAbove
        button.imageScaling = .scaleProportionallyDown
        button.font = .systemFont(ofSize: 9.5)
        button.alignment = .center
        button.target = context.coordinator
        button.action = #selector(Coordinator.showMenu(_:))
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.parent = self
        let active = selection != .off
        let symbol = NSImage(systemSymbolName: selection.symbolName, accessibilityDescription: L("焦点"))
        symbol?.size = NSSize(width: 14, height: 14)
        button.image = symbol
        button.title = L("焦点")
        button.contentTintColor = active ? accent : secondary
        button.layer?.backgroundColor = active ? accent.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        button.toolTip = LF("%@：%@", L("焦点模式"), selection.title)
    }
}

/// 底部自由调节条：缩放刻度尺、栏宽、淡化、焦点模式与打字机模式。
struct StatusBarView: View {
    @EnvironmentObject var model: AppModel
    @State private var restoreWork: DispatchWorkItem?

    private var zoomPercent: Int { Int(((model.settings.fontSize / AppSettings.defaultFontSize) * 100).rounded()) }
    private var isZoomDefault: Bool { abs(model.settings.fontSize - AppSettings.defaultFontSize) < 0.5 }

    var body: some View {
        HStack(spacing: 14) {
            Text(LF("%d 字", model.activeEditor.wordCount))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .qwTooltip(model.isNoteWorkspace ? L("当前资料总字数") : L("当前正文总字数"))
            if !model.isNoteWorkspace,
               let target = model.selectedNodeID.flatMap({ model.node(id: $0)?.wordTarget }), target > 0 {
                Text(LF("· 目标 %d", target))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            if model.isFocusMode {
                Text(L("退出 ⌥⌘F"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
            }
            Spacer(minLength: 6)
            zoomControl
            compactSlider(L("纸宽"), value: Binding(
                get: { model.settings.columnWidth },
                set: { v in setSettings { $0.columnWidth = v } }
            ), range: 520...820, step: 20, defaultValue: AppSettings.defaultColumnWidth,
               defaultDisplay: "\(Int(AppSettings.defaultColumnWidth))", display: "\(Int(model.settings.columnWidth))", width: 140)
            compactSlider(L("段间距"), value: Binding(
                get: { model.settings.paragraphSpacing },
                set: { v in setSettings { $0.paragraphSpacing = v } }
            ), range: 0...1.5, step: 0.05, defaultValue: AppSettings.defaultParagraphSpacing,
               defaultDisplay: String(format: "%.1f pt", AppSettings.defaultParagraphSpacing * model.settings.fontSize),
               display: String(format: "%.1f pt", model.settings.paragraphSpacing * model.settings.fontSize), width: 140)
            compactSlider(L("淡化"), value: Binding(
                get: { model.settings.focusDimLevel },
                set: { v in setSettings { $0.focusDimLevel = v } }
            ), range: 0...0.8, step: 0.05, defaultValue: AppSettings.defaultFocusDimLevel,
               defaultDisplay: L("关"), display: model.settings.focusDimLevel <= 0.01 ? L("关") : "\(Int(model.settings.focusDimLevel * 100))%", width: 125)
            Divider().frame(height: 22)
            focusMenu
            typewriterButton
            statusToggle("circle.lefthalf.filled", help: LF("切换主题：%@", model.settings.theme.displayName), active: false) {
                model.cycleTheme()
                restoreEditorResponder()
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 48)
        .background(RoundedRectangle(cornerRadius: model.isFocusMode ? 12 : 0).fill(
            model.isFocusMode ? model.theme.floatingBackground.opacity(0.96) : model.theme.windowBackground
        ))
        .overlay(RoundedRectangle(cornerRadius: model.isFocusMode ? 12 : 0).stroke(model.theme.hairline, lineWidth: model.isFocusMode ? 1 : 0))
        .shadow(color: Color.black.opacity(model.isFocusMode && model.theme.isDark ? 0.35 : 0.08), radius: 12, y: 3)
    }

    /// 缩放：百分比读数 + 带刻度线的滑块，双击恢复 100%。
    private var zoomControl: some View {
        let display = "\(zoomPercent)%"
        return HStack(spacing: 7) {
            Text(L("缩放"))
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            Text(display)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(isZoomDefault ? model.theme.accent : model.theme.text)
                .frame(width: 48, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(model.theme.floatingBackground.opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(model.theme.hairline, lineWidth: 1))
            DefaultValueSlider(value: Binding(
                get: { model.settings.fontSize },
                set: { v in setSettings { $0.fontSize = v } }
            ), range: 13...24, step: 1, defaultValue: AppSettings.defaultFontSize,
               tickColor: NSColor(model.theme.accent),
               rulerTickCount: 11, rulerMajorEvery: 4,
               rulerColor: NSColor(model.theme.secondaryText))
                .frame(width: 116, height: 28)
        }
        .qwTooltip(LF("%@：%@ · 默认 %@（双击滑块恢复默认）", L("缩放刻度"), display, "100%"))
    }

    /// Focus 菜单：关闭 / 行焦点 / 句焦点 / 段焦点。
    private var focusMenu: some View {
        FocusMenuControl(
            selection: model.settings.focusHighlight,
            accent: NSColor(model.theme.accent),
            secondary: NSColor(model.theme.secondaryText),
            onSelect: { mode in
                setSettings { $0.setFocusHighlight(mode) }
            }
        )
        .frame(width: 48, height: 34)
    }

    /// Typewriter 开关：内容超过半屏后，输入时让光标所在行保持在屏幕正中。
    private var typewriterButton: some View {
        let active = model.settings.typewriterScrolling
        return Button {
            setSettings { $0.typewriterScrolling.toggle() }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 14))
                Text(L("打字机"))
                    .font(.system(size: 9.5))
            }
            .frame(width: 54, height: 34)
            .foregroundColor(active ? model.theme.accent : model.theme.secondaryText)
            .background(RoundedRectangle(cornerRadius: 7).fill(
                active ? model.theme.accent.opacity(0.14) : Color.clear
            ))
            .background(RefuseFirstResponderGuard())
        }
        .buttonStyle(.plain)
        .qwTooltip(L("打字机滚动"))
    }

    private func setSettings(_ transform: (inout AppSettings) -> Void) {
        var s = model.settings
        transform(&s)
        model.applySettings(s)
        restoreEditorResponder()
    }

    /// 底栏的菜单/按钮/滑块被点击后会抢走第一响应者，导致光标消失、无法继续输入。
    /// 等菜单收起后把响应者还给当前编辑器。
    private func restoreEditorResponder() {
        restoreWork?.cancel()
        let editor = model.activeEditor
        let work = DispatchWorkItem {
            editor.makeFirstResponder()
            // 菜单 / 弹层关闭后 AppKit 可能再次改写响应者，稍后再兜底几次。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { editor.makeFirstResponder() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editor.makeFirstResponder() }
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func compactSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, defaultValue: Double, defaultDisplay: String, display: String, width: CGFloat) -> some View {
        let isDefault = abs(value.wrappedValue - defaultValue) < step / 2
        return HStack(spacing: 7) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            DefaultValueSlider(value: value, range: range, step: step, defaultValue: defaultValue,
                               tickColor: NSColor(model.theme.accent))
                .frame(width: width * 0.62, height: 16)
            Text(display)
                .font(.system(size: 11.5, weight: isDefault ? .medium : .regular))
                .foregroundColor(isDefault ? model.theme.accent : model.theme.secondaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .frame(width: 42, alignment: .trailing)
        }
        .qwTooltip(LF("%@：%@ · 默认 %@（双击滑块恢复默认）", label, display, defaultDisplay))
    }

    private func statusToggle(_ icon: String, help: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(active ? model.theme.accent : model.theme.secondaryText.opacity(0.8))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(active ? model.theme.accent.opacity(0.14) : Color.clear))
                .background(RefuseFirstResponderGuard())
        }
        .buttonStyle(.plain)
        .qwTooltip(help)
        .accessibilityLabel(help)
    }
}

/// 「编辑图像」面板：水平/垂直尺寸、锁定纵横比、原始像素与 DPI 信息。
struct ImageEditorSheet: View {
    @EnvironmentObject var model: AppModel
    let ref: ImageRef
    @State private var displayWidth: Double = 100
    @State private var displayHeight: Double = 100
    @State private var lockAspect = true
    @State private var updating = false
    @State private var originalScale: Double = 1
    @State private var pixelInfo: (width: Int, height: Int, dpi: Int)? = nil

    private var ratio: Double { ref.naturalHeight / max(1, ref.naturalWidth) }

    private var maxWidth: Double {
        max(24, Double(model.imageEditorMaxWidth))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("编辑图像"))
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(model.theme.text)

            sliderRow(L("水平"), value: $displayWidth, range: 24...maxWidth)
            sliderRow(L("垂直"), value: $displayHeight, range: 16...max(16, maxWidth * ratio))

            Toggle(L("锁定纵横比"), isOn: $lockAspect)
                .font(.system(size: 12))
                .toggleStyle(.checkbox)
                .foregroundColor(model.theme.text)

            HStack(spacing: 6) {
                numberField(value: $displayWidth)
                Text("×").foregroundColor(model.theme.secondaryText)
                numberField(value: $displayHeight)
                Text(L("点"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                Spacer()
                Button(L("适应栏宽")) {
                    displayWidth = min(maxWidth, ref.naturalWidth)
                    displayHeight = displayWidth * ratio
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.accent)
            }

            if let info = pixelInfo {
                Text(LF("%d × %d 像素（%d 线）", info.width, info.height, info.dpi))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
            }

            HLine()
            HStack {
                Spacer()
                Button(L("取消")) {
                    model.applyImageExactScale(originalScale)
                    model.dismissImageEditor()
                }
                    .keyboardShortcut(.cancelAction)
                Button(L("确定")) {
                    model.applyImageExactScale(displayWidth / max(1, ref.naturalWidth))
                    model.dismissImageEditor()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(model.theme.editorBackground)
        .onAppear {
            originalScale = ref.scale
            displayWidth = ref.displayWidth
            displayHeight = ref.displayHeight
            if let dir = model.activeEditor.assetsDir {
                pixelInfo = ImageThumbnailCache.pixelInfo(at: dir.appendingPathComponent(ref.filename))
            }
        }
        .onChange(of: displayWidth) { _, newValue in
            model.applyImageExactScale(newValue / max(1, ref.naturalWidth))
            guard lockAspect, !updating else { return }
            updating = true
            displayHeight = newValue * ratio
            updating = false
        }
        .onChange(of: displayHeight) { _, newValue in
            guard lockAspect, !updating else { return }
            updating = true
            displayWidth = newValue / ratio
            updating = false
        }
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .frame(width: 34, alignment: .leading)
            Slider(value: value, in: range)
        }
    }

    private func numberField(value: Binding<Double>) -> some View {
        TextField(L("数值"), value: Binding(
            get: { value.wrappedValue },
            set: { value.wrappedValue = min(max(24, $0), maxWidth) }
        ), format: .number.precision(.fractionLength(0)))
        .textFieldStyle(.roundedBorder)
        .frame(width: 76)
    }
}

/// 顶部栏空白处可拖动窗口、双击缩放；按钮与菜单仍正常响应点击。
struct WindowDragView: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                window.zoom(nil)
            } else {
                window.performDrag(with: event)
            }
        }

        override var acceptsFirstResponder: Bool { false }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

struct CenterPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            model.isFocusMode ? model.theme.deskBackground : model.theme.editorBackground
            Group {
                if let category = model.citationPanelCategory {
                    CitationPanelView(category: category)
                } else {
                    switch model.workspace {
                    case .outline:
                        OutlineTableView()
                    case .writing, .note:
                        WritingPane()
                    }
                }
            }
            // 专注态铺满屏幕时，顶部给刘海 / 摄像头区域留出承托带，纸张与正文不再被刘海压住。
            .padding(.top, model.isFocusMode ? model.focusTopInset : 0)
        }
        // 承托带与刘海同色（黑），浅色桌面上刘海不再凸出来；无刘海屏 focusTopInset 为 0。
        .overlay(alignment: .top) {
            if model.isFocusMode, model.focusTopInset > 0 {
                Rectangle()
                    .fill(Color.black)
                    .frame(height: model.focusTopInset)
            }
        }
    }
}

struct WritingPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            model.isFocusMode ? model.theme.deskBackground : model.theme.editorBackground
            if model.workspace == .writing && model.selectedFolderIsEmpty {
                EmptyStateHint(title: L("这一卷还是空的"), subtitle: L("在左侧点击 ＋ 新建小节，或把已有的小节拖进来。"))
            } else if model.workspace == .writing && !model.hasActiveSession {
                EmptyStateHint(title: L("还没有正文"), subtitle: L("在左侧新建一个小节，开始写吧。"))
            } else if model.isNoteWorkspace && model.noteDraft == nil {
                EmptyStateHint(title: L("没有打开的资料"), subtitle: L("从左侧「资料」中选择一条，或新建资料。"))
            } else {
                VStack(spacing: 0) {
                    if !model.isFocusMode {
                        DocumentHeaderBar(pane: .primary)
                    }
                    if model.activeEditor.isFindBarVisible {
                        FindBarView(editor: model.activeEditor)
                            .padding(.horizontal, 20)
                            .padding(.top, model.isFocusMode ? 12 : 6)
                            .padding(.bottom, 2)
                    }
                    if model.isSplitView && model.workspace == .writing && !model.isFocusMode {
                        HStack(spacing: 0) {
                            primaryEditorArea
                            Rectangle()
                                .fill(model.theme.hairline)
                                .frame(width: 1)
                            splitEditorPane
                        }
                    } else {
                        primaryEditorArea
                    }
                }
            }

            if model.isFocusMode {
                if model.isFocusOutlineVisible, !model.isNoteWorkspace {
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { model.closeFocusOutline() }
                        FocusOutlineOverlay()
                            .padding(.leading, 18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .transition(.opacity)
                }
                VStack {
                    Spacer()
                    if model.settings.showStatusBar {
                        StatusBarView()
                            .padding(.horizontal, 24)
                            .padding(.bottom, 20)
                            .opacity(model.focusBarVisible ? 1 : 0)
                            .animation(.easeOut(duration: 0.2), value: model.focusBarVisible)
                    }
                }
                .allowsHitTesting(model.focusBarVisible)
            }
        }
    }

    /// 主窗格：正文编辑器。
    private var primaryEditorArea: some View {
        EditorView(controller: model.activeEditor, settings: model.settings, theme: model.theme, showsPaper: model.isFocusMode)
            .id(model.isNoteWorkspace ? "noteEditor" : "writingEditor")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 分屏窗格：独立标题栏 + 独立编辑器，显示另一篇小节。
    private var splitEditorPane: some View {
        VStack(spacing: 0) {
            DocumentHeaderBar(pane: .split)
            EditorView(controller: model.splitEditor, settings: model.settings, theme: model.theme, showsPaper: false)
                .id("splitEditor")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { model.reloadSplitEditorIfNeeded() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 正文标题栏：后退 / 前进、可编辑标题、上一 / 下一文档与分屏开关。
struct DocumentHeaderBar: View {
    @EnvironmentObject var model: AppModel
    let pane: DocumentPane
    @State private var titleDraft: String = ""
    @State private var loadedKey: String = ""
    @FocusState private var titleFocused: Bool

    private var documentKey: String { model.documentKey(in: pane) }
    private var currentTitle: String { model.documentTitle(in: pane) }
    private var canRename: Bool { model.canRenameDocument(in: pane) }
    private var isSplitPane: Bool { pane == .split }

    var body: some View {
        HStack(spacing: 4) {
            if !isSplitPane {
                headerButton("chevron.left", help: L("后退"), enabled: model.canGoBack) {
                    model.goBack()
                }
                headerButton("chevron.right", help: L("前进"), enabled: model.canGoForward) {
                    model.goForward()
                }
                Spacer().frame(width: 4)
            }
            Image(systemName: model.isNoteGroupSession ? "folder" : "doc.text")
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
            if canRename {
                TextField(L("未命名"), text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .focused($titleFocused)
                    .onSubmit {
                        commitTitle()
                        titleFocused = false
                        focusActiveEditor()
                    }
                    .commitOnOutsideClick(isActive: titleFocused) {
                        commitTitle()
                        titleFocused = false
                    }
                    .onChange(of: titleFocused) { _, focused in
                        if focused {
                            loadedKey = documentKey
                        } else {
                            commitTitle()
                        }
                    }
                    .frame(minWidth: 48, maxWidth: 420, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .qwTooltip(L("修改文档标题"))
            } else {
                Text(currentTitle.isEmpty ? L("未命名") : currentTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if !isSplitPane, let category = model.citationSuspendedCategory {
                Button {
                    model.returnToCitationPanel()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 9, weight: .medium))
                        Text(LF("返回引用 · %@", category.title))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(model.theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(L("回到刚才的引用面板，保留类别、范围与搜索词"))
            }
            headerButton("chevron.up", help: L("上一文档"), enabled: model.canStepDocument(in: pane, offset: -1)) {
                model.stepDocument(in: pane, offset: -1)
            }
            headerButton("chevron.down", help: L("下一文档"), enabled: model.canStepDocument(in: pane, offset: 1)) {
                model.stepDocument(in: pane, offset: 1)
            }
            if !model.isNoteWorkspace {
                let isSplitOn = model.isSplitView && !isSplitPane
                headerButton(isSplitOn ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                             help: isSplitOn ? L("关闭分屏") : L("打开分屏"),
                             enabled: isSplitPane || model.isSplitView || model.canOpenSplitView,
                             active: isSplitOn) {
                    model.toggleSplitView()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(model.theme.editorBackground)
        .overlay(alignment: .bottom) { HLine() }
        .onAppear {
            titleDraft = currentTitle
            loadedKey = documentKey
        }
        .onChange(of: documentKey) { _, _ in
            loadedKey = documentKey
            titleDraft = currentTitle
            if titleFocused { titleFocused = false }
        }
        .onChange(of: currentTitle) { _, newValue in
            if !titleFocused && titleDraft != newValue { titleDraft = newValue }
        }
    }

    private func commitTitle() {
        guard loadedKey == documentKey else { return }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            titleDraft = currentTitle
            return
        }
        if trimmed != currentTitle {
            model.renameDocument(in: pane, to: trimmed)
        }
        titleDraft = trimmed
    }

    private func focusActiveEditor() {
        let editor = pane == .split ? model.splitEditor : model.activeEditor
        DispatchQueue.main.async { editor.makeFirstResponder() }
    }

    private func headerButton(_ icon: String, help: String, enabled: Bool, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(!enabled ? model.theme.secondaryText.opacity(0.28)
                                   : (active ? model.theme.accent : model.theme.secondaryText))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(
                    active ? model.theme.accent.opacity(0.14) : Color.clear
                ))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .qwTooltip(help)
        .accessibilityLabel(help)
    }
}

struct FindBarView: View {
    @ObservedObject var editor: EditorController
    @EnvironmentObject var model: AppModel
    @FocusState private var queryFocused: Bool

    private var queryBinding: Binding<String> {
        Binding(get: { editor.findQuery }, set: { editor.updateFindQuery($0) })
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                TextField(L("查找"), text: queryBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($queryFocused)
                    .onSubmit { editor.findNext() }
                if !editor.findQuery.isEmpty {
                    Text(editor.findStatusText)
                        .font(.system(size: 11))
                        .foregroundColor(editor.findMatchCount == 0 ? model.theme.accent : model.theme.secondaryText)
                        .fixedSize()
                    findButton("chevron.up", help: L("上一个"), disabled: editor.findMatchCount == 0) { editor.findPrevious() }
                    findButton("chevron.down", help: L("下一个"), disabled: editor.findMatchCount == 0) { editor.findNext() }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(minWidth: 190)
            .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))

            HStack(spacing: 5) {
                Image(systemName: "arrow.2.squarepath")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                TextField(L("替换为"), text: $editor.replaceText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit { editor.replaceCurrentMatch() }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(minWidth: 140)
            .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))

            actionButton(L("替换"), disabled: editor.findMatchCount == 0) { editor.replaceCurrentMatch() }
            actionButton(L("全部替换"), disabled: editor.findMatchCount == 0) { editor.replaceAllMatches() }

            Spacer(minLength: 0)

            Button { editor.hideFindBar() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭查找（Esc）"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 9).fill(model.theme.sidebarBackground.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(model.theme.hairline, lineWidth: 1))
        .onAppear { queryFocused = true }
    }

    private func findButton(_ symbol: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(disabled ? model.theme.secondaryText.opacity(0.5) : model.theme.text)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func actionButton(_ title: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundColor(disabled ? model.theme.secondaryText.opacity(0.6) : model.theme.text)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
            .disabled(disabled)
    }
}

struct FocusFloatingBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text(LF("字数 %d", model.activeEditor.wordCount))
            if !model.isNoteWorkspace,
               let target = model.selectedNodeID.flatMap({ model.node(id: $0)?.wordTarget }), target > 0 {
                Text("·")
                Text(LF("目标 %d", target))
            }
            Text("·")
            Text(L("大纲 ⌥⌘O"))
            Text("·")
            Text(L("退出 ⌥⌘F"))
        }
        .font(.system(size: 11.5))
        .foregroundColor(model.theme.secondaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(model.theme.floatingBackground.opacity(0.95)))
        .overlay(Capsule().stroke(model.theme.hairline, lineWidth: 1))
    }
}

struct FocusOutlineOverlay: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("文档大纲")).font(.system(size: 11.5, weight: .medium)).foregroundColor(model.theme.secondaryText)
                Spacer()
                Text(L("点击标题跳转")).font(.system(size: 10)).foregroundColor(model.theme.secondaryText.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            if model.editor.headings.isEmpty {
                Text(L("当前文档还没有标题"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(model.editor.headings) { item in
                            Button {
                                model.editor.jumpToHeading(item)
                                model.closeFocusOutline()
                            } label: {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: item.id == model.editor.currentHeadingID ? .medium : .regular))
                                    .foregroundColor(item.id == model.editor.currentHeadingID ? model.theme.accent : model.theme.text)
                                    .lineLimit(1)
                                    .padding(.leading, CGFloat(item.level - 1) * 14 + 14)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
        .frame(width: 256)
        .frame(maxHeight: 460)
        .background(RoundedRectangle(cornerRadius: 12).fill(model.theme.sidebarBackground.opacity(0.94)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.theme.hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(model.theme.isDark ? 0.35 : 0.12), radius: 18, y: 6)
    }
}

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var workName = ""
    @State private var loadingSample = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer().frame(height: 48)
                Text("Quill")
                    .font(.custom("STSongti-SC-Bold", size: 50))
                    .foregroundColor(model.theme.text)
                Text(L("一个工程，装下你的写作项目与资料。"))
                    .font(.system(size: 13.5))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(.top, 12)

                VStack(spacing: 10) {
                    TextField(L("给新工程起个名字"), text: $workName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .multilineTextAlignment(.center)
                        .frame(width: 280)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
                        .onSubmit { create() }
                    HStack(spacing: 8) {
                        Button(L("新建工程")) { create() }
                            .buttonStyle(AccentButtonStyle(theme: model.theme))
                        Button(L("更多新建选项…")) { model.newWorkSheetVisible = true }
                            .buttonStyle(GhostButtonStyle(theme: model.theme))
                        Button(L("打开工程…")) { model.openWorkFromPanel() }
                            .buttonStyle(GhostButtonStyle(theme: model.theme))
                    }
                }
                .padding(.top, 30)

                if !model.works.isEmpty || !model.externalRecentWorks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if !model.works.isEmpty {
                            Text(LF("文库中的工程 · %@", model.libraryRoot.path))
                                .font(.system(size: 11.5))
                                .foregroundColor(model.theme.secondaryText)
                            ForEach(model.works) { work in
                                workRow(work, isExternal: false)
                            }
                        }
                        if !model.externalRecentWorks.isEmpty {
                            Text(L("最近打开的文库外工程"))
                                .font(.system(size: 11.5))
                                .foregroundColor(model.theme.secondaryText)
                                .padding(.top, 6)
                            ForEach(model.externalRecentWorks) { work in
                                workRow(work, isExternal: true)
                            }
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(.top, 34)
                } else {
                    Text(L("文库中还没有工程。输入名称新建一个，或打开已有的 .qwproj 工程包。"))
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.secondaryText)
                        .padding(.top, 26)
                }

                Button(loadingSample ? L("正在准备示例…") : L("载入示例工程，先体验一下")) {
                    loadingSample = true
                    Task {
                        await model.loadSampleProject()
                        loadingSample = false
                    }
                }
                .buttonStyle(GhostButtonStyle(theme: model.theme))
                .disabled(loadingSample || model.indexing)
                .padding(.top, 20)

                if loadingSample || model.indexing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(model.indexMessage.isEmpty ? L("正在准备…") : model.indexMessage)
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText)
                    }
                    .padding(.top, 16)
                }
                Spacer().frame(height: 34)
                Text(L("本地优先 · 工程包与资料保存在你自己的电脑里"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .padding(.bottom, 26)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.theme.windowBackground)
    }

    private func create() {
        let trimmed = workName.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = model.createWork(name: trimmed.isEmpty ? L("未命名工程") : trimmed)
    }

    @ViewBuilder
    private func workRow(_ work: WorkInfo, isExternal: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 14))
                .foregroundColor(model.theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(work.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                Text(isExternal
                     ? (work.packageURL?.path ?? "")
                     : LF("创建于 %@ · %@", work.createdAt.formatted(date: .numeric, time: .omitted), (work.packageURL?.lastPathComponent) ?? ""))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isExternal {
                Text(L("文库外"))
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.fieldBackground.opacity(0.8)))
            }
            SmallActionButton(title: L("打开")) {
                if isExternal, let url = work.packageURL {
                    model.openWork(at: url)
                } else {
                    model.openWork(id: work.id)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
        .contextMenu {
            Button(L("打开")) {
                if isExternal, let url = work.packageURL {
                    model.openWork(at: url)
                } else {
                    model.openWork(id: work.id)
                }
            }
            if let url = work.packageURL {
                Button(L("在 Finder 中显示")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            if !isExternal {
                Divider()
                Button(L("删除工程…"), role: .destructive) {
                    model.confirmMoveWorkToTrash(id: work.id)
                }
            }
        }
    }
}

/// 新建工程的完整选项：工程名 + 从其他工程复制唯一资料库（写作项目不复制）。
/// 展示「从磁盘任选的工程包」：与「最近工程」列表并列的来源入口，显示文件名与所在目录。
struct ExternalWorkWell: View {
    @EnvironmentObject var model: AppModel
    let url: URL?
    var placeholder: String = ""
    let choose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 16))
                .foregroundColor(model.theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(url?.deletingPathExtension().lastPathComponent ?? (placeholder.isEmpty ? L("尚未选择工程包") : placeholder))
                    .font(.system(size: 12.5, weight: url == nil ? .regular : .medium))
                    .foregroundColor(url == nil ? model.theme.secondaryText : model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let url {
                    Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            Button(url == nil ? L("浏览…") : L("更改…")) { choose() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
    }
}

struct NewWorkView: View {
    @EnvironmentObject var model: AppModel

    /// 资料库初始化来源：空白 / 最近工程（下拉列表）/ 文件对话框选择任意工程包。
    private enum SourceMode: Hashable { case blank, recent, browse }

    @State private var name = ""
    @State private var mode: SourceMode = .blank
    @State private var sourceWorkID = ""
    @State private var browsedURL: URL?
    @State private var browseError: String?

    /// 「最近工程」候选：排除内置帮助工程（可再生成，不该当模板），按最近使用排序。
    private var copyableWorks: [WorkInfo] {
        model.worksByRecentUse.filter { $0.id != HelpProject.workID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("新建工程"))
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(model.theme.text)
            Text(L("工程是一个自包含的 .qwproj 文件包，里面装着这个工程的全部写作项目与资料，可以整体移动、备份，也可以随时关闭。"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("工程名称"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                TextField(L("工程名称"), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { create() }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("资料库初始化"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                Text(L("默认是空白资料区（首次打开会创建「我的资料」）。也可以复制另一个工程的资料库；复制后两边独立演化，互不影响。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(L("资料库初始化"), selection: $mode) {
                    Text(L("不复制（空白资料区）")).tag(SourceMode.blank)
                    if !copyableWorks.isEmpty {
                        Text(L("从最近打开的工程复制")).tag(SourceMode.recent)
                    }
                    Text(L("从电脑中选择工程包…")).tag(SourceMode.browse)
                }
                .pickerStyle(.radioGroup)
                if mode == .recent {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("最近打开的工程"))
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                        Picker("", selection: $sourceWorkID) {
                            ForEach(copyableWorks) { work in
                                Text(work.name).tag(work.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 18)
                }
                if mode == .browse {
                    VStack(alignment: .leading, spacing: 4) {
                        if let browseError {
                            Text(browseError)
                                .font(.system(size: 11))
                                .foregroundColor(model.theme.aiWarning)
                        }
                        ExternalWorkWell(url: browsedURL) { pickExternalPackage() }
                    }
                    .padding(.leading, 18)
                }
            }
            HStack {
                Spacer()
                Button(L("取消")) { model.newWorkSheetVisible = false }
                    .keyboardShortcut(.cancelAction)
                Button(L("创建工程")) { create() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(model.theme.windowBackground)
        .onChange(of: mode) { _, newMode in
            browseError = nil
            switch newMode {
            case .recent:
                if sourceWorkID.isEmpty || !copyableWorks.contains(where: { $0.id == sourceWorkID }) {
                    sourceWorkID = copyableWorks.first?.id ?? ""
                }
            case .browse:
                if browsedURL == nil { pickExternalPackage() }
                if browsedURL == nil { mode = .blank }
            case .blank:
                break
            }
        }
    }

    /// 文件对话框选择任意位置的工程包；取消或选到无效位置时返回 false。
    @discardableResult
    private func pickExternalPackage() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("选择工程包")
        panel.message = L("选择一个 Quill 工程包（.qwproj），把它的资料库复制到新工程")
        panel.prompt = L("选择")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard WorkStore.isWorkPackage(at: url) else {
            browseError = L("所选位置不是有效的 Quill 工程包（缺少 work.json）")
            return false
        }
        browsedURL = url.standardizedFileURL
        browseError = nil
        return true
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .blank:
            _ = model.createWork(name: trimmed.isEmpty ? L("未命名工程") : trimmed)
        case .recent:
            guard !sourceWorkID.isEmpty else { return }
            _ = model.createWork(name: trimmed.isEmpty ? L("未命名工程") : trimmed,
                                 copyResearchFrom: sourceWorkID)
        case .browse:
            guard let url = browsedURL else { return }
            _ = model.createWork(name: trimmed.isEmpty ? L("未命名工程") : trimmed,
                                 copyResearchFromPackageURL: url)
        }
    }
}

/// 事后把其他工程的唯一资料库复制进当前工程（仅当前工程资料库为空时）。
struct ImportResearchView: View {
    @EnvironmentObject var model: AppModel

    /// 三种并列的资料来源：文库内最近工程 / 从磁盘任选工程包 / 从磁盘任选 Markdown 文件夹。
    private enum SourceKind: String, CaseIterable, Identifiable {
        case recent, file, markdownFolder
        var id: String { rawValue }
        var label: String {
            switch self {
            case .recent: return L("最近工程")
            case .file: return L("从电脑选择")
            case .markdownFolder: return L("Markdown 文件夹")
            }
        }
    }

    @State private var sourceKind: SourceKind = .recent
    @State private var sourceWorkID = ""
    @State private var browsedURL: URL?
    @State private var browsedFolderURL: URL?
    @State private var targetHasContent = false
    @State private var mountFolderName = "外脑"
    @State private var tidyOnImport = true

    private var sourceWorks: [WorkInfo] { model.importSourceWorks }
    private var showMountField: Bool { targetHasContent || sourceKind == .markdownFolder }
    private var hasSelection: Bool {
        switch sourceKind {
        case .file: return browsedURL != nil
        case .markdownFolder: return browsedFolderURL != nil
        case .recent: return !sourceWorkID.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("导入资料库"))
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(model.theme.text)
            Text(description)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Text(L("资料来源"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                Picker("", selection: $sourceKind) {
                    ForEach(SourceKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if sourceKind == .recent {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("最近打开的工程"))
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                        Picker("", selection: $sourceWorkID) {
                            ForEach(sourceWorks) { work in
                                Text(work.name).tag(work.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if sourceKind == .file {
                    ExternalWorkWell(url: browsedURL) { pickExternalPackage() }
                } else {
                    ExternalWorkWell(url: browsedFolderURL, placeholder: L("尚未选择文件夹")) {
                        pickMarkdownFolder()
                    }
                }
            }

            if showMountField {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("导入到文件夹"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                    TextField(L("外脑"), text: $mountFolderName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                    Text(L("名字可以自己起；导入后也能在资料栏里双击文件夹改名。"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                }
            }

            if sourceKind != .markdownFolder {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(L("导入时整理内容格式"), isOn: $tidyOnImport)
                        .font(.system(size: 12))
                        .toggleStyle(.checkbox)
                    Text(L("自动清理导出残留、修复断行与并列编号；来源工程包原样不动。"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                }
            }

            HStack {
                Spacer()
                Button(L("取消")) { model.importResearchSheetVisible = false }
                    .keyboardShortcut(.cancelAction)
                Button(L(showMountField ? "合并导入" : "导入")) { performImport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasSelection)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(model.theme.windowBackground)
        .onAppear {
            targetHasContent = model.targetLibraryHasContent
            if sourceWorks.isEmpty {
                sourceKind = .file
            } else if sourceWorkID.isEmpty {
                sourceWorkID = sourceWorks.first?.id ?? ""
            }
        }
    }

    private var description: String {
        if sourceKind == .markdownFolder {
            return L("把文件夹里的 .md 文件导入资料库：子文件夹原样映射为目录树，整体并入「导入到文件夹」下；图片随引用自动收进资料库，找不到的图片会留占位并写入报告。")
        }
        return targetHasContent
            ? L("当前工程已有资料：外来资料库将整体合并进「导入到文件夹」下的文件夹（同 id 资料保留当前工程那份），导入后可再改名。")
            : L("从另一个工程复制其资料库到当前工程。原样复制 id 与内容，复制后两边独立演化，互不影响；仅当前工程资料库为空时可用。")
    }

    @discardableResult
    private func pickExternalPackage() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("选择工程包")
        panel.message = L("选择一个 Quill 工程包（.qwproj），把它的资料库复制到当前工程")
        panel.prompt = L("选择")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard WorkStore.isWorkPackage(at: url) else {
            model.statusText = L("所选位置不是有效的 Quill 工程包（缺少 work.json）")
            return false
        }
        browsedURL = url.standardizedFileURL
        return true
    }

    @discardableResult
    private func pickMarkdownFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("选择 Markdown 文件夹")
        panel.message = L("选择一个包含 .md 文件的文件夹；子文件夹结构会原样映射为资料库目录树")
        panel.prompt = L("选择")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        browsedFolderURL = url.standardizedFileURL
        return true
    }

    private func performImport() {
        let ok: Bool
        switch sourceKind {
        case .file:
            guard let url = browsedURL else { return }
            ok = model.importResearchLibrary(fromPackageURL: url,
                                             mountFolderName: targetHasContent ? mountFolderName : nil,
                                             tidyOnImport: tidyOnImport)
        case .markdownFolder:
            guard let url = browsedFolderURL else { return }
            ok = model.importMarkdownFolder(at: url, mountFolderName: mountFolderName)
        case .recent:
            ok = model.importResearchLibrary(from: sourceWorkID,
                                             mountFolderName: targetHasContent ? mountFolderName : nil,
                                             tidyOnImport: tidyOnImport)
        }
        if ok { model.importResearchSheetVisible = false }
    }
}
