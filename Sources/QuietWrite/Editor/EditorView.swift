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

final class EditorContainerView: NSView {
    weak var scrollView: NSScrollView?
    weak var textView: CompositionTextView?

    private var theme: AppTheme = .paper
    private var showsPaper = false
    private var columnWidth: CGFloat = CGFloat(AppSettings.defaultColumnWidth)

    /// Horizontal paper margin on each side of the text column.
    /// 按 A4 + 2.54 cm 页边距的常见版心比例，正文约占纸宽的 76%；按同样比例，
    /// 620pt 正文列对应约 96pt（3.4 cm）的左右页边距。
    static let paperMargin: CGFloat = 96

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    func configure(theme: AppTheme, showsPaper: Bool, columnWidth: CGFloat) {
        if self.theme != theme || self.showsPaper != showsPaper || abs(self.columnWidth - columnWidth) > 0.5 {
            self.theme = theme
            self.showsPaper = showsPaper
            self.columnWidth = columnWidth
            needsDisplay = true
        }
    }

    /// In focus mode the writing area becomes a real sheet of paper lying on a darker desk,
    /// with non-paper margins on both sides.
    var sheetRect: NSRect? {
        guard showsPaper, bounds.height > 0, bounds.width >= 360 else { return nil }
        let ideal = min(columnWidth + Self.paperMargin * 2, bounds.width)
        return NSRect(x: ((bounds.width - ideal) / 2).rounded(), y: bounds.minY, width: ideal, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let finish = theme.finish
        guard let sheet = sheetRect else {
            theme.nsEditorBackground.setFill()
            bounds.fill()
            switch finish {
            case .silk:
                PaperTexture.drawPaperGrain(in: bounds, ctx: ctx)
            case .starryNight:
                StarryNightTexture.drawPaperGrain(in: bounds, ctx: ctx)
            case .blueBird:
                BlueBirdTexture.drawPaperGrain(in: bounds, ctx: ctx)
            case .plain:
                break
            }
            return
        }
        // Desk around the sheet
        theme.nsDeskBackground.setFill()
        bounds.fill()
        switch finish {
        case .plain:
            // Paper with a soft shadow so it reads as a physical sheet on the desk
            let shadowAlpha: CGFloat = theme.isDark ? 0.55 : 0.16
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 24, color: NSColor.black.withAlphaComponent(shadowAlpha).cgColor)
            ctx.setFillColor(theme.nsEditorBackground.cgColor)
            ctx.fill(sheet)
            ctx.restoreGState()
        case .silk:
            PaperTexture.drawDesk(in: bounds, ctx: ctx)
            PaperTexture.drawSheet(in: sheet, theme: theme, ctx: ctx)
        case .starryNight:
            StarryNightTexture.drawDesk(in: bounds, ctx: ctx)
            StarryNightTexture.drawSheet(in: sheet, theme: theme, ctx: ctx)
        case .blueBird:
            BlueBirdTexture.drawDesk(in: bounds, ctx: ctx)
            BlueBirdTexture.drawSheet(in: sheet, theme: theme, ctx: ctx)
        }
        // Crisp paper edges；专注态顶部被刘海带隔开，纸的上沿同样需要一条细边收口。
        theme.nsHairline.setFill()
        NSRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: 1).fill()
        NSRect(x: sheet.minX, y: sheet.minY, width: 1, height: sheet.height).fill()
        NSRect(x: sheet.maxX - 1, y: sheet.minY, width: 1, height: sheet.height).fill()
    }

    override func layout() {
        super.layout()
        scrollView?.frame = bounds
        guard let scrollView, let tv = textView else { return }
        let width = scrollView.contentSize.width
        if width > 0 && abs(tv.frame.width - width) > 0.5 {
            tv.frame.size.width = width
        }
        tv.updateColumnInsets()
        relayoutTextHeight()
    }

    func relayoutTextHeight() {
        guard let scrollView, let tv = textView, let layoutManager = tv.layoutManager, let container = tv.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        let needed = used.height + tv.textContainerInset.height * 2
        // 打字机模式给文末留出半屏可滚动空间，否则光标到文末时会贴底，无法始终居中。
        let visibleHeight = scrollView.contentSize.height
        let extraBottom = tv.isTypewriterEnabled ? visibleHeight * 0.5 : 0
        let target = max(needed + extraBottom, visibleHeight)
        if abs(tv.frame.height - target) > 0.5 {
            tv.frame.size.height = target
        }
    }
}

struct EditorView: NSViewRepresentable {
    @ObservedObject var controller: EditorController
    let settings: AppSettings
    let theme: AppTheme
    /// True in focus mode: draw the centered paper sheet on a desk backdrop.
    var showsPaper: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> EditorContainerView {
        let container = EditorContainerView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: CGFloat(settings.columnWidth), height: .greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)

        let tv = CompositionTextView(frame: .zero, textContainer: textContainer)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.drawsBackground = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.importsGraphics = false
        tv.usesFontPanel = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.textContainerInset = NSSize(width: 0, height: 56)
        tv.delegate = context.coordinator
        tv.configure(settings: settings, theme: theme)
        tv.isFocusPresentation = showsPaper

        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)
        scroll.autoresizingMask = [.width, .height]
        scroll.frame = container.bounds
        container.configure(theme: theme, showsPaper: showsPaper, columnWidth: CGFloat(settings.columnWidth))

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrollBoundsChanged), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        context.coordinator.lastSettings = settings
        context.coordinator.lastTheme = theme
        controller.attach(textView: tv, container: container)
        return container
    }

    func updateNSView(_ nsView: EditorContainerView, context: Context) {
        nsView.configure(theme: theme, showsPaper: showsPaper, columnWidth: CGFloat(settings.columnWidth))
        if let tv = nsView.textView, tv.isFocusPresentation != showsPaper {
            tv.isFocusPresentation = showsPaper
            tv.needsDisplay = true
        }
        if context.coordinator.lastSettings != settings || context.coordinator.lastTheme != theme {
            context.coordinator.lastSettings = settings
            context.coordinator.lastTheme = theme
            nsView.textView?.configure(settings: settings, theme: theme)
        }
    }

    static func dismantleNSView(_ nsView: EditorContainerView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.controller.detach()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let controller: EditorController
        var lastSettings: AppSettings?
        var lastTheme: AppTheme?

        init(controller: EditorController) {
            self.controller = controller
        }

        func textDidChange(_ notification: Notification) {
            controller.handleTextChange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            controller.handleSelectionChange()
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL, let id = AttributedCodec.noteID(from: url) {
                var citation = CitationRef(noteID: id, label: "")
                if let storage = textView.textStorage, storage.length > 0 {
                    let idx = min(max(0, charIndex), storage.length - 1)
                    let attrs = storage.attributes(at: idx, effectiveRange: nil)
                    if let resolved = AttributedCodec.citationRef(from: attrs, fallbackNoteID: id) {
                        citation = resolved
                    }
                }
                controller.onCitationClicked?(citation)
                return true
            }
            return false
        }

        @objc func scrollBoundsChanged() {
            controller.updateSelectionAnchor()
        }
    }
}
