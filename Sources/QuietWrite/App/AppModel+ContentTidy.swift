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
import QuietWriteCore

extension AppModel {
    private struct ContentTidyBackup: Codable {
        let noteID: String
        let noteProject: String
        let noteFolder: String
        let savedAt: Date
        let reason: String
        let doc: RichDoc
    }

    private struct ContentTidyBatch: Codable {
        let id: String
        let createdAt: Date
        let reason: String
        let backupFiles: [String]
    }

    var canTidyCurrentNote: Bool { isNoteWorkspace && noteDraft != nil && !isNoteGroupSession }

    /// 规则整理当前资料；执行前自动留一份可撤销备份。
    func tidyCurrentNote(_ action: ContentTidyAction) {
        guard !isNoteGroupSession, let (noteID, doc) = currentNoteDocForTidy(), let draft = noteDraft else {
            statusText = isNoteGroupSession ? L("合并显示时请先打开单条资料再整理。") : L("请先打开一条资料，再整理内容。")
            return
        }
        let result = ContentCleaner.tidy(doc, action: action)
        guard result.changed else {
            statusText = L("没有需要整理的内容")
            return
        }
        let backup = saveTidyBackup(doc, noteID: noteID, noteProject: draft.project,
                                    noteFolder: draft.folder, reason: action.displayName)
        recordTidyBatch(reason: action.displayName, backupFiles: [backup])
        applyTidiedDoc(result.doc, noteID: noteID, status: LF("已完成「%@」", action.displayName))
    }

