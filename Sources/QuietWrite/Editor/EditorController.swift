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
import Combine
import QuietWriteCore

@MainActor
final class EditorController: NSObject, ObservableObject {
    weak var textView: CompositionTextView?
    weak var editorContainer: EditorContainerView?

    @Published var headings: [HeadingItem] = []
    @Published var currentHeadingID: String? = nil
    @Published var wordCount: Int = 0
    @Published var selectionLength: Int = 0
    @Published var selectionAnchor: CGPoint? = nil
    @Published private(set) var docRevision: Int = 0
    @Published var hasLoadedDocument: Bool = false

    // 查找与替换（范围限定当前编辑器：正文或当前资料）
    @Published var isFindBarVisible = false
    @Published private(set) var findQuery = ""
    @Published var replaceText = ""
    @Published private(set) var findMatchCount = 0
    @Published private(set) var findCurrentIndex = 0
    private var findMatches: [NSRange] = []

    private(set) var currentSectionIDs: [String] = []
    private var currentSettings = AppSettings()
    private var currentTheme = AppTheme.paper
    /// 当前创作项目的 assets/ 目录，用于读写正文中的图片文件。
    var assetsDir: URL? {
        didSet { textView?.assetsDir = assetsDir }
    }

    private var pendingMerged: MergedDoc?
    private var pendingSettings: AppSettings?
    private var pendingTheme: AppTheme?
    private var pendingJump: Int?
    /// 工作区切换后要恢复的选区与滚动位置（相关查询「返回正文」）。
    private var pendingRestore: (selection: NSRange, scroll: CGPoint)?
    /// 切到资料原文后要高亮的命中句（等编辑器挂上后执行）。
    private var pendingPhraseHighlight: (phrase: String, near: Int, style: PhraseHighlightStyle)?
    private var phraseHighlightRange: NSRange?
    private var isApplyingCitationNumbers = false

    enum PhraseHighlightStyle {
        /// 相关查询的命中句：只做临时底色，不写入正文。
        case query
        /// 引用跳转的目标摘录。
        case citation
    }

    private var pendingVolumeLabels: [String: String] = [:]
    private(set) var volumeLabels: [String: String] = [:]

    var onDocumentChanged: ((MergedDoc) -> Void)?
    var onCursorPause: ((String) -> Void)?
    var onCitationClicked: ((CitationRef) -> Void)?
    var onEscapeRequested: (() -> Bool)?
    var onEditImage: ((ImageRef) -> Void)?
    var onAIAction: ((AIAction) -> Void)?
    var onAddSelectionToAI: (() -> Void)?
    /// 选区浮签的「相关查询」。未设置时浮签不显示该按钮。
    var onRelatedQuery: (() -> Void)? {
        didSet { wireSelectionPrompt() }
    }
    /// 右键「添加出处…」：打开出处选择器。
    var onPickCitation: (() -> Void)? {
        didSet { wireSelectionPrompt() }
    }
    /// 右键「引用手边文献…」：直接录入书名与页码，不依赖资料笔记。
    var onExternalCitation: (() -> Void)? {
        didSet { wireSelectionPrompt() }
    }
    /// 资料里把所选文字留作候选。
    var onSaveSelectionAsCandidate: (() -> Void)? {
        didSet { wireSelectionPrompt() }
    }

    var defaultSectionID: String { currentSectionIDs.first ?? "" }

    // MARK: - Lifecycle

    func attach(textView: CompositionTextView, container: EditorContainerView) {
        self.textView = textView
        self.editorContainer = container
        textView.assetsDir = assetsDir
        textView.onEscape = { [weak self] in
            self?.onEscapeRequested?() ?? false
        }
        textView.onPasteImage = { [weak self] image in
            self?.insertImage(image: image) ?? false
        }
        textView.onPasteImageData = { [weak self] data, ext in
            self?.insertImageData(data, ext: ext) ?? false
        }
        textView.onPasteImageFile = { [weak self] url in
            self?.insertImageFile(at: url) ?? false
        }
        textView.onPasteRichSegments = { [weak self] segments in
            self?.pasteSegments(segments) ?? false
        }
        textView.onEditImage = { [weak self] in
            guard let ref = self?.textView?.currentImageRef else { return }
            self?.onEditImage?(ref)
        }
        textView.onFocusChange = { [weak self] in
            self?.refreshDerived()
        }
        textView.onContextMenuAIAction = { [weak self] action in
            self?.onAIAction?(action)
        }
        textView.onContextMenuAddSelectionToAI = { [weak self] in
            self?.onAddSelectionToAI?()
        }
        textView.onSelectionPromptAddToAI = { [weak self] in
            self?.onAddSelectionToAI?()
        }
        wireSelectionPrompt()
        if let merged = pendingMerged {
            let ids = currentSectionIDs
            let settings = pendingSettings ?? currentSettings
            let theme = pendingTheme ?? currentTheme
            pendingMerged = nil
            apply(merged: merged, sectionIDs: ids, settings: settings, theme: theme, preserveSelection: false, volumeLabels: pendingVolumeLabels)
            if let pending = pendingJump {
                pendingJump = nil
                jump(toUTF16: pending)
            }
            if let restore = pendingRestore {
                pendingRestore = nil
                applyRestore(selection: restore.selection, scroll: restore.scroll)
            }
            if let highlight = pendingPhraseHighlight {
                pendingPhraseHighlight = nil
                applyPhraseHighlight(phrase: highlight.phrase, nearUTF16: highlight.near, style: highlight.style)
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.makeFirstResponder()
        }
    }

    private func wireSelectionPrompt() {
        let closure: (() -> Void)? = onRelatedQuery == nil ? nil : { [weak self] in
            self?.onRelatedQuery?()
        }
        textView?.onSelectionPromptRelatedQuery = closure
        textView?.onContextMenuRelatedQuery = closure
        textView?.onContextMenuPickCitation = onPickCitation == nil ? nil : { [weak self] in
            self?.onPickCitation?()
        }
        textView?.onContextMenuExternalCitation = onExternalCitation == nil ? nil : { [weak self] in
            self?.onExternalCitation?()
        }
        let saveCandidate: (() -> Void)? = onSaveSelectionAsCandidate == nil ? nil : { [weak self] in
            self?.onSaveSelectionAsCandidate?()
        }
        textView?.onSelectionPromptSaveCandidate = saveCandidate
        textView?.onContextMenuSaveCandidate = saveCandidate
    }

    /// 切换工程时清空当前正文，但保留仍挂在界面上的 NSTextView：
    /// 这样新工程加载后的 `present` 会直接写入旧视图，而不是只进 pendingMerged 让界面继续显示旧工程内容。
    /// 视图真正卸载时 SwiftUI 会调用 `detach`。
    func resetForNewDocument() {
        clearPhraseHighlight()
        selectionLength = 0
        selectionAnchor = nil
        isFindBarVisible = false
        findMatches = []
        findMatchCount = 0
        findCurrentIndex = 0
        pendingMerged = nil
        pendingSettings = nil
        pendingTheme = nil
        pendingJump = nil
        pendingRestore = nil
        pendingPhraseHighlight = nil
        volumeLabels = [:]
        pendingVolumeLabels = [:]
        hasLoadedDocument = false
        docRevision = 0
        if let tv = textView, let storage = tv.textStorage {
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString())
            storage.endEditing()
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            tv.undoManager?.removeAllActions()
        }
        refreshDerived()
    }

