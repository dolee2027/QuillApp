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

struct AIPanelView: View {
    @EnvironmentObject var model: AppModel
    private let bottomID = "ai-scroll-bottom"

    private var planProgressToken: Int {
        model.messages.last?.plan?.steps.reduce(0) { $0 + $1.output.count } ?? 0
    }

    var body: some View {
        GeometryReader { geo in
            let maxHeight = AIComposerMetrics.maxComposerHeight(available: Double(geo.size.height))
            let composerHeight = AIComposerMetrics.clamp(model.settings.aiComposerHeight,
                                                         min: AIComposerMetrics.minComposerHeight,
                                                         max: maxHeight)
            // 弹层浮在输入区上方，限制其高度以免越过 AI 栏顶部。
            let popupMaxHeight = max(88, min(176, geo.size.height - composerHeight - 76))
            VStack(spacing: 0) {
                AIPanelHeader()
                HLine()
                messageList
                HorizontalResizableDivider(
                    height: composerHeight,
                    onResize: { value, persist in
                        model.setAIComposerHeight(
                            AIComposerMetrics.clamp(value,
                                                    min: AIComposerMetrics.minComposerHeight,
                                                    max: maxHeight),
                            persist: persist)
                    },
                    onReset: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            model.setAIComposerHeight(AIComposerMetrics.defaultComposerHeight, persist: true)
                        }
                    }
                )
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    AIComposerView(editor: model.isNoteWorkspace ? model.noteEditor : model.editor,
                                   voice: model.voiceInput,
                                   popupMaxHeight: popupMaxHeight)
                        .id(model.isNoteWorkspace ? "note-composer" : "writing-composer")
                }
                .frame(height: composerHeight)
                .zIndex(1)
            }
        }
        .background(model.theme.sidebarBackground)
        .onAppear {
            if model.ollamaState == .unknown {
                Task { await model.refreshOllama() }
            }
        }
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.messages.isEmpty && !model.hasRelatedQuery {
                        AIEmptyHint()
                    }
                    if model.hasRelatedQuery {
                        RelatedQuerySection()
                    }
                    if !model.ambientResults.isEmpty {
                        MaterialsSection()
                    }
                    ForEach(model.messages) { message in
                        AIMessageRow(message: message)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: model.messages.last?.text) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: planProgressToken) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: model.currentConversationID) { _, _ in
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            proxy.scrollTo(bottomID, anchor: .bottom)
        }
    }
}

// MARK: - Header

struct AIPanelHeader: View {
    @EnvironmentObject var model: AppModel
    @State private var showHistory = false

