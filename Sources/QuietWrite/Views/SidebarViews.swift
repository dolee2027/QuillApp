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

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            sidebarTabs
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)
            HLine()
            Group {
                switch model.sidebarTab {
                case .project:
                    BinderView()
                case .outline:
                    DocumentOutlineSidebarView()
                case .research:
                    ResearchSidebarView()
                case .support:
                    CitationSidebarView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            CitationSidebarToggleBar()
        }
        .background(model.theme.sidebarBackground)
    }

    private var visibleTabs: [SidebarTab] {
        SidebarTab.allCases.filter { $0 != .support || model.settings.enableCitation }
    }

    private var sidebarTabs: some View {
        HStack(spacing: 2) {
            ForEach(visibleTabs) { tab in
                Button {
                    model.selectSidebarTab(tab)
                } label: {
                    Text(tab.title)
                        .font(.system(size: 12, weight: model.sidebarTab == tab ? .medium : .regular))
                        .foregroundColor(model.sidebarTab == tab ? model.theme.text : model.theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(model.sidebarTab == tab ? model.theme.editorBackground : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground.opacity(0.65)))
    }
}

// MARK: - Shared sidebar footer

/// 侧栏底栏：与各页签内容同列，固定高度，不与正文滚动重叠。
struct SidebarFooterBar<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            HLine()
            HStack(spacing: 3) {
                content()
            }
            .padding(.horizontal, 8)
            .frame(height: 33)
            .background(model.theme.sidebarBackground)
        }
    }
}

/// 底栏图标按钮外观，供 Button 与 Menu 复用；计数徽标为 0 时隐藏。
struct SidebarFooterIcon: View {
    @EnvironmentObject var model: AppModel
    let systemName: String
    var badge: Int = 0
    var active = false
    var disabled = false
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(disabled ? model.theme.secondaryText.opacity(0.45)
                                 : (active || hovering ? model.theme.accent : model.theme.secondaryText))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(hovering && !disabled ? model.theme.selection.opacity(0.65) : Color.clear))
            if badge > 0 && !disabled {
                Text(badge > 99 ? "99+" : "\(badge)")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(model.theme.isDark ? Color(hex: 0x201E1B) : .white)
                    .padding(.horizontal, 3)
                    .frame(width: 12, height: 12)
                    .background(Capsule().fill(model.theme.accent))
                    .offset(x: 2, y: -1)
            }
        }
        .frame(width: 26, height: 26)
        .onHover { if !disabled { hovering = $0 } }
    }
}

// MARK: - Binder

struct BinderView: View {
    @EnvironmentObject var model: AppModel
    @State private var collapsed: Set<String> = []
    @State private var rootDropTargeted = false

    private var visibleRows: [OutlineRow] {
        func walk(_ nodes: [OutlineNode], depth: Int, path: [String]) -> [OutlineRow] {
            var result: [OutlineRow] = []
            for node in nodes {
                let newPath = path + [node.title]
                result.append(OutlineRow(node: node, depth: depth, path: newPath))
                if node.kind == .folder && !collapsed.contains(node.id) {
                    result.append(contentsOf: walk(node.children, depth: depth + 1, path: newPath))
                }
            }
            return result
        }
        return walk(model.outline, depth: 0, path: [])
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(visibleRows) { row in
                        BinderRow(row: row,
                                  isCollapsed: collapsed.contains(row.node.id),
                                  toggleCollapse: { toggleCollapse(row.node.id) })
                    }
                    Color.clear
                        .frame(height: 30)
                        .contentShape(Rectangle())
                        .dropDestination(for: String.self) { items, _ in
                            guard let first = items.first else { return false }
                            model.dropToRoot(first)
                            return true
                        } isTargeted: { rootDropTargeted = $0 }
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            SidebarFooterBar {
                Button { model.addSection() } label: {
                    SidebarFooterIcon(systemName: "plus", disabled: model.currentProject == nil)
                }
                .buttonStyle(.plain)
                .disabled(model.currentProject == nil)
                .help(L("新建小节"))

                Button { model.addFolder() } label: {
                    SidebarFooterIcon(systemName: "folder.badge.plus", disabled: model.currentProject == nil)
                }
                .buttonStyle(.plain)
                .disabled(model.currentProject == nil)
                .help(L("新建卷 / 章"))

                Spacer(minLength: 4)
                Text(LF("%d 字", model.totalWordCount()))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)

                Button { model.openTrashPanel(tab: .project) } label: {
                    SidebarFooterIcon(systemName: "trash",
                                      badge: model.projectTrashItems.count,
                                      disabled: model.currentProject == nil)
                }
                .buttonStyle(.plain)
                .disabled(model.currentProject == nil)
                .help(L("项目回收站"))
                .onAppear { model.refreshProjectTrash() }

                Menu {
                    Button(L("导入 Markdown / TXT…")) { model.importDocument() }
                    Button(L("历史快照…")) { model.openSnapshotPanel() }
                    Divider()
                    Button(L("新建写作项目")) { _ = model.createProject(name: L("未命名项目")) }
                    .disabled(model.currentWork == nil)
                    Divider()
                    Button(L("全部折叠")) { collapseAll() }
                    Button(L("全部展开")) { collapsed.removeAll() }
                } label: {
                    SidebarFooterIcon(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("更多"))
            }
        }
    }

    private func allFolderIDs(_ nodes: [OutlineNode]) -> [String] {
        nodes.flatMap { node in
            node.kind == .folder ? [node.id] + allFolderIDs(node.children) : []
        }
    }

    private func collapseAll() {
        collapsed = Set(allFolderIDs(model.outline))
    }

    private func toggleCollapse(_ id: String) {
        if collapsed.contains(id) {
            collapsed.remove(id)
        } else {
            collapsed.insert(id)
        }
    }
}

