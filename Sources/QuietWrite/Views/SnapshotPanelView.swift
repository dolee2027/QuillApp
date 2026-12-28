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

/// 项目历史快照面板：查看、恢复或删除编辑前自动生成的快照。
struct SnapshotPanelView: View {
    @EnvironmentObject var model: AppModel
    @State private var pendingRestoreID: String? = nil
    @State private var pendingDeleteID: String? = nil

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("历史快照"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer()
                Button(L("关闭")) { model.snapshotPanelVisible = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(model.theme.accent)
                    .keyboardShortcut(.cancelAction)
            }
            Text(L("每次会话首次编辑前自动拍一份快照（保留最近 20 份）。恢复前会先为当前状态再拍一份，避免误操作。"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if model.snapshots.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 20))
                        .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    Text(L("还没有历史快照"))
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.secondaryText)
                    Text(L("开始编辑并保存后会自动生成第一份快照"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.snapshots) { item in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Self.formatter.string(from: item.date))
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(model.theme.text)
                                    Text(LF("%d 个小节", item.sectionCount))
                                        .font(.system(size: 10.5))
                                        .foregroundColor(model.theme.secondaryText)
                                }
                                Spacer(minLength: 8)
                                SmallActionButton(title: pendingRestoreID == item.id ? L("确认恢复？") : L("恢复")) {
                                    if pendingRestoreID == item.id {
                                        pendingRestoreID = nil
                                        model.restoreSnapshot(id: item.id)
                                    } else {
                                        pendingRestoreID = item.id
                                        pendingDeleteID = nil
                                    }
                                }
                                SmallActionButton(title: pendingDeleteID == item.id ? L("确认删除？") : L("删除")) {
                                    if pendingDeleteID == item.id {
                                        pendingDeleteID = nil
                                        model.deleteSnapshot(id: item.id)
                                    } else {
                                        pendingDeleteID = item.id
                                        pendingRestoreID = nil
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.6)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 480, height: 440)
        .background(model.theme.windowBackground)
        .onAppear { model.refreshSnapshots() }
    }
}
