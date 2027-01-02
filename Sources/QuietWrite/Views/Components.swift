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

struct HLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Rectangle().fill(model.theme.hairline).frame(height: 1)
    }
}

struct VLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Rectangle().fill(model.theme.hairline).frame(width: 1)
    }
}

/// 侧栏与 AI 栏宽度的夹紧与默认复位计算（纯函数，便于单测）。
enum PaneMetrics {
    static let defaultSidebarWidth: Double = 248
    static let defaultAIWidth: Double = 356
    static let minSidebarWidth: Double = 176
    static let maxSidebarWidth: Double = 420
    static let minAIWidth: Double = 280
    static let maxAIWidth: Double = 640
    static let minCenterWidth: Double = 360

    static func clamp(_ value: Double, min: Double, max: Double) -> Double {
        Swift.min(Swift.max(value, min), Swift.max(min, max))
    }

    /// 侧栏拖动时的上限：给另一侧与中间正文区留出最小空间。
    static func maxSidebarWidth(available: Double, ai: Double) -> Double {
        clamp(min(maxSidebarWidth, available - ai - minCenterWidth), min: minSidebarWidth, max: maxSidebarWidth)
    }

    /// AI 栏拖动时的上限：给侧栏与中间正文区留出最小空间。
    static func maxAIWidth(available: Double, sidebar: Double) -> Double {
        clamp(min(maxAIWidth, available - sidebar - minCenterWidth), min: minAIWidth, max: maxAIWidth)
    }

    /// 在给定窗口可用宽度下计算实际显示的侧栏 / AI 栏宽度，保证中间写作区不被挤没。
    static func effective(sidebar: Double, ai: Double, sidebarVisible: Bool, aiVisible: Bool, available: Double) -> (sidebar: Double, ai: Double) {
        var s = sidebarVisible ? clamp(sidebar, min: minSidebarWidth, max: min(maxSidebarWidth, available * 0.35)) : 0
        var a = aiVisible ? clamp(ai, min: minAIWidth, max: min(maxAIWidth, available * 0.5)) : 0
        var overflow = s + a + minCenterWidth - available
        guard overflow > 0 else { return (s, a) }
        // 先收窄超出最小宽度的部分（优先 AI 栏，其次侧栏）。
        let extraA = max(0, a - (aiVisible ? minAIWidth : 0))
        let cutA = min(extraA, overflow)
        a -= cutA
        overflow -= cutA
        if overflow <= 0 { return (s, a) }
        let extraS = max(0, s - (sidebarVisible ? minSidebarWidth : 0))
        let cutS = min(extraS, overflow)
        s -= cutS
        overflow -= cutS
        if overflow <= 0 { return (s, a) }
        // 窗口连两侧最小宽度都放不下时，按比例继续收窄两侧，保证正文区仍有 minCenterWidth。
        let total = s + a
        if total > 0 {
            let factor = max(0, (total - overflow) / total)
            s *= factor
            a *= factor
        }
        return (s, a)
    }
}

/// AI 输入区拖动高度的夹紧与默认复位计算（纯函数，便于单测）。
enum AIComposerMetrics {
    static let defaultComposerHeight: Double = 176
    static let minComposerHeight: Double = 132
    static let maxComposerHeight: Double = 420
    /// 给 AI 栏标题与消息区留出的最小高度。
    static let minMessageAreaHeight: Double = 140

    static func clamp(_ value: Double, min: Double, max: Double) -> Double {
        Swift.min(Swift.max(value, min), Swift.max(min, max))
    }

    /// 在当前 AI 栏可用高度下，输入区可拖到的最大高度。
    static func maxComposerHeight(available: Double) -> Double {
        clamp(min(maxComposerHeight, available - minMessageAreaHeight),
              min: minComposerHeight,
              max: maxComposerHeight)
    }
}

