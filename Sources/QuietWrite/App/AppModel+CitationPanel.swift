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
        case .candidates: return L("相关查询里留作候选的句子，还没引用到正文")
        case .used: return L("正文里已经带编号的引用，可双向跳转")
        case .pending: return L("待补出处，或来源已改动、缺失的引用")
        case .rules: return L("引用规则与写作约定")
        }
    }
}

/// 引用面板的范围筛选：当前小节、大纲里选中的章卷（可多选）、全项目。
enum CitationScope: String, CaseIterable, Identifiable {
    case currentSection
    case selection
    case project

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

    /// 当前正文（已保存的小节文档）里出现过的引用 id。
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
        return ids
    }

    private func isAtomUsed(_ atomID: String, usedRefs: Set<String>) -> Bool {
        citations.references(forAtomID: atomID).contains { usedRefs.contains($0.id) }
    }

    var candidateAtomsInWarehouse: [CitationAtom] {
        let used = usedReferenceIDsInDocuments()
        return citations.atoms
            .filter { !isAtomUsed($0.id, usedRefs: used) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var citationFolderCounts: CitationFolderCounts {
        let used = usedReferenceIDsInDocuments()
        var counts = CitationFolderCounts()
        counts.candidates = citations.atoms.filter { !isAtomUsed($0.id, usedRefs: used) }.count
        counts.used = supportUsedCitations.count
        counts.pending = supportPendingItems.count
        counts.rules = citations.rules.count + support.conventions.count
        return counts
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
        if sidebarTab != .support { selectSidebarTab(.support) }
        withAnimation(.easeOut(duration: 0.16)) {
            citationPanelCategory = category
        }
    }

    func selectCitationPanelCategory(_ category: CitationCategory) {
        withAnimation(.easeOut(duration: 0.16)) {
            citationPanelCategory = category
        }
    }

    /// 关闭引用面板，回到原来的正文或资料。
    func closeCitationPanel() {
        guard citationPanelCategory != nil else { return }
        citationPanelCategory = nil
        if case .note(let id) = workspace {
            if let note = noteDraft ?? notes.first(where: { $0.id == id }) ?? researchStore.load(id: id) {
                let doc = note.doc
                    ?? researchStore.loadRichDoc(id: id, project: note.project, folder: note.folder)
                    ?? RichDoc.fromPlainText(note.bodyText)
                let projectID = researchProjects.contains(where: { $0.id == note.project }) ? note.project : currentResearchID
                let assets = layout.researchAssetsDir(projectID)
                try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
                noteEditor.assetsDir = assets
                noteEditor.present(merged: Scrivenings.merge([(note.id, doc)]),
                                   sectionIDs: [note.id],
                                   settings: settings,
                                   theme: theme)
                DispatchQueue.main.async { [weak self] in self?.noteEditor.makeFirstResponder() }
            }
        } else if workspace == .writing, hasActiveSession {
            openSession(sectionIDs: currentSessionIDs, selected: selectedNodeID)
            DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
        }
    }

    // MARK: - Scope

    var citationScopeChoices: [CitationScopeChoice] {
        var choices: [CitationScopeChoice] = []
        let currentCount = currentSessionIDs.count
        choices.append(CitationScopeChoice(scope: .currentSection, title: currentCount > 1 ? LF("当前 %d 节", currentCount) : L("当前小节")))
        let selectedSections = citationSelectionSectionIDs()
        if !selectedSections.isEmpty, selectedSections != Set(currentSessionIDs) {
            choices.append(CitationScopeChoice(scope: .selection, title: LF("所选（%d 节）", selectedSections.count)))
        }
        choices.append(CitationScopeChoice(scope: .project, title: L("全项目")))
        return choices
    }

    private func citationSelectionSectionIDs() -> Set<String> {
        var ids: [String] = []
        for id in selectedBinderNodes {
            guard let node = node(id: id) else { continue }
            if node.kind == .section {
                ids.append(id)
            } else {
                ids += OutlineTree.sectionIDs(in: node.children)
            }
        }
        return Set(ids)
    }

    /// 返回 nil 表示全项目。空集合表示当前范围没有小节。
    func citationScopeSectionIDs(_ scope: CitationScope) -> Set<String>? {
        switch scope {
        case .project:
            return nil
        case .currentSection:
            if !currentSessionIDs.isEmpty { return Set(currentSessionIDs) }
            if let sid = currentWritingSectionID { return [sid] }
            return []
        case .selection:
            let ids = citationSelectionSectionIDs()
            if ids.isEmpty { return citationScopeSectionIDs(.currentSection) }
            return ids
        }
    }

    // MARK: - Filtered lists

    func filteredCandidateAtoms(scope: CitationScope, query: String) -> [CitationAtom] {
        let scopeIDs = citationScopeSectionIDs(scope)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return candidateAtomsInWarehouse.filter { atom in
            if let scopeIDs {
                guard let sid = atom.sectionID, scopeIDs.contains(sid) else { return false }
            }
            if needle.isEmpty { return true }
            return atom.excerpt.lowercased().contains(needle)
                || citationTitle(for: atom.noteID).lowercased().contains(needle)
        }
    }

    func filteredUsedCitations(scope: CitationScope, query: String) -> [SupportUsedCitation] {
        let scopeIDs = citationScopeSectionIDs(scope)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return supportUsedCitations.filter { item in
            if let scopeIDs, !scopeIDs.contains(item.sectionID) { return false }
            if needle.isEmpty { return true }
            return item.excerpt.lowercased().contains(needle)
                || item.label.lowercased().contains(needle)
                || item.sectionTitle.lowercased().contains(needle)
                || supportNoteTitle(for: item.citation.noteID).lowercased().contains(needle)
        }
    }

    func filteredPendingItems(scope: CitationScope, query: String) -> [SupportPendingItem] {
        let scopeIDs = citationScopeSectionIDs(scope)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return supportPendingItems.filter { item in
            if let scopeIDs, !scopeIDs.contains(item.sectionID) { return false }
            if needle.isEmpty { return true }
            return item.excerpt.lowercased().contains(needle)
                || item.label.lowercased().contains(needle)
                || item.sectionTitle.lowercased().contains(needle)
                || supportNoteTitle(for: item.citation.noteID).lowercased().contains(needle)
        }
    }

    /// 已选用条目在正文里的显示编号：新式引用按所在小节的阅读顺序派生，旧式引用沿用标签。
    func citationDisplayLabel(for item: SupportUsedCitation) -> String {
        guard item.citation.isNumbered else { return item.label }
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

    /// 候选「用于正文」：回到它所属的小节，在当前选区末尾（或光标处）落下编号。
    func useCandidateAtom(_ atom: CitationAtom) {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        let panelOpen = citationPanelCategory != nil
        if panelOpen { closeCitationPanel() }
        let preferred = atom.sectionID.flatMap { node(id: $0)?.kind == .section ? $0 : nil }
        let target: String?
        if workspace == .writing, hasActiveSession, preferred == nil || currentSessionIDs.contains(preferred ?? "") {
            target = nil
        } else {
            target = preferred ?? OutlineTree.sectionIDs(in: outline).first
        }
        if let target {
            selectSection(target)
            DispatchQueue.main.async { [weak self] in self?.insertAtomAtCaret(atom) }
        } else {
            DispatchQueue.main.async { [weak self] in self?.insertAtomAtCaret(atom) }
        }
    }

    private func insertAtomAtCaret(_ atom: CitationAtom) {
        let sel = editor.selectedRange()
        let at = sel.length > 0 ? sel.location + sel.length : nil
        _ = insertCitationReference(noteID: atom.noteID, excerpt: atom.excerpt, locator: atom.locator, at: at)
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

    /// 已选用「定位到正文」：跳到编号所在位置并回到编辑器。
    func locateUsedCitation(_ item: SupportUsedCitation) {
        if citationPanelCategory != nil { closeCitationPanel() }
        DispatchQueue.main.async { [weak self] in
            self?.jumpToSupportLocation(sectionID: item.sectionID, utf16Location: item.utf16Location)
        }
    }

    /// 已选用「看原文」：新式引用跳到命中句，旧式引用沿用原来的摘录定位。
    func openUsedCitationSource(_ item: SupportUsedCitation) {
        if let refID = item.citation.refID, !refID.isEmpty {
            openNumberedCitation(refID: refID)
        } else {
            openCitation(item.citation)
        }
    }

    /// 待解决「定位到正文」：跳到该引用所在位置并返回编辑器。
    func locatePendingCitation(_ item: SupportPendingItem) {
        if citationPanelCategory != nil { closeCitationPanel() }
        DispatchQueue.main.async { [weak self] in
            self?.jumpToSupportLocation(sectionID: item.sectionID, utf16Location: item.utf16Location)
        }
    }

    /// 待解决「补上出处」：跳到待补位置并打开选择器。
    func resolvePendingItem(_ item: SupportPendingItem) {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        if citationPanelCategory != nil { closeCitationPanel() }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.jumpToSupportLocation(sectionID: item.sectionID, utf16Location: item.utf16Location)
            DispatchQueue.main.async {
                self.openCitationPicker()
            }
        }
    }

    // MARK: - Rules

    @discardableResult
    func addCitationRule(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        updateCitations { $0.rules.append(CitationRule(text: trimmed)) }
        return true
    }

    func deleteCitationRule(id: String) {
        updateCitations { $0.rules.removeAll { $0.id == id } }
    }

    func toggleCitationRule(id: String) {
        updateCitations { workspace in
            guard let index = workspace.rules.firstIndex(where: { $0.id == id }) else { return }
            workspace.rules[index].isEnabled.toggle()
        }
    }
}
