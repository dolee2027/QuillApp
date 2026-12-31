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

/// 鼠标拖选结束后出现的小浮签：添加到对话、相关查询；在资料里还会多一个「留作候选」。
/// 只锚定在选区末端（顺向拖选时的落点）下方或选区起端（逆向拖选时的落点）上方，
/// 与鼠标选择方向一致，不盖住选区本身。
enum SelectionPromptPlacement {

    struct Result: Equatable {
        var origin: CGPoint
        var isAbove: Bool
    }

    static let gap: CGFloat = 8
    static let edge: CGFloat = 8

    /// - Parameters:
    ///   - lineRect: 落点所在行的矩形（文本视图坐标，已含内边距）
    ///   - glyphRect: 落点字符的矩形（文本视图坐标）
    ///   - containerSize: 文本视图可见尺寸
    ///   - promptSize: 浮签尺寸
    ///   - forward: 顺向拖选（从左上到右下）为 true，浮签在下方；逆向在上方
    static func solve(lineRect: CGRect,
                      glyphRect: CGRect,
                      containerSize: CGSize,
                      promptSize: CGSize,
                      forward: Bool,
                      gap: CGFloat = gap,
                      edge: CGFloat = edge) -> Result {
        let maxX = max(edge, containerSize.width - promptSize.width - edge)
        let centered = glyphRect.midX - promptSize.width / 2
        let x = min(max(centered, edge), maxX)

        let belowY = lineRect.maxY + gap
        let aboveY = lineRect.minY - gap - promptSize.height
        let canBelow = belowY + promptSize.height <= containerSize.height - edge
        let canAbove = aboveY >= edge

        let isAbove: Bool
        if forward {
            if canBelow { isAbove = false }
            else if canAbove { isAbove = true }
            else { isAbove = false }
        } else {
            if canAbove { isAbove = true }
            else if canBelow { isAbove = false }
            else { isAbove = true }
        }
        var y = isAbove ? aboveY : belowY
        y = min(max(y, edge), max(edge, containerSize.height - promptSize.height - edge))
        return Result(origin: CGPoint(x: x, y: y), isAbove: isAbove)
    }

    /// 拖选是否顺向：按下点落在选区起端（含）之前。方向只用于决定浮签在上还是在下。
    static func isForward(mouseDownIndex: Int, selection: NSRange) -> Bool {
        mouseDownIndex <= selection.location
    }
}

struct SelectionPromptView: View {
    let theme: AppTheme
    var onAddToAI: () -> Void
    var onRelatedQuery: (() -> Void)? = nil
    var onSaveCandidate: (() -> Void)? = nil

    @State private var hoveringAdd = false
    @State private var hoveringRelated = false
    @State private var hoveringCandidate = false

    var body: some View {
        HStack(spacing: 2) {
            promptButton(
                title: L("添加到对话"),
                symbol: "text.bubble",
                hovering: $hoveringAdd,
                action: onAddToAI
            )
            if let onRelatedQuery {
                Rectangle()
                    .fill(theme.noteStroke.opacity(0.55))
                    .frame(width: 1, height: 14)
                promptButton(
                    title: L("相关查询"),
                    symbol: "magnifyingglass",
                    hovering: $hoveringRelated,
                    action: onRelatedQuery
                )
            }
            if let onSaveCandidate {
                Rectangle()
                    .fill(theme.noteStroke.opacity(0.55))
                    .frame(width: 1, height: 14)
                promptButton(
                    title: L("留作候选"),
                    symbol: "bookmark",
                    hovering: $hoveringCandidate,
                    action: onSaveCandidate
                )
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: OverlayMetrics.cornerRadius, style: .continuous)
                .fill(theme.noteSurface)
                .shadow(color: theme.noteShadow, radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OverlayMetrics.cornerRadius, style: .continuous)
                .strokeBorder(theme.noteStroke.opacity(0.7), lineWidth: 0.7)
        )
    }

    private func promptButton(title: String, symbol: String, hovering: Binding<Bool>, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(hovering.wrappedValue ? theme.accent : theme.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering.wrappedValue ? theme.accent.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.wrappedValue = $0 }
    }
}
