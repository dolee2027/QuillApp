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

/// 选区旁的键盘原位协作条（⌘U）。一张夹在稿纸边的签条：
/// 上方按键说明、中间内容、底部一行键位提示，全程可不离开键盘完成一次委托。
struct InlineCollaborationView: View {
    @EnvironmentObject var model: AppModel
    let session: InlineSession
    let containerSize: CGSize
    @State private var scrollTick = 0

    private var anchor: CGPoint {
        model.inlineAnchorPoint(for: session.target) ?? session.anchor
    }

    var body: some View {
        let _ = scrollTick
        let width = min(OverlayMetrics.maxWidth, max(OverlayMetrics.minWidth, containerSize.width - 32))
        let point = anchor
        let estimate = min(session.estimatedHeight, max(120, containerSize.height - 32))
        let half = estimate / 2
        let placeBelow = point.y < estimate + 32
        let rawY = placeBelow ? point.y + 20 + half : point.y - 14 - half
        let y = min(max(rawY, half + 8), max(half + 8, containerSize.height - half - 8))
        let x = min(max(point.x, width / 2 + 12), max(width / 2 + 12, containerSize.width - width / 2 - 12))

        InlineCollaborationPanel(session: session)
            .frame(width: width)
            .position(x: x, y: y)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(y: 6)),
                removal: .opacity
            ))
            .animation(.easeOut(duration: OverlayMetrics.appearDuration), value: session.phase)
            .onAppear { scrollTick += 1 }
            .onReceive(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification)) { _ in
                scrollTick += 1
            }
    }
}

private struct InlineCollaborationPanel: View {
    @EnvironmentObject var model: AppModel
    let session: InlineSession

    private var accent: Color { model.theme.accent }
    private var text: Color { model.theme.text }
    private var secondary: Color { model.theme.secondaryText }

    private var headerTitle: String {
        switch session.phase {
        case .command:
            return L("协作")
        case .running:
            return (session.action?.title ?? L("协作")) + L("…")
        case .error:
            return L("没做成")
        default:
            return session.action?.title ?? L("协作")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(model.theme.noteStroke).frame(height: 0.5)
            content.padding(.horizontal, OverlayMetrics.padding).padding(.top, 10)
            footer.padding(.horizontal, OverlayMetrics.padding).padding(.top, 9).padding(.bottom, 10)
        }
        .background(RoundedRectangle(cornerRadius: OverlayMetrics.cornerRadius).fill(model.theme.noteSurface))
        .clipShape(RoundedRectangle(cornerRadius: OverlayMetrics.cornerRadius))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(accent.opacity(0.8))
                .frame(width: 2.5)
                .padding(.vertical, 10)
        }
        .overlay(RoundedRectangle(cornerRadius: OverlayMetrics.cornerRadius).stroke(model.theme.noteStroke, lineWidth: 0.5))
        .shadow(color: model.theme.noteShadow, radius: 14, x: 0, y: 6)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(headerTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(accent)
                .lineLimit(1)
            if session.phase == .command {
                Text(session.highlightedAction.summary)
                    .font(.system(size: 10.5))
                    .foregroundColor(secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(L("⌘U"))
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(secondary.opacity(0.8))
        }
        .padding(.horizontal, OverlayMetrics.padding)
        .padding(.top, 9)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .command:
            commandContent
        case .running:
            runningContent
        case .results:
            resultsContent
        case .discussion:
            discussionContent
        case .preview:
            previewContent
        case .verification:
            verificationContent
        case .error:
            errorContent
        }
    }

    // MARK: - 命令

