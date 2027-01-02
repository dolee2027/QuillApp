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

/// 资料栏排序弹出面板：自然排序 / 按文件名 / 按创建时间；点击当前字段切换升 / 降序。
struct ResearchSortPanel: View {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("排序方式"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.top, 3)
                .padding(.bottom, 2)
            ForEach(ResearchSortField.allCases) { field in
                ResearchSortOptionRow(field: field,
                                      isSelected: model.settings.researchSortField == field,
                                      ascending: model.settings.researchSortAscending) {
                    let current = model.settings
                    if current.researchSortField == field {
                        model.setResearchSort(field: field, ascending: !current.researchSortAscending)
                    } else {
                        model.setResearchSort(field: field, ascending: field.defaultAscending)
                        isPresented = false
                    }
                }
            }
        }
        .padding(6)
        .frame(width: 196)
        .background(RoundedRectangle(cornerRadius: 12).fill(model.theme.floatingBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.38 : 0.14), radius: 12, y: 4)
    }
}

/// 排序面板的一行：字段图标 + 名称；选中行右侧显示升 / 降方向。
private struct ResearchSortOptionRow: View {
    @EnvironmentObject var model: AppModel
    let field: ResearchSortField
    let isSelected: Bool
    let ascending: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: field.symbolName)
                    .font(.system(size: 11.5))
                    .foregroundColor(isSelected ? model.theme.accent : model.theme.secondaryText)
                    .frame(width: 16)
                Text(field.displayName)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: ascending ? "arrow.up" : "arrow.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(model.theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(isSelected ? model.theme.selection.opacity(0.55)
                                 : (hovering ? model.theme.selection.opacity(0.35) : Color.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(rowHelp)
    }

    private var rowHelp: String {
        let base = field.hint
        return isSelected ? base + L("；再次点击切换升序 / 降序") : base
    }
}
