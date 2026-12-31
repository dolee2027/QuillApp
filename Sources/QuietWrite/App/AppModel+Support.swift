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

/// 「支撑」面板里的一条已用引用（只读派生自正文）。
struct SupportUsedCitation: Identifiable, Equatable {
    let id: String
    let citation: CitationRef
    let sectionID: String
    let sectionTitle: String
    let utf16Location: Int
    let status: CitationStatus
    let label: String
    let excerpt: String
    /// true 表示这条引用写在资料笔记里（sectionID 是资料 id）；false 表示写在项目正文小节里。
    let isFromNote: Bool

    init(citation: CitationRef, sectionID: String, sectionTitle: String, utf16Location: Int,
         status: CitationStatus, label: String, excerpt: String, isFromNote: Bool = false) {
        self.id = "\(sectionID)|\(utf16Location)|\(citation.noteID)|\(citation.excerptHash ?? "")"
        self.citation = citation
        self.sectionID = sectionID
        self.sectionTitle = sectionTitle
        self.utf16Location = utf16Location
        self.status = status
        self.label = label
        self.excerpt = excerpt
        self.isFromNote = isFromNote
    }
}

/// 「支撑」面板里的一条待解决项：待补出处，或来源已改动 / 缺失的引用。
struct SupportPendingItem: Identifiable, Equatable {
    enum Reason: Equatable {
        case pending
        case changed
        case missingNote
    }

    let id: String
    let citation: CitationRef
    let sectionID: String
    let sectionTitle: String
    let utf16Location: Int
    let reason: Reason
    let label: String
    let excerpt: String
    let isFromNote: Bool

    init(citation: CitationRef, sectionID: String, sectionTitle: String, utf16Location: Int,
         reason: Reason, label: String, excerpt: String, isFromNote: Bool = false) {
        self.id = "\(sectionID)|\(utf16Location)|\(citation.noteID)|\(citation.excerptHash ?? "")"
        self.citation = citation
        self.sectionID = sectionID
        self.sectionTitle = sectionTitle
        self.utf16Location = utf16Location
        self.reason = reason
        self.label = label
        self.excerpt = excerpt
        self.isFromNote = isFromNote
    }
}

/// 写作支撑的派生查询、跳转与约定管理。
extension AppModel {
    private struct RawCitation {
        let citation: CitationRef
        let sectionID: String
        let sectionTitle: String
        let utf16Location: Int
        let note: Note?
        let isFromNote: Bool
    }

    /// 参与引用的资料文档：当前正在编辑的资料优先用草稿里的最新正文。
    func citationNoteDocs() -> [(note: Note, doc: RichDoc)] {
        var result: [(note: Note, doc: RichDoc)] = []
        var seen = Set<String>()
        if let draft = noteDraft, let doc = draft.doc {
            result.append((draft, doc))
            seen.insert(draft.id)
        }
        for note in notes where !seen.contains(note.id) {
            guard let doc = note.doc ?? researchStore.loadRichDoc(id: note.id, project: note.project, folder: note.folder) else { continue }
            result.append((note, doc))
            seen.insert(note.id)
        }
        return result
    }

    private func noteForCitation(_ noteID: String) -> Note? {
        if let existing = notes.first(where: { $0.id == noteID }) { return existing }
        guard !noteID.isEmpty else { return nil }
        return researchStore.load(id: noteID)
    }

    private func rawCitations() -> [RawCitation] {
        var result: [RawCitation] = []
        var ordered = OutlineTree.sectionIDs(in: outline)
        for sid in sectionDocs.keys where !ordered.contains(sid) {
            ordered.append(sid)
        }
        for sid in ordered {
            guard let doc = sectionDocs[sid] else { continue }
            let title = node(id: sid)?.title ?? L("未命名小节")
            var paragraphOffset = 0
            for paragraph in doc.paragraphs {
                var runOffset = 0
                for run in paragraph.runs {
                    if let citation = run.attrs?.citation {
                        result.append(RawCitation(citation: citation,
                                                  sectionID: sid,
                                                  sectionTitle: title,
                                                  utf16Location: paragraphOffset + runOffset,
                                                  note: noteForCitation(citation.noteID),
                                                  isFromNote: false))
                    }
                    runOffset += run.text.utf16.count
                }
                paragraphOffset += paragraph.utf16ContentLength + 1
            }
        }
        // 资料笔记里也可以引用（资料之间互相引用），与项目正文共用同一套编号与引用仓。
        for (note, doc) in citationNoteDocs() {
            var paragraphOffset = 0
            for paragraph in doc.paragraphs {
                var runOffset = 0
                for run in paragraph.runs {
                    if let citation = run.attrs?.citation {
                        result.append(RawCitation(citation: citation,
                                                  sectionID: note.id,
                                                  sectionTitle: note.displayTitle,
                                                  utf16Location: paragraphOffset + runOffset,
                                                  note: note,
                                                  isFromNote: true))
                    }
                    runOffset += run.text.utf16.count
                }
                paragraphOffset += paragraph.utf16ContentLength + 1
            }
        }
        return result
    }

    private func label(for raw: RawCitation) -> String {
        if raw.citation.isPending { return raw.citation.label }
        if let sourceID = raw.citation.sourceID, !sourceID.isEmpty, raw.citation.noteID.isEmpty {
            return citationDisplayTitle(for: raw.citation)
        }
        if let note = raw.note { return CitationResolver.displayLabel(for: note) }
        return raw.citation.label
    }