struct BinderRow: View {
    @EnvironmentObject var model: AppModel
    let row: OutlineRow
    let isCollapsed: Bool
    let toggleCollapse: () -> Void

    @State private var hovering = false
    @State private var dropTargeted = false
    @FocusState private var renameFocused: Bool

    private var isSelected: Bool {
        if model.selectedBinderNodes.contains(row.node.id) { return true }
        return model.selectedBinderNodes.isEmpty && model.selectedNodeID == row.node.id
    }

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)
            if row.node.kind == .folder {
                Button(action: toggleCollapse) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 12, height: 24)
                }
                .buttonStyle(.plain)
                .opacity(row.node.children.isEmpty ? 0.18 : 0.8)
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 14)
            } else {
                Color.clear.frame(width: 12, height: 1)
                // 文稿标识：用「文」字代替三横线，一眼区分卷与正文。
                Text("文")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .frame(width: 14, height: 14)
                    .background(RoundedRectangle(cornerRadius: 3).stroke(model.theme.hairline, lineWidth: 0.8))
            }

            if model.renamingNodeID == row.node.id {
                TextField("", text: Binding(
                    get: { model.node(id: row.node.id)?.title ?? "" },
                    set: { model.updateNodeTitle(row.node.id, $0) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(model.theme.text)
                .focused($renameFocused)
                .onAppear { renameFocused = true }
                .onSubmit { model.finishRenaming() }
                .onChange(of: renameFocused) { _, focused in
                    if !focused && model.renamingNodeID == row.node.id {
                        model.finishRenaming()
                    }
                }
                .commitOnOutsideClick(isActive: model.renamingNodeID == row.node.id) {
                    model.finishRenaming()
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.fieldBackground))
            } else {
                Text(row.node.title.isEmpty ? "未命名" : row.node.title)
                    .font(.system(size: 13, weight: row.node.kind == .folder ? .medium : .regular))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if row.node.kind == .section, model.wordCount(forSection: row.node.id) > 0 {
                Text("\(model.wordCount(forSection: row.node.id))")
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(
            dropTargeted ? model.theme.accent.opacity(0.18) : (isSelected ? model.theme.selection : (hovering ? model.theme.selection.opacity(0.4) : Color.clear))
        ))
        .contentShape(Rectangle())
        .onTapGesture {
            guard model.renamingNodeID != row.node.id else { return }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.command) || flags.contains(.shift) {
                var ids = model.selectedBinderNodes
                if ids.isEmpty, let current = model.selectedNodeID { ids = [current] }
                if ids.contains(row.node.id) {
                    ids.removeAll { $0 == row.node.id }
                    if ids.isEmpty {
                        model.selectNode(row.node.id)
                        return
                    }
                } else {
                    ids.append(row.node.id)
                }
                model.selectNodes(ids)
            } else {
                model.selectNode(row.node.id)
            }
        }
        .onHover { hovering = $0 }
        .draggable(row.node.id) {
            Text(row.node.title)
                .font(.system(size: 12))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(model.theme.editorBackground)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first else { return false }
            model.dropNode(first, onto: row.node.id)
            return true
        } isTargeted: { targeted in
            dropTargeted = targeted
        }
        .contextMenu {
            if row.node.kind == .folder {
                Button(L("新建小节")) { model.addSection(parentID: row.node.id) }
                Button(L("新建卷 / 章")) { model.addFolder(parentID: row.node.id) }
            } else {
                Button(L("新建小节")) { model.addSection(siblingOf: row.node.id) }
                Button(L("新建卷 / 章")) { model.addFolder(parentID: model.parentID(of: row.node.id)) }
            }
            Divider()
            if model.settings.enableCitation {
                Button(row.node.kind == .folder ? L("生成此范围的参考文献…") : L("生成此节的参考文献…")) {
                    let ids = row.node.kind == .section ? [row.node.id] : OutlineTree.sectionIDs(in: row.node.children)
                    model.openBibliographyDialog(scope: .sections(ids))
                }
            }
            Button(L("作为上下文发给 AI")) {
                model.addOutlineContext(nodeID: row.node.id)
                model.revealAIPanel()
            }
            Button(row.node.kind == .folder ? L("让 AI 梳理这一部分") : L("让 AI 解读这一节")) {
                model.askAIAboutNode(nodeID: row.node.id)
            }
            Divider()
            Button(L("与已选卷一起显示（⌘/⇧ 点选）")) {
                var ids = model.selectedBinderNodes
                if ids.isEmpty, let current = model.selectedNodeID { ids = [current] }
                if !ids.contains(row.node.id) { ids.append(row.node.id) }
                model.selectNodes(ids)
            }
            Button(L("重命名")) { model.beginRenaming(row.node.id) }
            Button(L("移到项目回收站")) { model.deleteNode(row.node.id) }
        }
    }
}