/// 可拖动的分隔线：拖动调整宽度，双击恢复默认值。
struct ResizableDivider: View {
    @EnvironmentObject var model: AppModel
    enum Side { case left, right }
    let side: Side
    let width: Double
    let onResize: (Double, Bool) -> Void
    let onReset: () -> Void

    @State private var hovering = false
    @State private var cursorPushed = false
    @State private var startWidth: Double? = nil

    var body: some View {
        Rectangle()
            .fill(hovering ? model.theme.accent.opacity(0.45) : model.theme.hairline)
            .frame(width: hovering ? 2 : 1)
            .frame(width: 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        if startWidth == nil { startWidth = width }
                        let delta = side == .left
                            ? (value.location.x - value.startLocation.x)
                            : (value.startLocation.x - value.location.x)
                        onResize((startWidth ?? width) + Double(delta), false)
                    }
                    .onEnded { value in
                        let delta = side == .left
                            ? (value.location.x - value.startLocation.x)
                            : (value.startLocation.x - value.location.x)
                        onResize((startWidth ?? width) + Double(delta), true)
                        startWidth = nil
                    }
            )
            .onTapGesture(count: 2) {
                startWidth = nil
                onReset()
            }
            .onHover { isHovering in
                hovering = isHovering
                if isHovering && !cursorPushed {
                    NSCursor.resizeLeftRight.push()
                    cursorPushed = true
                } else if !isHovering && cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            }
            .onDisappear {
                if cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            }
            .help(L("拖动调整宽度，双击恢复默认"))
    }
}

/// 水平分隔线：上下拖动调整输入区高度，双击恢复默认值。
struct HorizontalResizableDivider: View {
    @EnvironmentObject var model: AppModel
    let height: Double
    let onResize: (Double, Bool) -> Void
    let onReset: () -> Void

    @State private var hovering = false
    @State private var cursorPushed = false
    @State private var startHeight: Double? = nil

    var body: some View {
        Rectangle()
            .fill(hovering ? model.theme.accent.opacity(0.45) : model.theme.hairline)
            .frame(height: hovering ? 2 : 1)
            .frame(height: 8)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        if startHeight == nil { startHeight = height }
                        let delta = value.startLocation.y - value.location.y
                        onResize((startHeight ?? height) + Double(delta), false)
                    }
                    .onEnded { value in
                        let delta = value.startLocation.y - value.location.y
                        onResize((startHeight ?? height) + Double(delta), true)
                        startHeight = nil
                    }
            )
            .onTapGesture(count: 2) {
                startHeight = nil
                onReset()
            }
            .onHover { isHovering in
                hovering = isHovering
                if isHovering && !cursorPushed {
                    NSCursor.resizeUpDown.push()
                    cursorPushed = true
                } else if !isHovering && cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            }
            .onDisappear {
                if cursorPushed {
                    NSCursor.pop()
                    cursorPushed = false
                }
            }
            .help(L("拖动调整输入区高度，双击恢复默认"))
    }
}

struct IconButton: View {
    @EnvironmentObject var model: AppModel
    let systemName: String
    let help: String
    var active: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(active ? model.theme.accent : (hovering ? model.theme.text : model.theme.secondaryText))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? model.theme.selection.opacity(0.6) : Color.clear))
        }
        .buttonStyle(.plain)
        .qwTooltip(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

private struct TipFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// 停留约 0.35 秒后在控件下方显示深色提示气泡，样式与 Word 的「写全屏」提示一致。
struct QWHoverTipModifier: ViewModifier {
    @EnvironmentObject var model: AppModel
    let text: String
    @State private var frame: CGRect = .zero
    @State private var tipID = UUID()
    @State private var showTask: Task<Void, Never>?
    @State private var hideTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .overlay(GeometryReader { proxy in
                Color.clear
                    .preference(key: TipFrameKey.self, value: proxy.frame(in: .global))
                    .allowsHitTesting(false)
            })
            .onPreferenceChange(TipFrameKey.self) { frame = $0 }
            .onHover { hovering in
                showTask?.cancel()
                hideTask?.cancel()
                guard hovering else {
                    if model.hoverTip?.id == tipID { model.hoverTip = nil }
                    return
                }
                let anchor = frame
                let id = tipID
                showTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        model.hoverTip = HoverTip(id: id, text: text, x: anchor.midX, y: anchor.maxY + 18, rect: anchor)
                        hideTask = Task {
                            try? await Task.sleep(nanoseconds: 2_600_000_000)
                            guard !Task.isCancelled else { return }
                            await MainActor.run {
                                if model.hoverTip?.id == id { model.hoverTip = nil }
                            }
                        }
                    }
                }
            }
            .onDisappear {
                showTask?.cancel()
                hideTask?.cancel()
                if model.hoverTip?.id == tipID { model.hoverTip = nil }
            }
    }
}