    /// 批量整理资料库内全部资料（含从旧资料包导入的内容），一次备份、一次撤销。
    func tidyAllResearchNotes() {
        guard currentWork != nil else {
            statusText = L("请先打开一个工程")
            return
        }
        flushNoteDraftIfNeeded()
        let targets = notes
        guard !targets.isEmpty else {
            statusText = L("资料库里还没有资料")
            return
        }
        let alert = NSAlert()
        alert.messageText = L("批量整理全部资料？")
        alert.informativeText = LF("将对当前资料库的 %d 条资料执行「一键基础整理」。执行前自动备份，可一次撤销。", targets.count)
        alert.addButton(withTitle: L("整理"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let batchID = tidyTimestamp()
        var backupFiles: [String] = []
        var changedCount = 0
        for note in targets {
            guard let original = note.doc ?? researchStore.loadRichDoc(id: note.id,
                                                                      project: note.project,
                                                                      folder: note.folder) else { continue }
            let result = ContentCleaner.tidy(original, action: .tidyAll)
            guard result.changed else { continue }
            let name = saveTidyBackup(original, noteID: note.id, noteProject: note.project,
                                      noteFolder: note.folder, reason: L("批量基础整理"), suffix: batchID)
            do {
                try researchStore.saveRichDoc(result.doc, id: note.id,
                                              project: note.project, folder: note.folder)
            } catch { continue }
            backupFiles.append(name)
            changedCount += 1
        }
        guard changedCount > 0 else {
            statusText = L("没有需要整理的内容")
            return
        }
        recordTidyBatch(reason: L("批量基础整理"), backupFiles: backupFiles, id: batchID)
        refreshNotesFromDisk()
        refreshOpenNoteEditorFromDisk()
        statusText = LF("已整理 %d 条资料；可用「撤销上次整理」恢复。", changedCount)
        Task { [weak self] in await self?.rebuildIndex() }
    }

    func hasContentTidyBackup() -> Bool { latestTidyBatchURL() != nil }

    /// 撤销最近一次整理（单条、AI 或批量），按备份清单逐条恢复。
    func undoLastContentTidy() {
        guard let batchURL = latestTidyBatchURL(),
              let batch = try? JSONCoding.read(ContentTidyBatch.self, from: batchURL) else {
            statusText = L("没有可撤销的整理")
            return
        }
        var restored: Set<String> = []
        for name in batch.backupFiles {
            let file = tidyBackupDir.appendingPathComponent(name)
            guard let backup = try? JSONCoding.read(ContentTidyBackup.self, from: file) else { continue }
            do {
                try researchStore.saveRichDoc(backup.doc, id: backup.noteID,
                                              project: backup.noteProject, folder: backup.noteFolder)
                restored.insert(backup.noteID)
            } catch { }
            try? FileManager.default.removeItem(at: file)
        }
        try? FileManager.default.removeItem(at: batchURL)
        guard !restored.isEmpty else {
            statusText = L("没有可撤销的整理")
            return
        }
        flushNoteDraftIfNeeded()
        refreshNotesFromDisk()
        refreshOpenNoteEditorFromDisk()
        statusText = LF("已撤销上次整理（恢复 %d 条资料）。", restored.count)
        Task { [weak self] in await self?.rebuildIndex() }
    }

    // MARK: - Helpers

    private func refreshOpenNoteEditorFromDisk() {
        reloadCurrentNoteSessionFromDisk()
    }

    private func currentNoteDocForTidy() -> (noteID: String, doc: RichDoc)? {
        guard isNoteWorkspace, !isNoteGroupSession, let draft = noteDraft else { return nil }
        if let merged = noteEditor.currentMerged(), !merged.paragraphs.isEmpty {
            return (draft.id, RichDoc(paragraphs: merged.paragraphs.map { $0.paragraph }))
        }
        return (draft.id, draft.doc ?? RichDoc())
    }

    private var tidyBackupDir: URL {
        layout.hiddenDir.appendingPathComponent("content-tidy-backups", isDirectory: true)
    }

    private func tidyTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    private func safeBackupStem(_ noteID: String) -> String {
        let allowed = noteID.unicodeScalars.filter { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 95 || scalar.value == 45
        }
        return String(String.UnicodeScalarView(allowed))
    }

    @discardableResult
    private func saveTidyBackup(_ doc: RichDoc, noteID: String, noteProject: String,
                                noteFolder: String, reason: String, suffix: String? = nil) -> String {
        let name = "\(safeBackupStem(noteID))-\(tidyTimestamp())\(suffix.map { "-b\($0)" } ?? "").json"
        let backup = ContentTidyBackup(noteID: noteID, noteProject: noteProject,
                                       noteFolder: noteFolder, savedAt: Date(),
                                       reason: reason, doc: doc)
        try? JSONCoding.write(backup, to: tidyBackupDir.appendingPathComponent(name))
        return name
    }

    private func recordTidyBatch(reason: String, backupFiles: [String], id: String? = nil) {
        let batchID = id ?? tidyTimestamp()
        let batch = ContentTidyBatch(id: batchID, createdAt: Date(),
                                     reason: reason, backupFiles: backupFiles)
        try? JSONCoding.write(batch, to: tidyBackupDir.appendingPathComponent("batch-\(batchID).json"))
    }

    private func latestTidyBatchURL() -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: tidyBackupDir,
                                                                  includingPropertiesForKeys: nil))
            ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("batch-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .first
    }

    /// 把整理结果同步到资料真源与编辑器视图，并重建检索索引。
    func applyTidiedDoc(_ doc: RichDoc, noteID: String, status: String) {
        guard var draft = noteDraft, draft.id == noteID else { return }
        draft.doc = doc
        noteDraft = draft
        noteDraftDirty = true
        noteSessionDocs[noteID] = doc
        noteSessionBaseline[noteID] = doc

        noteEditor.present(merged: Scrivenings.merge([(draft.id, doc)]),
                           sectionIDs: [draft.id], settings: settings, theme: theme)
        saveNoteEditorNow()
        statusText = status
        Task { [weak self] in await self?.rebuildIndex() }
    }

    // MARK: - AI Deep Tidy（逐段对齐，保护图片/表格/引用）

