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

// MARK: - Flow layout for chips

/// 简单的流式布局：chip 超出宽度自动换行（Composer 与消息气泡共用）。
struct AIFlowLayout: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 5
    var alignTrailing: Bool = false

    private func rows(for subviews: Subviews, maxWidth: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var result: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: [Int] = []
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let nextWidth = current.isEmpty ? size.width : rowWidth + spacing + size.width
            if !current.isEmpty && nextWidth > maxWidth {
                result.append((current, rowWidth, rowHeight))
                current = [index]
                rowWidth = size.width
                rowHeight = size.height
            } else {
                current.append(index)
                rowWidth = nextWidth
                rowHeight = max(rowHeight, size.height)
            }
        }
        if !current.isEmpty { result.append((current, rowWidth, rowHeight)) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let allRows = rows(for: subviews, maxWidth: maxWidth)
        let height = allRows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, allRows.count - 1)) * lineSpacing
        let widest = allRows.map { $0.width }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let allRows = rows(for: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in allRows {
            var x = alignTrailing ? bounds.maxX - row.width : bounds.minX
            for index in row.indices {
                let view = subviews[index]
                let size = view.sizeThatFits(.unspecified)
                view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

// MARK: - Context chip

/// 上下文 / 附件 chip：自动上下文用虚线轻描边，手动附加的用实线纸片底。
struct AIContextChip: View {
    @EnvironmentObject var model: AppModel
    let symbolName: String
    let title: String
    var subtitle: String = ""
    var isAuto: Bool = false
    var thumbnailData: Data? = nil
    var maxWidth: CGFloat = 176
    var onRemove: (() -> Void)? = nil

    @State private var hovering = false

    private var thumbnail: NSImage? {
        guard let data = thumbnailData, let image = NSImage(data: data) else { return nil }
        return image
    }

    var body: some View {
        HStack(spacing: 4) {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 15, height: 15)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Image(systemName: symbolName)
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundColor(isAuto ? model.theme.secondaryText : model.theme.accent)
                    .frame(width: 12)
            }
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(isAuto ? model.theme.secondaryText : model.theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 0.95 : 0.5)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .frame(maxWidth: maxWidth, alignment: .leading)
        .background(Capsule().fill(isAuto ? Color.clear : model.theme.chipFill))
        .overlay(
            Capsule().stroke(
                isAuto ? model.theme.chipStroke.opacity(0.95) : model.theme.chipStroke,
                style: StrokeStyle(lineWidth: 1, dash: isAuto ? [2.5, 2.5] : [])
            )
        )
        .help(tooltipText)
        .onHover { hovering = $0 }
    }

    private var tooltipText: String {
        var parts: [String] = []
        if !subtitle.isEmpty { parts.append(subtitle) }
        parts.append(title)
        return parts.joined(separator: " · ")
    }
}

// MARK: - Streaming progress ring

struct AIStreamProgressRing: View {
    @EnvironmentObject var model: AppModel
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(model.theme.progressTrack, lineWidth: 2)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(model.theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(spin ? 360 : 0))
        }
        .frame(width: 13, height: 13)
        .onAppear {
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                spin = true
            }
        }
        .help(L("正在生成…按 Esc 或点击右侧方块停止"))
    }
}

// MARK: - Model picker

/// Composer 底部的模型切换菜单：已保存模型 + 本机 Ollama 模型 + 管理模型入口。
struct AIModelPicker: View {
    @EnvironmentObject var model: AppModel

    private var label: String {
        if let profile = model.settings.activeChatProfile {
            return profile.displayName
        }
        return model.chatModelLabel
    }