extension View {
    func qwTooltip(_ text: String) -> some View {
        modifier(QWHoverTipModifier(text: text))
    }
}

struct AccentButtonStyle: ButtonStyle {
    let theme: AppTheme
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(theme.isDark ? Color(hex: 0x201E1B) : Color(hex: 0xFAF6EE))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(theme.accent.opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)))
    }
}

struct GhostButtonStyle: ButtonStyle {
    let theme: AppTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .regular))
            .foregroundColor(theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(configuration.isPressed ? theme.selection.opacity(0.6) : Color.clear))
    }
}

struct SmallActionButton: View {
    @EnvironmentObject var model: AppModel
    let title: String
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: prominent ? .medium : .regular))
                .foregroundColor(disabled ? model.theme.secondaryText.opacity(0.5) : (prominent ? (model.theme.isDark ? Color(hex: 0x201E1B) : Color(hex: 0xFAF6EE)) : model.theme.accent))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(prominent && !disabled ? model.theme.accent.opacity(hovering ? 0.85 : 1) : (hovering && !disabled ? model.theme.selection.opacity(0.5) : Color.clear)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}

struct FieldBackgroundModifier: ViewModifier {
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
    }
}

extension View {
    func qwField() -> some View {
        modifier(FieldBackgroundModifier())
    }
}

struct EmptyStateHint: View {
    @EnvironmentObject var model: AppModel
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundColor(model.theme.secondaryText)
            Text(subtitle).font(.system(size: 12)).foregroundColor(model.theme.secondaryText.opacity(0.85)).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


// MARK: - 行内重命名：点击输入框外即提交

/// 行内重命名时监听鼠标按下：点到当前输入框之外的任何位置就立即以当前内容提交命名，无需再按回车。
struct OutsideClickCommitMonitor: NSViewRepresentable {
    let isActive: Bool
    let onCommit: () -> Void

    final class Coordinator {
        var monitor: Any?
        var onCommit: (() -> Void)?

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit { removeMonitor() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCommit = onCommit
        if isActive, context.coordinator.monitor == nil {
            context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak coordinator = context.coordinator] event in
                guard let coordinator else { return event }
                if !Self.isInsideActiveField(event), let commit = coordinator.onCommit {
                    // 让本次点击先送达目标位置，再提交命名，不吞掉用户点击。
                    DispatchQueue.main.async { commit() }
                }
                return event
            }
        } else if !isActive {
            context.coordinator.removeMonitor()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    /// 点击是否落在当前正在编辑的文本框内部（框内点击用于移动光标、选择文字，不提交）。
    private static func isInsideActiveField(_ event: NSEvent) -> Bool {
        guard let fieldEditor = event.window?.firstResponder as? NSTextView,
              let field = fieldEditor.delegate as? NSTextField else { return false }
        let rect = field.convert(field.bounds, to: nil)
        return rect.contains(event.locationInWindow)
    }
}

extension View {
    /// 行内命名输入框：点到输入框外即自动以当前内容提交。
    func commitOnOutsideClick(isActive: Bool, commit: @escaping () -> Void) -> some View {
        background(
            OutsideClickCommitMonitor(isActive: isActive, onCommit: commit)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}
