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

/// 生成参考文献的范围。
enum BibliographyScope: Equatable {
    case wholeProject
    case sections([String])

    var sectionIDs: [String]? {
        if case .sections(let ids) = self { return ids }
        return nil
    }
}

/// 生成后的去向：插入到文末，或写入指定文档（小节 / 资料笔记，可新建）。
enum BibliographyDestination: String, CaseIterable, Identifiable {
    case appendToEnd
    case writeToDocument

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appendToEnd: return L("插入到文末")
        case .writeToDocument: return L("写入指定文档")
        }
    }
}

struct BibliographyTarget: Identifiable, Equatable {
    enum Kind: Equatable {
        case section(String)
        case note(String)
        case newSection
        case newNote
    }

    let id: String
    let title: String
    let detail: String
    let kind: Kind
}

/// 一条参考文献条目：某条引用（按阅读顺序）指向的来源作品。
struct BibliographyEntry: Identifiable, Equatable {
    let id: String
    let sourceID: String
    let number: Int?
}

struct BibliographyPlan: Equatable {
    var scope: BibliographyScope
    var sources: [SourceWork]
    var entries: [BibliographyEntry]
}

struct BibliographyRequest: Identifiable, Equatable {
    let id: String
    let scope: BibliographyScope

    init(id: String = UUID().uuidString, scope: BibliographyScope) {
        self.id = id
        self.scope = scope
    }
}

struct SourceVerificationResult: Equatable {
    var draft: SourceWork?
    var message: String
}

/// 参考文献：从已选用引用归并来源作品、提取线索、列待补区、核对后写入来源作品，
/// 并按样式生成可编辑的正文列表（插入到文末或写入指定文档）。
extension AppModel {
    // MARK: - Open

    func openBibliographyDialog(scope: BibliographyScope) {
        guard currentProject != nil else {
            setStatus(L("请先打开一个写作项目。"))
            return
        }
        guard settings.enableCitation else {
            setStatus(L("引用已关闭，可在左侧栏底部重新打开。"))
            return
        }
        saveEditorNow()
        bibliographyRequest = BibliographyRequest(scope: scope)
    }

    /// 默认范围：写作中的当前会话小节；否则整个项目。
    var defaultBibliographyScope: BibliographyScope {
        if workspace == .writing, !currentSessionIDs.isEmpty {
            return .sections(currentSessionIDs)
        }
        if workspace == .writing, let sid = currentWritingSectionID {
            return .sections([sid])
        }
        return .wholeProject
    }

    func resolvedBibliographySections(_ scope: BibliographyScope) -> [String] {
        let ordered = OutlineTree.sectionIDs(in: outline)
        switch scope {
        case .wholeProject:
            return ordered
        case .sections(let ids):
            let wanted = Set(ids)
            let filtered = ordered.filter { wanted.contains($0) }
            return filtered.isEmpty ? ids.filter { node(id: $0) != nil } : filtered
        }
    }

    // MARK: - Plan