    var body: some View {
        Menu {
            if model.settings.chatProfiles.isEmpty {
                Button(L("尚未配置模型，点击管理模型…")) {
                    model.settingsVisible = true
                }
            } else {
                Section(L("已保存模型")) {
                    ForEach(model.settings.chatProfiles) { profile in
                        Button {
                            model.selectChatProfile(id: profile.id)
                        } label: {
                            if profile.id == model.settings.activeChatProfile?.id {
                                Label(model.profileDisplayLabel(profile), systemImage: "checkmark")
                            } else {
                                Text(model.profileDisplayLabel(profile))
                            }
                        }
                    }
                }
            }
            if !model.ollamaModels.isEmpty {
                Divider()
                Menu(L("本机 Ollama 模型")) {
                    ForEach(model.ollamaModels) { item in
                        Button {
                            model.selectOllamaModel(item.name)
                        } label: {
                            if model.activeChatConfig.kind == .ollama && model.activeChatConfig.model == item.name {
                                Label(item.name, systemImage: "checkmark")
                            } else {
                                Text(item.name)
                            }
                        }
                    }
                }
            }
            Divider()
            Button {
                model.topBarVisible = true
                model.settingsVisible = true
            } label: {
                Label(L("管理模型…"), systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5))
                    .foregroundColor(model.isChatConfigured ? model.theme.secondaryText : model.theme.accent)
                Text(label)
                    .font(.system(size: 10.5, weight: model.isChatConfigured ? .regular : .medium))
                    .foregroundColor(model.isChatConfigured ? model.theme.secondaryText : model.theme.accent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundColor(model.theme.secondaryText.opacity(0.85))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: 104, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(LF("切换写作模型（当前：%@）", model.chatModelLabel))
    }
}

// MARK: - Composer text view (AppKit for Enter / ⌥Enter / IME)

final class AIComposerInnerTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else {
                onSubmit?()
            }
            return
        }
        super.keyDown(with: event)
    }
}

struct AIComposerTextView: NSViewRepresentable {
    @Binding var text: String
    var textColor: NSColor
    var accentColor: NSColor
    var focusToken: Int
    var onSubmit: () -> Void
    var onEscape: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AIComposerTextView
        var lastFocusToken: Int = -1

        init(_ parent: AIComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            let value = tv.string
            if parent.text != value {
                parent.text = value
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay

        let tv = AIComposerInnerTextView()
        tv.drawsBackground = false
        tv.isRichText = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: 13)
        tv.textColor = textColor
        tv.insertionPointColor = accentColor
        tv.delegate = context.coordinator
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 1, height: 2)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 2
        tv.minSize = NSSize(width: 0, height: 22)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.onSubmit = { [weak coordinator = context.coordinator] in coordinator?.parent.onSubmit() }
        tv.onEscape = { [weak coordinator = context.coordinator] in coordinator?.parent.onEscape() }
        tv.string = text
        tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? AIComposerInnerTextView else { return }
        tv.textColor = textColor
        tv.insertionPointColor = accentColor
        if tv.string != text, !tv.hasMarkedText() {
            tv.string = text
            let length = (text as NSString).length
            tv.setSelectedRange(NSRange(location: length, length: 0))
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak tv] in
                guard let tv, let window = tv.window else { return }
                if window.firstResponder !== tv {
                    window.makeFirstResponder(tv)
                }
            }
        }
    }
}

// MARK: - Composer

/// 把 @ / / 弹层的底边对齐到输入框顶边上方，不占用输入区固定高度。
private extension VerticalAlignment {
    enum PopupAboveComposer: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
    }
    static let popupAboveComposer = VerticalAlignment(PopupAboveComposer.self)
}