    private func tidyTextParagraphIndices(in doc: RichDoc) -> [Int] {
        doc.paragraphs.indices.filter { doc.paragraphs[$0].image == nil && doc.paragraphs[$0].table == nil }
    }

    /// 用内置「整理导入资料」技能整理当前资料：逐行发送原文，不自动覆盖，结果需显式应用。
    func startAIContentTidy() {
        guard let (noteID, doc) = currentNoteDocForTidy() else {
            statusText = isNoteGroupSession ? L("合并显示时请先打开单条资料再整理。") : L("请先打开一条资料，再整理内容。")
            return
        }
        guard validateChatReady(appendToMessages: true) != nil,
              let skill = AISkillCatalog.skill(withID: AISkillCatalog.tidyResearchDocSkillID, custom: []) else { return }
        let body = tidyTextParagraphIndices(in: doc)
            .map { doc.paragraphs[$0].runs.map { $0.text }.joined() }
            .joined(separator: "\n")
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusText = L("没有需要整理的内容")
            return
        }
        aiTidyNoteID = noteID
        aiTidyMessageBaseline = messages.count
        startAIRequest(action: .skill,
                       userText: body,
                       explicitTargetRange: nil,
                       attachments: [],
                       mode: .standard,
                       includeAutoContext: false,
                       skill: skill)
        statusText = L("AI 整理结果生成后，可在「文本整理」中点「应用 AI 整理结果」。")
    }

    var canApplyAIContentTidyResult: Bool {
        guard let noteID = aiTidyNoteID, noteDraft?.id == noteID,
              messages.count > aiTidyMessageBaseline else { return false }
        return messages[aiTidyMessageBaseline...].contains {
            $0.role == .assistant && $0.errorText == nil && !$0.isStreaming && !$0.text.isEmpty
        }
    }

    /// 把逐段对齐的 AI 回复应用回当前资料；段落数不一致或含模型解释时拒绝覆盖。
    func applyAIContentTidyResult() {
        guard let noteID = aiTidyNoteID,
              let (currentID, doc) = currentNoteDocForTidy(), currentID == noteID,
              messages.count > aiTidyMessageBaseline,
              let reply = messages[aiTidyMessageBaseline...].last(where: {
                  $0.role == .assistant && $0.errorText == nil && !$0.isStreaming
              })?.text else {
            statusText = L("还没有可应用的 AI 整理结果")
            return
        }
        var lines = reply.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeFirst() }
        if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }

        let indices = tidyTextParagraphIndices(in: doc)
        if lines.count == indices.count + 1, lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            lines.removeLast()
        }
        guard lines.count == indices.count else {
            statusText = L("AI 整理结果段落数与原资料不一致，未自动覆盖；请在 AI 栏中核对后手动应用。")
            return
        }
        var paragraphs = doc.paragraphs
        var protected = 0
        for (offset, idx) in indices.enumerated() {
            let paragraph = paragraphs[idx]
            if paragraph.runs.contains(where: { $0.attrs?.citation != nil }) {
                protected += 1
                continue
            }
            paragraphs[idx].runs = [TextRun(text: lines[offset].trimmingCharacters(in: .whitespaces))]
        }
        let tidied = RichDoc(schemaVersion: doc.schemaVersion, paragraphs: paragraphs)
        guard tidied != doc else {
            statusText = L("没有需要整理的内容")
            return
        }
        let backup = saveTidyBackup(doc, noteID: noteID, noteProject: noteDraft?.project ?? "",
                                    noteFolder: noteDraft?.folder ?? "", reason: L("AI 深度整理"))
        recordTidyBatch(reason: L("AI 深度整理"), backupFiles: [backup])
        aiTidyNoteID = nil
        applyTidiedDoc(tidied,
                       noteID: noteID,
                       status: protected > 0
                           ? LF("AI 整理结果已应用；含引用的 %d 段保持原样。", protected)
                           : L("已用 AI 整理当前资料"))
    }
}
