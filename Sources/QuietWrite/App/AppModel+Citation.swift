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

/// 打开「添加出处」选择器时的上下文：要挂在末尾的选区，以及可优先展示的相关查询匹配。
struct CitationPickerRequest: Identifiable, Equatable {
    let id: String
    let selectionText: String
    let selectionLocation: Int
    let selectionLength: Int
    let sectionID: String?
    let hits: [RetrievedSnippet]
    /// true 表示在资料笔记里添加出处；sectionID 是资料 id。
    let isNote: Bool

    init(id: String = UUID().uuidString,
         selectionText: String,
         selectionLocation: Int,
         selectionLength: Int,
         sectionID: String?,
         hits: [RetrievedSnippet],
         isNote: Bool = false) {
        self.id = id
        self.selectionText = selectionText
        self.selectionLocation = selectionLocation
        self.selectionLength = selectionLength
        self.sectionID = sectionID
        self.hits = hits
        self.isNote = isNote
    }
}

/// 库级引用仓的读写、新式引用插入、选择器与跳转。
extension AppModel {
    // MARK: - Store

    func saveCitations() {
        guard currentWork != nil else { return }
        do {
            try CitationStore(layout: layout).save(citations)
        } catch {
            setStatus(LF("保存引用失败：%@", error.localizedDescription))
        }
    }

    func updateCitations(_ transform: (inout CitationWorkspace) -> Void) {
        var next = citations
        transform(&next)
        citations = next
        saveCitations()
    }

    func citationTitle(for noteID: String) -> String {
        if let note = notes.first(where: { $0.id == noteID }) ?? researchStore.load(id: noteID) {
            return note.displayTitle
        }
        return L("未命名资料")
    }

    // MARK: - Atoms & references

    /// 找到或创建原子；同一资料里同一摘录始终共用一条。
    @discardableResult
    func ensureAtom(noteID: String, excerpt: String, locator: CitationLocator? = nil, sectionID: String? = nil) -> CitationAtom? {
        let trimmed = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let made = CitationExcerpt.make(from: trimmed) else { return nil }
        if let existing = citations.atom(forNoteID: noteID, excerpt: made.excerpt) {
            return existing
        }
        let atom = CitationAtom(noteID: noteID,
                                excerpt: made.excerpt,
                                excerptHash: made.hash,
                                locator: locator,
                                sectionID: sectionID)
        updateCitations { $0.atoms.append(atom) }
        return atom
    }

    /// 给原子配一条引用；同一原子复用同一条引用，这样在正文里再次引用会沿用同一个编号。
    @discardableResult
    func ensureReference(atomID: String) -> CitationReference? {
        if let existing = citations.reference(forAtomID: atomID) { return existing }
        let reference = CitationReference(atomID: atomID)
        updateCitations { $0.references.append(reference) }
        return reference
    }

    /// 新式引用插入：在给定位置（通常是所选文字末尾）落下一个 `[n]` 标记并建立双向连接。
    /// 项目正文与资料笔记共用这套设计：在资料里插入时 owner 是资料 id，并在该资料内独立编号。
    @discardableResult
    func insertCitationReference(noteID: String, excerpt: String, locator: CitationLocator?, at location: Int? = nil, inNote: Bool? = nil) -> Bool {
        guard canEditWritingDocument else { return false }
        let useNote = inNote ?? isNoteWorkspace
        let controller = useNote ? noteEditor : editor
        guard controller.textView != nil else { return false }
        let trimmed = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let made = CitationExcerpt.make(from: trimmed) else {
            setStatus(L("这段文字太短，暂时不能作为出处。"))
            return false
        }
        let ownerID = useNote ? (noteDraft?.id ?? selectedNoteID) : currentWritingSectionID
        guard let atom = ensureAtom(noteID: noteID, excerpt: made.excerpt, locator: locator, sectionID: ownerID),
              let reference = ensureReference(atomID: atom.id) else { return false }
        let citation = CitationRef(noteID: noteID,
                                   label: "[0]",
                                   excerpt: made.excerpt,
                                   excerptHash: made.hash,
                                   locator: locator,
                                   refID: reference.id)
        if let location {
            controller.jump(toUTF16: location)
        }
        guard controller.insertCitation(citation) else { return false }
        setStatus(useNote ? L("已引用到资料。") : L("已引用到正文。"))
        return true
    }

    /// 同一原子是否已在正文里出现过（用于选择器里的「已引用」提示）。
    func isAtomReferenced(_ atomID: String) -> Bool {
        if let ref = citations.reference(forAtomID: atomID) { return isReferenceUsed(ref.id) }
        return false
    }

    func isReferenceUsed(_ refID: String) -> Bool {
        for doc in sectionDocs.values {
            for paragraph in doc.paragraphs {
                for run in paragraph.runs where run.attrs?.citation?.refID == refID { return true }
            }
        }
        for (_, doc) in citationNoteDocs() {
            for paragraph in doc.paragraphs {
                for run in paragraph.runs where run.attrs?.citation?.refID == refID { return true }
            }
        }
        return false
    }


    // MARK: - Save selected note text as candidate