    /// 扫描范围内正文的引用，按阅读顺序归并来源作品（同一资料 / 同一来源作品只出现一次）。
    func makeBibliographyPlan(for scope: BibliographyScope) -> BibliographyPlan {
        let sectionIDs = resolvedBibliographySections(scope)
        var docs: [MergedDoc] = []
        for sid in sectionIDs {
            guard let doc = sectionDocs[sid] else { continue }
            docs.append(Scrivenings.merge([(sid, doc)]))
        }
        let numbering = CitationProjection.numbering(in: docs)
        var nextLegacyNumber = numbering.orderedReferenceIDs.count

        var sources: [SourceWork] = []
        var sourceIndexByKey: [String: Int] = [:]
        var entries: [BibliographyEntry] = []
        var seenEntryKeys = Set<String>()

        var sourceByNoteID: [String: String] = [:]

        func source(forNoteID noteID: String, excerpt: String) -> SourceWork {
            if let existing = citations.sources.first(where: { $0.noteIDs.contains(noteID) }) {
                return existing
            }
            if let existingID = sourceByNoteID[noteID],
               let existing = sources.first(where: { $0.id == existingID }) {
                return existing
            }
            let title = citationTitle(for: noteID)
            let cleaned = title.replacingOccurrences(of: "《", with: "").replacingOccurrences(of: "》", with: "")
            let clues = [title, excerpt].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let work = SourceWork(id: "derived-\(noteID)",
                                  noteIDs: [noteID],
                                  title: cleaned,
                                  kind: .book,
                                  confirmed: false,
                                  clues: clues)
            sourceByNoteID[noteID] = work.id
            return work
        }

        func register(sourceID: String, refID: String?, number: Int?) {
            if !sources.contains(where: { $0.id == sourceID }) { return }
            let entryKey = refID ?? "legacy|\(sourceID)"
            guard seenEntryKeys.insert(entryKey).inserted else { return }
            entries.append(BibliographyEntry(id: entryKey, sourceID: sourceID, number: number))
        }

        func register(noteID: String, excerpt: String, refID: String?, number: Int?) {
            guard !noteID.isEmpty else { return }
            let work = source(forNoteID: noteID, excerpt: excerpt)
            if !sources.contains(where: { $0.id == work.id }) {
                sources.append(work)
            }
            register(sourceID: work.id, refID: refID, number: number)
        }

        for doc in docs {
            for item in doc.paragraphs {
                for run in item.paragraph.runs {
                    guard let cite = run.attrs?.citation, !cite.isPending else { continue }
                    let number: Int?
                    let refID: String?
                    if cite.isNumbered, let rid = cite.refID, let n = numbering.number(for: rid) {
                        refID = rid
                        number = n
                    } else {
                        nextLegacyNumber += 1
                        refID = nil
                        number = nextLegacyNumber
                    }
                    if cite.noteID.isEmpty {
                        guard let sourceID = cite.sourceID,
                              let work = citations.sources.first(where: { $0.id == sourceID }) else { continue }
                        if !sources.contains(where: { $0.id == work.id }) {
                            sources.append(work)
                        }
                        register(sourceID: work.id, refID: refID, number: number)
                    } else {
                        register(noteID: cite.noteID, excerpt: cite.excerpt ?? "", refID: refID, number: number)
                    }
                }
            }
        }
        return BibliographyPlan(scope: scope, sources: sources, entries: entries)
    }

    // MARK: - Format

    /// 预览行：GB/T 7714 按引用顺序编号，其余样式按作者/题名排序且不编号。
    /// 同一来源作品被多条引用（不同摘录）指向时，把所有编号合并显示在一条里（如 `[1,3]`），不会漏号。
    func formattedBibliography(plan: BibliographyPlan, style: CitationStyle) -> [String] {
        if style.numbered {
            var numbersBySource: [String: [Int]] = [:]
            for entry in plan.entries {
                guard let number = entry.number else { continue }
                var numbers = numbersBySource[entry.sourceID] ?? []
                if !numbers.contains(number) { numbers.append(number) }
                numbersBySource[entry.sourceID] = numbers
            }
            for key in numbersBySource.keys {
                numbersBySource[key]?.sort()
            }
            let ordered = plan.sources.sorted { lhs, rhs in
                let a = numbersBySource[lhs.id]?.first ?? Int.max
                let b = numbersBySource[rhs.id]?.first ?? Int.max
                return a < b
            }
            return ordered.map { source in
                let text = BibliographyFormatter.format(source, style: style)
                if let numbers = numbersBySource[source.id], !numbers.isEmpty {
                    let label = "[" + numbers.map(String.init).joined(separator: ",") + "]"
                    return "\(label) \(text)"
                }
                return text
            }
        }
        return plan.sources
            .sorted { lhs, rhs in
                let a = lhs.authors.first ?? ""
                let b = rhs.authors.first ?? ""
                if a != b { return a.localizedCompare(b) == .orderedAscending }
                return lhs.title.localizedCompare(rhs.title) == .orderedAscending
            }
            .map { BibliographyFormatter.format($0, style: style) }
    }

    // MARK: - Sources editing & confirmation

