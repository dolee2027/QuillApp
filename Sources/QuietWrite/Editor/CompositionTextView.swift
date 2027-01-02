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

import AppKit
import CoreImage
import SwiftUI
import QuietWriteCore

enum TableEditCommand: Equatable {
    case insertRowAbove
    case insertRowBelow
    case deleteRow
    case insertColumnLeft
    case insertColumnRight
    case deleteColumn
}

/// 复制 / 粘贴时的一段内容：文字段带段落样式，引用段携带完整 CitationRef，图片段携带原图数据与可选缩放/对齐。
/// 三段都能在应用内复制粘贴与拖动移动时原样保留，引用编号不会因为移动位置退化成普通数字。
enum QWPasteSegment {
    case text(String, ParagraphStyle)
    case citation(CitationRef)
    case image(data: Data, ext: String, scale: Double?, alignment: ParagraphAlignment?)
}

private extension NSPasteboard.PasteboardType {
    static let qwRichContent = NSPasteboard.PasteboardType("com.quietwrite.rich-content")
    static let png = NSPasteboard.PasteboardType("public.png")
    static let jpeg = NSPasteboard.PasteboardType("public.jpeg")
    static let tiff = NSPasteboard.PasteboardType("public.tiff")
    static let gif = NSPasteboard.PasteboardType("com.compuserve.gif")
    static let bmp = NSPasteboard.PasteboardType("com.microsoft.bmp")
    static let heic = NSPasteboard.PasteboardType("public.heic")
}

final class CompositionTextView: NSTextView {
    var qwSettings = AppSettings()
    var qwTheme: AppTheme = .paper
    var assetsDir: URL?
    var columnWidth: CGFloat = CGFloat(AppSettings.defaultColumnWidth)
    var isTypewriterEnabled = false
    var isCurrentLineHighlightEnabled = true
    /// 当前段之外的淡化强度（0...1）。
    var focusDimLevel: Double = 0
    /// 焦点模式：只亮起光标所在的行 / 句 / 段，其余文字淡化。
    var focusHighlight: FocusHighlight = .off
    /// 是否处于全屏专注模式：焦点淡化只在专注模式下生效，退出后普通视图不淡化。
    var isFocusPresentation = false
    /// 多卷会话中，每个卷首小节 → 卷标题；用于在卷之间绘制分隔标示。
    var volumeLabels: [String: String] = [:]
    var onEscape: (() -> Bool)?
    var onPasteImage: ((NSImage) -> Bool)?
    var onPasteImageData: ((Data, String) -> Bool)?
    var onPasteImageFile: ((URL) -> Bool)?
    var onPasteRichSegments: (([QWPasteSegment]) -> Bool)?
    var onEditImage: (() -> Void)?
    var onFocusChange: (() -> Void)?
    var onContextMenuAIAction: ((AIAction) -> Void)?
    var onContextMenuAddSelectionToAI: (() -> Void)?
    var onContextMenuRelatedQuery: (() -> Void)?
    var onContextMenuPickCitation: (() -> Void)?
    var onContextMenuExternalCitation: (() -> Void)?
    /// 资料里选中一段文字后：把所选原文留作候选。
    var onContextMenuSaveCandidate: (() -> Void)?
    /// 鼠标拖选后浮签上的动作。
    var onSelectionPromptAddToAI: (() -> Void)?
    var onSelectionPromptRelatedQuery: (() -> Void)?
    var onSelectionPromptSaveCandidate: (() -> Void)?

    private var selectionPromptHost: NSHostingView<SelectionPromptView>?
    private var isTrackingMouseSelection = false
    /// 拖动选区移动文字时，目标插入位置的视觉竖线（UTF-16 下标）。
    private var dragTargetIndex: Int?
    /// 拖动移动文字时跟随鼠标的半透明文字虚影卡片。
    private var dragGhostView: DragGhostView?