// MARK: - Document Outline

struct DocumentOutlineSidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var folded: Set<String> = []

    private var visibleHeadings: [HeadingItem] {
        var stack: [(level: Int, id: String, folded: Bool)] = []
        var result: [HeadingItem] = []
        for item in model.activeEditor.headings {
            while let last = stack.last, last.level >= item.level {
                stack.removeLast()
            }
            let hidden = stack.contains { $0.folded }
            if !hidden { result.append(item) }
            stack.append((item.level, item.id, folded.contains(item.id)))
        }
        return result
    }

    private func hasChildren(_ item: HeadingItem) -> Bool {
        guard let index = model.activeEditor.headings.firstIndex(where: { $0.id == item.id }) else { return false }
        let next = index + 1
        return next < model.activeEditor.headings.count && model.activeEditor.headings[next].level > item.level
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if model.activeEditor.headings.isEmpty {
                VStack(spacing: 10) {
                    Text(L("当前文档还没有标题"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                    Text(L("在正文中用 ⌥⌘1 / 2 / 3 设置标题，大纲会自动出现在这里。"))
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }
                .padding(.horizontal, 20)
                .padding(.top, 36)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(visibleHeadings) { item in
                                headingRow(item)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 8)
                        .padding(.bottom, 16)
                    }
                    .onChange(of: model.activeEditor.currentHeadingID) { _, newValue in
                        guard let newValue else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            }

            SidebarFooterBar {
                Button { folded = Set(model.activeEditor.headings.map(\.id)) } label: {
                    SidebarFooterIcon(systemName: "arrow.down.to.line", disabled: model.activeEditor.headings.isEmpty)
                }
                .buttonStyle(.plain)
                .disabled(model.activeEditor.headings.isEmpty)
                .help(L("全部折叠"))

                Button { folded.removeAll() } label: {
                    SidebarFooterIcon(systemName: "arrow.up.to.line", disabled: model.activeEditor.headings.isEmpty)
                }
                .buttonStyle(.plain)
                .disabled(model.activeEditor.headings.isEmpty)
                .help(L("全部展开"))

                Spacer(minLength: 0)

                Button { model.showFind() } label: {
                    SidebarFooterIcon(systemName: "magnifyingglass",
                                      disabled: !(model.workspace == .writing && model.hasActiveSession))
                }
                .buttonStyle(.plain)
                .disabled(!(model.workspace == .writing && model.hasActiveSession))
                .help(L("查找…"))
            }
        }
    }

    private func headingRow(_ item: HeadingItem) -> some View {
        let current = item.id == model.activeEditor.currentHeadingID
        return HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(item.level - 1) * 14 + 4, height: 1)
            if hasChildren(item) {
                Button {
                    if folded.contains(item.id) { folded.remove(item.id) } else { folded.insert(item.id) }
                } label: {
                    Image(systemName: folded.contains(item.id) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 12, height: 22)
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            Text(item.title)
                .font(.system(size: 12.5, weight: current ? .medium : .regular))
                .foregroundColor(current ? model.theme.accent : model.theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(current ? model.theme.selection.opacity(0.55) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { model.jumpToHeading(item) }
    }
}

// MARK: - Research (资料区)

/// 资料区侧栏：唯一的资料库 + 库内的文件夹树（文件夹可嵌套）与读书笔记 / 日常笔记 / 收录。
struct ResearchSidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var collapsed: Set<String> = []
    @State private var sortPanelVisible = false

    private enum Dialog: Equatable {
        case renameLibrary(id: String)
        case newFolder(parent: String)
        case renameFolder(path: String)
        case renameNote(id: String)
        case deleteFolder(path: String, count: Int)
        case deleteNote(id: String, title: String)

        var title: String {
            switch self {
            case .renameLibrary: return "重命名资料库"
            case .newFolder: return "新建文件夹"
            case .renameFolder: return "重命名文件夹"
            case .renameNote: return "重命名资料"
            case .deleteFolder: return "删除文件夹"
            case .deleteNote: return "删除资料"
            }
        }

        var message: String {
            switch self {
            case .renameLibrary:
                return L("输入新的资料库名称。")
            case .newFolder:
                return L("文件夹可以层层嵌套，用来按年份、书名或主题整理资料。")
            case .renameFolder:
                return L("输入新的文件夹名称。")
            case .renameNote:
                return L("输入资料在侧栏与引用中显示的标题，不影响正文内容。")
            case .deleteFolder(let path, let count):
                return LF("将把文件夹「%@」及其中的 %d 条资料移到「资料回收站」，之后可在资料栏底部的回收站中恢复。", ResearchSidebarView.lastComponent(of: path), count)
            case .deleteNote(_, let title):
                return LF("将把资料「%@」移到「资料回收站」，之后可在资料栏底部的回收站中恢复。", title)
            }
        }

        var needsText: Bool {
            switch self {
            case .renameLibrary, .newFolder, .renameFolder, .renameNote: return true
            case .deleteFolder, .deleteNote: return false
            }
        }

        var isDestructive: Bool {
            switch self {
            case .deleteFolder, .deleteNote: return true
            default: return false
            }
        }

        var confirmTitle: String {
            switch self {
            case .newFolder: return "新建"
            case .renameLibrary, .renameFolder, .renameNote: return "保存"
            case .deleteFolder, .deleteNote: return "移到回收站"
            }
        }
    }

    @State private var dialog: Dialog? = nil
    @State private var dialogText = ""
    @State private var renamingFolderPath: String? = nil
    @State private var folderRenameText = ""
    @State private var rootDropTargeted = false

    private struct TreeRow: Identifiable {
        enum Content {
            case folder(path: String)
            case note(Note)
        }
        let id: String
        let content: Content
        let depth: Int
    }

    private static func snippet(for note: Note, query: String) -> String {
        guard !query.isEmpty else { return "" }
        let text = note.bodyText.replacingOccurrences(of: "\n", with: " ")
        guard let range = text.range(of: query, options: .caseInsensitive) else { return "" }
        let lower = max(0, text.distance(from: text.startIndex, to: range.lowerBound) - 16)
        let start = text.index(text.startIndex, offsetBy: lower)
        let upper = min(text.count, text.distance(from: text.startIndex, to: range.upperBound) + 32)
        let end = text.index(text.startIndex, offsetBy: upper)
        return (lower > 0 ? "…" : "") + String(text[start..<end]) + (upper < text.count ? "…" : "")
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var projectNotes: [Note] {
        model.notes.filter { $0.project == model.currentResearchID }
    }

    private var searchResults: [Note] {
        guard !trimmedQuery.isEmpty else { return [] }
        let matches = projectNotes.filter { $0.searchableText.localizedCaseInsensitiveContains(trimmedQuery) }
        return ResearchSorting.sortedNotes(matches,
                                           field: model.settings.researchSortField,
                                           ascending: model.settings.researchSortAscending)
    }

    private var sortHelpText: String {
        let field = model.settings.researchSortField
        let direction = model.settings.researchSortAscending ? L("升序") : L("降序")
        return LF("排序方式：%@（%@）", field.displayName, direction)
    }

    private var treeRows: [TreeRow] {
        let notes = projectNotes
        let folders = model.researchFolders
        var childFolders: [String: [String]] = [:]
        for folder in folders {
            let parent = Self.parentPath(of: folder)
            childFolders[parent, default: []].append(folder)
        }
        var notesByFolder: [String: [Note]] = [:]
        for note in notes {
            notesByFolder[note.folder, default: []].append(note)
        }
        var rows: [TreeRow] = []
        func walk(_ parent: String, depth: Int) {
            let subs = (childFolders[parent] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for folder in subs {
                rows.append(TreeRow(id: "folder:" + folder, content: .folder(path: folder), depth: depth))
                if !collapsed.contains(folder) {
                    walk(folder, depth: depth + 1)
                }
            }
            let docs = ResearchSorting.sortedNotes(notesByFolder[parent] ?? [],
                                                   field: model.settings.researchSortField,
                                                   ascending: model.settings.researchSortAscending)
            for note in docs {
                rows.append(TreeRow(id: "note:" + note.id, content: .note(note), depth: depth))
            }
        }
        walk("", depth: 0)
        return rows
    }

    private static func parentPath(of folder: String) -> String {
        guard let slash = folder.lastIndex(of: "/") else { return "" }
        return String(folder[..<slash])
    }

    private static func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    var body: some View {
        VStack(spacing: 8) {
            projectBar
                .padding(.horizontal, 10)
                .padding(.top, 10)
            searchRow
                .padding(.horizontal, 10)
            content
            SidebarFooterBar {
                Menu {
                    Button { model.newNote(kind: .reading) } label: {
                        Label(NoteKind.reading.displayName, systemImage: NoteKind.reading.symbolName)
                    }
                    Button { model.newNote(kind: .daily) } label: {
                        Label(NoteKind.daily.displayName, systemImage: NoteKind.daily.symbolName)
                    }
                    Button { model.newNote(kind: .clip) } label: {
                        Label(L("收录内容"), systemImage: NoteKind.clip.symbolName)
                    }
                    Divider()
                    Button { model.newClipFromClipboard() } label: {
                        Label(L("从剪贴板收录"), systemImage: "doc.on.clipboard")
                    }
                } label: {
                    SidebarFooterIcon(systemName: "plus", disabled: model.currentResearch == nil)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("新建资料"))

                Button { beginNewFolder() } label: {
                    SidebarFooterIcon(systemName: "folder.badge.plus", disabled: model.currentResearch == nil)
                }
                .buttonStyle(.plain)
                .disabled(model.currentResearch == nil)
                .help(L("新建文件夹"))

                Spacer(minLength: 0)

                Button { sortPanelVisible.toggle() } label: {
                    SidebarFooterIcon(systemName: "arrow.up.arrow.down",
                                      active: sortPanelVisible,
                                      disabled: model.currentResearch == nil)
                }
                .buttonStyle(.plain)
                .disabled(model.currentResearch == nil)
                .help(sortHelpText)
                .popover(isPresented: $sortPanelVisible, arrowEdge: .top) {
                    ResearchSortPanel(isPresented: $sortPanelVisible)
                        .environmentObject(model)
                }

                Button { model.openTrashPanel(tab: .research) } label: {
                    SidebarFooterIcon(systemName: "trash", badge: model.trashedNotes.count)
                }
                .buttonStyle(.plain)
                .help(L("资料回收站"))

                Menu {
                    Button(L("重命名资料库…")) { beginDialog(.renameLibrary(id: model.currentResearchID)) }
                    Divider()
                    Button(L("导入 Markdown / TXT…")) { model.importDocument() }
                } label: {
                    SidebarFooterIcon(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("更多"))
            }
        }
        .alert(dialogTitle, isPresented: Binding(get: { dialog != nil }, set: { if !$0 { dialog = nil } })) {
            if let current = dialog {
                if current.needsText {
                    TextField(L("名称"), text: $dialogText)
                }
                Button(L("取消"), role: .cancel) {}
                Button(current.confirmTitle, role: current.isDestructive ? .destructive : nil) {
                    perform(current)
                }
            }
        } message: {
            Text(dialogMessage)
        }
        .onAppear { model.refreshNotesFromDisk() }
    }

    private var projectBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "books.vertical")
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.accent)
            Text(model.currentResearchName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(model.theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground.opacity(0.65)))
        .help(L("资料库"))
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                TextField(L("搜索资料"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
        }
    }

    @ViewBuilder private var content: some View {
        if !trimmedQuery.isEmpty {
            if searchResults.isEmpty {
                Text(L("没有匹配的资料"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(.top, 28)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(searchResults) { note in
                            NoteRow(note: note, depth: 0,
                                    highlight: trimmedQuery,
                                    searchSnippet: Self.snippet(for: note, query: trimmedQuery),
                                    onRename: { beginDialog(.renameNote(id: $0)) },
                                    onDelete: { beginDialog(.deleteNote(id: $0.id, title: $0.displayTitle)) })
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 16)
                }
            }
        } else if projectNotes.isEmpty && treeRows.isEmpty {
            emptyState
        } else {
            GeometryReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(treeRows) { row in
                            switch row.content {
                            case .folder(let path):
                                ResearchFolderRow(
                                    path: path,
                                    name: Self.lastComponent(of: path),
                                    depth: row.depth,
                                    isCollapsed: collapsed.contains(path),
                                    isSelected: isFolderSelected(path),
                                    isRenaming: renamingFolderPath == path,
                                    renamingText: $folderRenameText,
                                    onToggle: { toggleCollapse(path) },
                                    onSelect: { model.openResearchFolder(path) },
                                    onBeginRename: {
                                        folderRenameText = Self.lastComponent(of: path)
                                        renamingFolderPath = path
                                    },
                                    onSubmitRename: { commitFolderRename(path: path) },
                                    onNewNote: { kind in model.newNote(kind: kind, inFolder: path) },
                                    onNewFolder: { beginNewFolder(parent: path) },
                                    onDelete: {
                                        let prefix = path + "/"
                                        let count = model.notes.filter { $0.project == model.currentResearchID && ($0.folder == path || $0.folder.hasPrefix(prefix)) }.count
                                        dialog = .deleteFolder(path: path, count: count)
                                    }
                                )
                            case .note(let note):
                                NoteRow(note: note, depth: row.depth,
                                        onRename: { beginDialog(.renameNote(id: $0)) },
                                        onDelete: { beginDialog(.deleteNote(id: $0.id, title: $0.displayTitle)) })
                            }
                        }
                        // 列表空白区域与底部留白都可作为根目录投放区：把文件夹拖到这里即与顶层文件夹平级。
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .overlay {
                                if rootDropTargeted {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.to.line")
                                            .font(.system(size: 10, weight: .medium))
                                        Text(L("移到根目录"))
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundColor(model.theme.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.accent.opacity(0.10)))
                                }
                            }
                            .dropDestination(for: String.self) { items, _ in
                                model.dropResearchItems(items, into: "")
                            } isTargeted: { rootDropTargeted = $0 }
                    }
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(LF("「%@」里还没有资料", model.currentResearchName))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .multilineTextAlignment(.center)
            Text(L("读书笔记、日常笔记、收录的内容\n都可以放进这个资料库。"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            HStack(spacing: 6) {
                ForEach(NoteKind.allCases) { kind in
                    Button {
                        model.newNote(kind: kind)
                    } label: {
                        Text(kind.displayName)
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func isFolderSelected(_ path: String) -> Bool {
        model.isResearchFolderSelected(path)
    }

    private func toggleCollapse(_ path: String) {
        if collapsed.contains(path) {
            collapsed.remove(path)
        } else {
            collapsed.insert(path)
        }
    }

    private func beginNewFolder(parent: String? = nil) {
        dialogText = L("新文件夹")
        dialog = .newFolder(parent: parent ?? model.currentResearchFolder)
    }

    /// 双击行内改名：回车或失焦提交；名字为空或没变时直接退出编辑。
    private func commitFolderRename(path: String) {
        guard renamingFolderPath == path else { return }
        let newName = folderRenameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingFolderPath = nil
        guard !newName.isEmpty, newName != Self.lastComponent(of: path) else { return }
        model.renameResearchFolder(path: path, newName: newName)
    }

    private func beginDialog(_ target: Dialog) {
        switch target {
        case .renameLibrary(let id):
            dialogText = model.researchProjects.first(where: { $0.id == id })?.name ?? ""
        case .newFolder(let parent):
            dialogText = L("新文件夹")
            dialog = .newFolder(parent: parent)
            return
        case .renameFolder(let path):
            dialogText = Self.lastComponent(of: path)
        case .renameNote(let id):
            dialogText = model.notes.first(where: { $0.id == id })?.displayTitle ?? ""
        case .deleteFolder, .deleteNote:
            break
        }
        dialog = target
    }

    private func perform(_ target: Dialog) {
        let name = dialogText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .renameLibrary:
            model.renameResearchLibrary(name: name)
        case .newFolder(let parent):
            model.createResearchFolder(parentFolder: parent, name: name)
        case .renameFolder(let path):
            model.renameResearchFolder(path: path, newName: name)
        case .renameNote(let id):
            model.renameNote(id: id, title: name)
        case .deleteFolder(let path, _):
            model.deleteResearchFolder(path: path)
        case .deleteNote(let id, _):
            model.deleteNote(noteID: id)
        }
    }

    private var dialogTitle: String {
        dialog?.title ?? ""
    }

    private var dialogMessage: String {
        dialog?.message ?? ""
    }
}

struct ResearchFolderRow: View {
    @EnvironmentObject var model: AppModel
    let path: String
    let name: String
    let depth: Int
    let isCollapsed: Bool
    let isSelected: Bool
    let isRenaming: Bool
    @Binding var renamingText: String
    let onToggle: () -> Void
    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onSubmitRename: () -> Void
    let onNewNote: (NoteKind) -> Void
    let onNewFolder: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false
    @State private var dropTargeted = false
    @FocusState private var renameFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: CGFloat(depth) * 14, height: 1)
            Button(action: onToggle) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 12, height: 24)
            }
            .buttonStyle(.plain)
            Image(systemName: "folder.fill")
                .font(.system(size: 11))
                .foregroundColor(model.theme.accent.opacity(0.82))
                .frame(width: 15)
            if isRenaming {
                TextField("", text: $renamingText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .focused($renameFocused)
                    .onAppear { renameFocused = true }
                    .onSubmit { onSubmitRename() }
                    .onChange(of: renameFocused) { _, focused in
                        if !focused { onSubmitRename() }
                    }
                    .commitOnOutsideClick(isActive: isRenaming) { onSubmitRename() }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.fieldBackground))
            } else {
                Text(name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 2)
        }
        .padding(.horizontal, 6)
        .frame(height: 27)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(
            dropTargeted ? model.theme.accent.opacity(0.18)
                : (isSelected ? model.theme.selection : (hovering ? model.theme.selection.opacity(0.4) : Color.clear))
        ))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard !isRenaming else { return }
            onBeginRename()
        }
        .onTapGesture {
            guard !isRenaming else { return }
            onSelect()
        }
        .onHover { hovering = $0 }
        .help(L("资料文件夹 · 点击合并显示其中全部资料；拖动可移动位置，右键可新建、重命名或删除；双击可直接改名"))
        .draggable("ai-folder:\(path)") {
            HStack(spacing: 5) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.accent.opacity(0.82))
                Text(name)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(model.theme.editorBackground)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .dropDestination(for: String.self) { items, _ in
            model.dropResearchItems(items, into: path)
        } isTargeted: { dropTargeted = $0 }
        .contextMenu {
            Button(L("连续显示全部资料")) { model.openResearchFolder(path) }
            Divider()
            Button(L("新建读书笔记")) { onNewNote(.reading) }
            Button(L("新建日常笔记")) { onNewNote(.daily) }
            Button(L("收录内容")) { onNewNote(.clip) }
            Divider()
            Button(L("把整个文件夹发给 AI")) {
                model.addResearchFolderContext(folder: path)
            }
            Menu(L("移到文件夹")) {
                Button(L("根目录")) { model.moveResearchFolder(path: path, toParent: "") }
                ForEach(model.researchFolders.filter { $0 != path && !$0.hasPrefix(path + "/") }, id: \.self) { folder in
                    Button(folder) { model.moveResearchFolder(path: path, toParent: folder) }
                }
            }
            Divider()
            Button(L("新建子文件夹")) { onNewFolder() }
            Button(L("重命名…")) { onBeginRename() }
            Button(L("删除文件夹…"), role: .destructive) { onDelete() }
        }
    }
}

struct NoteRow: View {
    @EnvironmentObject var model: AppModel
    let note: Note
    var depth: Int = 0
    var highlight: String = ""
    var searchSnippet: String = ""
    var onRename: ((String) -> Void)? = nil
    var onDelete: ((Note) -> Void)? = nil
    @State private var hovering = false

    private var isSelected: Bool {
        model.isNoteRowSelected(note.id)
    }

    /// 把搜索命中的字用主题强调色与底色标出。
    private func marked(_ text: String, size: CGFloat, weight: Font.Weight = .regular, color: Color? = nil) -> Text {
        let base = color ?? model.theme.text
        let font: Font = .system(size: size, weight: weight)
        guard !highlight.isEmpty, !text.isEmpty else {
            return Text(text).font(font).foregroundColor(base)
        }
        let needle = highlight.lowercased()
        let haystack = text.lowercased()
        var result = Text("")
        var cursor = haystack.startIndex
        while let hit = haystack.range(of: needle, range: cursor..<haystack.endIndex) {
            let before = text[cursor..<hit.lowerBound]
            let matched = text[hit]
            if !before.isEmpty {
                result = result + Text(before).font(font).foregroundColor(base)
            }
            result = result + Text(matched)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(model.theme.accent)
                .underline(true, color: model.theme.accent.opacity(0.7))
            cursor = hit.upperBound
        }
        if cursor < text.endIndex {
            result = result + Text(text[cursor...]).font(font).foregroundColor(base)
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Color.clear.frame(width: CGFloat(depth) * 14, height: 1)
                Image(systemName: note.kind.symbolName)
                    .font(.system(size: 9.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.9))
                    .frame(width: 14)
                marked(note.displayTitle, size: 12.5, weight: .medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
            }
            // 侧栏只显示资料标题；搜索时额外显示命中片段，便于看清命中位置。
            if !searchSnippet.isEmpty {
                HStack(spacing: 4) {
                    Color.clear.frame(width: CGFloat(depth) * 14 + 18, height: 1)
                    marked(searchSnippet, size: 10.5, color: model.theme.secondaryText)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? model.theme.selection : (hovering ? model.theme.selection.opacity(0.4) : Color.clear)))
        .contentShape(Rectangle())
        .onTapGesture {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.command) || flags.contains(.shift) {
                model.toggleResearchNoteSelection(note.id)
            } else {
                model.openNote(id: note.id)
            }
        }
        .onHover { hovering = $0 }
        .draggable("ai-note:\(note.id)") {
            HStack(spacing: 5) {
                Image(systemName: note.kind.symbolName)
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.accent)
                Text(note.displayTitle)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(model.theme.editorBackground)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .contextMenu {
            Button(L("与所选资料合并显示（⌘/⇧ 点选）")) {
                model.toggleResearchNoteSelection(note.id)
            }
            Divider()
            Button(L("作为上下文发给 AI")) {
                model.addNoteContext(noteID: note.id)
                model.revealAIPanel()
            }
            Button(L("让 AI 解读")) {
                model.askAIAboutNote(noteID: note.id)
            }
            Divider()
            Menu(L("移到文件夹")) {
                Button(L("根目录")) { model.moveNoteToFolder(noteID: note.id, folder: "") }
                ForEach(model.researchFolders.filter { $0 != note.folder }, id: \.self) { folder in
                    Button(folder) { model.moveNoteToFolder(noteID: note.id, folder: folder) }
                }
            }
            Button(L("重命名…")) { onRename?(note.id) }
            Divider()
            Button(L("删除"), role: .destructive) {
                if let onDelete { onDelete(note) } else { model.deleteNote(noteID: note.id) }
            }
        }
    }
}