    func detach() {
        clearPhraseHighlight()
        textView = nil
        editorContainer = nil
        hasLoadedDocument = false
        selectionLength = 0
        selectionAnchor = nil
        isFindBarVisible = false
        findMatches = []
        findMatchCount = 0
        findCurrentIndex = 0
    }

    func present(merged: MergedDoc, sectionIDs: [String], settings: AppSettings, theme: AppTheme, volumeLabels: [String: String] = [:]) {
        currentSectionIDs = sectionIDs
        currentSettings = settings
        currentTheme = theme
        self.volumeLabels = volumeLabels
        if textView != nil {
            apply(merged: merged, sectionIDs: sectionIDs, settings: settings, theme: theme, preserveSelection: false, volumeLabels: volumeLabels)
        } else {
            pendingMerged = merged
            pendingSettings = settings
            pendingTheme = theme
            pendingVolumeLabels = volumeLabels
        }
    }

    private var effectiveColumnWidth: CGFloat? {
        guard let width = editorContainer?.bounds.width, width > 0 else { return nil }
        return max(200, min(CGFloat(currentSettings.columnWidth), width - 80))
    }

    private func apply(merged: MergedDoc, sectionIDs: [String], settings: AppSettings, theme: AppTheme, preserveSelection: Bool, volumeLabels: [String: String] = [:]) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let savedSelection = preserveSelection ? tv.selectedRange() : NSRange(location: 0, length: 0)
        tv.configure(settings: settings, theme: theme)
        tv.assetsDir = assetsDir
        tv.volumeLabels = volumeLabels
        let attributed = AttributedCodec.build(merged: merged, settings: settings, theme: theme, assetsDir: assetsDir, volumeLabels: volumeLabels, maxColumnWidth: effectiveColumnWidth)
        storage.beginEditing()
        storage.setAttributedString(attributed)
        storage.endEditing()
        let length = storage.length
        tv.setSelectedRange(NSRange(location: min(savedSelection.location, length), length: 0))
        tv.typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: sectionIDs.first ?? "", settings: settings, theme: theme)
        tv.undoManager?.removeAllActions()
        editorContainer?.relayoutTextHeight()
        docRevision = 0
        hasLoadedDocument = true
        refreshDerived()
        if isFindBarVisible {
            refreshFind(resetToFirst: false, scrollToMatch: false)
        }
        if !preserveSelection {
            tv.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    func applyPresentation(settings: AppSettings, theme: AppTheme) {
        currentSettings = settings
        currentTheme = theme
        guard let tv = textView, let storage = tv.textStorage else { return }
        let merged = AttributedCodec.extract(from: storage, sectionIDs: currentSectionIDs, defaultSectionID: defaultSectionID)
        let selection = tv.selectedRange()
        tv.configure(settings: settings, theme: theme)
        tv.assetsDir = assetsDir
        let attributed = AttributedCodec.build(merged: merged, settings: settings, theme: theme, assetsDir: assetsDir, volumeLabels: volumeLabels, maxColumnWidth: effectiveColumnWidth)
        storage.beginEditing()
        storage.setAttributedString(attributed)
        storage.endEditing()
        let length = storage.length
        tv.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        tv.typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: currentSectionIDs.first ?? "", settings: settings, theme: theme)
        editorContainer?.relayoutTextHeight()
        tv.scrollCaretToTypewriter()
        refreshDerived()
        if isFindBarVisible {
            refreshFind(resetToFirst: false, scrollToMatch: false)
        }
    }

    // MARK: - Reading state

    func currentMerged() -> MergedDoc? {
        guard let storage = textView?.textStorage else { return nil }
        return AttributedCodec.extract(from: storage, sectionIDs: currentSectionIDs, defaultSectionID: defaultSectionID)
    }

    func selectedRange() -> NSRange {
        textView?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    func text(in range: NSRange) -> String {
        guard let ns = textView?.string as NSString?, range.location != NSNotFound, range.location >= 0, range.upperBound <= ns.length else {
            return ""
        }
        return ns.substring(with: range)
    }

    var currentParagraphText: String {
        guard let tv = textView else { return "" }
        let ns = tv.string as NSString
        guard ns.length > 0 else { return "" }
        let sel = tv.selectedRange()
        if sel.length > 0 && sel.upperBound <= ns.length {
            return ns.substring(with: sel)
        }
        let probe = min(max(0, sel.location), ns.length - 1)
        let range = ns.paragraphRange(for: NSRange(location: probe, length: 0))
        return ns.substring(with: range).trimmingCharacters(in: .newlines)
    }

    /// Selection if present, otherwise the current paragraph content range (without trailing newline).
    func contextTargetRange() -> NSRange {
        guard let tv = textView else { return NSRange(location: 0, length: 0) }
        let sel = tv.selectedRange()
        if sel.length > 0 { return sel }
        let ns = tv.string as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let probe = min(max(0, sel.location), ns.length - 1)
        var paraRange = ns.paragraphRange(for: NSRange(location: probe, length: 0))
        if paraRange.length > 0 && ns.character(at: paraRange.upperBound - 1) == 10 {
            paraRange.length -= 1
        }
        return paraRange
    }

    /// 包含指定 UTF-16 位置（光标）的段落范围（去掉结尾换行）。
    func paragraphRange(containing location: Int) -> NSRange {
        guard let tv = textView else { return NSRange(location: 0, length: 0) }
        let ns = tv.string as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let probe = min(max(0, location), ns.length - 1)
        var paraRange = ns.paragraphRange(for: NSRange(location: probe, length: 0))
        if paraRange.length > 0 && ns.character(at: paraRange.upperBound - 1) == 10 {
            paraRange.length -= 1
        }
        return paraRange
    }

    // MARK: - Find & Replace

    var findStatusText: String {
        if findQuery.isEmpty { return "" }
        if findMatchCount == 0 { return L("无匹配") }
        return "\(findCurrentIndex + 1)/\(findMatchCount)"
    }

    func showFindBar() {
        guard textView != nil else { return }
        if !isFindBarVisible {
            isFindBarVisible = true
            if let tv = textView {
                let sel = tv.selectedRange()
                let ns = tv.string as NSString
                if sel.length > 0, sel.upperBound <= ns.length {
                    let selected = ns.substring(with: sel)
                    if !selected.contains("\n"), !selected.contains("\u{FFFC}"), selected.count <= 120 {
                        findQuery = selected
                    }
                }
            }
        }
        refreshFind(resetToFirst: true)
    }

    func hideFindBar() {
        guard isFindBarVisible else { return }
        isFindBarVisible = false
        findMatches = []
        findMatchCount = 0
        findCurrentIndex = 0
        clearFindHighlights()
        makeFirstResponder()
    }

    func updateFindQuery(_ query: String) {
        guard findQuery != query else { return }
        findQuery = query
        refreshFind(resetToFirst: true)
    }

    func findNext() {
        guard !findMatches.isEmpty else { return }
        findCurrentIndex = (findCurrentIndex + 1) % findMatches.count
        focusCurrentFindMatch()
        highlightFindMatches()
    }

    func findPrevious() {
        guard !findMatches.isEmpty else { return }
        findCurrentIndex = (findCurrentIndex - 1 + findMatches.count) % findMatches.count
        focusCurrentFindMatch()
        highlightFindMatches()
    }

    func replaceCurrentMatch() {
        guard let tv = textView, !findQuery.isEmpty, findMatches.indices.contains(findCurrentIndex) else { return }
        let range = findMatches[findCurrentIndex]
        let ns = tv.string as NSString
        guard range.upperBound <= ns.length, ns.substring(with: range).caseInsensitiveCompare(findQuery) == .orderedSame else {
            refreshFind(resetToFirst: true)
            return
        }
        let replacement = replaceText
        tv.insertText(replacement, replacementRange: range)
        let matches = collectFindMatches()
        findMatches = matches
        findMatchCount = matches.count
        guard !matches.isEmpty else {
            findCurrentIndex = 0
            clearFindHighlights()
            return
        }
        let anchor = range.location + (replacement as NSString).length
        findCurrentIndex = matches.firstIndex(where: { $0.location >= anchor }) ?? 0
        highlightFindMatches()
        focusCurrentFindMatch()
    }

    func replaceAllMatches() {
        guard let tv = textView, let storage = tv.textStorage, !findQuery.isEmpty, !findMatches.isEmpty else { return }
        let length = (tv.string as NSString).length
        let validRanges = findMatches.filter { $0.upperBound <= length && $0.length > 0 }
        guard !validRanges.isEmpty else {
            refreshFind(resetToFirst: true)
            return
        }
        let replacement = replaceText
        let ranges = validRanges.map { NSValue(range: $0) }
        let replacementStrings = Array(repeating: replacement, count: validRanges.count)
        guard tv.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings) else { return }
        storage.beginEditing()
        for range in validRanges.reversed() {
            storage.replaceCharacters(in: range, with: replacement)
        }
        storage.endEditing()
        tv.didChangeText()
        refreshFindAfterEdit()
    }

    private func collectFindMatches() -> [NSRange] {
        guard let tv = textView, !findQuery.isEmpty else { return [] }
        let ns = tv.string as NSString
        guard ns.length > 0 else { return [] }
        var matches: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let found = ns.range(of: findQuery, options: [.caseInsensitive], range: search)
            if found.location == NSNotFound || found.length == 0 { break }
            matches.append(found)
            let next = found.upperBound
            if next >= ns.length { break }
            search = NSRange(location: next, length: ns.length - next)
        }
        return matches
    }

    private func refreshFind(resetToFirst: Bool, scrollToMatch: Bool = true) {
        guard isFindBarVisible, textView != nil else {
            findMatches = []
            findMatchCount = 0
            findCurrentIndex = 0
            clearFindHighlights()
            return
        }
        let matches = collectFindMatches()
        findMatches = matches
        findMatchCount = matches.count
        guard !matches.isEmpty else {
            findCurrentIndex = 0
            clearFindHighlights()
            return
        }
        if resetToFirst {
            let sel = textView?.selectedRange() ?? NSRange(location: 0, length: 0)
            findCurrentIndex = matches.firstIndex(where: { $0.upperBound > sel.location }) ?? 0
        } else {
            findCurrentIndex = min(max(0, findCurrentIndex), matches.count - 1)
        }
        highlightFindMatches()
        if scrollToMatch {
            focusCurrentFindMatch()
            highlightFindMatches()
        }
    }

    private func refreshFindAfterEdit() {
        guard isFindBarVisible, textView != nil else { return }
        let matches = collectFindMatches()
        findMatches = matches
        findMatchCount = matches.count
        guard !matches.isEmpty else {
            findCurrentIndex = 0
            clearFindHighlights()
            return
        }
        findCurrentIndex = min(max(0, findCurrentIndex), matches.count - 1)
        highlightFindMatches()
    }

    /// 选中当前命中并滚动可见；不抢走查找框的输入焦点。
    private func focusCurrentFindMatch() {
        guard let tv = textView, findMatches.indices.contains(findCurrentIndex) else { return }
        let range = findMatches[findCurrentIndex]
        let length = (tv.string as NSString).length
        guard range.upperBound <= length else { return }
        tv.setSelectedRange(range)
        tv.scrollRangeToVisible(range)
    }

    private func highlightFindMatches() {
        guard let tv = textView, let layout = tv.layoutManager else { return }
        let length = (tv.string as NSString).length
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        guard isFindBarVisible else { return }
        for (i, range) in findMatches.enumerated() where range.upperBound <= length && range.length > 0 {
            let alpha: CGFloat = i == findCurrentIndex ? 0.55 : 0.22
            layout.addTemporaryAttribute(.backgroundColor, value: currentTheme.nsAccent.withAlphaComponent(alpha), forCharacterRange: range)
        }
    }

    private func clearFindHighlights() {
        guard let tv = textView, let layout = tv.layoutManager else { return }
        let length = (tv.string as NSString).length
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
    }

    // MARK: - Temporary phrase highlight & scroll restore

    /// 当前编辑器滚动位置（内容坐标）。
    func scrollOffset() -> CGPoint {
        textView?.enclosingScrollView?.contentView.bounds.origin ?? .zero
    }

    /// 恢复选区与滚动位置；编辑器尚未挂上时等挂上后再执行。
    func restore(selection: NSRange, scroll: CGPoint) {
        guard textView != nil else {
            pendingRestore = (selection, scroll)
            return
        }
        applyRestore(selection: selection, scroll: scroll)
    }

    private func applyRestore(selection: NSRange, scroll: CGPoint) {
        guard let tv = textView else { return }
        let total = (tv.string as NSString).length
        let loc = min(max(0, selection.location), total)
        let len = min(max(0, selection.length), total - loc)
        tv.setSelectedRange(NSRange(location: loc, length: len))
        DispatchQueue.main.async { [weak self] in
            guard let self, let tv = self.textView, let scrollView = tv.enclosingScrollView else { return }
            let clip = scrollView.contentView
            let maxY = max(0, (tv.frame.height + tv.textContainerInset.height) - clip.bounds.height)
            let target = CGPoint(x: scroll.x, y: min(max(0, scroll.y), maxY))
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
            self.refreshDerived()
        }
    }

    /// 临时高亮一句命中文字（不写入正文），找不到时退回按首个短句查找。
    func highlightPhrase(_ phrase: String, nearUTF16 location: Int = 0, style: PhraseHighlightStyle = .query) {
        guard textView != nil else {
            pendingPhraseHighlight = (phrase, location, style)
            return
        }
        applyPhraseHighlight(phrase: phrase, nearUTF16: location, style: style)
    }

    func clearPhraseHighlight() {
        if let range = phraseHighlightRange, let layout = textView?.layoutManager {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
        phraseHighlightRange = nil
        pendingPhraseHighlight = nil
    }

    private func applyPhraseHighlight(phrase: String, nearUTF16 location: Int, style: PhraseHighlightStyle) {
        guard let tv = textView else { return }
        if let range = phraseHighlightRange, let layout = tv.layoutManager {
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
        phraseHighlightRange = nil
        let ns = tv.string as NSString
        guard ns.length > 0 else { return }
        let needle = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return }
        let start = min(max(0, location), ns.length)
        var found = ns.range(of: needle, options: [], range: NSRange(location: start, length: ns.length - start))
        if found.location == NSNotFound {
            found = ns.range(of: needle, options: [], range: NSRange(location: 0, length: ns.length))
        }
        if found.location == NSNotFound {
            let short = needle.components(separatedBy: CharacterSet(charactersIn: "。！？；!?;")).first(where: { $0.count >= 4 }) ?? String(needle.prefix(24))
            if !short.isEmpty {
                found = ns.range(of: short, options: [], range: NSRange(location: 0, length: ns.length))
            }
        }
        guard found.location != NSNotFound, found.length > 0 else { return }
        phraseHighlightRange = found
        let alpha: CGFloat = style == .query ? 0.26 : 0.30
        tv.layoutManager?.addTemporaryAttribute(.backgroundColor,
                                                value: currentTheme.nsAccent.withAlphaComponent(alpha),
                                                forCharacterRange: found)
        tv.scrollRangeToVisible(found)
        tv.window?.makeFirstResponder(tv)
        refreshDerived()
    }

    // MARK: - Events from text view

    func handleTextChange() {
        guard let tv = textView else { return }
        // 每次文字变化（输入、删除、撤销、粘贴）都按当前阅读顺序同步编号：
        // 删除一条引用后，后面的编号会立即跟着重排；不依赖上层保存回调。
        if !isApplyingCitationNumbers,
           let storage = tv.textStorage, storage.length > 0 {
            let merged = AttributedCodec.extract(from: storage, sectionIDs: currentSectionIDs, defaultSectionID: defaultSectionID)
            _ = applyCitationNumberingEdits(CitationProjection.numbering(in: merged))
        }
        clearPhraseHighlight()
        refreshDerived()
        docRevision += 1
        if let merged = currentMerged() {
            onDocumentChanged?(merged)
        }
        // 先按新内容重算文末留白与文档高度，再把光标行滚到视口中心。
        editorContainer?.relayoutTextHeight()
        tv.scrollCaretToTypewriter()
        refreshFindAfterEdit()
        onCursorPause?(currentParagraphText)
    }

    func handleSelectionChange() {
        guard textView != nil else { return }
        refreshDerived()
        onCursorPause?(currentParagraphText)
    }

    func updateSelectionAnchor() {
        guard let tv = textView, let container = editorContainer, let window = tv.window,
              tv.isEditorActive, tv.selectedRange().length > 0 else {
            selectionAnchor = nil
            return
        }
        let sel = tv.selectedRange()
        let mid = sel.location + max(0, sel.length / 2)
        let screenRect = tv.firstRect(forCharacterRange: NSRange(location: mid, length: 0), actualRange: nil)
        let windowRect = window.convertFromScreen(screenRect)
        let containerRect = container.convert(windowRect, from: nil)
        selectionAnchor = CGPoint(x: containerRect.minX, y: containerRect.minY)
    }

    /// 给定正文范围在编辑器容器坐标系中的锚点（范围文本中点处）。
    /// 不要求编辑器持有键盘焦点，供原位协作浮层在焦点位于浮层内时持续跟随选区。
    func anchorPoint(for range: NSRange) -> CGPoint? {
        guard let tv = textView, let container = editorContainer, let window = tv.window else { return nil }
        let length = (tv.string as NSString).length
        guard length > 0 else { return nil }
        let mid = min(max(0, range.location + max(0, range.length / 2)), length - 1)
        let screenRect = tv.firstRect(forCharacterRange: NSRange(location: mid, length: 0), actualRange: nil)
        let windowRect = window.convertFromScreen(screenRect)
        let containerRect = container.convert(windowRect, from: nil)
        return CGPoint(x: containerRect.minX, y: containerRect.minY)
    }

    private func refreshDerived() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let merged = AttributedCodec.extract(from: storage, sectionIDs: currentSectionIDs, defaultSectionID: defaultSectionID)
        headings = AttributedCodec.headings(in: storage)
        wordCount = merged.wordCount
        let sel = tv.selectedRange()
        let active = tv.isEditorActive
        selectionLength = active ? sel.length : 0
        currentHeadingID = HeadingExtractor.current(in: headings, caretUTF16: sel.location)?.id
        updateSelectionAnchor()
    }

    // MARK: - Navigation

    func requestJump(toUTF16 location: Int) {
        if textView != nil {
            jump(toUTF16: location)
        } else {
            pendingJump = location
        }
    }

    func jumpToHeading(_ item: HeadingItem) {
        requestJump(toUTF16: item.utf16Location)
    }

    func jump(toUTF16 location: Int, length: Int = 0) {
        guard let tv = textView else { return }
        let total = (tv.string as NSString).length
        let loc = min(max(0, location), total)
        let len = min(max(0, length), total - loc)
        tv.setSelectedRange(NSRange(location: loc, length: len))
        tv.scrollRangeToVisible(NSRange(location: loc, length: len))
        tv.window?.makeFirstResponder(tv)
        refreshDerived()
    }

    // MARK: - Citations and suggestions

    @discardableResult
    func insertCitation(_ note: Note, excerpt: String? = nil, locator: CitationLocator? = nil) -> Bool {
        let label = CitationResolver.displayLabel(for: note)
        if let excerpt, let made = CitationExcerpt.make(from: excerpt) {
            return insertCitation(CitationRef(noteID: note.id, label: label, excerpt: made.excerpt, excerptHash: made.hash, locator: locator))
        }
        return insertCitation(CitationRef(noteID: note.id, label: label))
    }

    @discardableResult
    func insertCitation(_ citation: CitationRef) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        let sel = tv.selectedRange()
        let styleRaw = tv.typingAttributes[.qwParagraphStyle] as? String
        let style = styleRaw.flatMap { ParagraphStyle(rawValue: $0) } ?? .body
        let pid = (tv.typingAttributes[.qwParagraphID] as? String) ?? IDGen.new("p")
        let sid = (tv.typingAttributes[.qwSectionID] as? String) ?? defaultSectionID
        let attrs = AttributedCodec.citationAttributes(style: style, settings: currentSettings, theme: currentTheme, paragraphID: pid, sectionID: sid, citation: citation)
        let attrString = NSAttributedString(string: citation.label, attributes: attrs)
        tv.insertText(attrString, replacementRange: sel)
        tv.window?.makeFirstResponder(tv)
        // Reset typing attributes so following text is normal body text.
        if storage.length > 0 {
            let loc = min(tv.selectedRange().location, storage.length - 1)
            let currentAttrs = storage.attributes(at: loc, effectiveRange: nil)
            let paraStyle = AttributedCodec.style(from: currentAttrs)
            let paraID = (currentAttrs[.qwParagraphID] as? String) ?? IDGen.new("p")
            let sectionID = (currentAttrs[.qwSectionID] as? String) ?? defaultSectionID
            tv.typingAttributes = AttributedCodec.typingAttributes(style: paraStyle, sectionID: sectionID, settings: currentSettings, theme: currentTheme, paragraphID: paraID)
        }
        return true
    }

    /// 插入一段引文原文，并在其后落一个引用编号：[n] 紧跟在引文末尾。
    @discardableResult
    func insertQuote(_ quoteText: String, citation: CitationRef) -> Bool {
        guard let tv = textView else { return false }
        let attrs = tv.typingAttributes
        let attrString = NSAttributedString(string: quoteText, attributes: attrs)
        tv.insertText(attrString, replacementRange: tv.selectedRange())
        let inserted = insertCitation(citation)
        if inserted, let merged = currentMerged() {
            applyCitationNumbers(CitationProjection.numbering(in: merged))
        }
        return inserted
    }

    /// 在当前光标插入「待补出处」占位，不打断写作。
    @discardableResult
    func insertPendingSourceMarker() -> Bool {
        insertCitation(CitationResolver.pending())
    }

    /// 按文档阅读顺序重排正文里的 `[n]` 标记文本（保留引用载荷、其他样式与选区）。
    /// 编号是派生值：只在显示文本上投影，不改引用仓；无变化时立即返回，不产生额外文档事件。
    func applyCitationNumbers(_ numbering: CitationNumbering) {
        guard !isApplyingCitationNumbers else { return }
        guard applyCitationNumberingEdits(numbering) else { return }
        docRevision += 1
        handleTextChange()
    }

    /// 只改文本存储、不递归通知：修正过期的 `[n]` 文本，并把被删残的引用标记还原成普通文字，
    /// 这样在编号上按退格删除不会被重编号逻辑“补回去”，删掉一条后其余编号也会继续重排。
    private func applyCitationNumberingEdits(_ initialNumbering: CitationNumbering) -> Bool {
        guard let tv = textView, let storage = tv.textStorage, storage.length > 0 else { return false }
        let full = NSRange(location: 0, length: storage.length)
        let ns = storage.string as NSString
        var broken: [NSRange] = []
        var candidates: [(range: NSRange, citation: CitationRef, text: String)] = []
        storage.enumerateAttribute(.qwCitationPayload, in: full, options: []) { value, range, _ in
            guard let data = value as? Data,
                  let citation = try? JSONCoding.decode(CitationRef.self, from: data),
                  citation.isNumbered,
                  let refID = citation.refID, !refID.isEmpty else { return }
            let text = ns.substring(with: range)
            if Self.isIntactCitationLabel(text) || (!text.isEmpty && text == citation.label) {
                candidates.append((range, citation, text))
            } else if range.length > 0 {
                broken.append(range)
            }
        }

        let oldSelection = tv.selectedRange()
        var numbering = initialNumbering
        var labelEdits: [(range: NSRange, label: String, attrs: [NSAttributedString.Key: Any])] = []
        isApplyingCitationNumbers = true
        storage.beginEditing()
        if !broken.isEmpty {
            for range in broken.reversed() {
                let text = ns.substring(with: range)
                let current = storage.attributes(at: range.location, effectiveRange: nil)
                let style = AttributedCodec.style(from: current)
                let paraID = (current[.qwParagraphID] as? String) ?? IDGen.new("p")
                let sectionID = (current[.qwSectionID] as? String) ?? defaultSectionID
                var plain = AttributedCodec.typingAttributes(style: style, sectionID: sectionID,
                                                             settings: currentSettings, theme: currentTheme,
                                                             paragraphID: paraID)
                if let ps = current[.paragraphStyle] { plain[.paragraphStyle] = ps }
                if let font = current[.font] { plain[.font] = font }
                storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: plain))
            }
            // 残缺标记已不算引用，按剩余引用重新派生编号。
            let merged = AttributedCodec.extract(from: storage, sectionIDs: currentSectionIDs, defaultSectionID: defaultSectionID)
            numbering = CitationProjection.numbering(in: merged)
        }
        if !numbering.isEmpty {
            for item in candidates {
                guard let refID = item.citation.refID,
                      let number = numbering.number(for: refID) else { continue }
                let label = "[\(number)]"
                guard item.text != label || item.citation.label != label else { continue }
                var updated = item.citation
                updated.label = label
                var attrs = storage.attributes(at: item.range.location, effectiveRange: nil)
                if let encoded = try? JSONCoding.encode(updated) { attrs[.qwCitationPayload] = encoded }
                labelEdits.append((item.range, label, attrs))
            }
            for edit in labelEdits.reversed() {
                storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.label, attributes: edit.attrs))
            }
        }
        storage.endEditing()
        isApplyingCitationNumbers = false
        guard !broken.isEmpty || !labelEdits.isEmpty else { return false }
        var delta = 0
        for edit in labelEdits where edit.range.upperBound <= oldSelection.location {
            delta += (edit.label as NSString).length - edit.range.length
        }
        let total = storage.length
        let newLoc = min(max(0, oldSelection.location + delta), total)
        let newLength = min(max(0, oldSelection.length), total - newLoc)
        tv.setSelectedRange(NSRange(location: newLoc, length: newLength))
        return true
    }

    private static func isIntactCitationLabel(_ text: String) -> Bool {
        guard text.count >= 3, text.first == "[", text.last == "]" else { return false }
        let digits = text.dropFirst().dropLast()
        return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// 资料改名后，原位更新正文里指向它的引用标签（保留摘录、哈希与定位）。
    @discardableResult
    func updateCitationLabel(noteID: String, newLabel: String) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        var matches: [(NSRange, CitationRef, [NSAttributedString.Key: Any])] = []
        let full = NSRange(location: 0, length: storage.length)
        storage.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            guard let data = attrs[.qwCitationPayload] as? Data,
                  var citation = try? JSONCoding.decode(CitationRef.self, from: data),
                  citation.noteID == noteID else { return }
            citation.label = newLabel
            matches.append((range, citation, attrs))
        }
        guard !matches.isEmpty else { return false }
        let undo = tv.undoManager
        undo?.disableUndoRegistration()
        storage.beginEditing()
        for (range, citation, attrs) in matches.reversed() {
            var newAttrs = attrs
            if let data = try? JSONCoding.encode(citation) { newAttrs[.qwCitationPayload] = data }
            newAttrs[.qwCitationID] = citation.noteID
            storage.replaceCharacters(in: range, with: NSAttributedString(string: newLabel, attributes: newAttrs))
        }
        storage.endEditing()
        undo?.enableUndoRegistration()
        docRevision += 1
        refreshDerived()
        return true
    }

    @discardableResult
    func applySuggestion(replacement: String, in range: NSRange, expectedRevision: Int, originalText: String, notesByID: [String: Note], citations: [String: CitationRef] = [:]) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        guard docRevision == expectedRevision else { return false }
        let ns = tv.string as NSString
        guard range.location != NSNotFound, range.location >= 0, range.upperBound <= ns.length else { return false }
        guard ns.substring(with: range) == originalText else { return false }
        var style: ParagraphStyle = .body
        var sectionID = defaultSectionID
        if ns.length > 0 {
            let attrIndex = min(range.location, ns.length - 1)
            let attrs = storage.attributes(at: attrIndex, effectiveRange: nil)
            style = AttributedCodec.style(from: attrs)
            sectionID = (attrs[.qwSectionID] as? String) ?? sectionID
        }
        let trimmed = normalizeGeneratedParagraphs(replacement)
        guard !trimmed.isEmpty else { return false }
        let attrString = AttributedCodec.replacementAttributedString(text: trimmed, style: style, sectionID: sectionID, settings: currentSettings, theme: currentTheme, notesByID: notesByID, citations: citations)
        tv.insertText(attrString, replacementRange: range)
        tv.window?.makeFirstResponder(tv)
        if storage.length > 0 {
            let loc = min(tv.selectedRange().location, storage.length - 1)
            let attrs = storage.attributes(at: loc, effectiveRange: nil)
            let ps = AttributedCodec.style(from: attrs)
            let sid = (attrs[.qwSectionID] as? String) ?? sectionID
            let pid = (attrs[.qwParagraphID] as? String) ?? IDGen.new("p")
            let nextStyle: ParagraphStyle = ps == .quote ? .body : (ps.isHeading ? .body : ps)
            tv.typingAttributes = AttributedCodec.typingAttributes(style: nextStyle, sectionID: sid, settings: currentSettings, theme: currentTheme, paragraphID: pid)
        }
        return true
    }

    /// AI 生成文本常以空行分段（Markdown 风格），而正文编辑器以单个换行分段。
    /// 这里统一换行符并折叠空行与行首尾空白，避免插入后出现空段落。
    private func normalizeGeneratedParagraphs(_ text: String) -> String {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return unified
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// 把 AI 生成的文本（对话回复 / 计划步骤产出）插入到当前光标位置或替换当前选区。
    /// 生成内容按独立段落插入：若光标位于段落中间，会先另起一段，保持正文结构干净。
    @discardableResult
    func insertGeneratedText(_ text: String, range: NSRange? = nil, notesByID: [String: Note], citations: [String: CitationRef] = [:]) -> Bool {
        guard let tv = textView, let storage = tv.textStorage else { return false }
        let trimmed = normalizeGeneratedParagraphs(text)
        guard !trimmed.isEmpty else { return false }
        let ns = tv.string as NSString
        var target = range ?? tv.selectedRange()
        if target.location == NSNotFound {
            target = NSRange(location: ns.length, length: 0)
        }
        target.location = min(max(0, target.location), ns.length)
        target.length = min(max(0, target.length), ns.length - target.location)

        var style: ParagraphStyle = .body
        var sectionID = defaultSectionID
        if ns.length > 0 {
            let probe = target.length > 0 ? target.location : min(target.location, ns.length - 1)
            let attrs = storage.attributes(at: probe, effectiveRange: nil)
            style = AttributedCodec.style(from: attrs)
            if style.isHeading || style.isList || style == .quote { style = .body }
            sectionID = (attrs[.qwSectionID] as? String) ?? sectionID
        }

        var insertion = trimmed
        if target.length == 0 {
            if target.location > 0, ns.character(at: target.location - 1) != 10 {
                insertion = "\n" + insertion
            }
            if target.location < ns.length, ns.character(at: target.location) != 10 {
                insertion += "\n"
            }
        }
        let attrString = AttributedCodec.replacementAttributedString(text: insertion, style: style, sectionID: sectionID, settings: currentSettings, theme: currentTheme, notesByID: notesByID, citations: citations)
        tv.insertText(attrString, replacementRange: target)
        tv.window?.makeFirstResponder(tv)
        if storage.length > 0 {
            let loc = min(tv.selectedRange().location, storage.length - 1)
            let attrs = storage.attributes(at: loc, effectiveRange: nil)
            let sid = (attrs[.qwSectionID] as? String) ?? sectionID
            let pid = (attrs[.qwParagraphID] as? String) ?? IDGen.new("p")
            tv.typingAttributes = AttributedCodec.typingAttributes(style: .body, sectionID: sid, settings: currentSettings, theme: currentTheme, paragraphID: pid)
        }
        return true
    }

    // MARK: - Images and tables

    private func sectionIDForInsertion() -> String {
        guard let tv = textView else { return defaultSectionID }
        let ns = tv.string as NSString
        if ns.length > 0 {
            let probe = min(max(0, tv.selectedRange().location), ns.length - 1)
            if let s = tv.textStorage?.attribute(.qwSectionID, at: probe, effectiveRange: nil) as? String, !s.isEmpty {
                return s
            }
        }
        if let s = tv.typingAttributes[.qwSectionID] as? String, !s.isEmpty {
            return s
        }
        return defaultSectionID
    }

    @discardableResult
    func insertImageFile(at url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let image = NSImage(data: data) else { return false }
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        return insertImageData(data, ext: ext, naturalSize: image.size)
    }

    @discardableResult
    func insertImage(image: NSImage) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return false }
        let size = image.size.width > 0 && image.size.height > 0 ? image.size : NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        return insertImageData(png, ext: "png", naturalSize: size)
    }

    /// 把复制 / 粘贴段依次写入编辑器：文字段保留段落样式，图片段另存为 assets 文件并插入图片块。
    private func pasteSegments(_ segments: [QWPasteSegment]) -> Bool {
        guard textView != nil else { return false }
        var inserted = false
        for segment in segments {
            switch segment {
            case .text(let text, let style):
                guard !text.isEmpty else { continue }
                insertPastedText(text, style: style)
                inserted = true
            case .citation(let citation):
                if insertCitation(citation) { inserted = true }
            case .image(let data, let ext, let scale, let alignment):
                if insertImageData(data, ext: ext, preservedScale: scale, alignment: alignment) {
                    inserted = true
                }
            }
        }
        return inserted
    }

    private func insertPastedText(_ text: String, style: ParagraphStyle) {
        guard let tv = textView else { return }
        let sid = sectionIDForInsertion()
        let lines = text.components(separatedBy: "\n")
        let result = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            let pid = IDGen.new("p")
            var attrs = AttributedCodec.paragraphAttributes(style: style, bold: false, italic: false,
                                                            settings: currentSettings, theme: currentTheme,
                                                            paragraphID: pid, sectionID: sid)
            if !line.isEmpty { result.append(NSAttributedString(string: line, attributes: attrs)) }
            if index < lines.count - 1 {
                attrs[.qwNextSectionID] = sid
                result.append(NSAttributedString(string: "\n", attributes: attrs))
            }
        }
        guard result.length > 0 else { return }
        tv.insertText(result, replacementRange: tv.selectedRange())
    }

    private func insertImageData(_ data: Data, ext: String, naturalSize: NSSize? = nil,
                                 preservedScale: Double? = nil, alignment: ParagraphAlignment? = nil) -> Bool {
        guard let tv = textView, let dir = assetsDir else { return false }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch { return false }
        let id = IDGen.new("img")
        let cleanExt = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        let filename = "\(id).\(cleanExt.isEmpty ? "png" : cleanExt)"
        let fileURL = dir.appendingPathComponent(filename)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch { return false }
        let pixels = ImageThumbnailCache.pixelInfo(at: fileURL)
        let fallbackSize: NSSize
        if let naturalSize, naturalSize.width > 0, naturalSize.height > 0 {
            fallbackSize = naturalSize
        } else if let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 {
            fallbackSize = image.size
        } else {
            fallbackSize = NSSize(width: max(1, pixels?.width ?? 100), height: max(1, pixels?.height ?? 100))
        }
        let pointWidth: Double
        let pointHeight: Double
        if let pixels, pixels.dpi > 0 {
            pointWidth = Double(pixels.width) * 72.0 / Double(pixels.dpi)
            pointHeight = Double(pixels.height) * 72.0 / Double(pixels.dpi)
        } else {
            pointWidth = fallbackSize.width
            pointHeight = fallbackSize.height
        }
        let maxWidth = Double(tv.textContainer?.size.width ?? tv.columnWidth)
        let widthFit = max(0.02, maxWidth / max(1, pointWidth))
        var fit = min(1.0, widthFit)
        if let preservedScale {
            fit = min(max(0.02, preservedScale), widthFit)
        }
        var ref = ImageRef(id: id,
                           filename: filename,
                           scale: fit,
                           naturalWidth: pointWidth,
                           naturalHeight: pointHeight,
                           pixelWidth: pixels.map { Double($0.width) },
                           pixelHeight: pixels.map { Double($0.height) })
        // 若原始宽度大于栏宽且没有保留原缩放，用精确比例贴合栏宽。
        if preservedScale == nil, pointWidth > maxWidth {
            ref.scale = max(0.02, maxWidth / pointWidth)
        }
        let nsImage = ImageThumbnailCache.shared.image(at: fileURL) ?? NSImage(data: data)
        let sid = sectionIDForInsertion()
        let imageString = AttributedCodec.imageAttributedString(ref: ref, image: nsImage, sectionID: sid, settings: currentSettings, theme: currentTheme, alignment: alignment ?? .center)
        let block = NSMutableAttributedString(attributedString: imageString)
        var newlineAttrs = AttributedCodec.paragraphAttributes(style: .body, bold: false, italic: false, settings: currentSettings, theme: currentTheme, paragraphID: IDGen.new("p"), sectionID: sid)
        newlineAttrs[.qwNextSectionID] = sid
        block.append(NSAttributedString(string: "\n", attributes: newlineAttrs))
        tv.insertBlock(block, fallbackSectionID: sid)
        tv.window?.makeFirstResponder(tv)
        return true
    }

    @discardableResult
    func insertTable(rows: Int, columns: Int) -> Bool {
        guard let tv = textView else { return false }
        let sid = sectionIDForInsertion()
        let tableID = IDGen.new("tbl")
        let block = AttributedCodec.emptyTableBlock(rows: max(1, rows), columns: max(1, columns), tableID: tableID, sectionID: sid, settings: currentSettings, theme: currentTheme)
        tv.insertBlock(block, fallbackSectionID: sid)
        tv.window?.makeFirstResponder(tv)
        return true
    }

    @discardableResult
    func editTable(_ command: TableEditCommand) -> Bool {
        guard let tv = textView else { return false }
        return tv.editCurrentTable(command)
    }

    func applyImageAlignment(_ alignment: ParagraphAlignment) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        tv.applyImageAlignment(alignment)
    }

    func applyImageScale(_ command: ImageScaleCommand) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        tv.applyImageScale(command)
    }

    func applyImageScale(imageID: String, scale: Double) {
        guard let tv = textView else { return }
        tv.applyImageScale(imageID: imageID, scale: scale)
    }

    func makeFirstResponder() {
        textView?.window?.makeFirstResponder(textView)
    }
}