    /// 拖动移动文字时的鼠标样式：深色圆底 + 白色四向箭头，提示当前正在搬动文字。
    private static let dragMoveCursor: NSCursor = {
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size)
        image.lockFocus()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 5
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
        shadow.set()
        let disc = NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 22, height: 22))
        NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.94).setFill()
        disc.fill()
        let palette = NSImage.SymbolConfiguration(paletteColors: [.white])
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold).applying(palette)
        if let symbol = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right",
                                accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let s = symbol.size
            symbol.draw(in: NSRect(x: (size.width - s.width) / 2,
                                   y: (size.height - s.height) / 2,
                                   width: s.width, height: s.height))
        }
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    var isEditorActive: Bool { window?.firstResponder === self }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?() }
        needsDisplay = true
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            dismissSelectionPrompt()
            onFocusChange?()
        }
        needsDisplay = true
        return ok
    }

    override func setSelectedRange(_ charRange: NSRange) {
        super.setSelectedRange(charRange)
        if !isTrackingMouseSelection { dismissSelectionPrompt() }
        if focusHighlight != .off || isCurrentLineHighlightEnabled { needsDisplay = true }
    }

    override func setSelectedRange(_ charRange: NSRange,
                                   affinity: NSSelectionAffinity,
                                   stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRange(charRange, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !isTrackingMouseSelection { dismissSelectionPrompt() }
        if focusHighlight != .off || isCurrentLineHighlightEnabled { needsDisplay = true }
    }

    // MARK: - Selection prompt (mouse drag only)

    override func mouseDown(with event: NSEvent) {
        dismissSelectionPrompt()
        if event.clickCount == 1, !hasMarkedText(), isEditable,
           handleSelectionDragMouseDown(event) {
            return
        }
        let downPoint = convert(event.locationInWindow, from: nil)
        var downIndex = characterIndexForInsertion(at: downPoint)
        isTrackingMouseSelection = true
        super.mouseDown(with: event)
        isTrackingMouseSelection = false
        guard let window,
              onSelectionPromptAddToAI != nil || onSelectionPromptRelatedQuery != nil || onSelectionPromptSaveCandidate != nil else { return }
        let endPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let moved = hypot(endPoint.x - downPoint.x, endPoint.y - downPoint.y) > 3
        let range = selectedRange()
        let length = (string as NSString).length
        guard moved, range.length > 0, range.location >= 0, range.location + range.length <= length else { return }
        if downIndex == NSNotFound { downIndex = range.location }
        let forward = SelectionPromptPlacement.isForward(mouseDownIndex: downIndex, selection: range)
        DispatchQueue.main.async { [weak self] in
            self?.showSelectionPrompt(range: range, forward: forward)
        }
    }

    /// 选中文字后按住选区拖动：像 Word 一样把文字移动到目标位置（保留引用载荷与样式）。
    /// 返回 true 表示鼠标事件已由拖动逻辑处理；没有真正拖动时把光标落在点击处。
    private func handleSelectionDragMouseDown(_ event: NSEvent) -> Bool {
        let source = selectedRange()
        guard source.length > 0, let window, let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return false }
        let point = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyphIndex = lm.glyphIndex(for: containerPoint, in: tc)
        guard storage.length > 0, lm.numberOfGlyphs > 0, glyphIndex < lm.numberOfGlyphs else { return false }
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else { return false }
        let charIndex = lm.characterIndexForGlyph(at: glyphIndex)
        guard charIndex >= source.location && charIndex < source.upperBound else { return false }

        window.makeFirstResponder(self)
        var isDragging = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let p = convert(next.locationInWindow, from: nil)
            if next.type == .leftMouseDragged {
                if !isDragging && hypot(p.x - point.x, p.y - point.y) > 4 {
                    isDragging = true
                    beginDragFeedback(source: source, at: next.locationInWindow, in: window)
                }
                if isDragging {
                    let target = dropTarget(at: p, source: source)
                    if dragTargetIndex != target {
                        dragTargetIndex = target
                        needsDisplay = true
                        displayIfNeeded()
                    }
                    positionDragGhost(at: next.locationInWindow, in: window)
                    Self.dragMoveCursor.set()
                    autoscrollForDrag(point: p)
                }
            } else {
                let finalTarget = isDragging ? dropTarget(at: p, source: source) : nil
                dragTargetIndex = nil
                if isDragging { endDragFeedback() }
                needsDisplay = true
                displayIfNeeded()
                if let finalTarget {
                    _ = moveSelection(toUTF16: finalTarget)
                } else if !isDragging {
                    let loc = min(max(0, charIndex), (string as NSString).length)
                    setSelectedRange(NSRange(location: loc, length: 0))
                }
                return true
            }
        }
        dragTargetIndex = nil
        endDragFeedback()
        needsDisplay = true
        displayIfNeeded()
        return true
    }

    // MARK: - Drag ghost & cursor

    private func beginDragFeedback(source: NSRange, at locationInWindow: NSPoint, in window: NSWindow) {
        endDragFeedback()
        guard let contentView = window.contentView, let storage = textStorage else { return }
        let substring = storage.attributedSubstring(from: source)
        var preferredWidth: CGFloat = 0
        if let lm = layoutManager, let tc = textContainer, lm.numberOfGlyphs > 0 {
            let glyphRange = lm.glyphRange(forCharacterRange: source, actualCharacterRange: nil)
            if glyphRange.length > 0 {
                preferredWidth = ceil(lm.boundingRect(forGlyphRange: glyphRange, in: tc).width)
            }
        }
        guard let snapshot = makeDragGhostSnapshot(from: substring, preferredWidth: preferredWidth) else { return }
        let ghost = DragGhostView(image: snapshot.image,
                                  size: snapshot.size,
                                  accent: qwTheme.nsAccent,
                                  background: qwTheme.nsEditorBackground)
        contentView.addSubview(ghost, positioned: .above, relativeTo: nil)
        dragGhostView = ghost
        positionDragGhost(at: locationInWindow, in: window)
        Self.dragMoveCursor.set()
    }

    private func positionDragGhost(at locationInWindow: NSPoint, in window: NSWindow) {
        guard let ghost = dragGhostView, let contentView = window.contentView else { return }
        let p = contentView.convert(locationInWindow, from: nil)
        let size = ghost.bounds.size
        let margin: CGFloat = 8
        let minX = contentView.bounds.minX + margin
        let maxX = max(minX, contentView.bounds.maxX - size.width - margin)
        var x = p.x + 18
        if x > maxX { x = p.x - size.width - 18 }
        x = min(max(minX, x), maxX)
        let minY = contentView.bounds.minY + margin
        let maxY = max(minY, contentView.bounds.maxY - size.height - margin)
        var y: CGFloat
        if contentView.isFlipped {
            y = p.y + 16
            if y > maxY { y = p.y - size.height - 16 }
        } else {
            y = p.y - size.height - 16
            if y < minY { y = p.y + 16 }
        }
        y = min(max(minY, y), maxY)
        ghost.frame.origin = NSPoint(x: x, y: y)
    }

    private func endDragFeedback() {
        dragGhostView?.removeFromSuperview()
        dragGhostView = nil
        if let window {
            window.invalidateCursorRects(for: self)
        }
        NSCursor.arrow.set()
    }

    /// 把选中的富文本渲染成与原文同宽、表面虚化的半透明拖动虚影（只作示意，不是清晰正文）。
    private func makeDragGhostSnapshot(from substring: NSAttributedString, preferredWidth: CGFloat = 0) -> (image: NSImage, size: NSSize)? {
        guard substring.length > 0 else { return nil }
        let maxAllowedWidth: CGFloat = 620
        let targetWidth: CGFloat
        if preferredWidth > 0 {
            targetWidth = min(max(44, ceil(preferredWidth) + 4), maxAllowedWidth)
        } else {
            targetWidth = 320
        }
        let maxTextHeight: CGFloat = 190
        let drawOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let measured = substring.boundingRect(with: NSSize(width: targetWidth, height: .greatestFiniteMagnitude),
                                              options: drawOptions)
        let textWidth = max(36, min(maxAllowedWidth, max(targetWidth, ceil(measured.width))))
        let fullHeight = ceil(measured.height)
        let textHeight = min(max(22, fullHeight), maxTextHeight)
        let padX: CGFloat = 12
        let padY: CGFloat = 10
        let size = NSSize(width: textWidth + padX * 2, height: textHeight + padY * 2)
        let truncated = fullHeight > maxTextHeight + 0.5
        let sharp = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let textRect = NSRect(x: padX, y: padY, width: textWidth, height: textHeight)
            ctx.saveGState()
            ctx.clip(to: textRect)
            substring.draw(with: textRect, options: drawOptions)
            if truncated {
                // 长选区底部渐隐，读作“虚影”而不是生硬截断。
                ctx.setBlendMode(.destinationOut)
                let fade = min(36, textHeight * 0.35)
                let colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.drawLinearGradient(gradient,
                                           start: CGPoint(x: 0, y: textRect.maxY - fade),
                                           end: CGPoint(x: 0, y: textRect.maxY),
                                           options: [])
                }
            }
            ctx.restoreGState()
            return true
        }
        return (blurredGhostImage(sharp, radius: 2.4), size)
    }

    private func blurredGhostImage(_ image: NSImage, radius: CGFloat) -> NSImage {
        guard radius > 0, let tiff = image.tiffRepresentation,
              let input = CIImage(data: tiff),
              let filter = CIFilter(name: "CIGaussianBlur") else { return image }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return image }
        let blurred = NSImage(size: image.size)
        blurred.addRepresentation(NSCIImageRep(ciImage: output))
        blurred.size = image.size
        return blurred
    }

    private func dropTarget(at point: NSPoint, source: NSRange) -> Int? {
        guard bounds.insetBy(dx: -60, dy: -60).contains(point) else { return nil }
        let ns = string as NSString
        let index = min(max(0, characterIndexForInsertion(at: point)), ns.length)
        // 落回原选区（含边界）不移动，避免原地“假拖动”。
        guard index < source.location || index > source.upperBound else { return nil }
        return index
    }

    private func autoscrollForDrag(point: NSPoint) {
        guard let scroll = enclosingScrollView else { return }
        let visible = visibleRect
        var delta: CGFloat = 0
        if point.y < visible.minY + 24 { delta = -18 } else if point.y > visible.maxY - 24 { delta = 18 }
        guard delta != 0 else { return }
        let clip = scroll.contentView
        let maxY = max(0, frame.height - clip.bounds.height)
        let newY = min(max(0, clip.bounds.origin.y + delta), maxY)
        if abs(newY - clip.bounds.origin.y) > 0.5 {
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: newY))
            scroll.reflectScrolledClipView(clip)
        }
    }

    /// 把当前选区里的富文本（含引用载荷、样式、图片）移动到指定的 UTF-16 位置。
    @discardableResult
    func moveSelection(toUTF16 target: Int) -> Bool {
        guard isEditable, let storage = textStorage else { return false }
        let length = (string as NSString).length
        let source = selectedRange()
        guard source.length > 0, source.upperBound <= length else { return false }
        let clamped = min(max(0, target), length)
        guard clamped < source.location || clamped > source.upperBound,
              clamped != source.location, clamped != source.upperBound else { return false }
        let moved = storage.attributedSubstring(from: source)
        let adjusted = clamped > source.upperBound ? clamped - source.length : clamped
        guard adjusted != source.location else { return false }
        let before = storage.copy() as? NSAttributedString
        storage.beginEditing()
        storage.deleteCharacters(in: source)
        storage.insert(moved, at: adjusted)
        storage.endEditing()
        setSelectedRange(NSRange(location: adjusted, length: moved.length))
        if adjusted < storage.length {
            let attrs = storage.attributes(at: min(adjusted, storage.length - 1), effectiveRange: nil)
            let style = AttributedCodec.style(from: attrs)
            let sid = (attrs[.qwSectionID] as? String) ?? ""
            let pid = (attrs[.qwParagraphID] as? String) ?? IDGen.new("p")
            typingAttributes = AttributedCodec.typingAttributes(style: style, sectionID: sid,
                                                                settings: qwSettings, theme: qwTheme,
                                                                paragraphID: pid,
                                                                alignment: AttributedCodec.alignment(from: attrs))
        }
        didChangeText()
        if let before, let undo = undoManager {
            let beforeSelection = source
            let actionName = L("移动文字")
            undo.registerUndo(withTarget: self) { target in
                target.restoreMoveSnapshot(before, selection: beforeSelection, actionName: actionName)
            }
            undo.setActionName(actionName)
        }
        return true
    }

    private func restoreMoveSnapshot(_ snapshot: NSAttributedString, selection: NSRange, actionName: String) {
        guard let storage = textStorage else { return }
        let current = storage.copy() as? NSAttributedString
        let currentSelection = selectedRange()
        storage.beginEditing()
        storage.setAttributedString(snapshot)
        storage.endEditing()
        let length = storage.length
        let loc = min(max(0, selection.location), length)
        let len = min(max(0, selection.length), length - loc)
        setSelectedRange(NSRange(location: loc, length: len))
        didChangeText()
        if let current, let undo = undoManager {
            undo.registerUndo(withTarget: self) { target in
                target.restoreMoveSnapshot(current, selection: currentSelection, actionName: actionName)
            }
            undo.setActionName(actionName)
        }
    }

    private func dropIndicatorRect(atUTF16 index: Int) -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return nil }
        let ns = storage.string as NSString
        let length = ns.length
        let loc = min(max(0, index), length)
        let origin = textContainerOrigin
        lm.ensureLayout(for: tc)
        if length == 0 {
            let r = lm.extraLineFragmentRect
            let height = min(max(r.height, 18), 64)
            return NSRect(x: (r.height > 0 ? r.minX : 0) + origin.x,
                          y: (r.height > 0 ? r.minY : 0) + origin.y,
                          width: 2.5, height: height)
        }
        if loc >= length {
            if ns.character(at: length - 1) == 10, lm.extraLineFragmentRect.height > 0 {
                let r = lm.extraLineFragmentRect
                return NSRect(x: r.minX + origin.x, y: r.minY + origin.y, width: 2.5, height: min(r.height, 64))
            }
            let glyph = lm.glyphIndexForCharacter(at: length - 1)
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
            return NSRect(x: rect.maxX + origin.x, y: line.minY + origin.y, width: 2.5, height: line.height)
        }
        let glyph = lm.glyphIndexForCharacter(at: loc)
        let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let rect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
        return NSRect(x: rect.minX + origin.x, y: line.minY + origin.y, width: 2.5, height: line.height)
    }

    private func showSelectionPrompt(range: NSRange, forward: Bool) {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return }
        let index = forward ? range.location + range.length - 1 : range.location
        guard index >= 0, index < storage.length else { return }
        let glyphIndex = lm.glyphIndexForCharacter(at: index)
        let line = lm.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let glyph = lm.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: tc)
        let origin = textContainerOrigin
        let lineRect = line.offsetBy(dx: origin.x, dy: origin.y)
        let glyphRect = glyph.offsetBy(dx: origin.x, dy: origin.y)

        let related: (() -> Void)? = onSelectionPromptRelatedQuery == nil ? nil : { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
            self.dismissSelectionPrompt()
            self.onSelectionPromptRelatedQuery?()
        }
        let saveCandidate: (() -> Void)? = onSelectionPromptSaveCandidate == nil ? nil : { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
            self.dismissSelectionPrompt()
            self.onSelectionPromptSaveCandidate?()
        }
        let prompt = SelectionPromptView(
            theme: qwTheme,
            onAddToAI: { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
                self.dismissSelectionPrompt()
                self.onSelectionPromptAddToAI?()
            },
            onRelatedQuery: related,
            onSaveCandidate: saveCandidate
        )
        let host = NSHostingView(rootView: prompt)
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let placement = SelectionPromptPlacement.solve(
            lineRect: lineRect,
            glyphRect: glyphRect,
            containerSize: bounds.size,
            promptSize: size,
            forward: forward
        )
        host.frame = NSRect(origin: placement.origin, size: size)
        host.autoresizingMask = []
        addSubview(host)
        selectionPromptHost = host
    }

    func dismissSelectionPrompt() {
        selectionPromptHost?.removeFromSuperview()
        selectionPromptHost = nil
    }

    /// 光标所在段落的样式，供工具栏显示当前状态。
    var currentParagraphStyle: ParagraphStyle {
        guard let storage = textStorage, storage.length > 0 else { return .body }
        let loc = min(selectedRange().location, storage.length - 1)
        return AttributedCodec.style(from: storage.attributes(at: loc, effectiveRange: nil))
    }

    /// 光标处是否加粗 / 斜体，供工具栏显示当前状态。
    var isBoldActive: Bool {
        guard let storage = textStorage, storage.length > 0 else {
            return AttributedCodec.bool(typingAttributes[.qwBold])
        }
        let loc = min(selectedRange().location, storage.length - 1)
        return AttributedCodec.bool(storage.attributes(at: loc, effectiveRange: nil)[.qwBold])
    }

    var isItalicActive: Bool {
        guard let storage = textStorage, storage.length > 0 else {
            return AttributedCodec.bool(typingAttributes[.qwItalic])
        }
        let loc = min(selectedRange().location, storage.length - 1)
        return AttributedCodec.bool(storage.attributes(at: loc, effectiveRange: nil)[.qwItalic])
    }

    /// 光标所在段落是否有图片，供工具栏启用图片命令。
    var currentImageRef: ImageRef? {
        guard let storage = textStorage else { return nil }
        let ranges = AttributedCodec.paragraphRanges(in: string as NSString, range: selectedRange())
        guard let para = ranges.first(where: { AttributedCodec.paragraphContainsImage(storage, range: $0) }) else { return nil }
        return imageRef(inParagraph: para)
    }

    func configure(settings: AppSettings, theme: AppTheme) {
        dismissSelectionPrompt()
        qwSettings = settings
        qwTheme = theme
        columnWidth = CGFloat(settings.columnWidth)
        isTypewriterEnabled = settings.typewriterScrolling
        isCurrentLineHighlightEnabled = settings.currentLineHighlight
        focusDimLevel = settings.focusDimLevel
        focusHighlight = settings.focusHighlight
        insertionPointColor = theme.nsAccent
        selectedTextAttributes = [.backgroundColor: theme.nsSelection]
        linkTextAttributes = [.foregroundColor: theme.nsAccent, .underlineStyle: 0]
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        allowsUndo = true
        isRichText = true
        importsGraphics = false
        updateColumnInsets()
        needsDisplay = true
    }

    func updateColumnInsets() {
        let available = enclosingScrollView?.contentSize.width ?? superview?.bounds.width ?? columnWidth
        let side = max(40, (available - columnWidth) / 2)
        // 中间栏被两侧面板挤窄时，同步收窄文字列，避免文字与图片超出可视区被裁切。
        let fittedWidth = max(200, min(columnWidth, available - side * 2))
        if let container = textContainer, abs(container.size.width - fittedWidth) > 0.5 {
            container.size.width = fittedWidth
        }
        if abs(textContainerInset.width - side) > 0.5 {
            textContainerInset = NSSize(width: side, height: 56)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateColumnInsets()
    }

    private var isConstrainingTypewriterFrame = false

    /// 打字机模式在文末保留半屏留白。NSTextView 的布局管理器在文本变化（包括输入法组字）时
    /// 会通过 setConstrainedFrameSize 按自然文本高度收缩 frame，把留白压掉；NSClipView 会在
    /// 这个瞬间把滚动位置夹回底部，随后留白恢复，于是视口随每次组字上下跳动。
    /// 这里统一按「文本高度 + 半屏留白」约束 frame 高度，并阻止布局管理器在递归回调中临时缩小 frame。
    override func setConstrainedFrameSize(_ desiredSize: NSSize) {
        guard isTypewriterEnabled, let scroll = enclosingScrollView else {
            super.setConstrainedFrameSize(desiredSize)
            return
        }
        let visible = scroll.contentSize.height
        guard visible > 0, let lm = layoutManager, let container = textContainer else {
            super.setConstrainedFrameSize(desiredSize)
            return
        }
        if isConstrainingTypewriterFrame {
            // ensureLayout 期间布局管理器再次回调：只阻止缩小，不重新布局。
            var size = desiredSize
            let floor = max(frame.height, visible)
            if size.height < floor { size.height = floor }
            if abs(frame.height - size.height) <= 0.5, abs(frame.width - size.width) <= 0.5 { return }
            super.setConstrainedFrameSize(size)
            return
        }
        isConstrainingTypewriterFrame = true
        defer { isConstrainingTypewriterFrame = false }
        lm.ensureLayout(for: container)
        let needed = lm.usedRect(for: container).height + textContainerInset.height * 2
        let target = max(needed + visible * 0.5, visible)
        var size = desiredSize
        size.height = target
        if abs(frame.height - target) <= 0.5, abs(frame.width - size.width) <= 0.5 { return }
        super.setConstrainedFrameSize(size)
    }

    // MARK: - Formatting

    func applyParagraphStyle(_ style: ParagraphStyle) {
        guard let storage = textStorage else { return }
        let range = selectedRange()
        AttributedCodec.applyParagraphStyle(style, to: storage, range: range, settings: qwSettings, theme: qwTheme)
        resetTypingAttributes(styleHint: style)
        didChangeText()
        needsDisplay = true
    }

    func toggleQuoteParagraph() {
        guard let storage = textStorage else { return }
        let loc = min(selectedRange().location, max(0, storage.length - 1))
        var current: ParagraphStyle = .body
        if storage.length > 0, let raw = storage.attribute(.qwParagraphStyle, at: loc, effectiveRange: nil) as? String, let s = ParagraphStyle(rawValue: raw) {
            current = s
        }
        applyParagraphStyle(current == .quote ? .body : .quote)
    }

    func performBold() {
        guard let storage = textStorage else { return }
        let range = selectedRange()
        guard range.length > 0 else { return }
        AttributedCodec.toggleBold(in: storage, range: range, settings: qwSettings, theme: qwTheme)
        typingAttributes = storage.attributes(at: range.location, effectiveRange: nil)
        didChangeText()
    }

    func performItalic() {
        guard let storage = textStorage else { return }
        let range = selectedRange()
        guard range.length > 0 else { return }
        AttributedCodec.toggleItalic(in: storage, range: range, settings: qwSettings, theme: qwTheme)
        typingAttributes = storage.attributes(at: range.location, effectiveRange: nil)
        didChangeText()
    }

    private func resetTypingAttributes(styleHint: ParagraphStyle?) {
        guard let storage = textStorage else { return }
        guard storage.length > 0 else {
            typingAttributes = AttributedCodec.typingAttributes(style: styleHint ?? .body, sectionID: "", settings: qwSettings, theme: qwTheme)
            return
        }
        let loc = min(selectedRange().location, storage.length - 1)
        let attrs = storage.attributes(at: loc, effectiveRange: nil)
        let style = styleHint ?? AttributedCodec.style(from: attrs)
        let pid = (attrs[.qwParagraphID] as? String) ?? IDGen.new("p")
        let sid = (attrs[.qwSectionID] as? String) ?? ""
        typingAttributes = AttributedCodec.typingAttributes(style: style, sectionID: sid, settings: qwSettings, theme: qwTheme, paragraphID: pid)
    }

    /// Pressing Return at the end of a heading, quote or image paragraph starts a normal body paragraph next.
    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        let ns = string as NSString
        var styleAtCaret: ParagraphStyle = .body
        var sectionID = ""
        var atParagraphEnd = sel.length == 0
        var inImageParagraph = false
        var list: NSTextList? = nil
        var listParagraphText = ""
        if ns.length > 0 {
            let idx = min(sel.location, ns.length - 1)
            let attrs: [NSAttributedString.Key: Any] = textStorage?.attributes(at: idx, effectiveRange: nil) ?? [:]
            styleAtCaret = AttributedCodec.style(from: attrs)
            sectionID = (attrs[.qwSectionID] as? String) ?? ""
            if sel.length == 0 {
                atParagraphEnd = sel.location >= ns.length || ns.character(at: sel.location) == 10
            }
            if let storage = textStorage {
                let probe = min(max(0, idx), max(0, ns.length - 1))
                let paraRange = ns.paragraphRange(for: NSRange(location: probe, length: 0))
                inImageParagraph = AttributedCodec.paragraphContainsImage(storage, range: paraRange)
                list = (attrs[.paragraphStyle] as? NSParagraphStyle)?.textLists.first
                listParagraphText = ns.substring(with: paraRange).trimmingCharacters(in: .newlines)
            }
        }
        super.insertNewline(sender)
        if styleAtCaret.isList {
            if atParagraphEnd && listParagraphText.isEmpty {
                // 空列表项回车：退出列表，回到正文。
                if let storage = textStorage {
                    AttributedCodec.applyParagraphStyle(.body, to: storage, range: NSRange(location: min(sel.location, storage.length), length: 0), settings: qwSettings, theme: qwTheme)
                }
                typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: sectionID, settings: qwSettings, theme: qwTheme)
            } else if let storage = textStorage {
                let newLoc = min(sel.location + 1, storage.length)
                AttributedCodec.applyParagraphStyle(styleAtCaret, to: storage, range: NSRange(location: newLoc, length: 0), settings: qwSettings, theme: qwTheme, list: list)
                typingAttributes = AttributedCodec.typingAttributes(style: styleAtCaret, sectionID: sectionID, settings: qwSettings, theme: qwTheme, list: list)
            }
        } else if atParagraphEnd && (styleAtCaret.isHeading || styleAtCaret == .quote || inImageParagraph) {
            typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: sectionID, settings: qwSettings, theme: qwTheme)
        }
    }

    // MARK: - Images

    func applyImageAlignment(_ alignment: ParagraphAlignment) {
        guard let storage = textStorage else { return }
        if AttributedCodec.applyImageAlignment(alignment, in: storage, selection: selectedRange()) {
            needsDisplay = true
            didChangeText()
        }
    }

    func applyImageScale(_ command: ImageScaleCommand) {
        guard let storage = textStorage else { return }
        let width = textContainer?.size.width ?? columnWidth
        if AttributedCodec.applyImageScale(command, in: storage, selection: selectedRange(), maxWidth: width, assetsDir: assetsDir) {
            needsDisplay = true
            didChangeText()
        }
    }

    func applyImageScale(imageID: String, scale: Double) {
        guard let storage = textStorage else { return }
        let width = textContainer?.size.width ?? columnWidth
        if AttributedCodec.applyImageScale(imageID: imageID, scale: scale, in: storage, maxWidth: width, assetsDir: assetsDir) {
            needsDisplay = true
            didChangeText()
        }
    }

    func deleteCurrentImage() {
        guard let storage = textStorage else { return }
        let ns = string as NSString
        let ranges = AttributedCodec.paragraphRanges(in: ns, range: selectedRange())
        guard let target = ranges.first(where: { AttributedCodec.paragraphContainsImage(storage, range: $0) }) else { return }
        var deleteRange = target
        let allImages = !ranges.isEmpty && ranges.allSatisfy { AttributedCodec.paragraphContainsImage(storage, range: $0) }
        if allImages, let first = ranges.first, let last = ranges.last {
            deleteRange = NSRange(location: first.location, length: last.upperBound - first.location)
        }
        insertText("", replacementRange: deleteRange)
        resetTypingToBody()
    }

    /// 把一段已经以换行结尾的富文本块（图片 / 表格）插入到当前段落之后或空段落处。
    func insertBlock(_ block: NSAttributedString, fallbackSectionID: String) {
        guard let storage = textStorage else { return }
        let ns = string as NSString
        let sel = selectedRange()
        var sid = fallbackSectionID
        var insertLocation = 0
        var replacement = NSRange(location: 0, length: 0)
        var needsLeadingNewline = false

        if ns.length == 0 {
            insertLocation = 0
        } else {
            let atTrailingEmpty = sel.location >= ns.length && ns.character(at: ns.length - 1) == 10
            if atTrailingEmpty {
                insertLocation = ns.length
                if let s = typingAttributes[.qwSectionID] as? String, !s.isEmpty { sid = s }
            } else {
                let probe = min(sel.location, ns.length - 1)
                let attrs = storage.attributes(at: probe, effectiveRange: nil)
                if let s = attrs[.qwSectionID] as? String, !s.isEmpty { sid = s }
                let paraRange = ns.paragraphRange(for: NSRange(location: probe, length: 0))
                let hasTerminator = ns.character(at: paraRange.upperBound - 1) == 10
                let contentLength = paraRange.length - (hasTerminator ? 1 : 0)
                if contentLength == 0 {
                    if hasTerminator {
                        insertLocation = paraRange.location
                        replacement = paraRange
                    } else {
                        insertLocation = paraRange.location
                    }
                } else if hasTerminator {
                    insertLocation = paraRange.upperBound
                } else {
                    insertLocation = ns.length
                    needsLeadingNewline = true
                }
            }
        }

        let combined = NSMutableAttributedString()
        if needsLeadingNewline {
            let probeIndex = min(max(0, insertLocation - 1), storage.length - 1)
            let probeAttrs = storage.attributes(at: probeIndex, effectiveRange: nil)
            var nlAttrs: [NSAttributedString.Key: Any] = [:]
            for key in [NSAttributedString.Key.paragraphStyle, .qwParagraphStyle, .qwParagraphID, .qwSectionID, .qwAlignment, .qwTableID, .font, .foregroundColor, .qwBold, .qwItalic] {
                if let value = probeAttrs[key] { nlAttrs[key] = value }
            }
            nlAttrs[.qwNextSectionID] = sid
            combined.append(NSAttributedString(string: "\n", attributes: nlAttrs))
        }
        combined.append(block)
        let targetRange = replacement.length > 0 ? replacement : NSRange(location: insertLocation, length: 0)
        let bodyTyping = AttributedCodec.typingAttributes(style: .body, sectionID: sid, settings: qwSettings, theme: qwTheme)
        insertText(combined, replacementRange: targetRange)
        let total = combined.length
        let endLocation = (replacement.length > 0 ? replacement.location : insertLocation) + total
        let length = (string as NSString).length
        setSelectedRange(NSRange(location: min(endLocation, length), length: 0))
        typingAttributes = bodyTyping
        needsDisplay = true
        scrollCaretToTypewriter()
    }

    func deleteCurrentTable() {
        guard let storage = textStorage else { return }
        let ns = string as NSString
        let ranges = AttributedCodec.paragraphRanges(in: ns, range: selectedRange())
        guard let target = ranges.first(where: { storage.attribute(.qwTableID, at: $0.location, effectiveRange: nil) as? String != nil }),
              let tableID = storage.attribute(.qwTableID, at: target.location, effectiveRange: nil) as? String else { return }
        let full = tableRange(tableID: tableID, target: target, in: ns, storage: storage)
        insertText("", replacementRange: full)
        resetTypingToBody()
    }

    /// 从选中格开始，向两侧扩展出同一张表的完整段落范围。
    private func tableRange(tableID: String, target: NSRange, in ns: NSString, storage: NSTextStorage) -> NSRange {
        var startLocation = target.location
        var cursor = target.location
        while cursor > 0 {
            let previous = ns.paragraphRange(for: NSRange(location: cursor - 1, length: 0))
            guard previous.upperBound == cursor,
                  let otherID = storage.attribute(.qwTableID, at: previous.location, effectiveRange: nil) as? String,
                  otherID == tableID else { break }
            startLocation = previous.location
            cursor = previous.location
        }
        var endLocation = target.upperBound
        while endLocation < ns.length {
            let next = ns.paragraphRange(for: NSRange(location: endLocation, length: 0))
            if next.length == 0 { break }
            guard let otherID = storage.attribute(.qwTableID, at: next.location, effectiveRange: nil) as? String,
                  otherID == tableID else { break }
            endLocation = next.upperBound
        }
        return NSRange(location: startLocation, length: endLocation - startLocation)
    }

    private struct TableContext {
        let tableID: String
        let range: NSRange
        let row: Int
        let column: Int
        let rows: Int
        let columns: Int
        let sectionID: String
    }

    private func currentTableContext() -> TableContext? {
        guard let storage = textStorage else { return nil }
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let ranges = AttributedCodec.paragraphRanges(in: ns, range: selectedRange())
        guard let target = ranges.first(where: { storage.attribute(.qwTableID, at: $0.location, effectiveRange: nil) as? String != nil }),
              let tableID = storage.attribute(.qwTableID, at: target.location, effectiveRange: nil) as? String else { return nil }
        let full = tableRange(tableID: tableID, target: target, in: ns, storage: storage)
        let attrs = storage.attributes(at: target.location, effectiveRange: nil)
        guard let ps = attrs[.paragraphStyle] as? NSParagraphStyle,
              let block = ps.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first else { return nil }
        let sectionID = (attrs[.qwSectionID] as? String) ?? ""
        let columns = max(1, block.table.numberOfColumns)
        var rows = block.startingRow + max(1, block.rowSpan)
        var scan = full.location
        while scan < full.upperBound {
            let para = ns.paragraphRange(for: NSRange(location: scan, length: 0))
            if para.length == 0 { break }
            let a = storage.attributes(at: scan, effectiveRange: nil)
            if let p = a[.paragraphStyle] as? NSParagraphStyle,
               let b = p.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first {
                rows = max(rows, b.startingRow + max(1, b.rowSpan))
            }
            scan = para.upperBound
        }
        return TableContext(tableID: tableID, range: full, row: block.startingRow, column: block.startingColumn, rows: max(1, rows), columns: columns, sectionID: sectionID)
    }

    /// 在当前单元格所在表格中增删行列，并原位替换整张表（保留单元格内容与样式）。
    @discardableResult
    func editCurrentTable(_ command: TableEditCommand) -> Bool {
        guard let storage = textStorage, let ctx = currentTableContext() else { return false }
        let sub = storage.attributedSubstring(from: ctx.range)
        let merged = AttributedCodec.extract(from: sub, sectionIDs: ctx.sectionID.isEmpty ? [] : [ctx.sectionID], defaultSectionID: ctx.sectionID)
        var cells: [AttributedCodec.TableCellContent] = []
        for item in merged.paragraphs {
            guard let ref = item.paragraph.table else { continue }
            cells.append(AttributedCodec.TableCellContent(row: ref.row, column: ref.column, runs: item.paragraph.runs, alignment: item.paragraph.alignment))
        }
        var rows = ctx.rows
        var columns = ctx.columns
        let targetRow = ctx.row
        let targetCol = ctx.column
        var focusRow = targetRow
        var focusCol = targetCol
        switch command {
        case .insertRowAbove, .insertRowBelow:
            let insertAt = command == .insertRowAbove ? targetRow : targetRow + 1
            for i in cells.indices where cells[i].row >= insertAt { cells[i].row += 1 }
            rows += 1
            focusRow = min(insertAt, rows - 1)
            focusCol = min(targetCol, columns - 1)
        case .deleteRow:
            guard rows > 1 else { return false }
            cells.removeAll { $0.row == targetRow }
            for i in cells.indices where cells[i].row > targetRow { cells[i].row -= 1 }
            rows -= 1
            focusRow = min(targetRow, rows - 1)
            focusCol = min(targetCol, columns - 1)
        case .insertColumnLeft, .insertColumnRight:
            let insertAt = command == .insertColumnLeft ? targetCol : targetCol + 1
            for i in cells.indices where cells[i].column >= insertAt { cells[i].column += 1 }
            columns += 1
            focusRow = min(targetRow, rows - 1)
            focusCol = min(insertAt, columns - 1)
        case .deleteColumn:
            guard columns > 1 else { return false }
            cells.removeAll { $0.column == targetCol }
            for i in cells.indices where cells[i].column > targetCol { cells[i].column -= 1 }
            columns -= 1
            focusRow = min(targetRow, rows - 1)
            focusCol = min(targetCol, columns - 1)
        }
        cells = cells.filter { $0.row >= 0 && $0.row < rows && $0.column >= 0 && $0.column < columns }
        let built = AttributedCodec.tableBlock(rows: rows, columns: columns, cells: cells, tableID: ctx.tableID, sectionID: ctx.sectionID, settings: qwSettings, theme: qwTheme)
        insertText(built.attributed, replacementRange: ctx.range)
        let focusKey = focusRow * columns + focusCol
        let local = built.cellLocations[focusKey] ?? 0
        let total = (string as NSString).length
        let location = min(ctx.range.location + local, total)
        setSelectedRange(NSRange(location: location, length: 0))
        if storage.length > 0 {
            let probe = min(location, storage.length - 1)
            typingAttributes = storage.attributes(at: probe, effectiveRange: nil)
        }
        return true
    }

    /// 当前插入点 / 选区是否位于某个表格单元格内。
    var isInTable: Bool {
        guard let storage = textStorage else { return false }
        let ns = string as NSString
        guard ns.length > 0 else { return false }
        let ranges = AttributedCodec.paragraphRanges(in: ns, range: selectedRange())
        return ranges.contains { storage.attribute(.qwTableID, at: $0.location, effectiveRange: nil) as? String != nil }
    }

    private func resetTypingToBody() {
        guard let storage = textStorage else { return }
        var sid = (typingAttributes[.qwSectionID] as? String) ?? ""
        if storage.length > 0 {
            let loc = min(selectedRange().location, storage.length - 1)
            if let s = storage.attribute(.qwSectionID, at: loc, effectiveRange: nil) as? String, !s.isEmpty {
                sid = s
            }
        }
        typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: sid, settings: qwSettings, theme: qwTheme)
    }

    /// 光标所在图片段落的对齐方式，供工具栏显示当前状态。
    var currentImageAlignment: ParagraphAlignment? {
        guard let storage = textStorage else { return nil }
        let ranges = AttributedCodec.paragraphRanges(in: string as NSString, range: selectedRange())
        guard let para = ranges.first(where: { AttributedCodec.paragraphContainsImage(storage, range: $0) }) else { return nil }
        return AttributedCodec.alignment(from: storage.attributes(at: para.location, effectiveRange: nil)) ?? .center
    }

    private func imageRef(inParagraph range: NSRange) -> ImageRef? {
        guard let storage = textStorage, range.length > 0 else { return nil }
        var result: ImageRef?
        storage.enumerateAttribute(.attachment, in: range, options: []) { value, _, stop in
            if let attachment = value as? QWImageAttachment {
                result = attachment.ref
                stop.pointee = true
            }
        }
        return result
    }

    // MARK: - Context menu (image / table)

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        guard let storage = textStorage else { return menu }
        let point = convert(event.locationInWindow, from: nil)
        let ns = string as NSString
        let clicked = characterIndexForInsertion(at: point)
        if clicked != NSNotFound, ns.length > 0 {
            let sel = selectedRange()
            let inSelection = sel.length > 0 && clicked >= sel.location && clicked <= sel.location + sel.length
            if !inSelection {
                setSelectedRange(NSRange(location: min(clicked, ns.length), length: 0))
            }
        }
        let ranges = AttributedCodec.paragraphRanges(in: ns, range: selectedRange())
        let hasText = ns.length > 0
        let hasSelection = selectedRange().length > 0
        let attrs: [NSAttributedString.Key: Any]
        if let para = ranges.first, storage.length > 0 {
            attrs = storage.attributes(at: min(para.location, storage.length - 1), effectiveRange: nil)
        } else {
            attrs = [:]
        }

        // AI 协作：选区入对话框 + 快捷写作动作。
        let addTitle = hasSelection ? L("把选区加入 AI 对话框") : L("把当前段落加入 AI 对话框")
        let addItem = NSMenuItem(title: addTitle, action: #selector(qwMenuAddSelectionToAI(_:)), keyEquivalent: "")
        addItem.target = self
        addItem.isEnabled = hasText && onContextMenuAddSelectionToAI != nil
        menu.addItem(addItem)

        let relatedItem = NSMenuItem(title: L("相关查询"), action: #selector(qwMenuRelatedQuery(_:)), keyEquivalent: "")
        relatedItem.target = self
        relatedItem.isEnabled = hasText && onContextMenuRelatedQuery != nil
        menu.addItem(relatedItem)

        let pickItem = NSMenuItem(title: L("添加出处…"), action: #selector(qwMenuPickCitation(_:)), keyEquivalent: "")
        pickItem.target = self
        pickItem.isEnabled = hasText && onContextMenuPickCitation != nil && qwSettings.enableCitation
        menu.addItem(pickItem)

        let externalItem = NSMenuItem(title: L("引用手边文献…"), action: #selector(qwMenuExternalCitation(_:)), keyEquivalent: "")
        externalItem.target = self
        externalItem.isEnabled = onContextMenuExternalCitation != nil && qwSettings.enableCitation
        menu.addItem(externalItem)

        if hasSelection, onContextMenuSaveCandidate != nil, qwSettings.enableCitation {
            let candidateItem = NSMenuItem(title: L("把所选留作候选"), action: #selector(qwMenuSaveCandidate(_:)), keyEquivalent: "")
            candidateItem.target = self
            candidateItem.isEnabled = true
            menu.addItem(candidateItem)
        }

        let aiRoot = NSMenuItem(title: L("AI 写作"), action: nil, keyEquivalent: "")
        let aiMenu = NSMenu(title: L("AI 写作"))
        for action in [AIAction.improve, .tighten, .expand, .verifySource, .continueWriting] {
            let item = NSMenuItem(title: action.title, action: #selector(qwMenuAIAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.isEnabled = hasText && onContextMenuAIAction != nil
            aiMenu.addItem(item)
        }
        aiRoot.submenu = aiMenu
        menu.addItem(aiRoot)

        menu.addItem(.separator())

        // 基础编辑与段落样式（替代系统默认的查询 / 翻译 / 自动填充等菜单）。
        for (title, selector) in [
            (L("剪切"), #selector(cut(_:))),
            (L("拷贝"), #selector(copy(_:))),
            (L("粘贴"), #selector(paste(_:))),
            (L("全选"), #selector(selectAll(_:))),
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            menu.addItem(item)
        }

        let styleRoot = NSMenuItem(title: L("段落样式"), action: nil, keyEquivalent: "")
        let styleMenu = NSMenu(title: L("段落样式"))
        let currentStyle = attrs[.qwParagraphStyle] as? String
        for (title, raw) in [
            (L("正文"), "body"), (L("标题 1"), "h1"), (L("标题 2"), "h2"),
            (L("标题 3"), "h3"), (L("引用块"), "quote"),
        ] {
            let item = NSMenuItem(title: title, action: #selector(qwMenuParagraphStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = raw
            if currentStyle == raw { item.state = .on }
            styleMenu.addItem(item)
        }
        styleRoot.submenu = styleMenu
        menu.addItem(styleRoot)

        guard let para = ranges.first, storage.length > 0 else { return menu }

        if AttributedCodec.paragraphContainsImage(storage, range: para) {
            menu.addItem(.separator())
            let currentAlignment = AttributedCodec.alignment(from: attrs)
            let alignRoot = NSMenuItem(title: L("图片对齐"), action: nil, keyEquivalent: "")
            let alignMenu = NSMenu(title: L("图片对齐"))
            for alignment in ParagraphAlignment.allCases {
                let item = NSMenuItem(title: alignment.displayName, action: #selector(qwMenuImageAlign(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = alignment.rawValue
                if currentAlignment == alignment { item.state = .on }
                alignMenu.addItem(item)
            }
            alignRoot.submenu = alignMenu
            menu.addItem(alignRoot)

            let scaleRoot = NSMenuItem(title: L("图片大小"), action: nil, keyEquivalent: "")
            let scaleMenu = NSMenu(title: L("图片大小"))
            let options: [(String, Int)] = [(L("适应栏宽"), 0), (L("原始大小"), 1), ("75%", 2), ("50%", 3), (L("放大 10%"), 4), (L("缩小 10%"), 5)]
            let ref = imageRef(inParagraph: para)
            for (title, tag) in options {
                let item = NSMenuItem(title: title, action: #selector(qwMenuImageScale(_:)), keyEquivalent: "")
                item.target = self
                item.tag = tag
                if let ref {
                    switch tag {
                    case 1: if abs(ref.scale - 1.0) < 0.01 { item.state = .on }
                    case 2: if abs(ref.scale - 0.75) < 0.01 { item.state = .on }
                    case 3: if abs(ref.scale - 0.5) < 0.01 { item.state = .on }
                    default: break
                    }
                }
                scaleMenu.addItem(item)
            }
            scaleRoot.submenu = scaleMenu
            menu.addItem(scaleRoot)

            let editItem = NSMenuItem(title: L("编辑图像…"), action: #selector(qwMenuEditImage(_:)), keyEquivalent: "")
            editItem.target = self
            menu.addItem(editItem)

            let deleteItem = NSMenuItem(title: L("删除图片"), action: #selector(qwMenuDeleteImage(_:)), keyEquivalent: "")
            deleteItem.target = self
            menu.addItem(deleteItem)
        } else if attrs[.qwTableID] != nil {
            menu.addItem(.separator())
            addTableMenuItem(L("在上方插入行"), tag: 0, to: menu)
            addTableMenuItem(L("在下方插入行"), tag: 1, to: menu)
            addTableMenuItem(L("删除行"), tag: 2, to: menu)
            menu.addItem(.separator())
            addTableMenuItem(L("在左侧插入列"), tag: 3, to: menu)
            addTableMenuItem(L("在右侧插入列"), tag: 4, to: menu)
            addTableMenuItem(L("删除列"), tag: 5, to: menu)
            menu.addItem(.separator())
            let deleteItem = NSMenuItem(title: L("删除表格"), action: #selector(qwMenuDeleteTable(_:)), keyEquivalent: "")
            deleteItem.target = self
            menu.addItem(deleteItem)
        }
        return menu
    }

    private func addTableMenuItem(_ title: String, tag: Int, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(qwMenuTableEdit(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        menu.addItem(item)
    }

    @objc private func qwMenuAddSelectionToAI(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        onContextMenuAddSelectionToAI?()
    }

    @objc private func qwMenuRelatedQuery(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        onContextMenuRelatedQuery?()
    }

    @objc private func qwMenuPickCitation(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        onContextMenuPickCitation?()
    }

    @objc private func qwMenuExternalCitation(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        onContextMenuExternalCitation?()
    }

    @objc private func qwMenuSaveCandidate(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        onContextMenuSaveCandidate?()
    }

    @objc private func qwMenuAIAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = AIAction(rawValue: raw) else { return }
        window?.makeFirstResponder(self)
        onContextMenuAIAction?(action)
    }

    @objc private func qwMenuParagraphStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = ParagraphStyle(rawValue: raw) else { return }
        window?.makeFirstResponder(self)
        applyParagraphStyle(style)
    }

    @objc private func qwMenuTableEdit(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        let commands: [TableEditCommand] = [.insertRowAbove, .insertRowBelow, .deleteRow, .insertColumnLeft, .insertColumnRight, .deleteColumn]
        guard commands.indices.contains(sender.tag) else { return }
        editCurrentTable(commands[sender.tag])
    }

    @objc private func qwMenuImageAlign(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let alignment = ParagraphAlignment(rawValue: raw) else { return }
        window?.makeFirstResponder(self)
        applyImageAlignment(alignment)
    }

    @objc private func qwMenuImageScale(_ sender: NSMenuItem) {
        window?.makeFirstResponder(self)
        let command: ImageScaleCommand
        switch sender.tag {
        case 0: command = .fitWidth
        case 1: command = .actualSize
        case 2: command = .percent(0.75)
        case 3: command = .percent(0.5)
        case 4: command = .enlarge
        default: command = .shrink
        }
        applyImageScale(command)
    }

    @objc private func qwMenuEditImage(_ sender: Any?) {
        window?.makeFirstResponder(self)
        onEditImage?()
    }

    @objc private func qwMenuDeleteImage(_ sender: Any?) {
        window?.makeFirstResponder(self)
        deleteCurrentImage()
    }

    @objc private func qwMenuDeleteTable(_ sender: Any?) {
        window?.makeFirstResponder(self)
        deleteCurrentTable()
    }

    // MARK: - Escape

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 && !hasMarkedText() {
            if selectionPromptHost != nil {
                dismissSelectionPrompt()
                return
            }
            if onEscape?() == true { return }
        }
        // ⌘U：把选区（无选区时为当前段落）加入 AI 对话框，优先于 NSTextView 默认按键绑定。
        let relevantModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if !hasMarkedText(),
           relevantModifiers == .command,
           event.charactersIgnoringModifiers?.lowercased() == "u" {
            window?.makeFirstResponder(self)
            dismissSelectionPrompt()
            onContextMenuAddSelectionToAI?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if selectionPromptHost != nil {
            dismissSelectionPrompt()
            return
        }
        if !hasMarkedText(), onEscape?() == true { return }
    }

    // MARK: - Copy / paste: keep plain text clean, and carry images with it

    override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0, let storage = textStorage else {
            super.copy(sender)
            return
        }
        let substring = storage.attributedSubstring(from: sel)
        let segments = Self.segments(from: substring)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let payload = Self.archive(segments: segments) {
            pb.setData(payload, forType: .qwRichContent)
        }
        let plain = segments.compactMap { seg -> String? in
            switch seg {
            case .text(let s, _): return s
            case .citation(let citation): return citation.label
            default: return nil
            }
        }.joined()
        if !plain.isEmpty { pb.setString(plain, forType: .string) }
        if let rtf = Self.rtfData(from: substring) {
            pb.setData(rtf, forType: .rtf)
        }
    }

    override func cut(_ sender: Any?) {
        guard isEditable else {
            super.cut(sender)
            return
        }
        let sel = selectedRange()
        guard sel.length > 0, textStorage != nil else {
            super.cut(sender)
            return
        }
        copy(sender)
        insertText("", replacementRange: sel)
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general

        // 1) 本应用内复制的图文：保留段落样式与图片缩放 / 对齐。
        if let data = pb.data(forType: .qwRichContent),
           let segments = Self.unarchive(segmentsFrom: data),
           !segments.isEmpty,
           onPasteRichSegments?(segments) == true { return }

        // 2) 剪贴板图片（截图、复制的图片）：即使同时带有文本（URL / 文件名）也按图片粘贴。
        if let (data, ext) = Self.clipboardImage() {
            if onPasteImageData?(data, ext) == true { return }
            if let image = NSImage(data: data), onPasteImage?(image) == true { return }
        }

        // 3) 访达中复制的图片文件。
        if let url = Self.clipboardImageFileURL(), onPasteImageFile?(url) == true { return }

        // 4) 外部富文本（RTF / HTML）中的图片：连同文字一起粘贴。
        if let attributed = Self.richTextFromClipboard() {
            let segments = Self.segments(from: attributed)
            if segments.contains(where: { if case .image = $0 { return true }; return false }),
               onPasteRichSegments?(segments) == true { return }
        }

        // 5) 普通纯文本。
        let text = pb.string(forType: .string) ?? ""
        guard !text.isEmpty else { return }
        insertText(text, replacementRange: selectedRange())
    }

    override func pasteAsPlainText(_ sender: Any?) {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        guard !text.isEmpty else { return }
        insertText(text, replacementRange: selectedRange())
    }

    // MARK: - Pasteboard helpers

    private struct QWPasteboardPayload: Codable {
        struct Segment: Codable {
            let kind: String
            let text: String?
            let style: String?
            let data: String?
            let ext: String?
            let scale: Double?
            let alignment: String?
            let citation: String?
        }
        let segments: [Segment]
    }

    static func segments(from attributed: NSAttributedString) -> [QWPasteSegment] {
        let ns = attributed.string as NSString
        guard ns.length > 0 else { return [] }
        let paraRanges = AttributedCodec.paragraphRanges(in: ns, range: NSRange(location: 0, length: ns.length))
        var result: [QWPasteSegment] = []
        for para in paraRanges {
            let paraAttrs = attributed.attributes(at: para.location, effectiveRange: nil)
            let style = AttributedCodec.style(from: paraAttrs)
            let alignment = AttributedCodec.alignment(from: paraAttrs)
            attributed.enumerateAttributes(in: para, options: []) { attrs, range, _ in
                if let attachment = attrs[.attachment] as? NSTextAttachment {
                    if let image = attachmentImageData(attachment) {
                        let qwRef = attachment as? QWImageAttachment
                        let keepAlignment = qwRef != nil ? (alignment ?? .center) : nil
                        result.append(.image(data: image.data, ext: image.ext, scale: qwRef?.ref.scale, alignment: keepAlignment))
                    } else {
                        let fallback = ns.substring(with: range)
                        if !fallback.isEmpty { result.append(.text(fallback, style)) }
                    }
                    return
                }
                if let data = attrs[.qwCitationPayload] as? Data,
                   let citation = try? JSONCoding.decode(CitationRef.self, from: data) {
                    result.append(.citation(citation))
                    return
                }
                let text = ns.substring(with: range)
                if !text.isEmpty { result.append(.text(text, style)) }
            }
        }
        return result
    }

    private static func archive(segments: [QWPasteSegment]) -> Data? {
        let encoded: [QWPasteboardPayload.Segment] = segments.compactMap { seg in
            switch seg {
            case .text(let text, let style):
                return QWPasteboardPayload.Segment(kind: "text", text: text, style: style.rawValue,
                                                   data: nil, ext: nil, scale: nil, alignment: nil,
                                                   citation: nil)
            case .citation(let citation):
                let encoded = (try? JSONCoding.encode(citation))?.base64EncodedString()
                return QWPasteboardPayload.Segment(kind: "citation", text: citation.label, style: nil,
                                                   data: nil, ext: nil, scale: nil, alignment: nil,
                                                   citation: encoded)
            case .image(let data, let ext, let scale, let alignment):
                return QWPasteboardPayload.Segment(kind: "image", text: nil, style: nil,
                                                   data: data.base64EncodedString(), ext: ext,
                                                   scale: scale, alignment: alignment?.rawValue,
                                                   citation: nil)
            }
        }
        return try? JSONEncoder().encode(QWPasteboardPayload(segments: encoded))
    }

    private static func unarchive(segmentsFrom data: Data) -> [QWPasteSegment]? {
        guard let payload = try? JSONDecoder().decode(QWPasteboardPayload.self, from: data) else { return nil }
        return payload.segments.compactMap { seg in
            if seg.kind == "text", let text = seg.text {
                return .text(text, seg.style.flatMap(ParagraphStyle.init(rawValue:)) ?? .body)
            }
            if seg.kind == "citation", let base64 = seg.citation,
               let raw = Data(base64Encoded: base64),
               let citation = try? JSONCoding.decode(CitationRef.self, from: raw) {
                return .citation(citation)
            }
            if seg.kind == "image", let base64 = seg.data, let raw = Data(base64Encoded: base64) {
                return .image(data: raw, ext: seg.ext ?? "png", scale: seg.scale,
                              alignment: seg.alignment.flatMap(ParagraphAlignment.init(rawValue:)))
            }
            return nil
        }
    }

    private static func attachmentImageData(_ attachment: NSTextAttachment) -> (data: Data, ext: String)? {
        if let qw = attachment as? QWImageAttachment, let image = qw.image, let png = pngData(of: image) {
            let ext = (qw.ref.filename as NSString).pathExtension.lowercased()
            return (png, ext.isEmpty ? "png" : ext)
        }
        if let data = attachment.fileWrapper?.regularFileContents, NSImage(data: data) != nil {
            return (data, imageExt(from: data))
        }
        if let image = attachment.image, let png = pngData(of: image) {
            return (png, "png")
        }
        return nil
    }

    private static func pngData(of image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func imageExt(from data: Data) -> String {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if bytes.starts(with: [0x42, 0x4D]) { return "bmp" }
        return "png"
    }

    private static func clipboardImage() -> (Data, String)? {
        let pb = NSPasteboard.general
        let candidates: [(NSPasteboard.PasteboardType, String)] = [
            (.png, "png"), (.jpeg, "jpg"), (.tiff, "tiff"), (.gif, "gif"),
            (.bmp, "bmp"), (.heic, "heic"),
        ]
        for (type, ext) in candidates {
            if let data = pb.data(forType: type), !data.isEmpty, NSImage(data: data) != nil {
                return (data, ext)
            }
        }
        if let objects = pb.readObjects(forClasses: [NSImage.self], options: nil),
           let image = objects.first as? NSImage,
           let data = pngData(of: image) {
            return (data, "png")
        }
        return nil
    }

    private static func clipboardImageFileURL() -> URL? {
        guard let path = NSPasteboard.general.string(forType: .fileURL),
              let url = URL(string: path), url.isFileURL,
              let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return nil }
        return url
    }

    private static func richTextFromClipboard() -> NSAttributedString? {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: .rtf), let attr = NSAttributedString(rtf: data, documentAttributes: nil) {
            return attr
        }
        if let data = pb.data(forType: .html), let attr = NSAttributedString(html: data, documentAttributes: nil) {
            return attr
        }
        return nil
    }

    /// 生成可供其他应用读取的 RTF：把自定义附件换成标准 NSTextAttachment 内嵌 PNG。
    private static func rtfData(from attributed: NSAttributedString) -> Data? {
        let ns = attributed.string as NSString
        let copied = NSMutableAttributedString(attributedString: attributed)
        copied.enumerateAttribute(.attachment, in: NSRange(location: 0, length: ns.length), options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  let image = attachmentImageData(attachment),
                  let nsImage = NSImage(data: image.data) else { return }
            let standard = NSTextAttachment(fileWrapper: FileWrapper(regularFileWithContents: image.data))
            standard.image = nsImage
            if let qw = attachment as? QWImageAttachment {
                standard.bounds = NSRect(origin: .zero, size: NSSize(width: qw.ref.displayWidth, height: qw.ref.displayHeight))
            } else {
                standard.bounds = NSRect(origin: .zero, size: nsImage.size)
            }
            copied.addAttribute(.attachment, value: standard, range: range)
        }
        return copied.rtf(from: NSRange(location: 0, length: copied.length), documentAttributes: [:])
    }

    // MARK: - Typewriter scrolling

    func scrollCaretToTypewriter() {
        guard isTypewriterEnabled, let scroll = enclosingScrollView,
              let layoutManager, let container = textContainer, let storage = textStorage else { return }
        let ns = storage.string as NSString
        let len = ns.length
        let loc = min(max(0, selectedRange().location), len)
        let lineRect: NSRect
        let extra = layoutManager.extraLineFragmentRect
        if (len == 0 || (loc >= len && ns.character(at: len - 1) == 10)) && extra.height > 0 {
            lineRect = extra
        } else {
            // 直接取光标所在视觉行的行片段，避免 firstRect 在文末尚未排版时给出过期位置。
            let probe = min(loc, max(0, len - 1))
            let glyph = layoutManager.glyphIndexForCharacter(at: probe)
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        let caretMidY = lineRect.midY + textContainerOrigin.y
        let clip = scroll.contentView
        let visibleHeight = clip.bounds.height
        guard visibleHeight > 0 else { return }
        let clamped = Self.typewriterTargetY(caretMidY: caretMidY,
                                             visibleHeight: visibleHeight,
                                             documentHeight: frame.height)
        if abs(clip.bounds.origin.y - clamped) > 0.5 {
            clip.scroll(to: NSPoint(x: 0, y: clamped))
            scroll.reflectScrolledClipView(clip)
        }
    }

    /// 打字机滚动的目标滚动位置：内容不足半屏时不滚动；光标越过屏幕中线后，让光标行保持在视口正中。
    static func typewriterTargetY(caretMidY: CGFloat, visibleHeight: CGFloat, documentHeight: CGFloat) -> CGFloat {
        guard visibleHeight > 0 else { return 0 }
        let desired = caretMidY - visibleHeight * 0.5
        let maxY = max(0, documentHeight - visibleHeight)
        return min(max(desired, 0), maxY)
    }

    // MARK: - Background drawing

    /// 「焦点」：只亮起光标所在的行 / 句 / 段，其余可见文字覆上一层纸色。
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawListMarkers(in: dirtyRect)
        if let target = dragTargetIndex, let rect = dropIndicatorRect(atUTF16: target) {
            qwTheme.nsAccent.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.2, yRadius: 1.2).fill()
        }
        guard isFocusPresentation, focusHighlight != .off, focusDimLevel > 0,
              let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return }
        let ns = storage.string as NSString
        let caret = min(max(0, selectedRange().location), ns.length - 1)
        let caretGlyph = layoutManager.glyphIndexForCharacter(at: caret)
        let caretPara = ns.paragraphRange(for: NSRange(location: caret, length: 0))
        let brightRange: NSRange?
        switch focusHighlight {
        case .off:
            return
        case .line:
            brightRange = nil
        case .sentence:
            brightRange = Self.sentenceRange(containing: caret, in: caretPara, string: ns)
        case .paragraph:
            brightRange = caretPara
        }
        let origin = textContainerOrigin
        let containerRect = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard glyphRange.length > 0 else { return }
        let mode = focusHighlight
        let path = NSBezierPath()
        path.append(NSBezierPath(rect: dirtyRect))
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, glyphs, _ in
            let fragChars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let isBright = Self.isLineBright(mode: mode, caretGlyph: caretGlyph,
                                             glyphs: glyphs, fragChars: fragChars,
                                             brightRange: brightRange)
            if isBright {
                let r = lineRect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -18, dy: 0).intersection(dirtyRect)
                if !r.isNull, r.width > 0, r.height > 0 {
                    path.append(NSBezierPath(rect: r))
                }
            }
        }
        path.windingRule = .evenOdd
        // 强对比：非焦点文字几乎融进纸色，只留很弱的轮廓。
        let dimAlpha = min(0.9, CGFloat(focusDimLevel) * 1.4)
        qwTheme.nsEditorBackground.withAlphaComponent(dimAlpha).setFill()
        path.fill()
    }

    /// 判断一个视觉行片段是否亮起。句/段焦点按字符范围求交，避免句号后的新句子从行中间开始时整行失焦。
    static func isLineBright(mode: FocusHighlight,
                             caretGlyph: Int,
                             glyphs: NSRange,
                             fragChars: NSRange,
                             brightRange: NSRange?) -> Bool {
        switch mode {
        case .line:
            return glyphs.location <= caretGlyph && caretGlyph <= glyphs.location + glyphs.length
        case .sentence, .paragraph:
            guard let brightRange else { return false }
            return brightRange.intersection(fragChars)?.length ?? 0 > 0
        case .off:
            return false
        }
    }

    /// 英文常见缩写，避免把 `Dr. Smith` 误判成两句。
    private static let sentenceAbbreviations: Set<String> = [
        "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st", "vs", "etc", "eg", "ie", "fig", "no"
    ]

    /// 计算光标所在句子的 UTF-16 范围（按中英文句末标点切分，用于「句焦点」）。
    static func sentenceRange(containing location: Int, in paragraph: NSRange, string: NSString) -> NSRange {
        guard paragraph.length > 0,
              paragraph.location >= 0,
              paragraph.location + paragraph.length <= string.length else { return paragraph }
        let local = min(max(0, location - paragraph.location), paragraph.length - 1)
        let text = string.substring(with: paragraph) as NSString
        var bounds: [(Int, Int)] = []
        var start = 0
        var i = 0
        while i < text.length {
            let ch = text.character(at: i)
            var isEnd = (ch == 0x3002 || ch == 0xFF01 || ch == 0xFF1F || ch == 0xFF1B
                         || ch == 0x21 || ch == 0x3F || ch == 0x3B) // 。！？；!?;
            if !isEnd && ch == 0x2E { // 英文句点：后面是空白、右引号或结尾才算断句；缩写除外
                let atEnd = i + 1 == text.length
                let next: UniChar = atEnd ? 0x20 : text.character(at: i + 1)
                let isSpace = next == 0x20 || next == 0x3000 || next == 0x0A
                var abbreviation = false
                if isSpace && !atEnd {
                    var w = i - 1
                    while w >= start {
                        let c = text.character(at: w)
                        if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) { w -= 1 } else { break }
                    }
                    let word = (text.substring(with: NSRange(location: w + 1, length: i - w - 1)) as NSString).lowercased
                    abbreviation = Self.sentenceAbbreviations.contains(word)
                }
                isEnd = !abbreviation && (atEnd || isSpace
                         || next == 0x22 || next == 0x27 || next == 0x300D || next == 0x300F
                         || next == 0x201D || next == 0x2019)
            }
            if isEnd {
                var end = i + 1
                while end < text.length {
                    let c = text.character(at: end)
                    let closing = (c == 0x22 || c == 0x27 || c == 0x300D || c == 0x300F
                                   || c == 0x201D || c == 0x2019 || c == 0x20 || c == 0x3000)
                    if !closing { break }
                    end += 1
                }
                bounds.append((start, end))
                start = end
                i = end
            } else {
                i += 1
            }
        }
        if start < text.length { bounds.append((start, text.length)) }
        if let hit = bounds.first(where: { local >= $0.0 && local < $0.1 }) {
            return NSRange(location: paragraph.location + hit.0, length: hit.1 - hit.0)
        }
        return paragraph
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, let storage = textStorage else { return }
        let origin = textContainerOrigin
        let containerRect = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard layoutManager.numberOfGlyphs > 0, glyphRange.length > 0 else { return }
        let ns = storage.string as NSString

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, usedRect, _, glyphs, _ in
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphs.location)
            guard charIndex < ns.length else { return }
            let attrs = storage.attributes(at: charIndex, effectiveRange: nil)
            if !self.volumeLabels.isEmpty, charIndex > 0,
               ns.paragraphRange(for: NSRange(location: charIndex, length: 0)).location == charIndex,
               let sid = attrs[.qwSectionID] as? String,
               let title = self.volumeLabels[sid],
               let previousSID = storage.attribute(.qwSectionID, at: charIndex - 1, effectiveRange: nil) as? String,
               previousSID != sid {
                let lineInView = lineRect.offsetBy(dx: origin.x, dy: origin.y)
                let usedInView = usedRect.offsetBy(dx: origin.x, dy: origin.y)
                self.drawVolumeSeparator(title: title, lineRect: lineInView, usedRect: usedInView,
                                         origin: origin, containerWidth: textContainer.size.width)
            }
            if AttributedCodec.style(from: attrs) == .quote {
                let lineInView = lineRect.offsetBy(dx: origin.x, dy: origin.y)
                let ruleX = usedRect.minX + origin.x - 13
                let ruleRect = NSRect(x: ruleX, y: lineInView.minY + 3, width: 2, height: max(0, lineInView.height - 6))
                self.qwTheme.nsQuoteRule.setFill()
                NSBezierPath(rect: ruleRect).fill()
            }
        }

        if isCurrentLineHighlightEnabled, let lineRect = caretLineRect() {
            let highlight = NSRect(x: origin.x - 18, y: lineRect.minY, width: max(0, textContainer.size.width + 36), height: lineRect.height)
            qwTheme.nsAccent.withAlphaComponent(0.035).setFill()
            NSBezierPath(rect: highlight).fill()
        }
    }

    /// 合并显示时两篇文档（卷 / 小节 / 资料）之间的轻分隔：
    /// 居中题名，两侧是向外渐隐的细线，题名前缀一枚极小的强调色菱形。
    /// 写作侧与资料侧共用同一绘制，保证视觉一致。
    private func drawVolumeSeparator(title: String, lineRect: NSRect, usedRect: NSRect,
                                     origin: NSPoint, containerWidth: CGFloat) {
        guard containerWidth > 40 else { return }
        // TextKit 把段前留白算进首个行片段的高度里，真正的文字位于 usedRect。
        // 分隔线画在「行片段顶 → 文字顶」的留白正中，即前一篇末尾与后一篇开头之间。
        let gap = usedRect.minY - lineRect.minY
        let centerY = gap > 4 ? lineRect.minY + gap * 0.5 : usedRect.minY - 16
        let x0 = origin.x
        let x1 = origin.x + containerWidth
        let centerX = (x0 + x1) * 0.5

        let labelFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        let labelStyle = NSMutableParagraphStyle()
        labelStyle.alignment = .center
        labelStyle.lineBreakMode = .byTruncatingTail
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: labelFont,
            .foregroundColor: qwTheme.nsSecondaryText,
            .kern: 0.35,
            .paragraphStyle: labelStyle,
        ]
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = trimmed as NSString
        let rawLabelWidth = trimmed.isEmpty ? 0 : label.size(withAttributes: labelAttrs).width
        let maxLabelWidth = max(40, min(containerWidth - 96, 340))
        let labelWidth = min(rawLabelWidth, maxLabelWidth)
        let ornamentDiameter: CGFloat = trimmed.isEmpty ? 0 : 9
        let ornamentGap: CGFloat = trimmed.isEmpty ? 0 : 5
        let groupWidth = ornamentDiameter + ornamentGap + labelWidth
        let groupMinX = centerX - groupWidth * 0.5

        let hairline = qwTheme.nsHairline
        let clear = hairline.withAlphaComponent(0)
        let lineGap: CGFloat = trimmed.isEmpty ? 10 : 14
        let leftEnd = groupMinX - lineGap
        let rightStart = groupMinX + groupWidth + lineGap
        let leftWidth = max(0, leftEnd - x0)
        let rightWidth = max(0, x1 - rightStart)
        if leftWidth > 1, let gradient = NSGradient(starting: clear, ending: hairline) {
            gradient.draw(in: NSRect(x: x0, y: centerY, width: leftWidth, height: 1), angle: 0)
        } else if leftWidth > 1 {
            hairline.setFill()
            NSBezierPath(rect: NSRect(x: x0, y: centerY, width: leftWidth, height: 1)).fill()
        }
        if rightWidth > 1, let gradient = NSGradient(starting: hairline, ending: clear) {
            gradient.draw(in: NSRect(x: rightStart, y: centerY, width: rightWidth, height: 1), angle: 0)
        } else if rightWidth > 1 {
            hairline.setFill()
            NSBezierPath(rect: NSRect(x: rightStart, y: centerY, width: rightWidth, height: 1)).fill()
        }

        let accent = qwTheme.nsAccent.withAlphaComponent(qwTheme.isDark ? 0.62 : 0.5)
        if trimmed.isEmpty {
            drawSeparatorDiamond(center: NSPoint(x: centerX, y: centerY), radius: 2.6, color: accent)
        } else {
            drawSeparatorDiamond(center: NSPoint(x: groupMinX + ornamentDiameter * 0.5, y: centerY),
                                 radius: 2.3, color: accent)
            let lineHeight = ceil(labelFont.ascender - labelFont.descender)
            let labelRect = NSRect(x: groupMinX + ornamentDiameter + ornamentGap,
                                   y: centerY - lineHeight * 0.5,
                                   width: labelWidth,
                                   height: lineHeight + 1)
            label.draw(in: labelRect, withAttributes: labelAttrs)
        }
    }

    private func drawSeparatorDiamond(center: NSPoint, radius: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x, y: center.y + radius))
        path.line(to: NSPoint(x: center.x + radius, y: center.y))
        path.line(to: NSPoint(x: center.x, y: center.y - radius))
        path.line(to: NSPoint(x: center.x - radius, y: center.y))
        path.close()
        color.setFill()
        path.fill()
    }

    /// TextKit 1 的 NSTextView 不会为 `NSTextList` 自动绘制标记，这里按段落样式自行绘制
    /// 项目符号与递增编号（1. / 1) / A. / i. 等），并把标记放在悬挂缩进的左侧留白中。
    private func drawListMarkers(in dirtyRect: NSRect) {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return }
        let ns = storage.string as NSString
        let origin = textContainerOrigin
        let containerRect = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard glyphRange.length > 0 else { return }
        let base = CGFloat(qwSettings.fontSize)
        let gap = base * 0.55
        let markerFont = FontLibrary.font(name: qwSettings.fontName, size: base, bold: false, italic: false)
        let markerColor = qwTheme.nsSecondaryText

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, usedRect, _, glyphs, _ in
            guard glyphs.length > 0 else { return }
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphs.location)
            guard charIndex < ns.length else { return }
            let paraRange = ns.paragraphRange(for: NSRange(location: charIndex, length: 0))
            // 只在段落的第一个行片段上绘制一次标记。
            guard charIndex == paraRange.location else { return }
            let attrs = storage.attributes(at: charIndex, effectiveRange: nil)
            guard attrs[.qwTableID] == nil, attrs[.attachment] == nil else { return }
            let style = AttributedCodec.style(from: attrs)
            guard style.isList else { return }

            let ordinal = self.listOrdinal(paragraphStart: paraRange.location, style: style, ns: ns, storage: storage)
            let marker = ListMarker.text(style: style, index: ordinal)
            guard !marker.isEmpty else { return }

            let paraStyle = attrs[.paragraphStyle] as? NSParagraphStyle
            let textStart = paraStyle?.firstLineHeadIndent ?? max(0, usedRect.minX)
            let markerAttrs: [NSAttributedString.Key: Any] = [
                .font: markerFont,
                .foregroundColor: markerColor,
            ]
            let markerText = marker as NSString
            let markerWidth = markerText.size(withAttributes: markerAttrs).width
            // 用首个字形的排版基线对齐，保证标记与正文首行在同一基线上。
            let glyphIndex = glyphs.location
            let baseline = origin.y + lineRect.minY + layoutManager.location(forGlyphAt: glyphIndex).y
            let x = origin.x + textStart - gap - markerWidth
            let y = baseline - markerFont.ascender
            markerText.draw(at: NSPoint(x: x, y: y), withAttributes: markerAttrs)
        }
    }

    /// 当前列表项在同款连续列表中的序号（从 1 开始）；样式切换或普通段落会重新起编号。
    private func listOrdinal(paragraphStart: Int, style: ParagraphStyle, ns: NSString, storage: NSTextStorage) -> Int {
        guard ListMarker.isNumbered(style) else { return 1 }
        var count = 1
        var start = paragraphStart
        while start > 0 {
            let prevRange = ns.paragraphRange(for: NSRange(location: start - 1, length: 0))
            guard prevRange.location < start else { break }
            let prevAttrs = storage.attributes(at: prevRange.location, effectiveRange: nil)
            guard prevAttrs[.qwTableID] == nil, prevAttrs[.attachment] == nil,
                  AttributedCodec.style(from: prevAttrs) == style else { break }
            count += 1
            start = prevRange.location
        }
        return count
    }

    private func caretLineRect() -> NSRect? {
        guard let layoutManager, let storage = textStorage, storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let caret = selectedRange().location
        let index = caret >= storage.length ? storage.length - 1 : max(0, caret)
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        guard glyph < layoutManager.numberOfGlyphs else {
            let extra = layoutManager.extraLineFragmentRect
            return extra.height > 0 ? extra.offsetBy(dx: origin.x, dy: origin.y) : nil
        }
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }
}

/// 拖动移动文字时跟随鼠标的半透明虚影卡片：圆角纸片、轻微倾斜、柔和投影与强调色细边。
private final class DragGhostView: NSView {
    init(image: NSImage, size: NSSize, accent: NSColor, background: NSColor) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = background.withAlphaComponent(0.82).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = accent.withAlphaComponent(0.26).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.24
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -5)
        layer?.masksToBounds = false
        layer?.transform = CATransform3DMakeRotation(-0.012, 0, 0, 1)
        let imageView = NSImageView(frame: bounds)
        imageView.image = image
        imageView.imageScaling = .scaleNone
        imageView.isEditable = false
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.clear.cgColor
        imageView.alphaValue = 0.68
        addSubview(imageView)
        alphaValue = 0.96
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