    /// 作者确认后才写入来源作品（按 id 或共用资料笔记合并），下次生成直接复用。
    @discardableResult
    func confirmSource(_ source: SourceWork) -> SourceWork {
        var work = source
        work.confirmed = true
        work.updatedAt = Date()
        work.title = work.title.trimmingCharacters(in: .whitespacesAndNewlines)
        work.authors = work.authors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        updateCitations { workspace in
            if let index = workspace.sources.firstIndex(where: { $0.id == work.id }) {
                workspace.sources[index] = work
            } else if let index = workspace.sources.firstIndex(where: { !$0.noteIDs.isEmpty && !work.noteIDs.isEmpty && !Set($0.noteIDs).isDisjoint(with: work.noteIDs) }) {
                work.id = workspace.sources[index].id
                work.noteIDs = Array(Set(workspace.sources[index].noteIDs).union(work.noteIDs))
                workspace.sources[index] = work
            } else {
                workspace.sources.append(work)
            }
        }
        return work
    }

    // MARK: - Targets & destinations

    func bibliographyTargets(plan: BibliographyPlan) -> [BibliographyTarget] {
        var targets: [BibliographyTarget] = []
        let sectionIDs = resolvedBibliographySections(plan.scope)
        for sid in sectionIDs {
            targets.append(BibliographyTarget(id: "section:\(sid)",
                                              title: node(id: sid)?.title ?? L("未命名小节"),
                                              detail: L("正文小节"),
                                              kind: .section(sid)))
        }
        for note in notes {
            targets.append(BibliographyTarget(id: "note:\(note.id)",
                                              title: note.displayTitle,
                                              detail: L("资料笔记"),
                                              kind: .note(note.id)))
        }
        targets.append(BibliographyTarget(id: "new:section", title: L("新建「参考文献」小节"), detail: L("在项目末尾新建"), kind: .newSection))
        targets.append(BibliographyTarget(id: "new:note", title: L("新建「参考文献」资料笔记"), detail: L("写入资料区"), kind: .newNote))
        return targets
    }

    func bibliographyTargetHasContent(_ target: BibliographyTarget) -> Bool {
        switch target.kind {
        case .section(let sid):
            guard let doc = sectionDocs[sid] else { return false }
            return !doc.paragraphs.isEmpty && !doc.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .note(let nid):
            guard let note = notes.first(where: { $0.id == nid }) ?? researchStore.load(id: nid) else { return false }
            let plain = note.doc?.plainText ?? note.bodyText
            return !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .newSection, .newNote:
            return false
        }
    }

    /// 多小节 / 整个项目「插入到文末」时，自动查找或新建的「参考文献」小节。
    func existingBibliographySection() -> String? {
        outline.first { $0.kind == .section && $0.title == L("参考文献") }?.id
    }

    // MARK: - Generate