    private var commandContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(QuickDelegate.allCases, id: \.self) { delegate in
                    actionChip(delegate)
                }
            }
            HStack(spacing: 8) {
                Text(L("补充"))
                    .font(.system(size: 10.5))
                    .foregroundColor(secondary)
                ZStack(alignment: .leading) {
                    if session.input.isEmpty {
                        Text(L("可选要求，会一并交给这次委托…"))
                            .font(.system(size: 12))
                            .foregroundColor(secondary.opacity(0.75))
                            .padding(.horizontal, 6)
                    }
                    InlineInputTextView(text: Binding(get: { session.input }, set: { model.setInlineInput($0) }),
                                        textColor: model.theme.nsText,
                                        accentColor: model.theme.nsAccent,
                                        focusSerial: session.focusSerial)
                        .frame(height: 26)
                }
                .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.keyCapFill))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.keyCapStroke, lineWidth: 0.5))
            }
        }
    }

    private func actionChip(_ delegate: QuickDelegate) -> some View {
        let selected = session.highlightedAction == delegate
        return Button {
            model.triggerInlineDelegate(delegate)
        } label: {
            HStack(spacing: 4) {
                InlineKeyCap(text: "\(delegate.digit)", active: selected)
                Text(delegate.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .foregroundColor(selected ? accent : text)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? accent.opacity(0.11) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? accent.opacity(0.5) : model.theme.keyCapStroke.opacity(0.8),
                                                              lineWidth: selected ? 0.8 : 0.5))
        }
        .buttonStyle(.plain)
        .help(delegate.summary)
    }

    // MARK: - 运行中

    private var runningContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                Text(session.action?.title ?? L("协作"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(text)
                Text(L("正在处理…"))
                    .font(.system(size: 11.5))
                    .foregroundColor(secondary)
            }
            let trimmed = session.streamText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                ScrollView {
                    Text(String(trimmed.suffix(600)))
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .lineSpacing(3)
                        .foregroundColor(secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
            }
        }
    }

    // MARK: - 找积累结果

    @ViewBuilder
    private var resultsContent: some View {
        if session.results.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(emptyTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(text)
                Text(emptySubtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 2)
        } else {
            VStack(spacing: 6) {
                ForEach(Array(session.results.enumerated()), id: \.element.id) { index, snippet in
                    resultCard(index: index, snippet: snippet)
                }
            }
        }
        if let notice = session.notice {
            Text(notice)
                .font(.system(size: 11))
                .foregroundColor(model.theme.aiSuccess)
                .padding(.top, 6)
        }
    }

    private var emptyTitle: String {
        switch session.emptyReason {
        case .notSearched: return L("未检索")
        case .noIndex: return L("索引未建")
        case .noResults, .none: return L("无结果")
        }
    }

    private var emptySubtitle: String {
        switch session.emptyReason {
        case .notSearched: return L("资料检索已关闭。可在「设置 → 写作」打开后再试。")
        case .noIndex: return L("资料还没有建立搜索索引，先在资料区索引资料后再试。")
        case .noResults, .none: return L("本机资料里没有找到与这段文字相近的片段。")
        }
    }

    private func resultCard(index: Int, snippet: RetrievedSnippet) -> some View {
        let selected = session.highlightedResult == index
        return Button {
            model.activateInlineResult(at: index)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                InlineKeyCap(text: "\(index + 1)", active: selected)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(snippet.text.replacingOccurrences(of: "\n", with: " "))
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .lineSpacing(2)
                        .foregroundColor(text)
                        .lineLimit(selected ? 4 : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(sourceLine(for: snippet))
                        .font(.system(size: 10.5))
                        .foregroundColor(secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? accent.opacity(0.08) : model.theme.fieldBackground.opacity(0.6)))
            .overlay(alignment: .leading) {
                if selected {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(accent)
                        .frame(width: 2.5)
                        .padding(.vertical, 6)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func sourceLine(for snippet: RetrievedSnippet) -> String {
        [snippet.displayBook, snippet.author, snippet.page]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    // MARK: - 推敲

    private var discussionContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            ScrollView {
                Text(session.streamText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? L("……")
                     : session.streamText)
                    .font(.custom("STSongti-SC-Regular", size: 13))
                    .lineSpacing(4)
                    .foregroundColor(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 198)
            if let notice = session.notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundColor(secondary)
            }
        }
    }

    // MARK: - 改表达预览

    @ViewBuilder
    private var previewContent: some View {
        if let suggestion = session.suggestion {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    DiffView(old: suggestion.originalText, new: suggestion.replacement)
                }
                .frame(maxHeight: 210)
                Text(L("采纳措辞 ≠ 事实已核"))
                    .font(.system(size: 10.5))
                    .foregroundColor(secondary)
                if !suggestion.explanation.isEmpty {
                    Text(suggestion.explanation)
                        .font(.system(size: 11.5))
                        .foregroundColor(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Text(L("没有可预览的改写。"))
                .font(.system(size: 12))
                .foregroundColor(secondary)
        }
    }

    // MARK: - 核出处

    @ViewBuilder
    private var verificationContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(session.streamText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? L("……")
                     : session.streamText)
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .lineSpacing(4)
                    .foregroundColor(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 150)
            if session.verificationSources.isEmpty {
                Text(L("本次没有送出资料片段，无法核对出处；可先打开资料检索再试。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(session.verificationSources.enumerated()), id: \.element.id) { index, source in
                        sourceCard(index: index, source: source)
                    }
                }
            }
        }
    }

    private func sourceCard(index: Int, source: SentSource) -> some View {
        let selected = session.highlightedSource == index
        return Button {
            model.activateInlineVerificationSource(at: index)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                InlineKeyCap(text: "\(index + 1)", active: selected)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(text)
                        .lineLimit(1)
                    Text(source.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 11.5))
                        .foregroundColor(secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? accent.opacity(0.08) : model.theme.fieldBackground.opacity(0.55)))
            .overlay(alignment: .leading) {
                if selected {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(accent)
                        .frame(width: 2.5)
                        .padding(.vertical, 5)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 错误

    private var errorContent: some View {
        Text(session.errorText ?? L("出了点问题。"))
            .font(.system(size: 12))
            .foregroundColor(model.theme.aiWarning)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 键位提示

    @ViewBuilder
    private var footer: some View {
        switch session.phase {
        case .command:
            hints([("1–4", L("选择")), ("↑↓", L("切换")), ("↵", L("开始")), ("Esc", L("收起"))])
        case .running:
            hints([("Esc", L("取消"))])
        case .results:
            hints([("↑↓", L("选择")), ("↵", L("插入引用")), ("⌥↵", L("留给本节")), ("⌘↩", L("看原文")), ("Esc", L("返回"))])
        case .discussion:
            hints([("↵", L("收起")), ("Esc", L("返回"))])
        case .preview:
            hints([("↵", L("采纳")), ("Esc", L("放弃"))])
        case .verification:
            hints([("↑↓", L("选来源")), ("↵", L("插入引用")), ("⌘↩", L("看原文")), ("Esc", L("返回"))])
        case .error:
            hints([("↵", L("重试")), ("Esc", L("返回"))])
        }
    }

    private func hints(_ items: [(String, String)]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 3) {
                    InlineKeyCap(text: item.0)
                    Text(item.1)
                        .font(.system(size: 10.5))
                        .foregroundColor(secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct InlineKeyCap: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var active: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(active ? model.theme.accent : model.theme.secondaryText)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(active ? model.theme.accent.opacity(0.12) : model.theme.keyCapFill))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(active ? model.theme.accent.opacity(0.45) : model.theme.keyCapStroke, lineWidth: 0.5))
    }
}

/// 协作条里的紧凑输入框：支持中文输入法（标记文本期间不拦截按键）。
final class InlineInnerTextView: NSTextView {}

struct InlineInputTextView: NSViewRepresentable {
    @Binding var text: String
    var textColor: NSColor
    var accentColor: NSColor
    var focusSerial: Int

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineInputTextView
        var lastFocusSerial: Int = -1

        init(_ parent: InlineInputTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder

        let tv = InlineInnerTextView()
        tv.drawsBackground = false
        tv.isRichText = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: 12)
        tv.textColor = textColor
        tv.insertionPointColor = accentColor
        tv.delegate = context.coordinator
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 0, height: 4)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.minSize = NSSize(width: 0, height: 20)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.string = text
        tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? InlineInnerTextView else { return }
        tv.textColor = textColor
        tv.insertionPointColor = accentColor
        if tv.string != text, !tv.hasMarkedText() {
            tv.string = text
            let length = (text as NSString).length
            tv.setSelectedRange(NSRange(location: length, length: 0))
        }
        if context.coordinator.lastFocusSerial != focusSerial {
            context.coordinator.lastFocusSerial = focusSerial
            DispatchQueue.main.async { [weak tv] in
                guard let tv, let window = tv.window else { return }
                if window.firstResponder !== tv {
                    window.makeFirstResponder(tv)
                }
            }
        }
    }
}
