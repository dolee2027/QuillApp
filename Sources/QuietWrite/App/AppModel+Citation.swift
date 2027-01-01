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

    /// 点击正文里的 `[n]`：跳到资料里的命中句；手边文献直引则打开出处卡片；来源缺失或改动时如实提示并保留快照。
    func openNumberedCitation(refID: String) {
        guard let reference = citations.reference(id: refID) else {
            setStatus(L("这条引用已不在引用仓里，正文编号仍保留。"))
            return
        }
        guard let atom = citations.atom(id: reference.atomID) else {
            setStatus(L("这条引用的来源片段已丢失，正文编号仍保留。"))
            return
        }
        if let sourceID = atom.sourceID, !sourceID.isEmpty, atom.noteID.isEmpty {
            externalCitationDetail = ExternalCitationDetail(
                atomID: atom.id,
                sourceID: sourceID,
                excerpt: atom.excerpt,
                page: atom.locator?.page ?? ""
            )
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

    // MARK: - 手边文献直引（不依赖资料笔记）

    /// 点击手边文献 `[n]` 时展示的出处卡片。
    struct ExternalCitationDetail: Identifiable, Equatable {
        let atomID: String
        let sourceID: String
        let excerpt: String
        let page: String
        var id: String { atomID }
    }

    func openExternalCitationSheet() {
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        guard canEditWritingDocument else {
            setStatus(L("请先打开一节正文或一条资料，再添加出处。"))
            return
        }
        externalCitationSheetVisible = true
    }

    func dismissExternalCitationSheet() {
        externalCitationSheetVisible = false
    }

    /// 按来源作品 id 显示书名（手边文献直引用）。
    func externalCitationSourceTitle(_ sourceID: String) -> String {
        citations.sources.first(where: { $0.id == sourceID })?.title ?? ""
    }

    /// 面板与列表里显示一条引用的来源名；手边文献直接显示书名与页码。
    func citationDisplayTitle(for citation: CitationRef) -> String {
        if let sourceID = citation.sourceID, !sourceID.isEmpty {
            let title = externalCitationSourceTitle(sourceID)
            let page = citation.locator?.page ?? ""
            let base = title.isEmpty ? L("手边文献") : "《\(title)》"
            return page.isEmpty ? base : "\(base) · \(LF("第 %@ 页", page))"
        }
        return citationTitle(for: citation.noteID)
    }

    /// 面板里按原子显示来源名；手边文献直引显示书名与页码。
    func citationDisplayTitle(for atom: CitationAtom) -> String {
        if let sourceID = atom.sourceID, !sourceID.isEmpty, atom.noteID.isEmpty {
            let title = externalCitationSourceTitle(sourceID)
            let page = atom.locator?.page ?? ""
            let base = title.isEmpty ? L("手边文献") : "《\(title)》"
            return page.isEmpty ? base : "\(base) · \(LF("第 %@ 页", page))"
        }
        return citationTitle(for: atom.noteID)
    }

    /// 一步录入手边文献：保存来源作品与摘录到工程引用仓，在当前光标/选区末尾落 `[n]`。
    /// 不建资料笔记也能长期保存；正文富文本只带 `refID` + `sourceID`，随文字移动、复制、粘贴都不会丢。
    @discardableResult
    func confirmExternalCitation(
        excerpt: String,
        page: String,
        title: String,
        authors: [String],
        publisher: String,
        year: String,
        isbn: String,
        doi: String,
        kind: SourceWork.Kind,
        alsoSaveAsNote: Bool
    ) -> Bool {
        guard canEditWritingDocument else {
            setStatus(L("请先打开一节正文或一条资料，再添加出处。"))
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            setStatus(L("请至少填写书名或题名。"))
            return false
        }
        let cleanExcerpt = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPage = page.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = CitationExcerpt.make(from: cleanExcerpt)
        let locator = cleanPage.isEmpty ? nil : CitationLocator(page: cleanPage)

        let source = findOrMergeSource(
            title: cleanTitle,
            authors: authors,
            publisher: publisher,
            year: year,
            isbn: isbn,
            doi: doi,
            kind: kind
        )
        let hash = made?.hash ?? CitationExcerpt.hash("")
        let atom: CitationAtom
        if let existing = citations.atoms.first(where: {
            $0.sourceID == source.id && $0.noteID.isEmpty && $0.excerptHash == hash && $0.locator?.page == cleanPage
        }) {
            atom = existing
        } else {
            atom = CitationAtom(noteID: "",
                                excerpt: made?.excerpt ?? "",
                                excerptHash: hash,
                                locator: locator,
                                sourceID: source.id)
            updateCitations { $0.atoms.append(atom) }
        }
        guard let reference = ensureReference(atomID: atom.id) else { return false }
        let citation = CitationRef(noteID: "",
                                   label: "[0]",
                                   excerpt: made?.excerpt,
                                   excerptHash: made?.hash,
                                   locator: locator,
                                   refID: reference.id,
                                   sourceID: source.id)
        let controller = activeEditor
        guard let tv = controller.textView else { return false }
        let length = tv.string.utf16.count
        let end = min(max(0, tv.selectedRange().location + tv.selectedRange().length), length)
        controller.jump(toUTF16: end)
        guard controller.insertCitation(citation) else { return false }
        if let merged = controller.currentMerged() {
            controller.applyCitationNumbers(CitationProjection.numbering(in: merged))
        }
        externalCitationSheetVisible = false
        if alsoSaveAsNote, let made {
            _ = saveExternalCitationAsNote(sourceID: source.id, excerpt: made.excerpt)
            setStatus(LF("已引用《%@》，并把摘录存进资料库。", cleanTitle))
        } else {
            setStatus(LF("已引用《%@》，出处保存在工程引用仓里。", cleanTitle))
        }
        return true
    }

    /// 按 ISBN / DOI /「书名 + 第一作者」查重，避免同一本书在资料引用与手边文献里分裂成两条。
    private func findOrMergeSource(
        title: String,
        authors: [String],
        publisher: String,
        year: String,
        isbn: String,
        doi: String,
        kind: SourceWork.Kind
    ) -> SourceWork {
        let keyTitle = CitationExcerpt.normalize(title).lowercased()
        let firstAuthor = authors.first ?? ""
        var mergedID: String? = nil
        if let existing = citations.sources.first(where: { s in
            if !isbn.isEmpty, !s.isbn.isEmpty, s.isbn == isbn { return true }
            if !doi.isEmpty, !s.doi.isEmpty, s.doi.lowercased() == doi.lowercased() { return true }
            if !keyTitle.isEmpty, !s.title.isEmpty,
               CitationExcerpt.normalize(s.title).lowercased() == keyTitle,
               (s.authors.first ?? "") == firstAuthor { return true }
            return false
        }) {
            mergedID = existing.id
            var updated = existing
            if updated.title.isEmpty { updated.title = title }
            if updated.authors.isEmpty { updated.authors = authors }
            if updated.publisher.isEmpty { updated.publisher = publisher }
            if updated.year.isEmpty { updated.year = year }
            if updated.isbn.isEmpty { updated.isbn = isbn }
            if updated.doi.isEmpty { updated.doi = doi }
            updated.confirmed = true
            updateCitations { ws in
                if let idx = ws.sources.firstIndex(where: { $0.id == existing.id }) {
                    ws.sources[idx] = updated
                }
            }
            return updated
        }
        let work = SourceWork(id: IDGen.new("src"),
                              noteIDs: [],
                              title: title,
                              authors: authors,
                              publisher: publisher,
                              year: year,
                              isbn: isbn,
                              doi: doi,
                              kind: kind,
                              confirmed: true,
                              clues: [title])
        updateCitations { $0.sources.append(work) }
        return work
    }

    /// 补录或修正手边文献的书目信息；只改引用仓，正文编号不受影响。
    func updateExternalCitationSource(
        id: String,
        title: String,
        authors: [String],
        publisher: String,
        year: String,
        isbn: String,
        doi: String
    ) {
        updateCitations { ws in
            guard let idx = ws.sources.firstIndex(where: { $0.id == id }) else { return }
            ws.sources[idx].title = title
            ws.sources[idx].authors = authors
            ws.sources[idx].publisher = publisher
            ws.sources[idx].year = year
            ws.sources[idx].isbn = isbn
            ws.sources[idx].doi = doi
            ws.sources[idx].confirmed = true
        }
    }

    /// 把手边文献的摘录另存为资料笔记（可选）；正文里的 `[n]` 与编号不受影响。
    @discardableResult
    func saveExternalCitationAsNote(sourceID: String, excerpt: String) -> String? {
        guard let source = citations.sources.first(where: { $0.id == sourceID }) else { return nil }
        let clean = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, currentWork != nil else { return nil }
        flushNoteDraftIfNeeded()
        if currentResearchID.isEmpty || !researchProjects.contains(where: { $0.id == currentResearchID }) {
            currentResearchID = researchProjects.first?.id ?? ""
        }
        guard !currentResearchID.isEmpty else {
            setStatus(L("请先打开或新建一个工程"))
            return nil
        }
        let doc = RichDoc.fromPlainText(clean)
        var note = Note(project: currentResearchID, folder: L("读书笔记"), doc: doc)
        note.title = source.title
        do {
            _ = try researchStore.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
            let saved = try researchStore.save(note)
            notes.insert(saved, at: 0)
            updateCitations { ws in
                if let idx = ws.sources.firstIndex(where: { $0.id == sourceID }) {
                    if !ws.sources[idx].noteIDs.contains(saved.id) {
                        ws.sources[idx].noteIDs.append(saved.id)
                    }
                }
            }
            return saved.id
        } catch {
            setStatus(LF("存为资料笔记失败：%@", error.localizedDescription))
            return nil
        }
    }
}
