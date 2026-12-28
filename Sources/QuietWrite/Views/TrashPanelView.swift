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

/// 回收站面板：写作项目与资料各自独立的回收站，分别恢复或彻底删除。
struct TrashPanelView: View {
    @EnvironmentObject var model: AppModel
    @State private var pendingDeleteID: String? = nil
    @State private var confirmEmpty = false

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private var tab: TrashTab { model.trashPanelTab }

    private var itemsEmpty: Bool {
        tab == .project ? model.projectTrashItems.isEmpty : model.trashedNotes.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("回收站"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer()
                Button(L("关闭")) { model.trashPanelVisible = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.accent)
                    .keyboardShortcut(.cancelAction)
            }

            Picker("", selection: Binding(get: { model.trashPanelTab }, set: { newTab in
                model.trashPanelTab = newTab
                pendingDeleteID = nil
                confirmEmpty = false
            })) {
                ForEach(TrashTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(tab == .project
                 ? L("项目回收站只属于当前创作项目。删除的小节或卷 / 章会先移到这里，可恢复到原来的位置。")
                 : L("资料回收站只属于资料区。删除的资料、文件夹或资料项目会先移到这里，可恢复到原来的位置。"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if itemsEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 20))
                        .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    Text(tab == .project ? L("项目回收站是空的") : L("资料回收站是空的"))
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        if tab == .project {
                            ForEach(model.projectTrashItems) { item in
                                row(
                                    title: item.title,
                                    subtitle: projectSubtitle(item),
                                    isConfirming: pendingDeleteID == item.id,
                                    onRestore: { model.restoreTrashedProjectItem(itemID: item.id) },
                                    onDelete: {
                                        if pendingDeleteID == item.id {
                                            model.permanentlyDeleteProjectTrashItem(itemID: item.id)
                                            pendingDeleteID = nil
                                        } else {
                                            pendingDeleteID = item.id
                                        }
                                    }
                                )
                            }
                        } else {
                            ForEach(model.trashedNotes) { item in
                                row(
                                    title: item.title,
                                    subtitle: researchSubtitle(item),
                                    isConfirming: pendingDeleteID == item.id,
                                    onRestore: { model.restoreTrashedResearchItem(itemID: item.id) },
                                    onDelete: {
                                        if pendingDeleteID == item.id {
                                            model.permanentlyDeleteTrashedNote(itemID: item.id)
                                            pendingDeleteID = nil
                                        } else {
                                            pendingDeleteID = item.id
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if confirmEmpty {
                    Text(LF("确认清空全部%@？此操作不可撤销。", tab.title))
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                    SmallActionButton(title: L("确认清空")) {
                        if tab == .project {
                            model.emptyProjectTrash()
                        } else {
                            model.emptyTrash()
                        }
                        confirmEmpty = false
                    }
                    SmallActionButton(title: L("取消")) { confirmEmpty = false }
                } else {
                    SmallActionButton(title: LF("清空%@", tab.title), disabled: itemsEmpty) {
                        confirmEmpty = true
                    }
                }
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 520, height: 470)
        .background(model.theme.windowBackground)
        .onAppear {
            model.refreshTrash()
            model.refreshProjectTrash()
        }
    }

    private func projectSubtitle(_ item: ProjectTrashItem) -> String {
        var parts = [LF("%@ · %d 个小节", item.kindLabel, item.sectionCount)]
        if let parent = item.parentTitle, !parent.isEmpty {
            parts.append(LF("原位置：%@", parent))
        } else {
            parts.append(L("原位置：项目根目录"))
        }
        parts.append(LF("删除于 %@", Self.formatter.string(from: item.deletedAt)))
        return parts.joined(separator: " · ")
    }

    private func researchSubtitle(_ item: TrashItem) -> String {
        let position: String
        if item.kind == .note {
            position = LF("原位置：%@", model.researchProjectName(item.projectID ?? ""))
        } else if let pid = item.projectID {
            position = LF("原位置：%@", model.researchProjectName(pid))
        } else {
            position = item.kind.label
        }
        return LF("%@ · %@ · 删除于 %@", item.kind.label, position, Self.formatter.string(from: item.deletedAt))
    }

    private func row(title: String, subtitle: String, isConfirming: Bool, onRestore: @escaping () -> Void, onDelete: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            SmallActionButton(title: L("恢复"), action: onRestore)
            SmallActionButton(title: isConfirming ? L("确认彻底删除") : L("彻底删除"), action: onDelete)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
    }
}
