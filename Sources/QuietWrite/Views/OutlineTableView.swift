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

/// 结构视图：借鉴 Scrivener 的「标题和摘要」一体列 + 文件夹/文稿同列呈现，
/// 同时保留 Quill 自己的优点：摘要可直接书写、状态与字数目标可编辑、点击标题即进入正文。
struct OutlineTableView: View {
    @EnvironmentObject var model: AppModel
    @State private var collapsed: Set<String> = []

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

    private var sectionCount: Int {
        OutlineTree.sectionIDs(in: model.outline).count
    }

    var body: some View {
        ZStack {
            model.theme.editorBackground
            if model.outline.isEmpty {
                EmptyStateHint(title: L("还没有结构"), subtitle: L("在左侧新建小节，结构会出现在这里。"))
            } else {
                VStack(spacing: 0) {
                    subBar
                    HLine()
                    header
                    HLine()
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visibleRows) { row in
                                OutlineTableRow(
                                    row: row,
                                    isCollapsed: collapsed.contains(row.node.id),
                                    toggleCollapse: { toggle(row.node.id) }
                                )
                                HLine().opacity(0.5)
                            }
                        }
                    }
                }
            }
        }
    }

    private var subBar: some View {
        HStack(spacing: 10) {
            Text(L("结构"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(model.theme.text)
            Text("·")
                .foregroundColor(model.theme.secondaryText.opacity(0.6))
            Text(model.currentProject?.name ?? L("未命名项目"))
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
            Text(LF("%d 个小节", sectionCount))
                .font(.system(size: 11))
                .foregroundColor(model.theme.secondaryText.opacity(0.8))
            Spacer()
            Button(L("展开全部")) { collapsed.removeAll() }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(model.theme.accent)
            Button(L("收起全部")) {
                collapsed = Set(model.outline.filter { $0.kind == .folder }.map { $0.id })
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundColor(model.theme.secondaryText)
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(L("标题和摘要")).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("状态")).frame(width: 86, alignment: .leading)
            Text(L("字数 / 目标")).frame(width: 112, alignment: .trailing)
            Text(L("节类型")).frame(width: 70, alignment: .leading)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(model.theme.secondaryText)
        .padding(.horizontal, 28)
        .padding(.vertical, 10)
    }

    private func toggle(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }
}

struct OutlineTableRow: View {
    @EnvironmentObject var model: AppModel
    let row: OutlineRow
    let isCollapsed: Bool
    let toggleCollapse: () -> Void
    @State private var hovering = false

    private var isFolder: Bool { row.node.kind == .folder }

    private var isSelected: Bool {
        model.selectedNodeID == row.node.id && (model.workspace == .writing || model.workspace == .outline)
    }

    private var folderWordCount: Int {
        OutlineTree.sectionIDs(in: row.node.children).reduce(0) { $0 + model.wordCount(forSection: $1) }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // 标题和摘要合在一列，像 Scrivener 一样自然：标题在上，摘要可直接在下方书写。
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Color.clear.frame(width: CGFloat(max(0, row.depth - 1)) * 14, height: 1)
                    if isFolder {
                        Button(action: toggleCollapse) {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundColor(model.theme.secondaryText)
                                .frame(width: 12, height: 22)
                        }
                        .buttonStyle(.plain)
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.accent.opacity(0.85))
                            .frame(width: 15)
                    } else {
                        Color.clear.frame(width: 12, height: 1)
                        Image(systemName: "doc.text")
                            .font(.system(size: 10.5))
                            .foregroundColor(model.theme.secondaryText.opacity(0.85))
                            .frame(width: 15)
                    }
                    Button {
                        model.selectNode(row.node.id)
                    } label: {
                        Text(row.node.title.isEmpty ? "未命名" : row.node.title)
                            .font(.system(size: isFolder ? 13 : 12.8, weight: isFolder ? .semibold : .medium))
                            .foregroundColor(isSelected ? model.theme.accent : model.theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }

                TextField(isFolder ? L("写下这一卷的摘要…") : L("写下这一节的摘要…"), text: Binding(
                    get: { model.node(id: row.node.id)?.synopsis ?? "" },
                    set: { model.updateSynopsis(row.node.id, $0) }
                ), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1...3)
                .padding(.leading, 32 + CGFloat(max(0, row.depth - 1)) * 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 12)

            Menu {
                ForEach(SectionStatus.allCases, id: \.self) { status in
                    Button(status.displayName) { model.updateStatus(row.node.id, status) }
                }
            } label: {
                Text((model.node(id: row.node.id)?.status ?? .draft).displayName)
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(model.theme.fieldBackground))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 86, alignment: .leading)

            if isFolder {
                Text("\(folderWordCount)")
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 112, alignment: .trailing)
            } else {
                HStack(spacing: 4) {
                    Text("\(model.wordCount(forSection: row.node.id))")
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.text)
                        .frame(minWidth: 36, alignment: .trailing)
                    Text("/")
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    TextField(L("目标"), text: Binding(
                        get: {
                            if let target = model.node(id: row.node.id)?.wordTarget { return String(target) }
                            return ""
                        },
                        set: { newValue in
                            let digits = newValue.filter { $0.isNumber }
                            model.updateWordTarget(row.node.id, digits.isEmpty ? nil : Int(digits))
                        }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 46)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.fieldBackground.opacity(hovering ? 1 : 0.55)))
                    .multilineTextAlignment(.trailing)
                }
                .frame(width: 112, alignment: .trailing)
            }

            Text(isFolder ? L("文件夹") : L("文稿"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .frame(width: 70, alignment: .leading)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(
            isSelected ? model.theme.selection.opacity(0.35)
                : (hovering ? model.theme.selection.opacity(0.18)
                    : (isFolder ? model.theme.fieldBackground.opacity(0.35) : Color.clear))
        )
        .onHover { hovering = $0 }
        .contextMenu {
            if isFolder {
                Button(L("新建小节")) { model.addSection(parentID: row.node.id) }
                Button(L("新建卷 / 章")) { model.addFolder(parentID: row.node.id) }
            } else {
                Button(L("新建小节")) { model.addSection(siblingOf: row.node.id) }
                Button(L("新建卷 / 章")) { model.addFolder(parentID: model.parentID(of: row.node.id)) }
            }
            Divider()
            Button(L("作为上下文发给 AI")) {
                model.addOutlineContext(nodeID: row.node.id)
                model.revealAIPanel()
            }
            Button(row.node.kind == .folder ? L("让 AI 梳理这一部分") : L("让 AI 解读这一节")) {
                model.askAIAboutNode(nodeID: row.node.id)
            }
            Divider()
            Button(L("重命名")) { model.beginRenaming(row.node.id) }
            Button(L("移到项目回收站")) { model.deleteNode(row.node.id) }
        }
    }
}