    /// 在资料里选中一段原文后，把它留作候选（不直接插入正文，也不绑定章节）。
    /// 之后回到正文，在想要的位置放好光标，再从侧栏「引用 → 候选」里点「用于正文」插入「原句[n]」。
    func saveSelectedNoteTextAsCandidate() {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        guard isNoteWorkspace, let sourceNoteID = currentNoteIDForCitations else {
            setStatus(L("请先在资料里选中要引用的文字。"))
            return
        }
        let sel = noteEditor.selectedRange()
        let selected = noteEditor.text(in: sel)
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sel.length > 0, !trimmed.isEmpty, let made = CitationExcerpt.make(from: trimmed) else {
            setStatus(L("先在资料里选中要引用的文字，再留作候选。"))
            return
        }
        if let existing = citations.atom(forNoteID: sourceNoteID, excerpt: made.excerpt) {
            if candidateAtomsInWarehouse.contains(where: { $0.id == existing.id }) {
                setStatus(L("这条已经留作候选，可在侧栏「引用 → 候选」里使用。"))
            } else {
                setStatus(L("这条摘录已经被引用，可在侧栏「引用 → 已选用」里查看。"))
            }
            return
        }
        let locator = CitationLocator(charStart: sel.location, charEnd: sel.location + sel.length)
        _ = ensureAtom(noteID: sourceNoteID, excerpt: made.excerpt, locator: locator, sectionID: nil)
        setStatus(LF("已把「%@」的所选文字留作候选，可在侧栏「引用 → 最近候选」点「用于正文」插入到当前光标。", citationTitle(for: sourceNoteID)))
    }

    // MARK: - Picker

    /// 右键「添加出处…」或斜杠 `/引用`：打开统一选择器。项目正文与资料笔记都可以添加。
    func openCitationPicker() {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        let inNote = isNoteWorkspace
        if inNote {
            guard noteEditor.textView != nil, currentNoteIDForCitations != nil else {
                setStatus(L("请先打开一条资料，再添加出处。"))
                return
            }
        } else {
            guard workspace == .writing, hasActiveSession, editor.textView != nil else {
                setStatus(L("请先打开一节正文，再添加出处。"))
                return
            }
        }
        let controller = activeEditor
        let sel = controller.selectedRange()
        let selected = sel.length > 0 ? controller.text(in: sel) : controller.currentParagraphText
        let text = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        citationPickerRequest = CitationPickerRequest(selectionText: text,
                                                      selectionLocation: sel.location,
                                                      selectionLength: sel.length,
                                                      sectionID: inNote ? currentNoteIDForCitations : currentWritingSectionID,
                                                      hits: relatedResults,
                                                      isNote: inNote)
    }

    func dismissCitationPicker() {
        citationPickerRequest = nil
    }

    var candidateAtoms: [CitationAtom] {
        citations.atoms.sorted { $0.createdAt > $1.createdAt }
    }

    /// 最近用过的原子（按引用创建时间倒序去重）。
    var recentUsedAtoms: [CitationAtom] {
        var seen = Set<String>()
        var result: [CitationAtom] = []
        for reference in citations.references.sorted(by: { $0.createdAt > $1.createdAt }) {
            guard seen.insert(reference.atomID).inserted, let atom = citations.atom(id: reference.atomID) else { continue }
            result.append(atom)
            if result.count >= 8 { break }
        }
        return result
    }

    /// 选择器选中一条命中句：编号落在打开选择器时所选文字的末尾。
    func pickCitation(hit: RetrievedSnippet, request: CitationPickerRequest) {
        let excerpt = hit.hitSentence.isEmpty ? hit.text : hit.hitSentence
        pickCitation(noteID: hit.noteID, excerpt: excerpt, locator: hit.locator, request: request)
    }

    func pickCitation(atom: CitationAtom, request: CitationPickerRequest) {
        pickCitation(noteID: atom.noteID, excerpt: atom.excerpt, locator: atom.locator, request: request)
    }

    private func pickCitation(noteID: String, excerpt: String, locator: CitationLocator?, request: CitationPickerRequest) {
        citationPickerRequest = nil
        let controller = request.isNote ? noteEditor : editor
        let stillThere = request.isNote
            ? (isNoteWorkspace && noteEditor.textView != nil && currentNoteIDForCitations == request.sectionID)
            : (workspace == .writing && editor.textView != nil)
        guard stillThere else {
            // 选择器打开期间换了工作区：按当前光标插入到当前编辑器。
            _ = insertCitationReference(noteID: noteID, excerpt: excerpt, locator: locator)
            return
        }
        let length = (controller.textView?.string as NSString?)?.length ?? 0
        let end = min(max(0, request.selectionLocation + request.selectionLength), length)
        _ = insertCitationReference(noteID: noteID, excerpt: excerpt, locator: locator, at: end, inNote: request.isNote)
    }

    // MARK: - Numbered citation jump

    /// 点击正文里的 `[n]`：跳到资料里的命中句；来源缺失或改动时如实提示并保留快照。
    func openNumberedCitation(refID: String) {
        guard let reference = citations.reference(id: refID) else {
            setStatus(L("这条引用已不在引用仓里，正文编号仍保留。"))
            return
        }
        guard let atom = citations.atom(id: reference.atomID) else {
            setStatus(L("这条引用的来源片段已丢失，正文编号仍保留。"))
            return
        }
        let excerpt = atom.excerpt
        guard let note = notes.first(where: { $0.id == atom.noteID }) ?? researchStore.load(id: atom.noteID) else {
            setStatus(LF("来源已缺失，仍保留采用时的摘录：「%@」", excerpt))
            return
        }
        let plain = note.doc?.plainText ?? note.bodyText
        let located = CitationResolver.locate(excerpt: excerpt, in: plain) != nil
        openNote(id: atom.noteID)
        if located {
            let near = atom.locator?.charStart ?? 0
            DispatchQueue.main.async { [weak self] in
                self?.noteEditor.highlightPhrase(excerpt, nearUTF16: near, style: .citation)
            }
        } else {
            setStatus(LF("来源已改动，未找到原摘录：「%@」，已打开资料。", excerpt))
        }
    }
}
