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

import Foundation
import AppKit
import SwiftUI
import QuietWriteCore

/// 选区旁键盘原位协作条（⌘U）在 App 状态层的实现。
/// 状态机本身在 `InlineCollaboration.swift`，这里只负责捕获目标、驱动请求与执行副作用。
extension AppModel {
    // MARK: - 呼出与关闭

    /// 由 ⌘U（正文按键与菜单项共用）调用：捕获当前选区（无选区时为当前段落），在选区旁打开协作条。
    func beginInlineCollaboration() {
        guard canEditWritingDocument, activeEditor.textView != nil else {
            setStatus(L("请先打开一节正文或一条资料。"))
            return
        }
        let range = activeEditor.contextTargetRange()
        let text = activeEditor.text(in: range)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setStatus(L("请先选中要处理的文字，或把光标放在有文字的段落里。"))
            return
        }
        if inlineSession != nil { closeInlineCollaboration(restoreFocus: false) }
        let sectionIDs: [String] = isNoteWorkspace ? (noteDraft.map { [$0.id] } ?? []) : currentSessionIDs
        let target = AICapturedTarget(location: range.location,
                                      length: range.length,
                                      originalText: text,
                                      revision: activeEditor.docRevision,
                                      sectionIDs: sectionIDs)
        let anchor = activeEditor.anchorPoint(for: range) ?? CGPoint(x: 240, y: 120)
        inlineFocusSerial += 1
        var session = InlineSession(target: target, anchor: anchor)
        session.focusSerial = inlineFocusSerial
        inlineSession = session
        aiNotice = nil
    }

    func closeInlineCollaboration(restoreFocus: Bool = true) {
        inlineTask?.cancel()
        inlineTask = nil
        let wasOpen = inlineSession != nil
        if wasOpen { inlineSession = nil }
        guard restoreFocus, wasOpen else { return }
        DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
    }

    /// 选区锚点在容器坐标系中的最新位置；正文已变化时返回 nil，由视图退回呼出时捕获的锚点。
    func inlineAnchorPoint(for target: AICapturedTarget) -> CGPoint? {
        guard activeEditor.docRevision == target.revision else { return nil }
        return activeEditor.anchorPoint(for: NSRange(location: target.location, length: target.length))
    }

    // MARK: - 键盘与点击

    /// 处理协作条打开时的按键。返回 true 表示已消费该事件，不再交给系统。
    func handleInlineKey(event: NSEvent) -> Bool {
        guard var session = inlineSession else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = event.keyCode
        let isReturn = keyCode == 36 || keyCode == 76

        if keyCode == 53 && mods.isEmpty {
            let effect = session.handle(.escape)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if isReturn && mods == .command {
            let effect = session.handle(.viewOriginal)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if isReturn && mods == .option {
            let effect = session.handle(.leaveToSection)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if isReturn && mods.isEmpty {
            let effect = session.handle(.submit)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if keyCode == 126 && mods.isEmpty && (session.phase != .command || session.input.isEmpty) {
            let effect = session.handle(.up)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if keyCode == 125 && mods.isEmpty && (session.phase != .command || session.input.isEmpty) {
            let effect = session.handle(.down)
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        if session.phase == .command, session.input.isEmpty, mods.isEmpty,
           let chars = event.charactersIgnoringModifiers, let digit = Int(chars), digit >= 1, digit <= 4 {
            let effect = session.handle(.digit(digit))
            inlineSession = session
            applyInlineEffect(effect)
            return true
        }
        return false
    }

    func handleInlineEscape() {
        guard var session = inlineSession else { return }
        let effect = session.handle(.escape)
        inlineSession = session
        applyInlineEffect(effect)
    }

    func setInlineInput(_ text: String) {
        guard var session = inlineSession, session.phase == .command, session.input != text else { return }
        session.input = text
        inlineSession = session
    }

    func highlightInlineAction(_ delegate: QuickDelegate) {
        guard var session = inlineSession, session.phase == .command else { return }
        session.highlightedAction = delegate
        inlineSession = session
    }

    func triggerInlineDelegate(_ delegate: QuickDelegate) {
        guard var session = inlineSession, session.phase == .command else { return }
        session.highlightedAction = delegate
        let effect = session.handle(.submit)
        inlineSession = session
        applyInlineEffect(effect)
    }

    func activateInlineResult(at index: Int) {
        performInlineResultEvent(.submit, index: index)
    }

    func saveInlineResultToSection(at index: Int) {
        performInlineResultEvent(.leaveToSection, index: index)
    }

    func openInlineResultOriginal(at index: Int) {
        performInlineResultEvent(.viewOriginal, index: index)
    }

    private func performInlineResultEvent(_ event: InlineEvent, index: Int) {
        guard var session = inlineSession, session.phase == .results, session.results.indices.contains(index) else { return }
        session.highlightedResult = index
        let effect = session.handle(event)
        inlineSession = session
        applyInlineEffect(effect)
    }

    func activateInlineVerificationSource(at index: Int) {
        performInlineSourceEvent(.submit, index: index)
    }

    func openInlineVerificationSourceOriginal(at index: Int) {
        performInlineSourceEvent(.viewOriginal, index: index)
    }

    private func performInlineSourceEvent(_ event: InlineEvent, index: Int) {
        guard var session = inlineSession, session.phase == .verification,
              session.verificationSources.indices.contains(index) else { return }
        session.highlightedSource = index
        let effect = session.handle(event)
        inlineSession = session
        applyInlineEffect(effect)
    }

    func retryInline() {
        guard var session = inlineSession, session.phase == .error else { return }
        let effect = session.handle(.submit)
        inlineSession = session
        applyInlineEffect(effect)
    }

    // MARK: - 副作用

    func applyInlineEffect(_ effect: InlineEffect) {
        switch effect {
        case .none:
            break
        case .close:
            closeInlineCollaboration()
        case .cancelRun:
            inlineTask?.cancel()
            inlineTask = nil
        case .run(let delegate):
            startInlineDelegate(delegate)
        case .acceptSuggestion:
            acceptInlineSuggestion()
        case .insertResultCitation(let index):
            guard let session = inlineSession, session.results.indices.contains(index) else { return }
            let snippet = session.results[index]
            insertInlineCitation(citation(for: snippet), target: session.target, status: L("已插入引用"))
        case .saveResultCandidate(let index):
            if let message = saveInlineCandidate(at: index), var session = inlineSession {
                session.notice = message
                inlineSession = session
            }
        case .openResult(let index):
            guard let session = inlineSession, session.results.indices.contains(index) else { return }
            let citation = citation(for: session.results[index])
            closeInlineCollaboration(restoreFocus: false)
            openCitation(citation)
        case .insertVerificationCitation(let index):
            guard let session = inlineSession, session.verificationSources.indices.contains(index) else { return }
            let source = session.verificationSources[index]
            insertInlineCitation(source.citation, target: session.target, status: L("已插入引用"))
        case .openVerificationSource(let index):
            guard let session = inlineSession, session.verificationSources.indices.contains(index) else { return }
            let citation = session.verificationSources[index].citation
            closeInlineCollaboration(restoreFocus: false)
            openCitation(citation)
        }
    }

    private func insertInlineCitation(_ citation: CitationRef, target: AICapturedTarget, status: String) {
        guard canEditWritingDocument else {
            closeInlineCollaboration(restoreFocus: false)
            return
        }
        // 把光标收拢到所处理范围的末尾，保留作者的正文不被引用替换。
        if activeEditor.docRevision == target.revision, let tv = activeEditor.textView {
            let length = (tv.string as NSString).length
            let end = min(max(0, target.location + target.length), length)
            tv.setSelectedRange(NSRange(location: end, length: 0))
        }
        closeInlineCollaboration(restoreFocus: false)
        if activeEditor.insertCitation(citation) {
            statusText = status
        } else {
            statusText = L("插入引用失败")
        }
        DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
    }

    // MARK: - 发起委托

    private func startInlineDelegate(_ delegate: QuickDelegate) {
        guard let session = inlineSession else { return }
        inlineTask?.cancel()
        inlineTask = nil
        if delegate == .findAccumulation {
            startInlineLocalSearch(session: session)
            return
        }
        guard let provider = validateChatReady(appendToMessages: false) else {
            finishInlineError(L("尚未配置聊天模型。请到 设置 → AI 模型 中填写 API Key 或选择本地 Ollama 模型。"))
            return
        }
        let target = session.target
        let range = NSRange(location: target.location, length: target.length)
        guard activeEditor.docRevision == target.revision,
              activeEditor.text(in: range) == target.originalText else {
            finishInlineError(L("选区已发生变化，请重新呼出协作条。"))
            return
        }
        let input = session.input.trimmingCharacters(in: .whitespacesAndNewlines)
        inlineTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let built = await self.buildRequestContext(action: .chat,
                                                       userText: input,
                                                       targetRange: range,
                                                       attachments: [],
                                                       includeAutoContext: true,
                                                       delegate: delegate)
            if Task.isCancelled { return }
            let system = PromptTemplates.delegateSystemPrompt(delegate)
            let prompt = PromptTemplates.delegateUserPrompt(delegate: delegate,
                                                            contextMarkdown: built.contextMarkdown,
                                                            userRequest: input.isEmpty ? nil : input)
            var accumulated = ""
            do {
                for try await chunk in provider.stream(system: system, messages: [ChatMessage(role: .user, content: prompt)]) {
                    if Task.isCancelled { break }
                    accumulated += chunk
                    self.setInlineStreamText(accumulated)
                }
                if Task.isCancelled { return }
                self.finishInlineDelegate(delegate, accumulated: accumulated, manifest: built.manifest)
            } catch is CancellationError {
            } catch {
                if Task.isCancelled { return }
                self.finishInlineError(self.friendlyError(error))
            }
            self.inlineTask = nil
        }
    }

    private func startInlineLocalSearch(session: InlineSession) {
        if !settings.enableRetrieval {
            finishInlineResults([], reason: .notSearched)
            return
        }
        if (indexStats?.chunkCount ?? 0) == 0 {
            finishInlineResults([], reason: .noIndex)
            return
        }
        let typed = session.input.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = typed.isEmpty ? session.target.originalText.trimmingCharacters(in: .whitespacesAndNewlines) : typed
        inlineTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let found = await self.searchMaterials(for: query, limit: 3)
            if Task.isCancelled { return }
            self.finishInlineResults(found, reason: found.isEmpty ? .noResults : nil)
            self.inlineTask = nil
        }
    }

    private func setInlineStreamText(_ text: String) {
        guard var session = inlineSession, session.phase == .running else { return }
        session.streamText = text
        inlineSession = session
    }

    private func finishInlineResults(_ results: [RetrievedSnippet], reason: InlineEmptyReason?) {
        guard var session = inlineSession, session.action == .findAccumulation else { return }
        session.results = results
        session.emptyReason = reason
        session.highlightedResult = 0
        session.phase = .results
        inlineSession = session
    }

    private func finishInlineDelegate(_ delegate: QuickDelegate, accumulated: String, manifest: SentContextManifest) {
        guard var session = inlineSession, session.action == delegate, session.phase == .running else { return }
        let cleaned = sanitizeAIOutput(accumulated, manifest: manifest)
        switch delegate {
        case .findAccumulation:
            return
        case .ponder:
            session.streamText = cleaned
            session.phase = .discussion
        case .verify:
            session.streamText = cleaned
            session.verificationSources = Array(manifest.sources.prefix(3))
            session.highlightedSource = 0
            session.phase = .verification
        case .polish:
            if let draft = SuggestionParser.parse(accumulated) {
                let replacement = SuggestionParser.sanitizeCitations(in: draft.replacement, manifest: manifest)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !replacement.isEmpty else {
                    session.phase = .error
                    session.errorText = L("模型返回的改写内容为空。")
                    inlineSession = session
                    return
                }
                let used = draft.usedNoteIDs.filter { manifest.noteIDs.contains($0) }
                let target = session.target
                session.suggestion = Suggestion(action: .improve,
                                                originalText: target.originalText,
                                                replacement: replacement,
                                                usedNoteIDs: used,
                                                explanation: draft.explanation,
                                                rangeLocation: target.location,
                                                rangeLength: target.length,
                                                revision: target.revision,
                                                sectionIDs: target.sectionIDs,
                                                titleOverride: delegate.title,
                                                manifest: manifest)
                session.phase = .preview
            } else {
                session.streamText = cleaned
                session.notice = L("模型没有按建议格式返回，已按普通回复显示。")
                session.phase = .discussion
            }
        }
        inlineSession = session
    }

    private func finishInlineError(_ message: String) {
        guard var session = inlineSession else { return }
        session.errorText = message
        session.phase = .error
        inlineSession = session
    }

    // MARK: - 采纳与留用

    /// 采纳「改表达」：只改措辞，引用按当时送出的清单还原；逐步插入，单次 ⌘Z 可撤销。
    func acceptInlineSuggestion() {
        guard canEditWritingDocument, let session = inlineSession, let suggestion = session.suggestion else { return }
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let ok = activeEditor.applySuggestion(replacement: suggestion.replacement,
                                              in: NSRange(location: suggestion.rangeLocation, length: suggestion.rangeLength),
                                              expectedRevision: suggestion.revision,
                                              originalText: suggestion.originalText,
                                              notesByID: notesByID,
                                              citations: suggestion.manifest?.citationsByNoteID() ?? [:])
        if ok {
            closeInlineCollaboration(restoreFocus: false)
            statusText = L("已采纳改表达，⌘Z 可整步撤销")
            DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
        } else {
            var updated = session
            updated.phase = .error
            updated.errorText = L("正文已发生变化，这条改写已失效，请重新呼出协作条。")
            inlineSession = updated
        }
    }

    private func saveInlineCandidate(at index: Int) -> String? {
        guard let session = inlineSession, session.results.indices.contains(index) else { return nil }
        guard canEditWritingDocument else { return L("请先打开一节正文再留用。") }
        let snippet = session.results[index]
        guard let made = CitationExcerpt.make(from: snippet.text) else {
            return L("这条片段太短，无法留作支撑")
        }
        let sectionID = isNoteWorkspace ? (noteDraft?.id ?? "") : (currentSessionIDs.first ?? "")
        let exists = support.candidates.contains { candidate in
            candidate.noteID == snippet.noteID && candidate.excerptHash == made.hash && candidate.sectionID == sectionID
        }
        if exists { return L("这一条已经留在本节支撑里") }
        updateSupport { file in
            file.candidates.append(SupportCandidate(noteID: snippet.noteID,
                                                    excerpt: made.excerpt,
                                                    excerptHash: made.hash,
                                                    locator: snippet.locator,
                                                    sectionID: sectionID))
        }
        return L("已留给本节，可在「支撑」里查看")
    }

    private func citation(for snippet: RetrievedSnippet) -> CitationRef {
        let note = notes.first(where: { $0.id == snippet.noteID }) ?? researchStore.load(id: snippet.noteID)
        let title = note?.displayTitle ?? snippet.book
        let label = CitationResolver.displayLabel(title: title)
        if let made = CitationExcerpt.make(from: snippet.text) {
            return CitationRef(noteID: snippet.noteID,
                               label: label,
                               excerpt: made.excerpt,
                               excerptHash: made.hash,
                               locator: snippet.locator)
        }
        return CitationRef(noteID: snippet.noteID, label: label)
    }
}
