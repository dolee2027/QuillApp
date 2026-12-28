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

/// 计划卡片：显示写作计划的步骤清单、执行状态与每一步产出。
/// 绝不自动改稿——每一步产出由作者点「插入正文」或「替换选区」写回。
struct AIPlanCardView: View {
    @EnvironmentObject var model: AppModel
    let messageID: String
    let plan: AIPlan

    private var editable: Bool { plan.state != .running && !model.isStreamingAI }

    private var displayLabels: [String: String] {
        Dictionary(uniqueKeysWithValues: model.notes.map { ($0.id, $0.citationLabel) })
    }

    private func displayOutput(_ text: String) -> String {
        CitationMarkup.strip(in: text) { id in displayLabels[id] ?? L("〔未找到的资料〕") }
    }

    private var planFullText: String {
        var lines: [String] = [LF("写作计划：%@", plan.title)]
        let intro = plan.intro.trimmingCharacters(in: .whitespacesAndNewlines)
        if !intro.isEmpty { lines.append(intro) }
        for (index, step) in plan.steps.enumerated() where step.status == .done {
            let output = step.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !output.isEmpty {
                lines.append("\(index + 1). \(step.title)\n\(output)")
            }
        }
        return lines.joined(separator: "\n\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            let intro = plan.intro.trimmingCharacters(in: .whitespacesAndNewlines)
            if !intro.isEmpty {
                Text(intro)
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                    stepRow(index: index, step: step)
                }
            }
            HLine().opacity(0.8)
            actionRow
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(model.theme.planSurface))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(model.theme.accent.opacity(plan.state == .running ? 0.42 : 0.22), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "list.bullet.clipboard")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(model.theme.accent)
            Text(plan.title)
                .font(.custom("STSongti-SC-Bold", size: 14))
                .foregroundColor(model.theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(stateLabel)
                .font(.system(size: 10.5, weight: plan.state == .running ? .medium : .regular))
                .foregroundColor(stateColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(stateColor.opacity(0.12)))
                .fixedSize()
        }
    }

    private var stateLabel: String {
        switch plan.state {
        case .ready: return "待执行"
        case .running: return "执行中 \(plan.completedCount)/\(max(1, plan.selectedCount))"
        case .done: return "已完成"
        case .stopped: return "已停止"
        }
    }

    private var stateColor: Color {
        switch plan.state {
        case .ready: return model.theme.secondaryText
        case .running: return model.theme.accent
        case .done: return model.theme.aiSuccess
        case .stopped: return model.theme.aiWarning
        }
    }

    private func stepRow(index: Int, step: AIPlanStep) -> some View {
        let hasOutput = !step.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let detail = step.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let showDetail = !detail.isEmpty && (plan.state == .ready || step.status == .pending || step.status == .failed || step.status == .skipped)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 5) {
                stepIndicator(step: step)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("\(index + 1).")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(model.theme.secondaryText)
                        Text(step.title)
                            .font(.system(size: 12.5, weight: step.status == .skipped ? .regular : .medium))
                            .foregroundColor(step.status == .skipped ? model.theme.secondaryText : model.theme.text)
                            .strikethrough(step.status == .skipped, color: model.theme.secondaryText.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(step.kind.title)
                            .font(.system(size: 9.5))
                            .foregroundColor(model.theme.secondaryText.opacity(0.9))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(model.theme.chipFill.opacity(0.85)))
                            .fixedSize()
                    }
                    if showDetail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundColor(model.theme.secondaryText)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if step.status == .running || hasOutput || step.errorText != nil {
                stepOutput(step: step)
            }
        }
        .opacity(step.status == .skipped ? 0.72 : 1)
    }

    @ViewBuilder private func stepIndicator(step: AIPlanStep) -> some View {
        switch step.status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(model.theme.aiSuccess)
                .frame(width: 16, height: 18)
        case .running:
            AIStreamProgressRing()
                .frame(width: 16, height: 18)
        case .failed:
            Button {
                model.retryPlanStep(messageID: messageID, stepID: step.id)
            } label: {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.aiWarning)
                    .frame(width: 16, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(model.isStreamingAI)
            .help(L("重试这一步"))
        case .skipped:
            Button {
                model.togglePlanStep(messageID: messageID, stepID: step.id)
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText.opacity(0.7))
                    .frame(width: 16, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(!editable || plan.state == .done)
            .help(L("重新勾选这一步"))
        case .pending:
            Button {
                model.togglePlanStep(messageID: messageID, stepID: step.id)
            } label: {
                Image(systemName: step.selected ? "checkmark.circle" : "circle")
                    .font(.system(size: 12))
                    .foregroundColor(step.selected ? model.theme.accent : model.theme.secondaryText.opacity(0.7))
                    .frame(width: 16, height: 18)
            }
            .buttonStyle(.plain)
            .disabled(!editable || plan.state == .done)
            .help(step.selected ? L("点击跳过这一步") : L("点击勾选这一步"))
        }
    }

    private func stepOutput(step: AIPlanStep) -> some View {
        let trimmed = step.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            if step.status == .running && trimmed.isEmpty {
                Text(L("正在执行这一步…"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            } else if !trimmed.isEmpty {
                Group {
                    if step.status == .running {
                        Text(step.output + "▍")
                    } else {
                        Text(displayOutput(step.output))
                    }
                }
                .font(.custom("STSongti-SC-Regular", size: 13.5))
                .foregroundColor(model.theme.text)
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.editorBackground.opacity(model.theme.isDark ? 0.55 : 0.82)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
            }
            if let error = step.errorText, !error.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 10.5))
                        .padding(.top, 1)
                    Text(error)
                        .font(.system(size: 11.5))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(model.theme.aiWarning)
            }
            if step.status != .running && !trimmed.isEmpty {
                stepActions(step: step)
            }
        }
        .padding(.leading, 21)
    }

    private func stepActions(step: AIPlanStep) -> some View {
        HStack(spacing: 2) {
            AITextActionButton(title: L("复制")) {
                model.copyAIText(step.output)
            }
            AITextActionButton(title: L("插入正文"), disabled: !model.canEditWritingDocument) {
                model.insertAIText(step.output)
            }
            AITextActionButton(title: L("替换选区"), disabled: !model.canEditWritingDocument) {
                model.replaceWithAIText(step.output, captured: plan.target)
            }
            if editable {
                AITextActionButton(title: L("重新生成")) {
                    model.retryPlanStep(messageID: messageID, stepID: step.id)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var actionRow: some View {
        switch plan.state {
        case .ready:
            HStack(spacing: 2) {
                SmallActionButton(title: L("按计划开始"), prominent: true, disabled: plan.selectedCount == 0 || model.isStreamingAI) {
                    model.executePlan(messageID: messageID)
                }
                SmallActionButton(title: L("调整计划"), disabled: model.isStreamingAI) {
                    model.adjustPlan(messageID: messageID)
                }
                SmallActionButton(title: L("丢弃"), disabled: model.isStreamingAI) {
                    model.discardPlan(messageID: messageID)
                }
                Spacer(minLength: 0)
                Text(LF("勾选 %d/%d", plan.selectedCount, plan.steps.count))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
            }
        case .running:
            HStack(spacing: 2) {
                SmallActionButton(title: L("停止")) {
                    model.stopPlan()
                }
                Spacer(minLength: 0)
                Text(L("逐步执行，不会自动改动正文"))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
            }
        case .done:
            HStack(spacing: 2) {
                SmallActionButton(title: L("复制全文")) {
                    model.copyAIText(planFullText)
                }
                SmallActionButton(title: L("作为上下文")) {
                    model.addMessageContext(messageID: messageID)
                }
                SmallActionButton(title: L("重新规划"), disabled: model.isStreamingAI) {
                    model.regeneratePlan(messageID: messageID)
                }
                Spacer(minLength: 0)
                SmallActionButton(title: L("丢弃")) {
                    model.discardPlan(messageID: messageID)
                }
            }
        case .stopped:
            HStack(spacing: 2) {
                SmallActionButton(title: L("继续执行"), prominent: true, disabled: plan.selectedCount == 0 || model.isStreamingAI) {
                    model.executePlan(messageID: messageID)
                }
                SmallActionButton(title: L("调整计划"), disabled: model.isStreamingAI) {
                    model.adjustPlan(messageID: messageID)
                }
                SmallActionButton(title: L("重新规划"), disabled: model.isStreamingAI) {
                    model.regeneratePlan(messageID: messageID)
                }
                Spacer(minLength: 0)
                SmallActionButton(title: L("丢弃"), disabled: model.isStreamingAI) {
                    model.discardPlan(messageID: messageID)
                }
            }
        }
    }
}