struct AIComposerView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var editor: EditorController
    @ObservedObject var voice: VoiceInputController
    /// 弹层列表的最大高度，由 AI 栏按输入区上方剩余空间给出。
    var popupMaxHeight: CGFloat = 176

    @State private var focusToken = 0
    @State private var isDropTargeted = false
    @State private var voicePulse = false
    @State private var modeMenuOpen = false
    @State private var plusMenuOpen = false
    @State private var showNewSkillSheet = false

    private struct PopupItem: Identifiable {
        let id: String
        let symbolName: String
        let title: String
        let subtitle: String
        let action: () -> Void
    }

    private var trimmedText: String {
        model.composerText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var placeholderText: String {
        if let skill = model.activeSkill {
            return LF("「%@」· 按 Enter 执行，可补充要求…", skill.displayName)
        }
        switch model.settings.aiMode {
        case .plan: return L("描述写作目标，AI 会先给出可执行计划…")
        case .answerOnly: return L("只问问题、核对资料或让我解释…（@ 提及 · / 命令）")
        case .standard: return L("问点什么，或让我改一段…（@ 提及 · / 命令）")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let notice = model.aiNotice {
                noticeBar(notice)
            }
            if let hint = voice.hintText {
                voiceHint(hint)
            }
            composerCard
                .overlay(alignment: Alignment(horizontal: .leading, vertical: .popupAboveComposer)) {
                    popupArea
                        .padding(.bottom, 7)
                        .alignmentGuide(.popupAboveComposer) { d in d[.bottom] }
                }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .onAppear { focusToken += 1 }
        .onChange(of: model.currentConversationID) { _, _ in
            focusToken += 1
        }
        .sheet(isPresented: $showNewSkillSheet) {
            AISkillEditorSheet(onSave: { name, summary, instruction in
                guard model.addCustomSkill(name: name, summary: summary, instruction: instruction) != nil else { return false }
                focusToken += 1
                return true
            }, onCancel: {
                showNewSkillSheet = false
                focusToken += 1
            })
            .environmentObject(model)
        }
        .onChange(of: voice.isListening) { _, listening in
            if listening {
                voicePulse = false
                withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                    voicePulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.15)) {
                    voicePulse = false
                }
            }
        }
    }

    // MARK: Notices

    private func noticeBar(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .padding(.top, 1)
            Text(notice)
                .font(.system(size: 11.5))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                model.clearAINotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(model.theme.aiWarning)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.aiWarning.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(model.theme.aiWarning.opacity(0.22), lineWidth: 1))
    }

    private func voiceHint(_ hint: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "mic.slash")
                .font(.system(size: 11))
                .padding(.top, 1)
            Text(hint)
                .font(.system(size: 11.5))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(model.theme.aiWarning)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.aiWarning.opacity(0.08)))
    }

    // MARK: Popups (@ mention / / commands)

    @ViewBuilder private var popupArea: some View {
        if !modeMenuOpen {
            if let query = mentionQuery {
                let items = mentionCandidates(query)
                if !items.isEmpty {
                    popupList(title: L("提及当前工程的大纲与资料"), items: items)
                }
            } else if let query = commandQuery {
                let items = commandCandidates(query)
                if !items.isEmpty {
                    popupList(title: L("命令"), items: items)
                }
            }
        }
    }

    private func popupList(title: String, items: [PopupItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .padding(.horizontal, 10)
                .padding(.top, 7)
                .padding(.bottom, 4)
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(items) { item in
                        Button(action: item.action) {
                            HStack(spacing: 8) {
                                Image(systemName: item.symbolName)
                                    .font(.system(size: 11))
                                    .foregroundColor(model.theme.accent)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12))
                                        .foregroundColor(model.theme.text)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    if !item.subtitle.isEmpty {
                                        Text(item.subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(model.theme.secondaryText)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 6)
            }
            .frame(maxHeight: popupMaxHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(model.theme.composerFill))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(model.theme.composerStroke, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.38 : 0.14), radius: 12, y: 4)
    }

    private var mentionQuery: String? {
        let text = model.composerText
        guard let at = text.lastIndex(of: "@") else { return nil }
        let after = text.index(after: at)
        let suffix = text[after...]
        guard !suffix.contains(where: { $0 == "\n" || $0 == " " || $0 == "\t" }) else { return nil }
        if at != text.startIndex {
            let prev = text[text.index(before: at)]
            guard prev == " " || prev == "\n" || prev == "\t" else { return nil }
        }
        return String(suffix)
    }

    private var commandQuery: String? {
        let text = model.composerText
        guard text.hasPrefix("/") else { return nil }
        guard !text.contains(where: { $0 == " " || $0 == "\n" || $0 == "\t" }) else { return nil }
        return text
    }

    private func stripMention() {
        guard let at = model.composerText.lastIndex(of: "@") else { return }
        model.composerText = String(model.composerText[..<at])
    }

    private func flattenOutline(_ nodes: [OutlineNode], path: [String] = []) -> [(node: OutlineNode, path: [String])] {
        var result: [(node: OutlineNode, path: [String])] = []
        for node in nodes {
            let current = path + [node.title]
            result.append((node, current))
            if node.kind == .folder {
                result.append(contentsOf: flattenOutline(node.children, path: current))
            }
        }
        return result
    }

    private func mentionCandidates(_ query: String) -> [PopupItem] {
        let needle = query.lowercased()
        func matches(_ text: String) -> Bool {
            needle.isEmpty || text.lowercased().contains(needle)
        }
        var items: [PopupItem] = []
        let ed = model.activeEditor
        if ed.textView != nil {
            if ed.selectionLength > 0, matches(L("选区")) {
                items.append(PopupItem(id: "ctx-selection",
                                       symbolName: "text.cursor",
                                       title: LF("选区 · %d 字", ed.selectionLength),
                                       subtitle: L("把当前选中的文字附加为上下文")) {
                    stripMention()
                    model.addSelectionContext()
                    focusToken += 1
                })
            } else if matches(L("当前段落")) {
                let para = ed.currentParagraphText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !para.isEmpty {
                    items.append(PopupItem(id: "ctx-paragraph",
                                           symbolName: "text.alignleft",
                                           title: L("当前段落"),
                                           subtitle: String(para.prefix(36))) {
                        stripMention()
                        model.addCurrentParagraphContext()
                        focusToken += 1
                    })
                }
            }
            if matches(L("当前小节")) {
                if model.isNoteWorkspace {
                    items.append(PopupItem(id: "ctx-section-note",
                                           symbolName: "doc.text",
                                           title: LF("当前资料 · %@", model.noteWorkspaceTitle),
                                           subtitle: L("实时引用这份资料的正文")) {
                        stripMention()
                        model.addCurrentSectionContext()
                        focusToken += 1
                    })
                } else if !model.currentSectionTitle.isEmpty {
                    items.append(PopupItem(id: "ctx-section",
                                           symbolName: "doc.text",
                                           title: LF("当前小节 · %@", model.currentSectionTitle),
                                           subtitle: L("实时引用整节正文")) {
                        stripMention()
                        model.addCurrentSectionContext()
                        focusToken += 1
                    })
                }
            }
        }
        for entry in flattenOutline(model.outline) where entry.node.kind == .section && matches(entry.node.title) {
            if items.count >= 9 { break }
            let subtitle = entry.path.count > 1 ? entry.path.dropLast().joined(separator: " / ") : L("小节大纲")
            items.append(PopupItem(id: "ctx-node-\(entry.node.id)",
                                   symbolName: "list.bullet.rectangle",
                                   title: entry.node.title,
                                   subtitle: subtitle) {
                stripMention()
                model.addOutlineContext(nodeID: entry.node.id)
                focusToken += 1
            })
        }
        if needle.isEmpty || !needle.hasPrefix("/") {
            for note in model.notes where matches(note.displayTitle) || matches(note.bodyText) {
                if items.count >= 15 { break }
                let byline = note.referenceByline + (note.referencePage.isEmpty ? "" : " · p.\(note.referencePage)")
                items.append(PopupItem(id: "ctx-note-\(note.id)",
                                       symbolName: note.kind.symbolName,
                                       title: note.displayTitle,
                                       subtitle: LF("资料 · %@", byline)) {
                    stripMention()
                    model.addNoteContext(noteID: note.id)
                    focusToken += 1
                })
            }
            for snippet in model.ambientResults where matches(snippet.displayBook) {
                if items.count >= 18 { break }
                items.append(PopupItem(id: "ctx-material-\(snippet.chunkID)",
                                       symbolName: "quote.opening",
                                       title: snippet.displayBook,
                                       subtitle: LF("手边材料 · %@", snippet.displayAuthor)) {
                    stripMention()
                    model.addMaterialContext(snippet)
                    focusToken += 1
                })
            }
        }
        return items
    }

    private func commandCandidates(_ query: String) -> [PopupItem] {
        let needle = query.lowercased()
        struct CommandDef {
            let token: String
            let symbol: String
            let title: String
            let subtitle: String
            let run: () -> Void
        }
        let defs: [CommandDef] = [
            CommandDef(token: L("/续写"), symbol: "text.append", title: L("续写"), subtitle: L("紧接光标所在段落继续往下写")) { [model] in
                model.composerText = ""
                model.runSelectionAction(.continueWriting)
                focusToken += 1
            },
            CommandDef(token: L("/改进"), symbol: "wand.and.stars", title: L("改进"), subtitle: L("改善表达：更准确、顺畅、有节奏")) { [model] in
                model.composerText = ""
                model.runSelectionAction(.improve)
                focusToken += 1
            },
            CommandDef(token: L("/精简"), symbol: "arrow.down.right.and.arrow.up.left", title: L("精简"), subtitle: L("保留关键信息，删去冗余")) { [model] in
                model.composerText = ""
                model.runSelectionAction(.tighten)
                focusToken += 1
            },
            CommandDef(token: L("/扩写"), symbol: "arrow.up.left.and.arrow.down.right", title: L("扩写"), subtitle: L("补充解释、过渡与论证")) { [model] in
                model.composerText = ""
                model.runSelectionAction(.expand)
                focusToken += 1
            },
            CommandDef(token: L("/查出处"), symbol: "checkmark.seal", title: L("查出处"), subtitle: L("核对事实与引用，只依据你的资料")) { [model] in
                model.composerText = ""
                model.runSelectionAction(.verifySource)
                focusToken += 1
            },
            CommandDef(token: L("/相关查询"), symbol: "magnifyingglass", title: L("相关查询"), subtitle: L("用选区或当前段落去资料里找最相关的句子")) { [model] in
                model.composerText = ""
                focusToken += 1
                model.askRelatedQueryFromSelection()
            },
            CommandDef(token: L("/引用"), symbol: "quote.bubble", title: L("引用"), subtitle: L("为所选文字添加出处：先给相关查询匹配，再给候选与最近使用")) { [model] in
                model.composerText = ""
                focusToken += 1
                model.openCitationPicker()
            },
            CommandDef(token: L("/手边文献"), symbol: "book.and.wrench", title: L("引用手边文献"), subtitle: L("直接录入书名、作者与页码引用，不用先写进资料")) { [model] in
                model.composerText = ""
                focusToken += 1
                model.openExternalCitationSheet()
            },
            CommandDef(token: L("/文件"), symbol: "paperclip", title: L("文件"), subtitle: L("添加文件或图片作为上下文")) { [model] in
                model.composerText = ""
                focusToken += 1
                model.importFilesFromComposer()
            },
            CommandDef(token: L("/清空"), symbol: "xmark.circle", title: L("清空"), subtitle: L("移除输入框里的全部上下文")) { [model] in
                model.composerText = ""
                model.clearComposerContext()
                focusToken += 1
            },
            CommandDef(token: L("/新对话"), symbol: "square.and.pencil", title: L("新对话"), subtitle: L("开启一段新的对话")) { [model] in
                model.composerText = ""
                model.newConversation()
                focusToken += 1
            },
        ]
        return defs.filter { def in
            if def.token == L("/引用"), !model.settings.enableCitation { return false }
            if needle == "/" || needle.isEmpty { return true }
            let bare = String(needle.dropFirst())
            return def.token.hasPrefix(needle) || def.title.lowercased().contains(bare)
        }
        .map { def in
            PopupItem(id: def.token, symbolName: def.symbol, title: def.token, subtitle: def.subtitle, action: def.run)
        }
    }

    // MARK: Composer card

    private var hasContextChips: Bool {
        !model.composerContext.isEmpty || model.activeSkill != nil
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasContextChips {
                contextChips
            }
            ZStack(alignment: .topLeading) {
                if model.composerText.isEmpty {
                    Text(placeholderText)
                        .font(.system(size: 13))
                        .foregroundColor(model.theme.secondaryText.opacity(0.78))
                        .padding(.top, 4)
                        .padding(.leading, 3)
                        .allowsHitTesting(false)
                }
                AIComposerTextView(text: $model.composerText,
                                   textColor: NSColor(hex: model.theme.textHex),
                                   accentColor: NSColor(hex: model.theme.accentHex),
                                   focusToken: focusToken,
                                   onSubmit: { submit() },
                                   onEscape: { handleEscape() })
                    .frame(height: 54)
            }
            if voice.isBusy {
                listeningRow
            }
            bottomBar
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(model.theme.composerFill))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isDropTargeted ? model.theme.accent.opacity(0.85) : model.theme.composerStroke,
                        lineWidth: isDropTargeted ? 1.5 : 1)
        )
        .overlay(alignment: .topTrailing) {
            if isDropTargeted {
                Text(L("松开以加入上下文"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(model.theme.composerFill))
                    .overlay(Capsule().stroke(model.theme.accent.opacity(0.5), lineWidth: 1))
                    .offset(x: -8, y: -10)
            }
        }
        .onTapGesture { focusToken += 1 }
        .dropDestination(for: String.self) { items, _ in
            model.handleDroppedStrings(items)
            focusToken += 1
            return true
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.addDroppedFiles(urls)
            focusToken += 1
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private var contextChips: some View {
        AIFlowLayout(spacing: 5, lineSpacing: 5) {
            if let skill = model.activeSkill {
                AIContextChip(symbolName: skill.symbolName,
                              title: skill.displayName,
                              subtitle: L("技能"),
                              isAuto: false,
                              thumbnailData: nil,
                              onRemove: {
                                  model.clearActiveSkill()
                                  focusToken += 1
                              })
            }
            ForEach(model.composerContext) { item in
                AIContextChip(symbolName: item.kind.symbolName,
                              title: item.title,
                              subtitle: item.subtitle.isEmpty ? item.kind.label : "\(item.kind.label) · \(item.subtitle)",
                              isAuto: false,
                              thumbnailData: item.thumbnailData,
                              onRemove: { model.removeContextItem(id: item.id) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var listeningRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.theme.recording)
                .frame(width: 6, height: 6)
                .scaleEffect(voicePulse ? 1.35 : 0.85)
                .opacity(voicePulse ? 0.55 : 1)
            Text(voiceStatusText)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private var voiceStatusText: String {
        switch voice.state {
        case .listening: return "正在聆听… 再点麦克风或按 Esc 结束"
        case .requestingPermission: return "正在请求麦克风与语音识别权限…"
        case .finishing: return "正在整理识别结果…"
        default: return ""
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 5) {
            plusMenu
            modeMenu
            webToggle
            if model.isStreamingAI {
                AIStreamProgressRing()
                    .padding(.leading, 1)
            }
            Spacer(minLength: 2)
            AIModelPicker()
            micButton
            sendButton
        }
    }

    private var plusMenu: some View {
        Button {
            plusMenuOpen = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(model.theme.secondaryText)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.chipFill.opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.chipStroke, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(L("添加上下文或使用技能"))
        .popover(isPresented: $plusMenuOpen, arrowEdge: .bottom) {
            AIPlusMenuView(isPresented: $plusMenuOpen,
                           onRefocus: { focusToken += 1 },
                           onNewSkill: {
                               DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                   showNewSkillSheet = true
                               }
                           })
                .environmentObject(model)
        }
    }

    private var webToggle: some View {
        let on = model.settings.enableWebSearch
        let hasKey = model.hasAnyWebSearchKey
        return Button {
            model.toggleWebSearch()
            focusToken += 1
        } label: {
            HStack(spacing: 3) {
                Image(systemName: on ? "globe.americas.fill" : "globe")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(on ? model.theme.accent : model.theme.secondaryText)
                Text(L("联网"))
                    .font(.system(size: 10.5, weight: on ? .medium : .regular))
                    .foregroundColor(on ? model.theme.text : model.theme.secondaryText)
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? model.theme.accent.opacity(0.14) : model.theme.chipFill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? model.theme.accent.opacity(0.45) : model.theme.chipStroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(on
              ? (hasKey ? L("联网已开启：AI 会按需要自动检索网络并标注来源；再点关闭") : L("联网已开启，但还没有配置 Key（设置 → 联网检索）"))
              : L("打开联网：AI 只在问题需要外部信息时自动检索，不是每条都搜"))
    }

    private var modeMenu: some View {
        let current = model.settings.aiMode
        return Button {
            modeMenuOpen = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: current.symbolName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(model.theme.accent)
                Text(current.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(model.theme.text)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.chipFill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.chipStroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(current.help)
        .popover(isPresented: $modeMenuOpen, arrowEdge: .bottom) {
            modeListPopover
        }
    }

    private var modeListPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(AIInteractionMode.allCases, id: \.self) { mode in
                ModeOptionRow(mode: mode, selected: model.settings.aiMode == mode) {
                    model.setAIMode(mode)
                    modeMenuOpen = false
                    focusToken += 1
                }
            }
        }
        .padding(6)
        .frame(width: 236)
        .background(RoundedRectangle(cornerRadius: 12).fill(model.theme.composerFill))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.theme.composerStroke, lineWidth: 1))
        .shadow(color: .black.opacity(model.theme.isDark ? 0.38 : 0.14), radius: 12, y: 4)
    }

    private var micButton: some View {
        Button {
            model.toggleVoiceInput()
        } label: {
            ZStack {
                if voice.isListening {
                    Circle()
                        .fill(model.theme.recording.opacity(0.16))
                        .frame(width: 24, height: 24)
                        .scaleEffect(voicePulse ? 1.12 : 0.9)
                        .opacity(voicePulse ? 0.7 : 1)
                }
                Image(systemName: voice.isBusy ? "mic.fill" : "mic")
                    .font(.system(size: 12.5))
                    .foregroundColor(voice.isListening ? model.theme.recording : (voice.isBusy ? model.theme.accent : model.theme.secondaryText))
                    .frame(width: 26, height: 26)
            }
        }
        .buttonStyle(.plain)
        .help(voice.isBusy ? L("结束语音输入（Esc）") : L("语音输入（听写）"))
        .accessibilityLabel(voice.isBusy ? L("结束语音输入") : L("语音输入"))
    }

    private var sendButton: some View {
        Group {
            if model.isStreamingAI {
                Button {
                    model.stopStreaming()
                } label: {
                    ZStack {
                        Circle().fill(model.theme.accent)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(model.theme.isDark ? Color(hex: 0x201E1B) : Color(hex: 0xFAF6EE))
                            .frame(width: 8, height: 8)
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(L("停止生成（Esc）"))
                .accessibilityLabel(L("停止生成"))
            } else {
                let disabled = trimmedText.isEmpty && model.activeSkill == nil
                Button {
                    submit()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(disabled
                                         ? model.theme.secondaryText.opacity(0.55)
                                         : (model.theme.isDark ? Color(hex: 0x201E1B) : Color(hex: 0xFAF6EE)))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(disabled ? model.theme.hairline : model.theme.accent))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .help(L("发送（Enter）· ⌥Enter 换行"))
                .accessibilityLabel(L("发送"))
            }
        }
    }

    // MARK: Actions

    private func handleEscape() {
        if modeMenuOpen {
            modeMenuOpen = false
            return
        }
        if voice.isBusy {
            voice.stop()
            return
        }
        if model.isStreamingAI {
            model.stopStreaming()
            return
        }
        if mentionQuery != nil || commandQuery != nil {
            model.composerText = ""
        }
    }

    private func submit() {
        modeMenuOpen = false
        if voice.isBusy { voice.cancel() }
        let trimmed = trimmedText
        guard !trimmed.isEmpty || model.activeSkill != nil, !model.isStreamingAI else { return }
        if trimmed.hasPrefix("/") {
            let token = trimmed.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map(String.init) ?? trimmed
            let rest = String(trimmed.dropFirst(token.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            switch token {
            case L("/续写"):
                model.composerText = rest
                model.runSelectionAction(.continueWriting)
                focusToken += 1
                return
            case L("/改进"):
                model.composerText = rest
                model.runSelectionAction(.improve)
                focusToken += 1
                return
            case L("/精简"):
                model.composerText = rest
                model.runSelectionAction(.tighten)
                focusToken += 1
                return
            case L("/扩写"):
                model.composerText = rest
                model.runSelectionAction(.expand)
                focusToken += 1
                return
            case L("/查出处"):
                model.composerText = rest
                model.runSelectionAction(.verifySource)
                focusToken += 1
                return
            case L("/相关查询"):
                model.composerText = ""
                focusToken += 1
                model.askRelatedQueryFromSelection()
                return
            case L("/引用"):
                model.composerText = ""
                focusToken += 1
                model.openCitationPicker()
                return
            case L("/文件"):
                model.composerText = rest
                focusToken += 1
                model.importFilesFromComposer()
                return
            case L("/清空"):
                model.composerText = ""
                model.clearComposerContext()
                focusToken += 1
                return
            case L("/新对话"):
                model.composerText = ""
                model.newConversation()
                focusToken += 1
                return
            default:
                break
            }
        }
        model.composerText = ""
        model.sendChat(trimmed)
        focusToken += 1
    }
}

/// 模式浮层中的单项：图标 + 标题 + 说明 + 当前项勾选。
private struct ModeOptionRow: View {
    @EnvironmentObject var model: AppModel
    let mode: AIInteractionMode
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: mode.symbolName)
                    .font(.system(size: 13))
                    .foregroundColor(selected ? model.theme.accent : model.theme.secondaryText)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.title)
                        .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                        .foregroundColor(model.theme.text)
                    Text(mode.subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(model.theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(model.theme.accent)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(hovering ? model.theme.selection.opacity(0.55) : (selected ? model.theme.selection.opacity(0.28) : Color.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