    private var docLabel: String {
        if model.isNoteWorkspace {
            return model.noteWorkspaceTitle
        }
        return model.currentSectionTitle.isEmpty ? L("未选择小节") : model.currentSectionTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.accent)
                Text(L("写作助手"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                Text(model.aiConversationTitle)
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                IconButton(systemName: "square.and.pencil", help: L("新对话")) {
                    model.newConversation()
                }
                Button {
                    showHistory.toggle()
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12.5))
                        .foregroundColor(showHistory ? model.theme.accent : model.theme.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(showHistory ? model.theme.selection.opacity(0.6) : Color.clear))
                }
                .buttonStyle(.plain)
                .qwTooltip(L("历史对话"))
                .popover(isPresented: $showHistory, arrowEdge: .bottom) {
                    AIHistoryPopover(isPresented: $showHistory)
                }
                IconButton(systemName: "chevron.right", help: L("收起 AI 栏")) {
                    model.toggleAIPanel()
                }
            }
            HStack(spacing: 5) {
                Image(systemName: model.isNoteWorkspace ? "book.closed" : "doc.text")
                    .font(.system(size: 9.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                Text(docLabel)
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if model.activeEditor.selectionLength > 0 {
                    Text(LF("· 已选 %d 字", model.activeEditor.selectionLength))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .fixedSize()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 8)
    }
}

// MARK: - History popover

struct AIHistoryPopover: View {
    @EnvironmentObject var model: AppModel
    @Binding var isPresented: Bool
    @State private var hoveredID: String?

    private func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("历史对话"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer()
                Text(LF("%d 段", model.aiConversationHistory.count))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            HLine().opacity(0.7)
            if model.aiConversationHistory.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("还没有历史对话"))
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.text)
                    Text(L("点右上角的新对话按钮开始一段新对话，当前对话会自动保存在这里，下次打开工程可继续。"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.aiConversationHistory) { conversation in
                            HStack(spacing: 6) {
                                Button {
                                    model.switchConversation(id: conversation.id)
                                    isPresented = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(conversation.title)
                                            .font(.system(size: 12))
                                            .foregroundColor(model.theme.text)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Text(LF("%d 条消息 · %@", conversation.messages.count, dateLabel(conversation.updatedAt)))
                                            .font(.system(size: 10.5))
                                            .foregroundColor(model.theme.secondaryText)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button {
                                    model.deleteConversation(id: conversation.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundColor(model.theme.secondaryText)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(L("删除这段对话"))
                                .opacity(hoveredID == conversation.id ? 1 : 0.35)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(hoveredID == conversation.id ? model.theme.selection.opacity(0.5) : Color.clear))
                            .onHover { hovering in
                                if hovering {
                                    hoveredID = conversation.id
                                } else if hoveredID == conversation.id {
                                    hoveredID = nil
                                }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 240)
            }
        }
        .frame(width: 268)
        .background(model.theme.editorBackground)
    }
}

// MARK: - Empty hint

struct AIEmptyHint: View {
    @EnvironmentObject var model: AppModel

    private struct Starter: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let prompt: String
    }

    private let starters: [Starter] = [
        Starter(id: "tighten", symbol: "wand.and.stars", title: L("把这段改得更凝练"), prompt: L("请把我加入上下文的段落改得更凝练、更有节奏。")),
        Starter(id: "outline", symbol: "list.bullet.indent", title: L("梳理这一节的思路"), prompt: L("请帮我梳理加入上下文的这一节的思路与结构：要点、顺序与可以展开的地方。")),
        Starter(id: "materials", symbol: "books.vertical", title: L("从我的资料里找材料"), prompt: L("请从我的资料里找出与当前小节相关的材料，并说明可以怎样引用。")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.accent)
                    Text(L("写作副驾驶"))
                        .font(.custom("STSongti-SC-Bold", size: 15.5))
                        .foregroundColor(model.theme.text)
                }
                Text(L("输入区默认不带上下文；需要时点 + 或按 ⌘U 添加当前选区、段落或小节，也可以把右侧资料与大纲右键或拖进输入框，作为这次对话的上下文。"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                tipRow(symbol: "at", text: L("输入 @ 提及大纲与资料，输入 / 使用命令"))
                tipRow(symbol: "photo.on.rectangle", text: L("点 + 或拖入文件、图片、资料文件夹"))
                tipRow(symbol: "list.bullet.clipboard", text: L("切到「计划」模式：先列步骤，再一步步执行"))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("试一试"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                ForEach(starters) { starter in
                    Button {
                        model.composerText = starter.prompt
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: starter.symbol)
                                .font(.system(size: 10.5))
                                .foregroundColor(model.theme.accent)
                                .frame(width: 16)
                            Text(starter.title)
                                .font(.system(size: 12))
                                .foregroundColor(model.theme.text)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 9))
                                .foregroundColor(model.theme.secondaryText.opacity(0.7))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.chipFill.opacity(0.7)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.chipStroke, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(L("AI 只能引用你的资料，引用可点回原文，不会编造出处。"))
                .font(.system(size: 11))
                .foregroundColor(model.theme.secondaryText.opacity(0.9))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tipRow(symbol: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 9.5))
                .foregroundColor(model.theme.secondaryText.opacity(0.9))
                .frame(width: 16)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Materials

struct MaterialsSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { model.showMaterialsExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "book")
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.accent)
                    Text(LF("手边材料 · %d", model.ambientResults.count))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(model.theme.text)
                    Spacer()
                    Image(systemName: model.showMaterialsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("与当前段落相关的资料，可右键或点「作为上下文」发给 AI"))

            if model.showMaterialsExpanded {
                ForEach(model.ambientResults) { snippet in
                    MaterialCard(snippet: snippet)
                }
            } else {
                Text(L("与当前段落相关的资料，可以点开查看原文、插入引用，或作为上下文发给 AI。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(model.theme.assistantSurface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(model.theme.hairline, lineWidth: 1))
    }
}

struct MaterialCard: View {
    @EnvironmentObject var model: AppModel
    let snippet: RetrievedSnippet

    private var pageText: String {
        let p = snippet.page.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "" : " · p.\(p)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(snippet.displayBook)
                .font(.custom("STSongti-SC-Bold", size: 13))
                .foregroundColor(model.theme.text)
                .lineLimit(1)
            Text(snippet.displayAuthor + pageText)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
            Text(snippet.text)
                .font(.custom("STSongti-SC-Regular", size: 12.5))
                .foregroundColor(model.theme.text.opacity(0.92))
                .lineSpacing(3)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 2) {
                AITextActionButton(title: L("查看原文")) {
                    model.openNote(id: snippet.noteID)
                }
                AITextActionButton(title: L("插入引用"), disabled: model.workspace != .writing || !model.hasActiveSession) {
                    model.insertCitation(noteID: snippet.noteID)
                }
                AITextActionButton(title: L("作为上下文")) {
                    model.addMaterialContext(snippet)
                    model.revealAIPanel()
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.editorBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline, lineWidth: 1))
        .contextMenu {
            Button(L("作为上下文发给 AI")) {
                model.addMaterialContext(snippet)
                model.revealAIPanel()
            }
            Button(L("查看原文")) { model.openNote(id: snippet.noteID) }
            Button(L("插入引用")) { model.insertCitation(noteID: snippet.noteID) }
                .disabled(model.workspace != .writing || !model.hasActiveSession)
        }
    }
}

// MARK: - Messages

struct AIMessageRow: View {
    @EnvironmentObject var model: AppModel
    let message: AIMessage
    @State private var hovering = false

    var body: some View {
        if message.role == .user {
            userRow
        } else {
            assistantRow
        }
    }

    private var userRow: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if !message.contextChips.isEmpty {
                AIFlowLayout(spacing: 4, lineSpacing: 4, alignTrailing: true) {
                    ForEach(message.contextChips) { chip in
                        AIContextChip(symbolName: chip.symbolName,
                                      title: chip.title + (chip.truncated ? " …" : ""),
                                      subtitle: chip.kind,
                                      isAuto: true,
                                      thumbnailData: nil,
                                      maxWidth: 132,
                                      onRemove: nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(alignment: .top, spacing: 4) {
                if message.mode == .plan || message.mode == .answerOnly {
                    Image(systemName: message.mode == .plan ? "list.bullet.clipboard" : "bubble.left.and.bubble.right")
                        .font(.system(size: 9.5))
                        .foregroundColor(model.theme.accent)
                        .padding(.top, 9)
                        .help(message.mode == .plan ? L("计划请求") : L("仅回答请求"))
                }
                Spacer(minLength: 42)
                Text(message.text)
                    .font(.system(size: 13))
                    .foregroundColor(model.theme.text)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(model.theme.userBubble))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var canShowHoverActions: Bool {
        guard !message.isStreaming, !model.isStreamingAI else { return false }
        return message.plan != nil || message.suggestion != nil || !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message.errorText != nil
    }

    private var assistantRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let action = message.action, action != .chat, message.mode != .plan {
                Text(action.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.theme.accent.opacity(0.12)))
            }
            if let plan = message.plan {
                AIPlanCardView(messageID: message.id, plan: plan)
                if !message.text.isEmpty, message.text != plan.intro, message.errorText == nil {
                    Text(message.text)
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let suggestion = message.suggestion {
                SuggestionCard(messageID: message.id, suggestion: suggestion)
                if !message.text.isEmpty && message.text != L("建议已生成") {
                    Text(message.text)
                        .font(.system(size: 12))
                        .foregroundColor(model.theme.secondaryText)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if message.isStreaming {
                streamingRow
            } else if !message.text.isEmpty {
                Text(message.text)
                    .font(.custom("STSongti-SC-Regular", size: 13.5))
                    .foregroundColor(model.theme.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 1)
            }

            if let error = message.errorText {
                errorRow(error)
            }

            if message.webState == .failed, let note = message.webNote, !note.isEmpty, !message.isStreaming {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.aiWarning)
                        .padding(.top, 1)
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.aiWarning)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            if message.webState == .used, !message.webSources.isEmpty {
                WebSourcesCard(sources: message.webSources, note: message.webNote)
            }

            if canShowHoverActions && hovering {
                hoverActions
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var streamingRow: some View {
        if message.webState == .searching {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(message.webNote ?? L("正在联网检索…"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.vertical, 3)
        } else if message.mode == .plan {
            HStack(spacing: 6) {
                AIStreamProgressRing()
                Text(L("正在构思计划…"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.vertical, 3)
        } else if message.mode == .answerOnly && message.text.isEmpty {
            HStack(spacing: 6) {
                AIStreamProgressRing()
                Text(L("正在回答…"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.vertical, 3)
        } else if message.action?.isRewrite == true {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(message.action == .skill ? L("正在执行技能…") : (message.action == .continueWriting ? L("正在顺着当前段落往下写…") : L("正在根据上下文改写…")))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.vertical, 3)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(message.text.isEmpty ? L("正在思考…") : message.text)
                    .font(.custom("STSongti-SC-Regular", size: 13.5))
                    .foregroundColor(message.text.isEmpty ? model.theme.secondaryText : model.theme.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !message.text.isEmpty {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(model.theme.accent)
                        .frame(width: 6, height: 13)
                }
            }
        }
    }

    private func errorRow(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 11))
                .foregroundColor(model.theme.aiWarning)
                .padding(.top, 1.5)
            Text(error)
                .font(.system(size: 12))
                .foregroundColor(model.theme.aiWarning)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if canRetryAfterError {
                AITextActionButton(title: L("重试")) {
                    model.retryChat(messageID: message.id)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var canRetryAfterError: Bool {
        !model.isStreamingAI
            && message.plan == nil
            && message.suggestion == nil
            && message.action == .chat
            && message.retryRequest != nil
            && !message.isStreaming
    }

    @ViewBuilder private var hoverActions: some View {
        AIFlowLayout(spacing: 2, lineSpacing: 2) {
            if message.plan != nil {
                AITextActionButton(title: L("作为上下文")) {
                    model.addMessageContext(messageID: message.id)
                }
                AITextActionButton(title: L("重新规划")) {
                    model.regeneratePlan(messageID: message.id)
                }
                AITextActionButton(title: L("删除")) {
                    model.deleteMessage(id: message.id)
                }
            } else if message.suggestion != nil {
                AITextActionButton(title: L("删除")) {
                    model.deleteMessage(id: message.id)
                }
            } else {
                let text = message.text
                AITextActionButton(title: L("复制")) {
                    model.copyAIText(text)
                }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    AITextActionButton(title: L("作为上下文")) {
                        model.addMessageContext(messageID: message.id)
                    }
                    if message.mode != .answerOnly {
                        AITextActionButton(title: L("插入正文"), disabled: !model.canEditWritingDocument) {
                            model.insertAIText(text)
                        }
                        AITextActionButton(title: L("替换选区"), disabled: !model.canEditWritingDocument) {
                            model.replaceWithAIText(text, captured: message.capturedTarget)
                        }
                    }
                }
                if message.action == .chat, message.retryRequest != nil {
                    AITextActionButton(title: L("重新生成")) {
                        model.retryChat(messageID: message.id)
                    }
                }
                AITextActionButton(title: L("删除")) {
                    model.deleteMessage(id: message.id)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Web sources

/// 回答下方的网络来源卡片：编号与正文里的 [W1]… 对应，可打开原文或存为资料笔记。
private struct WebSourcesCard: View {
    @EnvironmentObject var model: AppModel
    let sources: [WebSource]
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(model.theme.accent)
                Text(note ?? LF("已联网 · %d 个来源", sources.count))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                Spacer(minLength: 0)
            }
            ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                HStack(alignment: .top, spacing: 6) {
                    Text("[W\(index + 1)]")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(model.theme.accent)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Button {
                            if let url = URL(string: source.url) { NSWorkspace.shared.open(url) }
                        } label: {
                            Text(source.title)
                                .font(.system(size: 11.5))
                                .foregroundColor(model.theme.text)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(.plain)
                        .help(source.url)
                        HStack(spacing: 5) {
                            Text(source.displaySite)
                                .font(.system(size: 9.5))
                                .foregroundColor(model.theme.secondaryText)
                                .lineLimit(1)
                            if !source.publishedAt.isEmpty {
                                Text(String(source.publishedAt.prefix(10)))
                                    .font(.system(size: 9.5))
                                    .foregroundColor(model.theme.secondaryText.opacity(0.8))
                            }
                            Spacer(minLength: 2)
                            AITextActionButton(title: L("存为网络资料")) {
                                model.saveWebSourceAsNote(source)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.theme.fieldBackground.opacity(0.38)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
    }
}

// MARK: - Text action button

struct AITextActionButton: View {
    @EnvironmentObject var model: AppModel
    let title: String
    var disabled: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .regular))
                .foregroundColor(disabled ? model.theme.secondaryText.opacity(0.45) : (hovering ? model.theme.accent : model.theme.secondaryText))
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(hovering && !disabled ? model.theme.selection.opacity(0.55) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}

// MARK: - Suggestion card & diff

struct SuggestionCard: View {
    @EnvironmentObject var model: AppModel
    let messageID: String
    let suggestion: Suggestion

    private var displayReplacement: String {
        let labels = Dictionary(uniqueKeysWithValues: model.notes.map { ($0.id, $0.citationLabel) })
        return CitationMarkup.strip(in: suggestion.replacement) { id in
            labels[id] ?? L("〔未找到的资料〕")
        }
    }

    private var statusLabel: String {
        switch suggestion.status {
        case .pending: return "待确认"
        case .accepted: return "已采用"
        case .rejected: return "已忽略"
        case .stale: return "已失效"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(suggestion.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer()
                Text(statusLabel)
                    .font(.system(size: 10.5, weight: suggestion.status == .pending ? .medium : .regular))
                    .foregroundColor(suggestion.status == .pending ? model.theme.accent : model.theme.secondaryText)
            }

            if suggestion.status == .accepted {
                Text(displayReplacement)
                    .font(.custom("STSongti-SC-Regular", size: 13.5))
                    .foregroundColor(model.theme.text)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.addedTint.opacity(model.theme.isDark ? 0.6 : 0.85)))
            } else {
                DiffView(old: suggestion.originalText, new: displayReplacement)
                    .opacity(suggestion.status == .pending ? 1 : 0.72)
            }

            if !suggestion.usedNoteIDs.isEmpty {
                usedNotes
            }

            actionRow
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(model.theme.assistantSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(model.theme.hairline, lineWidth: 1))
    }

    private var usedNotes: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("引用了"))
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
            ForEach(suggestion.usedNoteIDs, id: \.self) { id in
                if let note = model.notes.first(where: { $0.id == id }) {
                    Button {
                        model.openNote(id: id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: note.kind.symbolName)
                                .font(.system(size: 9.5))
                            Text(note.sourceLine)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .foregroundColor(model.theme.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("点击跳转到这条资料"))
                }
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        switch suggestion.status {
        case .pending:
            HStack(spacing: 2) {
                SmallActionButton(title: L("采用"), prominent: true) {
                    model.acceptSuggestion(messageID: messageID)
                }
                SmallActionButton(title: L("忽略")) {
                    model.rejectSuggestion(messageID: messageID)
                }
                Spacer()
                Text(L("采用后可 ⌘Z 撤销"))
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
            }
        case .accepted:
            Text(L("已应用到正文 · 在正文按 ⌘Z 可撤销，或在 AI 栏点「忽略」不采用"))
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        case .rejected, .stale:
            HStack(spacing: 2) {
                SmallActionButton(title: L("重新生成")) {
                    model.regenerateSuggestion(messageID: messageID)
                }
                Spacer()
            }
        }
    }
}

struct DiffView: View {
    @EnvironmentObject var model: AppModel
    let old: String
    let new: String

    private var segments: [DiffSegment] {
        DiffEngine.diff(old: old, new: new)
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .equal:
                piece.foregroundColor = model.theme.text
            case .delete:
                piece.foregroundColor = Color(hex: model.theme.isDark ? 0xE39A8B : 0x9C4B3E)
                piece.strikethroughStyle = .single
                piece.backgroundColor = model.theme.removedTint.opacity(model.theme.isDark ? 0.7 : 0.85)
            case .insert:
                piece.foregroundColor = Color(hex: model.theme.isDark ? 0xF0C69C : 0x5A3A22)
                piece.underlineStyle = .single
                piece.backgroundColor = model.theme.addedTint.opacity(model.theme.isDark ? 0.75 : 0.95)
            }
            result.append(piece)
        }
        return result
    }

    var body: some View {
        Text(attributed)
            .font(.custom("STSongti-SC-Regular", size: 13.5))
            .lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.hairline.opacity(0.8), lineWidth: 1))
    }
}

// MARK: - Related query

/// AI 栏里的「相关查询」结果区：列出最相关的资料句子，可看原文、引用到正文、留作候选。
struct RelatedQuerySection: View {
    @EnvironmentObject var model: AppModel
    @State private var expanded: Set<Int64> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if model.relatedQueryLoading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(L("正在资料里查找相关句子…"))
                        .font(.system(size: 11.5))
                        .foregroundColor(model.theme.secondaryText)
                }
                .padding(.vertical, 6)
            } else if let notice = model.relatedNotice {
                Text(notice)
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            } else {
                ForEach(model.relatedResults) { hit in
                    RelatedHitCard(hit: hit,
                                   expanded: expanded.contains(hit.id),
                                   toggleExpanded: { toggle(hit.id) })
                }
            }
            if !model.relatedResults.isEmpty, !model.relatedQueryLoading {
                Text(L("点分数可展开相关性构成。看原文只临时打开资料并高亮，不改你的正文。"))
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(model.theme.assistantSurface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(model.theme.hairline, lineWidth: 1))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.accent)
                Text(L("相关查询"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.text)
                Spacer(minLength: 6)
                Button {
                    model.clearRelatedQuery()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("收起相关查询"))
            }
            Text(model.relatedQueryText)
                .font(.custom("STSongti-SC-Regular", size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ id: Int64) {
        withAnimation(.easeOut(duration: 0.15)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }
}

private struct RelatedHitCard: View {
    @EnvironmentObject var model: AppModel
    let hit: RetrievedSnippet
    let expanded: Bool
    let toggleExpanded: () -> Void

    private var pageText: String {
        let p = hit.page.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "" : " · p.\(p)"
    }

    private var hitSentence: String {
        hit.hitSentence.isEmpty ? hit.text : hit.hitSentence
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hit.displayBook)
                    .font(.custom("STSongti-SC-Bold", size: 12.5))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                scoreBadge
            }
            Text(hit.displayAuthor + pageText)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .lineLimit(1)
            if !hit.contextBefore.isEmpty {
                Text(hit.contextBefore)
                    .font(.custom("STSongti-SC-Regular", size: 11.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(model.theme.accent.opacity(0.65))
                    .frame(width: 2.5)
                Text(hitSentence)
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .foregroundColor(model.theme.text.opacity(0.94))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if !hit.contextAfter.isEmpty {
                Text(hit.contextAfter)
                    .font(.custom("STSongti-SC-Regular", size: 11.5))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            if expanded, let breakdown = hit.breakdown {
                factorsView(breakdown)
            }
            HStack(spacing: 2) {
                AITextActionButton(title: L("看原文")) {
                    model.openHitSource(hit)
                }
                AITextActionButton(title: L("引用到正文"), disabled: model.currentWork == nil || !model.settings.enableCitation) {
                    model.citeRelatedHit(hit)
                }
                AITextActionButton(title: L("留作候选"), disabled: !model.settings.enableCitation) {
                    model.saveRelatedCandidate(hit)
                }
                Spacer(minLength: 0)
                if model.relatedReturnContext != nil, model.relatedActiveHitID == hit.id {
                    Button {
                        model.returnFromRelatedSource()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 8.5, weight: .medium))
                            Text(L("返回正文"))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(model.theme.accent.opacity(0.12)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("回到这条的出发位置：小节、选区与滚动"))
                }
            }
            .padding(.top, 1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.theme.editorBackground))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(model.theme.hairline, lineWidth: 1))
    }

    private var scoreBadge: some View {
        Button(action: toggleExpanded) {
            HStack(spacing: 2.5) {
                Text(L("相关度"))
                    .font(.system(size: 9.5, weight: .medium))
                Text("\(Int(hit.score.rounded()))")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                if hit.breakdown != nil {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7.5, weight: .semibold))
                }
            }
            .foregroundColor(model.theme.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(model.theme.accent.opacity(0.11)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("相关性分数 0–100，点开看构成"))
    }

    private func factorsView(_ breakdown: RelevanceBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(breakdown.factors) { factor in
                HStack(spacing: 6) {
                    Text(factor.dimension.title)
                        .font(.system(size: 10))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 52, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(model.theme.hairline.opacity(0.45))
                            Capsule()
                                .fill(model.theme.accent.opacity(0.7))
                                .frame(width: max(0, geo.size.width * CGFloat(factor.raw)))
                        }
                    }
                    .frame(height: 4)
                    Text("\(Int(factor.contribution.rounded()))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 22, alignment: .trailing)
                }
                .help(factor.dimension.detail)
            }
            Text(L("分数由各因子按可用维度归一后合计"))
                .font(.system(size: 9.5))
                .foregroundColor(model.theme.secondaryText.opacity(0.75))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.fieldBackground.opacity(0.55)))
    }
}
