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
import SwiftUI
import QuietWriteCore

/// 侧栏「引用」页的四个文件夹；点击后在主区域管理，侧栏本身不展开长列表。
enum CitationCategory: String, CaseIterable, Identifiable {
    case candidates
    case used
    case pending
    case rules

    var id: String { rawValue }

    var title: String {
        switch self {
        case .candidates: return L("候选")
        case .used: return L("已选用")
        case .pending: return L("待解决")
        case .rules: return L("规则")
        }
    }

    var symbol: String {
        switch self {
        case .candidates: return "bookmark"
        case .used: return "checkmark.circle"
        case .pending: return "exclamationmark.triangle"
        case .rules: return "list.bullet.rectangle"
        }
    }

    var blurb: String {
        switch self {
        case .candidates: return L("相关查询或资料选区留下的句子，还没插入正文")
        case .used: return L("项目正文与资料里已经带编号的引用，可双向跳转")
        case .pending: return L("待补出处，或来源已改动、缺失的引用")
        case .rules: return L("引用规则与写作约定")
        }
    }
}

/// 引用面板的范围筛选：当前小节/当前资料、大纲里选中的章卷（可多选）、项目正文、全部资料。
enum CitationScope: String, CaseIterable, Identifiable {
    case currentSection
    case selection
    case project
    case allNotes

    var id: String { rawValue }
}

struct CitationScopeChoice: Identifiable, Equatable {
    let scope: CitationScope
    let title: String
    var id: String { scope.rawValue }
}

struct CitationFolderCounts: Equatable {
    var candidates = 0
    var used = 0
    var pending = 0
    var rules = 0

    func count(for category: CitationCategory) -> Int {
        switch category {
        case .candidates: return candidates
        case .used: return used
        case .pending: return pending
        case .rules: return rules
        }
    }
}

/// 引用面板的派生、筛选与操作。
extension AppModel {
    // MARK: - Documents scan

    /// 项目正文小节与资料笔记里出现过的引用 id。
    func usedReferenceIDsInDocuments() -> Set<String> {
        var ids = Set<String>()
        for doc in sectionDocs.values {
            for paragraph in doc.paragraphs {
                for run in paragraph.runs {
                    if let refID = run.attrs?.citation?.refID, !refID.isEmpty {
                        ids.insert(refID)
                    }
                }
            }
        }
        for (_, doc) in citationNoteDocs() {
            for paragraph in doc.paragraphs {
                for run in paragraph.runs {
                    if let refID = run.attrs?.citation?.refID, !refID.isEmpty {
                        ids.insert(refID)
                    }
                }
            }
        }
        return ids
    }

    private func isAtomUsed(_ atomID: String, usedRefs: Set<String>) -> Bool {
        citations.references(forAtomID: atomID).contains { usedRefs.contains($0.id) }
    }