    private func makeBibliographyParagraphs(lines: [String], includeHeading: Bool) -> [Paragraph] {
        var paragraphs: [Paragraph] = []
        if includeHeading {
            paragraphs.append(Paragraph(id: IDGen.new("bib"), style: .h2, text: L("参考文献")))
        }
        for line in lines where !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            paragraphs.append(Paragraph(id: IDGen.new("bib"), style: .body, runs: [TextRun(text: line)]))
        }
        return paragraphs
    }

    private func bibliographyParagraphText(_ paragraph: Paragraph) -> String {
        paragraph.runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 判断一行是否是本功能生成的参考文献条目（编号样式如 `[1]` / `[1,3]`，或带 bib 前缀的段落 id）。
    private func isGeneratedBibliographyParagraph(_ paragraph: Paragraph) -> Bool {
        if paragraph.id.hasPrefix("bib") { return true }
        let text = bibliographyParagraphText(paragraph)
        guard !text.isEmpty else { return false }
        return text.range(of: "^\\[\\d+(?:,\\d+)*\\]\\s", options: .regularExpression) != nil
    }

    /// 小节末尾已有的参考文献块（用于单小节「插入到文末」再次生成时原位更新，避免重复追加）。
    private func trailingBibliographyRange(in doc: RichDoc, expectedLines: [String]) -> Range<Int>? {
        let paras = doc.paragraphs
        guard !paras.isEmpty else { return nil }
        // 从末尾向前吃掉所有参考文献条目与其中的空行；多段重复的参考文献会一并清掉。
        var start = paras.count
        var found = false
        while start > 0 {
            let p = paras[start - 1]
            let text = bibliographyParagraphText(p)
            if text.isEmpty && p.image == nil && p.table == nil {
                start -= 1
                continue
            }
            if isGeneratedBibliographyParagraph(p) {
                start -= 1
                found = true
                continue
            }
            break
        }
        if found {
            if start > 0, paras[start - 1].style.isHeading,
               bibliographyParagraphText(paras[start - 1]) == L("参考文献") {
                start -= 1
            }
            return start..<paras.count
        }
        // 无编号样式的旧条目（没有 bib 段落 id 且不以 [n] 开头）：若末尾正好等于这次生成的条目，原位替换。
        var end = paras.count
        while end > 0 {
            let p = paras[end - 1]
            if bibliographyParagraphText(p).isEmpty && p.image == nil && p.table == nil {
                end -= 1
            } else {
                break
            }
        }
        if !expectedLines.isEmpty, expectedLines.count <= end {
            let tail = paras[(end - expectedLines.count)..<end].map { bibliographyParagraphText($0) }
            if tail == expectedLines { return (end - expectedLines.count)..<paras.count }
        }
        return nil
    }

    /// 把生成结果落到正文或资料文档。
    /// - Returns: 写入的小节 id（写入资料笔记时为 nil）。
    @discardableResult
    func applyBibliography(plan: BibliographyPlan,
                           style: CitationStyle,
                           destination: BibliographyDestination,
                           target: BibliographyTarget) -> String? {
        let lines = formattedBibliography(plan: plan, style: style)
        guard !lines.isEmpty else {
            setStatus(L("这个范围里还没有可生成的参考文献。"))
            return nil
        }
        saveEditorNow()
        switch destination {
        case .appendToEnd:
            let sectionIDs = resolvedBibliographySections(plan.scope)
            guard let single = sectionIDs.count == 1 ? sectionIDs[0] : nil else {
                // 多小节 / 整个项目：写入末尾的「参考文献」小节（自动新建或更新）。
                let targetID = existingBibliographySection() ?? createBibliographySection()
                let doc = RichDoc(paragraphs: makeBibliographyParagraphs(lines: lines, includeHeading: true))
                writeDoc(doc, toSection: targetID)
                setStatus(LF("参考文献已写入「%@」小节。", node(id: targetID)?.title ?? L("参考文献")))
                return targetID
            }
            var doc = sectionDocs[single] ?? projectStore?.loadDoc(sectionID: single) ?? RichDoc()
            if let existing = trailingBibliographyRange(in: doc, expectedLines: lines) {
                doc.paragraphs.removeSubrange(existing)
            }
            doc.paragraphs.append(contentsOf: makeBibliographyParagraphs(lines: lines, includeHeading: false))
            writeDoc(doc, toSection: single)
            setStatus(L("参考文献已更新到本节末尾。"))
            return single
        case .writeToDocument:
            switch target.kind {
            case .section(let sid):
                let doc = RichDoc(paragraphs: makeBibliographyParagraphs(lines: lines, includeHeading: true))
                writeDoc(doc, toSection: sid, reloadAlways: true)
                setStatus(LF("参考文献已写入「%@」。", node(id: sid)?.title ?? L("小节")))
                return sid
            case .newSection:
                let targetID = createBibliographySection()
                let doc = RichDoc(paragraphs: makeBibliographyParagraphs(lines: lines, includeHeading: true))
                writeDoc(doc, toSection: targetID)
                setStatus(L("已新建「参考文献」小节并写入。"))
                return targetID
            case .note(let existingID):
                let doc = RichDoc(paragraphs: makeBibliographyParagraphs(lines: lines, includeHeading: true))
                guard var existing = notes.first(where: { $0.id == existingID }) ?? researchStore.load(id: existingID) else {
                    setStatus(L("找不到这条资料笔记。"))
                    return nil
                }
                existing.doc = doc
                do {
                    let saved = try researchStore.save(existing)
                    notes = (try? researchStore.loadAll()) ?? notes
                    try? researchStore.saveRichDoc(doc, id: saved.id, project: saved.project, folder: saved.folder)
                    setStatus(LF("参考文献已写入资料笔记「%@」。", saved.displayTitle))
                } catch {
                    setStatus(LF("写入参考文献失败：%@", error.localizedDescription))
                }
                return nil
            case .newNote:
                let doc = RichDoc(paragraphs: makeBibliographyParagraphs(lines: lines, includeHeading: true))
                let note = Note(title: L("参考文献"), project: currentResearchID, folder: currentResearchFolder, doc: doc)
                do {
                    let saved = try researchStore.save(note)
                    notes = (try? researchStore.loadAll()) ?? notes
                    try? researchStore.saveRichDoc(doc, id: saved.id, project: saved.project, folder: saved.folder)
                    setStatus(LF("参考文献已写入资料笔记「%@」。", saved.displayTitle))
                } catch {
                    setStatus(LF("写入参考文献失败：%@", error.localizedDescription))
                }
                return nil
            }
        }
    }

    private func createBibliographySection() -> String {
        let section = OutlineNode(title: L("参考文献"), kind: .section)
        _ = OutlineTree.insert(&outline, section, parentID: nil, at: nil)
        let doc = RichDoc()
        sectionDocs[section.id] = doc
        try? projectStore?.saveDoc(doc, sectionID: section.id)
        try? projectStore?.saveOutline(outline)
        return section.id
    }

    /// 写入小节文档；若该小节正显示在编辑器里则重新挂载以看到新内容。
    private func writeDoc(_ doc: RichDoc, toSection sid: String, reloadAlways: Bool = false) {
        sectionDocs[sid] = doc
        try? projectStore?.saveDoc(doc, sectionID: sid)
        if workspace == .writing, currentSessionIDs.contains(sid) {
            // 写入前已保存过编辑器里的旧内容；重新挂载时不能再保存，
            // 否则编辑器里尚未重载的旧正文会把刚写入的参考文献覆盖掉。
            openSession(sectionIDs: currentSessionIDs, selected: selectedNodeID, saveChanges: false)
        } else if reloadAlways, workspace == .writing {
            selectSection(sid)
        }
    }

    // MARK: - Verification (never writes without author confirmation)

    /// 用模型查证：只返回填好的草稿与提示，写入必须由作者在对话框里点「确认采用」。
    func verifySourceWithModel(_ source: SourceWork) async -> SourceVerificationResult {
        guard let provider = currentChatProvider() else {
            return SourceVerificationResult(draft: nil, message: L("还没有配置 AI 模型。请先在设置里配置模型，或手动补全书目信息。"))
        }
        let system = L("你是严谨的书目信息核对助手。只依据可靠的公开书目知识；不确定的字段必须留空，绝不编造。只输出一个 JSON 对象，不要解释。")
        let user = LF("请核对这份来源作品，补全可用字段：题名「%@」，资料标题线索「%@」，现有作者「%@」，年份「%@」。输出字段：title、authors（字符串数组）、translators（字符串数组）、publisher、year、edition、isbn、doi、kind（book/journal/web/other）、site、url、accessDate。", source.title, source.clues.joined(separator: "；"), source.authors.joined(separator: ", "), source.year)
        var output = ""
        do {
            for try await token in provider.stream(system: system, messages: [ChatMessage(role: .user, content: user)]) {
                output += token
            }
        } catch {
            return SourceVerificationResult(draft: nil, message: LF("模型查证失败：%@", error.localizedDescription))
        }
        guard let draft = parseModelSourceDraft(output, into: source) else {
            return SourceVerificationResult(draft: nil, message: L("模型的回答里没有可识别的书目字段，请手动补全。"))
        }
        return SourceVerificationResult(draft: draft, message: L("已把模型给出的线索填入下方字段，请逐项核对后点「确认采用」。"))
    }

    /// 把粘贴的一行参考文献（或 ISBN/DOI/自由描述）解析成书目草稿；只预填，不写入引用仓。
    func parseReferenceLineWithModel(_ line: String) async -> SourceVerificationResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SourceVerificationResult(draft: nil, message: L("请先粘贴一行参考文献或书名。"))
        }
        guard let provider = currentChatProvider() else {
            return SourceVerificationResult(draft: nil, message: L("还没有配置 AI 模型，请手动填写书目信息。"))
        }
        let system = L("你是严谨的书目解析助手。把用户粘贴的一行参考文献解析成结构化字段；只依据文本中明确出现的信息，不确定的字段留空，绝不编造。只输出一个 JSON 对象，不要解释。")
        let user = LF("请解析这条参考文献：「%@」。输出字段：title、authors（字符串数组）、translators（字符串数组）、publisher、year、edition、isbn、doi、kind（book/journal/web/other）、site、url、accessDate。", trimmed)
        var output = ""
        do {
            for try await token in provider.stream(system: system, messages: [ChatMessage(role: .user, content: user)]) {
                output += token
            }
        } catch {
            return SourceVerificationResult(draft: nil, message: LF("识别失败：%@", error.localizedDescription))
        }
        guard let draft = parseModelSourceDraft(output, into: SourceWork(title: trimmed)) else {
            return SourceVerificationResult(draft: nil, message: L("没有识别出书目字段，请手动填写。"))
        }
        return SourceVerificationResult(draft: draft, message: L("已预填识别结果，请逐项核对后点「确认引用」。"))
    }

    private func parseModelSourceDraft(_ output: String, into source: SourceWork) -> SourceWork? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else { return nil }
        let json = String(output[start...end])
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var work = source
        func string(_ key: String) -> String {
            if let value = object[key] as? String { return value.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let number = object[key] as? NSNumber { return number.stringValue }
            return ""
        }
        func strings(_ key: String) -> [String] {
            if let list = object[key] as? [String] { return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
            if let single = object[key] as? String, !single.isEmpty { return [single] }
            return []
        }
        if !string("title").isEmpty { work.title = string("title") }
        if !strings("authors").isEmpty { work.authors = strings("authors") }
        if !strings("translators").isEmpty { work.translators = strings("translators") }
        if !string("publisher").isEmpty { work.publisher = string("publisher") }
        if !string("year").isEmpty { work.year = string("year") }
        if !string("edition").isEmpty { work.edition = string("edition") }
        if !string("isbn").isEmpty { work.isbn = string("isbn") }
        if !string("doi").isEmpty { work.doi = string("doi") }
        if !string("site").isEmpty { work.site = string("site") }
        if !string("url").isEmpty { work.url = string("url") }
        if !string("accessDate").isEmpty { work.accessDate = string("accessDate") }
        if let kind = SourceWork.Kind(rawValue: string("kind")) { work.kind = kind }
        work.confirmed = false
        return work
    }

    /// 联网核对（Crossref）：只把查到的候选填进草稿，写入仍需作者确认；失败不猜。
    func verifySourceOnline(_ source: SourceWork) async -> SourceVerificationResult {
        let query = [source.title, source.authors.first ?? "", source.year].filter { !$0.isEmpty }.joined(separator: " ")
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return SourceVerificationResult(draft: nil, message: L("题名是空的，没有可核对的关键词。请先填写题名。"))
        }
        var components = URLComponents(string: "https://api.crossref.org/works")
        components?.queryItems = [
            URLQueryItem(name: "query.bibliographic", value: query),
            URLQueryItem(name: "rows", value: "1"),
        ]
        guard let url = components?.url else {
            return SourceVerificationResult(draft: nil, message: L("联网核对失败：无法构造请求。"))
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Quill/0.3 (bibliography check)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = root["message"] as? [String: Any],
                  let items = message["items"] as? [[String: Any]],
                  let first = items.first else {
                return SourceVerificationResult(draft: nil, message: L("联网没有找到匹配的记录，请手动补全书目信息。"))
            }
            var work = source
            if let titles = first["title"] as? [String], let title = titles.first, !title.isEmpty { work.title = title }
            if let authors = first["author"] as? [[String: Any]] {
                let names = authors.compactMap { author -> String? in
                    let given = author["given"] as? String ?? ""
                    let family = author["family"] as? String ?? ""
                    let full = (given + " " + family).trimmingCharacters(in: .whitespaces)
                    return full.isEmpty ? nil : full
                }
                if !names.isEmpty { work.authors = names }
            }
            if let publisher = first["publisher"] as? String, !publisher.isEmpty { work.publisher = publisher }
            if let issued = first["issued"] as? [String: Any],
               let parts = issued["date-parts"] as? [[Int]],
               let year = parts.first?.first {
                work.year = String(year)
            }
            if let doi = first["DOI"] as? String, !doi.isEmpty { work.doi = doi }
            let type = first["type"] as? String ?? ""
            work.kind = type.contains("journal") || type.contains("proceedings") ? .journal : (type.contains("book") ? .book : work.kind)
            work.confirmed = false
            return SourceVerificationResult(draft: work, message: L("已从 Crossref 找到候选书目，请逐项核对后点「确认采用」。"))
        } catch {
            return SourceVerificationResult(draft: nil, message: LF("联网核对失败：%@。请手动补全，或稍后再试。", error.localizedDescription))
        }
    }
}
