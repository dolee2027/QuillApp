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

/// 点「看原文」临时离开正文前的位置：小节或资料、选区与滚动。
struct RelatedReturnContext: Equatable {
    let wasNoteWorkspace: Bool
    let sectionID: String?
    let noteID: String?
    let selection: NSRange
    let scroll: CGPoint
}

/// 相关查询：以当前选区（或段落）为查询，在资料库里做原子级检索。
/// 结果在 AI 栏展示；点「看原文」临时打开资料并高亮命中句，不改正文，可一键返回。
extension AppModel {
    var hasRelatedQuery: Bool {
        relatedQueryLoading || !relatedQueryText.isEmpty || !relatedResults.isEmpty || relatedNotice != nil
    }

    func askRelatedQueryFromSelection() {
        guard activeEditor.textView != nil else {
            setStatus(L("请先打开一节正文或一条资料。"))
            return
        }
        let sel = activeEditor.selectedRange()
        let raw: String
        if sel.length > 0 {
            raw = activeEditor.text(in: sel)
        } else {
            raw = activeEditor.currentParagraphText
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            setStatus(L("选中一段文字，或把光标放在有文字的段落里，再做相关查询。"))
            return
        }
        runRelatedQuery(text)
    }

    func runRelatedQuery(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        relatedTask?.cancel()
        revealAIPanel()
        relatedQueryText = trimmed
        relatedNotice = nil
        relatedQueryLoading = true
        relatedResults = []
        let usage = citationUsageCounts()
        relatedTask = Task { [weak self] in
            guard let self else { return }
            let results = await self.searchMaterials(for: trimmed, limit: 8, usageByNote: usage)
            if Task.isCancelled { return }
            self.relatedQueryLoading = false
            self.relatedResults = results
            if results.isEmpty {
                let hasIndex = (self.indexStats?.chunkCount ?? 0) > 0
                self.relatedNotice = hasIndex
                    ? L("资料里暂时没有找到与这段话相关的内容。")
                    : L("资料库还没有建立检索索引。请先到设置里建立索引，再来查询。")
            }
        }
    }

    func clearRelatedQuery() {
        relatedTask?.cancel()
        relatedQueryText = ""
        relatedResults = []
        relatedQueryLoading = false
        relatedNotice = nil
    }

    // MARK: - Source viewing

    /// 临时打开资料原文并高亮命中句，记住离开正文前的小节、选区与滚动位置。
    func openHitSource(_ hit: RetrievedSnippet) {
        let viewingSameNote = isNoteWorkspace && selectedNoteID == hit.noteID
        if relatedReturnContext == nil {
            if isNoteWorkspace {
                relatedReturnContext = RelatedReturnContext(wasNoteWorkspace: true,
                                                            sectionID: nil,
                                                            noteID: selectedNoteID,
                                                            selection: noteEditor.selectedRange(),
                                                            scroll: noteEditor.scrollOffset())
            } else if workspace == .writing {
                relatedReturnContext = RelatedReturnContext(wasNoteWorkspace: false,
                                                            sectionID: currentWritingSectionID,
                                                            noteID: nil,
                                                            selection: editor.selectedRange(),
                                                            scroll: editor.scrollOffset())
            }
        }
        if viewingSameNote {
            noteEditor.highlightPhrase(hit.hitSentence, nearUTF16: hit.charStart)
            return
        }
        openNote(id: hit.noteID, related: true)
        noteEditor.highlightPhrase(hit.hitSentence, nearUTF16: hit.charStart)
    }

    /// 返回出发时的位置（小节、选区、滚动）；完成回调在位置恢复后执行。
    func returnFromRelatedSource(completion: (() -> Void)? = nil) {
        guard let ctx = relatedReturnContext else {
            returnToWriting()
            completion?()
            return
        }
        relatedReturnContext = nil
        noteEditor.clearPhraseHighlight()
        editor.clearPhraseHighlight()
        if ctx.wasNoteWorkspace, let noteID = ctx.noteID {
            if isNoteWorkspace, selectedNoteID == noteID {
                noteEditor.restore(selection: ctx.selection, scroll: ctx.scroll)
                completion?()
            } else {
                openNote(id: noteID)
                DispatchQueue.main.async { [weak self] in
                    self?.noteEditor.restore(selection: ctx.selection, scroll: ctx.scroll)
                    completion?()
                }
            }
            return
        }
        if let sid = ctx.sectionID, node(id: sid) != nil {
            selectSection(sid)
            DispatchQueue.main.async { [weak self] in
                self?.editor.restore(selection: ctx.selection, scroll: ctx.scroll)
                completion?()
            }
        } else {
            returnToWriting()
            DispatchQueue.main.async { completion?() }
        }
    }

    // MARK: - Actions on a hit

    /// 把命中句留作候选（P2 起迁入库级引用仓；此处先沿用写作支撑的候选列表）。
    func saveRelatedCandidate(_ hit: RetrievedSnippet) {
        let excerpt = hit.hitSentence.isEmpty ? hit.text : hit.hitSentence
        let trimmed = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sectionID = currentWritingSectionID ?? ""
        let hash = CitationExcerpt.hash(trimmed)
        let exists = support.candidates.contains {
            $0.noteID == hit.noteID && $0.excerptHash == hash && $0.sectionID == sectionID
        }
        if exists {
            setStatus(L("这条已经留作候选。"))
            return
        }
        updateSupport { file in
            file.candidates.append(SupportCandidate(noteID: hit.noteID,
                                                    excerpt: trimmed,
                                                    excerptHash: hash,
                                                    locator: hit.locator,
                                                    sectionID: sectionID))
        }
        setStatus(L("已留作候选。"))
    }

    /// 把命中句引用到正文：编号落在所选文字末尾，不吞掉选区。
    func citeRelatedHit(_ hit: RetrievedSnippet) {
        let excerpt = hit.hitSentence.isEmpty ? hit.text : hit.hitSentence
        let insert: () -> Void = { [weak self] in
            guard let self else { return }
            guard self.canEditWritingDocument else {
                self.setStatus(L("请先回到正文再引用。"))
                return
            }
            let editor = self.editor
            let sel = editor.selectedRange()
            if sel.length > 0 {
                editor.jump(toUTF16: sel.location + sel.length, length: 0)
            }
            if let note = self.notes.first(where: { $0.id == hit.noteID }) ?? self.researchStore.load(id: hit.noteID) {
                if editor.insertCitation(note, excerpt: excerpt, locator: hit.locator) {
                    self.setStatus(L("已引用到正文。"))
                }
            } else {
                self.setStatus(L("找不到这条资料。"))
            }
        }
        if relatedReturnContext != nil {
            returnFromRelatedSource(completion: insert)
        } else if isNoteWorkspace {
            returnToWriting()
            DispatchQueue.main.async(execute: insert)
        } else {
            insert()
        }
    }
}