    var candidateAtomsInWarehouse: [CitationAtom] {
        let used = usedReferenceIDsInDocuments()
        return citations.atoms
            .filter { $0.sourceID == nil || $0.sourceID?.isEmpty == true }
            .filter { !isAtomUsed($0.id, usedRefs: used) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 侧栏与面板的文件夹计数：按当前生效范围统计（所选小节 / 所选章节 / 全项目）。
    var citationFolderCounts: CitationFolderCounts {
        citationFolderCounts(in: activeCitationScope)
    }

    func citationFolderCounts(in scope: CitationScope) -> CitationFolderCounts {
        var counts = CitationFolderCounts()
        counts.candidates = filteredCandidateAtoms(scope: scope, query: "").count
        counts.used = filteredUsedCitations(scope: scope, query: "").count
        counts.pending = filteredPendingItems(scope: scope, query: "").count
        // 规则是整库通用文本，不随章节范围缩减。
        counts.rules = citationRuleLineCount + support.conventions.count
        return counts
    }

    /// 规则文本里实际写了内容的行数（不含标题与空行）。
    var citationRuleLineCount: Int {
        citations.rulesText.split(whereSeparator: \.isNewline).filter { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("#")
        }.count
    }

    // MARK: - Panel open/close

    func openCitationPanel(_ category: CitationCategory) {
        guard currentProject != nil else {
            setStatus(L("请先打开一个写作项目。"))
            return
        }
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        saveEditorNow()
        if isNoteWorkspace { saveNoteEditorNow() }
        if sidebarTab != .support { selectSidebarTab(.support) }
        if citationPanelCategory == nil {
            if citationSuspendedCategory != nil {
                // 从定位/看原文回来：正文里已定位时更新离开位置，看原文时保留原正文位置。
                if workspace == .writing { citationPanelOrigin = captureWorkspacePosition() }
                citationSuspendedCategory = nil
            } else if citationPanelOrigin == nil {
                citationPanelOrigin = captureWorkspacePosition()
            }
        }
        withAnimation(.easeOut(duration: 0.16)) {
            citationPanelCategory = category
        }
    }

    func selectCitationPanelCategory(_ category: CitationCategory) {
        if citationPanelCategory == .rules, category != .rules { flushCitationRulesIfNeeded() }
        withAnimation(.easeOut(duration: 0.16)) {
            citationPanelCategory = category
        }
    }

    /// 暂时收起引用面板去正文定位或看原文：记住类别，不恢复原位置，顶部会出现「返回引用」。
    func suspendCitationPanelForNavigation() {
        guard let category = citationPanelCategory else { return }
        citationSuspendedCategory = category
        citationPanelCategory = nil
    }

    /// 从正文或原文点「返回引用」：回到离开时的类别，范围与搜索词也保留。
    func returnToCitationPanel() {
        guard let category = citationSuspendedCategory else { return }
        saveEditorNow()
        if workspace == .writing {
            citationPanelOrigin = captureWorkspacePosition()
        } else if workspace == .outline {
            citationPanelOrigin = nil
        }
        citationSuspendedCategory = nil
        if sidebarTab != .support { selectSidebarTab(.support, reseedCitationScope: false) }
        withAnimation(.easeOut(duration: 0.16)) {
            citationPanelCategory = category
        }
    }

    /// 关闭引用面板，回到原来的正文或资料。
    func closeCitationPanel() {
        guard citationPanelCategory != nil else { return }
        flushCitationRulesIfNeeded()
        citationPanelCategory = nil
        citationSuspendedCategory = nil
        if let origin = citationPanelOrigin {
            citationPanelOrigin = nil
            restoreWorkspacePosition(origin, forceReload: true) { [weak self] in
                self?.editor.makeFirstResponder()
            }
            return
        }
        // 没有记录到位置时的兜底：按当前工作区重新挂上编辑器。
        if case .note(let id) = workspace {
            presentNoteEditor(noteID: id)
        } else if workspace == .writing, hasActiveSession {
            openSession(sectionIDs: currentSessionIDs, selected: selectedNodeID)
            DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
        }
    }

    /// 重新把一条资料挂到资料编辑器（引用面板关闭时编辑器视图曾卸载）。
    func presentNoteEditor(noteID: String) {
        if isNoteGroupSession, noteSessionIDs.contains(noteID) {
            let ids = noteSessionIDs
            let title = noteSessionTitle
            let folder = noteSessionFolder
            noteSessionIDs = []
            presentResearchSession(ids: ids, title: title, folder: folder)
            return
        }
        guard let note = noteDraft ?? notes.first(where: { $0.id == noteID }) ?? researchStore.load(id: noteID) else { return }
        let doc = note.doc
            ?? researchStore.loadRichDoc(id: noteID, project: note.project, folder: note.folder)
            ?? RichDoc.fromPlainText(note.bodyText)
        let projectID = researchProjects.contains(where: { $0.id == note.project }) ? note.project : currentResearchID
        let assets = layout.researchAssetsDir(projectID)
        try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        noteEditor.assetsDir = assets
        noteEditor.present(merged: Scrivenings.merge([(note.id, doc)]),
                           sectionIDs: [note.id],
                           settings: settings,
                           theme: theme)
        noteSessionIDs = [note.id]
        noteSessionTitle = nil
        noteSessionFolder = nil
        noteSessionDocs = [note.id: doc]
        noteSessionBaseline = [note.id: doc]
        DispatchQueue.main.async { [weak self] in self?.noteEditor.makeFirstResponder() }
    }

    // MARK: - Scope

    /// 在资料区时，当前资料的 id；用于让「当前资料」范围只统计这一条资料里的引用。
    var currentNoteIDForCitations: String? {
        guard isNoteWorkspace else { return nil }
        return noteDraft?.id ?? selectedNoteID
    }

    func syncCitationScopeToSelection() {
        if isNoteWorkspace {
            citationPanelScope = currentNoteIDForCitations == nil ? .project : .currentSection
        } else if workspace == .writing, !currentSessionIDs.isEmpty {
            citationPanelScope = .currentSection
        } else if !citationSelectionSectionIDs().isEmpty {
            citationPanelScope = .selection
        } else {
            citationPanelScope = .project
        }
    }

    /// 当前生效的统计范围：选中的范围不存在时自动退回所选章节或全项目。
    var activeCitationScope: CitationScope {
        let choices = citationScopeChoices
        if choices.contains(where: { $0.scope == citationPanelScope }) { return citationPanelScope }
        if choices.contains(where: { $0.scope == .selection }) { return .selection }
        return choices.first?.scope ?? .project
    }

    func citationScopeTitle(_ scope: CitationScope) -> String {
        switch scope {
        case .currentSection:
            return isNoteWorkspace ? L("当前资料") : citationCurrentScopeTitle
        case .selection:
            return citationSelectionScopeTitle
        case .project:
            return L("全项目")
        case .allNotes:
            return L("全部资料")
        }
    }

    var citationScopeChoices: [CitationScopeChoice] {
        var choices: [CitationScopeChoice] = []
        if isNoteWorkspace {
            if currentNoteIDForCitations != nil {
                choices.append(CitationScopeChoice(scope: .currentSection, title: L("当前资料")))
                choices.append(CitationScopeChoice(scope: .allNotes, title: L("全部资料")))
            }
            choices.append(CitationScopeChoice(scope: .project, title: L("全项目")))
            return choices
        }
        let currentIDs = currentSectionScopeIDs()
        if !currentIDs.isEmpty {
            choices.append(CitationScopeChoice(scope: .currentSection, title: citationCurrentScopeTitle))
        }
        let selectedSections = citationSelectionSectionIDs()
        if !selectedSections.isEmpty, selectedSections != currentIDs {
            choices.append(CitationScopeChoice(scope: .selection, title: citationSelectionScopeTitle))
        }
        choices.append(CitationScopeChoice(scope: .project, title: L("全项目")))
        return choices
    }

    private var citationRootSelectionIDs: [String] {
        if isNoteWorkspace { return [] }
        if !selectedBinderNodes.isEmpty { return selectedBinderNodes }
        if let selected = selectedNodeID { return [selected] }
        return []
    }

    private var citationCurrentScopeTitle: String {
        let roots = citationRootSelectionIDs
        if roots.count == 1, let id = roots.first, let node = node(id: id), node.kind == .folder {
            return LF("所选章节（%d 节）", currentSectionScopeIDs().count)
        }
        if roots.count == 1, let id = roots.first, let node = node(id: id), node.kind == .section {
            return L("所选小节")
        }
        if roots.count > 1 {
            return LF("所选（%d 节）", currentSectionScopeIDs().count)
        }
        return currentSessionIDs.count > 1 ? LF("当前 %d 节", currentSessionIDs.count) : L("当前小节")
    }

    private var citationSelectionScopeTitle: String {
        let count = citationSelectionSectionIDs().count
        let roots = citationRootSelectionIDs
        if roots.count == 1, let id = roots.first, let node = node(id: id), node.kind == .folder {
            return LF("所选章节（%d 节）", count)
        }
        if roots.count == 1 {
            return L("所选小节")
        }
        return LF("所选（%d 节）", count)
    }

    private func currentSectionScopeIDs() -> Set<String> {
        if let noteID = currentNoteIDForCitations { return [noteID] }
        if !currentSessionIDs.isEmpty { return Set(currentSessionIDs) }
        if let sid = currentWritingSectionID { return [sid] }
        return []
    }

    private func citationSelectionSectionIDs() -> Set<String> {
        var ids: [String] = []
        for id in citationRootSelectionIDs {
            guard let node = node(id: id) else { continue }
            if node.kind == .section {
                ids.append(id)
            } else {
                ids += OutlineTree.sectionIDs(in: node.children)
            }
        }
        return Set(ids)
    }

    /// 返回 nil 表示不按小节 id 限制（全项目正文或全部资料由引用所属位置区分）。
    func citationScopeSectionIDs(_ scope: CitationScope) -> Set<String>? {
        switch scope {
        case .project, .allNotes:
            return nil
        case .currentSection:
            return currentSectionScopeIDs()
        case .selection:
            let ids = citationSelectionSectionIDs()
            if ids.isEmpty { return currentSectionScopeIDs() }
            return ids
        }
    }

    private func citationItemInScope(sectionID: String, isFromNote: Bool, scope: CitationScope) -> Bool {
        switch scope {
        case .project:
            return !isFromNote
        case .allNotes:
            return isFromNote
        case .currentSection, .selection:
            guard let scopeIDs = citationScopeSectionIDs(scope) else { return true }
            return scopeIDs.contains(sectionID)
        }
    }

    // MARK: - Filtered lists

    func filteredCandidateAtoms(scope: CitationScope, query: String) -> [CitationAtom] {
        let scopeIDs = citationScopeSectionIDs(scope)
        let noteIDs = Set(citationNoteDocs().map { $0.note.id })
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return candidateAtomsInWarehouse.filter { atom in
            let belongsToNote = atom.sectionID.map { noteIDs.contains($0) } ?? false
            switch scope {
            case .project:
                if belongsToNote { return false }
            case .allNotes:
                if !belongsToNote { return false }
            case .currentSection, .selection:
                if let scopeIDs {
                    if isNoteWorkspace {
                        // 资料选区留下的未归属候选（sectionID 为空）在所有资料范围都可见；
                        // 其它候选只在自己所属的资料里显示。
                        if let sid = atom.sectionID {
                            guard scopeIDs.contains(sid) else { return false }
                        }
                    } else if let sid = atom.sectionID {
                        // 资料选区留下的未归属候选（sectionID 为空）在所有正文范围都可见。
                        guard scopeIDs.contains(sid) else { return false }
                    }
                }
            }
            if needle.isEmpty { return true }
            return atom.excerpt.lowercased().contains(needle)
                || citationTitle(for: atom.noteID).lowercased().contains(needle)
        }
    }

    func filteredUsedCitations(scope: CitationScope, query: String) -> [SupportUsedCitation] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return supportUsedCitations.filter { item in
            guard citationItemInScope(sectionID: item.sectionID, isFromNote: item.isFromNote, scope: scope) else { return false }
            if needle.isEmpty { return true }
            return item.excerpt.lowercased().contains(needle)
                || item.label.lowercased().contains(needle)
                || item.sectionTitle.lowercased().contains(needle)
                || citationDisplayTitle(for: item.citation).lowercased().contains(needle)
        }
    }

    func filteredPendingItems(scope: CitationScope, query: String) -> [SupportPendingItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return supportPendingItems.filter { item in
            guard citationItemInScope(sectionID: item.sectionID, isFromNote: item.isFromNote, scope: scope) else { return false }
            if needle.isEmpty { return true }
            return item.excerpt.lowercased().contains(needle)
                || item.label.lowercased().contains(needle)
                || item.sectionTitle.lowercased().contains(needle)
                || citationDisplayTitle(for: item.citation).lowercased().contains(needle)
        }
    }

    /// 已选用条目在所在文本里的显示编号：新式引用按所在小节/资料的阅读顺序派生，旧式引用沿用标签。
    func citationDisplayLabel(for item: SupportUsedCitation) -> String {
        guard item.citation.isNumbered else { return item.label }
        if item.isFromNote {
            if let doc = citationNoteDocs().first(where: { $0.note.id == item.sectionID })?.doc {
                let numbering = CitationProjection.numbering(in: Scrivenings.merge([(item.sectionID, doc)]))
                return CitationProjection.markerLabel(for: item.citation, numbering: numbering)
            }
            return item.label
        }
        if let doc = sectionDocs[item.sectionID] {
            let numbering = CitationProjection.numbering(in: Scrivenings.merge([(item.sectionID, doc)]))
            return CitationProjection.markerLabel(for: item.citation, numbering: numbering)
        }
        return item.label
    }

    // MARK: - Actions

    func toggleCitationSidebar() {
        var s = settings
        s.enableCitation.toggle()
        applySettings(s)
        if !s.enableCitation {
            setStatus(L("引用已关闭：侧栏「引用」页签与新增引用入口已隐藏，已有编号仍可点击核对。"))
        }
    }

    /// 候选「用于正文」：回到正文（优先引用面板打开前的光标位置）并插入「原句[n]」。
    func useCandidateAtom(_ atom: CitationAtom) {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        if citationPanelCategory != nil {
            flushCitationRulesIfNeeded()
            let origin = citationPanelOrigin
            citationPanelCategory = nil
            citationSuspendedCategory = nil
            citationPanelOrigin = nil
            if let origin {
                restoreWorkspacePosition(origin, forceReload: true) { [weak self] in
                    self?.insertCandidateAtomAsQuote(atom)
                }
                return
            }
        }
        // 候选是在某条资料里留作候选的：回到那条资料插入；否则回到项目正文。
        if let noteID = atom.sectionID, notes.contains(where: { $0.id == noteID }) || noteDraft?.id == noteID {
            if !(isNoteWorkspace && selectedNoteID == noteID) {
                openNote(id: noteID)
            }
            DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom) }
            return
        }
        let preferred = atom.sectionID.flatMap { node(id: $0)?.kind == .section ? $0 : nil }
        if workspace == .writing, hasActiveSession, preferred == nil || currentSessionIDs.contains(preferred ?? "") {
            DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom) }
        } else if let preferred, node(id: preferred) != nil {
            selectSection(preferred)
            DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom) }
        } else if !hasActiveSession, let first = OutlineTree.sectionIDs(in: outline).first {
            selectSection(first)
            DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom) }
        } else {
            DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom) }
        }
    }

    /// 直接在当前正文或资料的光标 / 选区末尾插入候选「原句[n]」，不切换小节、不离开当前文本。
    /// 用于侧栏「最近候选」的「用于正文」：换到目标文本、放好光标后一键插入刚留的候选。
    @discardableResult
    func insertCandidateAtCurrentPosition(_ atom: CitationAtom) -> Bool {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return false
        }
        if citationPanelCategory != nil {
            useCandidateAtom(atom)
            return true
        }
        guard canEditWritingDocument, activeEditor.textView != nil else {
            setStatus(L("请先在正文或资料里放好光标，再插入候选。"))
            return false
        }
        insertCandidateAtomAsQuote(atom)
        return true
    }

    private func insertCandidateAtomAsQuote(_ atom: CitationAtom, attempt: Int = 0) {
        let controller = activeEditor
        guard controller.textView != nil else {
            if attempt < 8 {
                DispatchQueue.main.async { [weak self] in self?.insertCandidateAtomAsQuote(atom, attempt: attempt + 1) }
            } else {
                setStatus(L("请先回到正文或资料，再使用候选。"))
            }
            return
        }
        guard let reference = ensureReference(atomID: atom.id) else {
            setStatus(L("插入候选失败：无法建立引用。"))
            return
        }
        let citation = CitationRef(noteID: atom.noteID,
                                   label: "[0]",
                                   excerpt: atom.excerpt,
                                   excerptHash: atom.excerptHash,
                                   locator: atom.locator,
                                   refID: reference.id)
        let sel = controller.selectedRange()
        let at = sel.length > 0 ? sel.location + sel.length : sel.location
        controller.jump(toUTF16: at)
        if controller.insertQuote(atom.excerpt, citation: citation) {
            setStatus(isNoteWorkspace ? L("已把候选作为引文插入资料。") : L("已把候选作为引文插入正文。"))
        } else {
            setStatus(L("插入候选失败。"))
        }
    }

    func removeCandidateAtom(_ atom: CitationAtom) {
        let used = usedReferenceIDsInDocuments()
        guard !isAtomUsed(atom.id, usedRefs: used) else {
            setStatus(L("这条已经引用到正文，不能从候选里移除；可在「已选用」里处理。"))
            return
        }
        updateCitations { workspace in
            let refIDs = Set(workspace.references.filter { $0.atomID == atom.id }.map(\.id))
            workspace.references.removeAll { refIDs.contains($0.id) }
            workspace.atoms.removeAll { $0.id == atom.id }
        }
        setStatus(L("已从候选移除。"))
    }

    /// 已选用「定位到正文 / 资料」：跳到编号所在位置并回到编辑器。
    func locateUsedCitation(_ item: SupportUsedCitation) {
        if citationPanelCategory != nil { suspendCitationPanelForNavigation() }
        DispatchQueue.main.async { [weak self] in
            self?.jumpToCitationLocation(sectionID: item.sectionID,
                                         utf16Location: item.utf16Location,
                                         isFromNote: item.isFromNote)
        }
    }

    /// 已选用「看原文」：新式引用跳到命中句，旧式引用沿用原来的摘录定位。
    func openUsedCitationSource(_ item: SupportUsedCitation) {
        if citationPanelCategory != nil { suspendCitationPanelForNavigation() }
        if let refID = item.citation.refID, !refID.isEmpty {
            openNumberedCitation(refID: refID)
        } else {
            openCitation(item.citation)
        }
    }

    /// 待解决「定位到正文 / 资料」：跳到该引用所在位置并返回编辑器。
    func locatePendingCitation(_ item: SupportPendingItem) {
        if citationPanelCategory != nil { suspendCitationPanelForNavigation() }
        DispatchQueue.main.async { [weak self] in
            self?.jumpToCitationLocation(sectionID: item.sectionID,
                                         utf16Location: item.utf16Location,
                                         isFromNote: item.isFromNote)
        }
    }

    /// 待解决「补上出处」：跳到待补位置并打开选择器。
    func resolvePendingItem(_ item: SupportPendingItem) {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        if citationPanelCategory != nil { suspendCitationPanelForNavigation() }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.jumpToCitationLocation(sectionID: item.sectionID,
                                        utf16Location: item.utf16Location,
                                        isFromNote: item.isFromNote)
            DispatchQueue.main.async {
                self.openCitationPicker()
            }
        }
    }

    // MARK: - Rules

    /// 规则文本整库通用：内存里即时生效（AI 请求马上能读到），磁盘防抖写入。
    func updateCitationRulesText(_ text: String) {
        guard citations.rulesText != text else { return }
        citations.rulesText = text
        if !citations.rules.isEmpty { citations.rules = [] }
        citationRulesSaveTask?.cancel()
        citationRulesSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            self?.saveCitations()
        }
    }

    func flushCitationRulesIfNeeded() {
        guard citationRulesSaveTask != nil else { return }
        citationRulesSaveTask?.cancel()
        citationRulesSaveTask = nil
        saveCitations()
    }

    /// 把预设文本插入规则：空文本时整段填入，否则空一行后追加；之后当作普通文本自由修改。
    func insertRulePreset(_ preset: RulePreset) {
        let addition = preset.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addition.isEmpty else { return }
        let current = citations.rulesText.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = current.isEmpty ? addition + "\n" : current + "\n\n" + addition + "\n"
        updateCitationRulesText(next)
    }
}