    /// 正文里全部非待补引用（按大纲顺序），带解析状态。
    var supportUsedCitations: [SupportUsedCitation] {
        rawCitations().filter { !$0.citation.isPending }.map { raw in
            let resolved = CitationResolver.resolve(raw.citation, note: raw.note)
            return SupportUsedCitation(citation: raw.citation,
                                       sectionID: raw.sectionID,
                                       sectionTitle: raw.sectionTitle,
                                       utf16Location: raw.utf16Location,
                                       status: resolved.status,
                                       label: label(for: raw),
                                       excerpt: resolved.excerpt ?? raw.citation.excerpt ?? "",
                                       isFromNote: raw.isFromNote)
        }
    }

    /// 需要作者处理的地方：待补出处，以及来源已改动 / 缺失的引用。
    var supportPendingItems: [SupportPendingItem] {
        rawCitations().compactMap { raw in
            let resolved = CitationResolver.resolve(raw.citation, note: raw.note)
            let reason: SupportPendingItem.Reason
            if raw.citation.isPending {
                reason = .pending
            } else if resolved.status == .changed {
                reason = .changed
            } else if resolved.status == .missingNote {
                reason = .missingNote
            } else {
                return nil
            }
            return SupportPendingItem(citation: raw.citation,
                                      sectionID: raw.sectionID,
                                      sectionTitle: raw.sectionTitle,
                                      utf16Location: raw.utf16Location,
                                      reason: reason,
                                      label: label(for: raw),
                                      excerpt: resolved.excerpt ?? raw.citation.excerpt ?? "",
                                      isFromNote: raw.isFromNote)
        }
    }

    /// 跳回正文里引用所在的位置（必要时切换到对应小节）。
    func jumpToSupportLocation(sectionID: String, utf16Location: Int) {
        guard !isNoteWorkspace, node(id: sectionID) != nil else {
            if isNoteWorkspace { returnToWriting() }
            guard node(id: sectionID) != nil else { return }
            jumpToSupportLocation(sectionID: sectionID, utf16Location: utf16Location)
            return
        }
        if workspace == .writing && currentSessionIDs == [sectionID] {
            activeEditor.jump(toUTF16: utf16Location, length: 0)
            return
        }
        selectSection(sectionID)
        DispatchQueue.main.async { [weak self] in
            self?.activeEditor.jump(toUTF16: utf16Location, length: 0)
        }
    }

    /// 跳到引用所在位置：项目正文小节，或某条资料笔记里的位置。
    func jumpToCitationLocation(sectionID: String, utf16Location: Int, isFromNote: Bool) {
        if isFromNote {
            if !(isNoteWorkspace && selectedNoteID == sectionID) {
                openNote(id: sectionID)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isNoteWorkspace else { return }
                self.noteEditor.jump(toUTF16: utf16Location, length: 0)
            }
            return
        }
        jumpToSupportLocation(sectionID: sectionID, utf16Location: utf16Location)
    }

    /// 当前写作小节的节点 id（资料区返回 nil），用于把约定 / 候选归到本章。
    var currentWritingSectionID: String? {
        guard !isNoteWorkspace else { return nil }
        if let selected = selectedNodeID, node(id: selected)?.kind == .section { return selected }
        return currentSessionIDs.first
    }

    func supportSectionTitle(for sectionID: String) -> String {
        if sectionID.isEmpty { return currentSectionTitle }
        if let node = node(id: sectionID) { return node.title }
        if let note = notes.first(where: { $0.id == sectionID }) ?? researchStore.load(id: sectionID) {
            return note.displayTitle
        }
        return L("未命名小节")
    }

    /// 由候选摘录（或已用引用）还原完整 CitationRef；标签始终取当前资料标题。
    func citation(for candidate: SupportCandidate) -> CitationRef {
        let label: String
        if let note = noteForCitation(candidate.noteID) {
            label = CitationResolver.displayLabel(for: note)
        } else {
            label = CitationResolver.displayLabel(title: candidate.noteID)
        }
        return CitationRef(noteID: candidate.noteID,
                           label: label,
                           excerpt: candidate.excerpt,
                           excerptHash: candidate.excerptHash,
                           locator: candidate.locator)
    }

    /// 各资料在正文里被引用的次数，作为相关查询的「使用信号」。
    func citationUsageCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in rawCitations() {
            counts[item.citation.noteID, default: 0] += 1
        }
        return counts
    }

    func supportNoteTitle(for noteID: String) -> String {
        noteForCitation(noteID)?.displayTitle ?? noteID
    }

    // MARK: - 候选与约定（真源 support.json）

    func removeSupportCandidate(id: String) {
        updateSupport { file in
            file.candidates.removeAll { $0.id == id }
        }
    }

    @discardableResult
    func addConvention(text: String, scope: ConventionScope) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        updateSupport { file in
            file.conventions.append(WritingConvention(text: trimmed, scope: scope))
        }
        return true
    }

    func updateConvention(id: String, text: String? = nil, scope: ConventionScope? = nil, isEnabled: Bool? = nil) {
        updateSupport { file in
            guard let index = file.conventions.firstIndex(where: { $0.id == id }) else { return }
            if let text {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { file.conventions[index].text = trimmed }
            }
            if let scope { file.conventions[index].scope = scope }
            if let isEnabled { file.conventions[index].isEnabled = isEnabled }
        }
    }

    func deleteConvention(id: String) {
        updateSupport { file in
            file.conventions.removeAll { $0.id == id }
        }
    }
}
