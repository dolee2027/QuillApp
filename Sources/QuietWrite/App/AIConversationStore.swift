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
import QuietWriteCore

/// 把 AI 会话按会话拆分为独立文件持久化到当前工程包的 `.quietwrite/ai/<会话id>.json`，
/// 当前会话 id 记录在 `.quietwrite/ai/index.json`；每个会话带 `scope`（写作 / 资料 + 节点 id）。
/// 只保存文本与轻量摘要，不保存附件正文 / 图片数据 / 计划上下文快照，避免会话文件膨胀。
/// 旧版单文件 `conversations.json` 会在首次读取时自动拆分并删除。
final class AIConversationStore {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    private struct StoredIndex: Codable {
        var schemaVersion: Int?
        var currentID: String?
    }

    private struct StoredSession: Codable {
        var currentID: String?
        var conversations: [StoredConversation]
    }

    private struct StoredConversation: Codable {
        var schemaVersion: Int?
        var id: String
        var title: String
        var updatedAt: Date
        var scope: AIConversationScope?
        var messages: [StoredMessage]
    }

    private var legacyURL: URL { directory.appendingPathComponent("conversations.json") }
    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private func conversationURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).json")
    }

    private struct StoredSuggestion: Codable {
        var action: AIAction
        var originalText: String
        var replacement: String
        var usedNoteIDs: [String]
        var explanation: String
        var rangeLocation: Int
        var rangeLength: Int
        var revision: Int
        var sectionIDs: [String]
        var status: String
        var titleOverride: String?
        var skillID: String? = nil
        var manifest: SentContextManifest? = nil
    }

    private struct StoredPlanStep: Codable {
        var id: String
        var title: String
        var detail: String
        var kind: AIPlanStepKind
        var selected: Bool
        var status: AIPlanStepStatus
        var output: String
        var errorText: String?
    }

    private struct StoredPlan: Codable {
        var id: String
        var title: String
        var intro: String
        var steps: [StoredPlanStep]
        var state: AIPlanState
        var userRequest: String
        var target: AICapturedTarget?
    }

    private struct StoredMessage: Codable {
        var id: String
        var role: ChatMessage.Role
        var text: String
        var action: AIAction?
        var suggestion: StoredSuggestion?
        var errorText: String?
        var mode: AIInteractionMode?
        var contextChips: [AIContextChipSummary]
        var capturedTarget: AICapturedTarget?
        var plan: StoredPlan?
        var retryRequest: String?
        var retryMode: AIInteractionMode?
        var webSources: [WebSource]? = nil
        var webStateRaw: String? = nil
        var webNote: String? = nil
    }

    private func statusRaw(_ status: SuggestionStatus) -> String {
        switch status {
        case .pending: return "pending"
        case .accepted: return "accepted"
        case .rejected: return "rejected"
        case .stale: return "stale"
        }
    }

    private func stored(_ message: AIMessage) -> StoredMessage {
        var suggestion: StoredSuggestion?
        if let s = message.suggestion {
            // 重新加载后旧选区建议一律视为失效，仅保留文本可读。
            let status = s.status == .rejected ? "rejected" : "stale"
            suggestion = StoredSuggestion(action: s.action,
                                          originalText: s.originalText,
                                          replacement: s.replacement,
                                          usedNoteIDs: s.usedNoteIDs,
                                          explanation: s.explanation,
                                          rangeLocation: s.rangeLocation,
                                          rangeLength: s.rangeLength,
                                          revision: s.revision,
                                          sectionIDs: s.sectionIDs,
                                          status: status,
                                          titleOverride: s.titleOverride,
                                          skillID: s.skillID,
                                          manifest: s.manifest)
        }
        var plan: StoredPlan?
        if let p = message.plan {
            let running = p.state == .running
            plan = StoredPlan(id: p.id, title: p.title, intro: p.intro,
                              steps: p.steps.map { step in
                                  var status = step.status
                                  if status == .running { status = step.output.isEmpty ? .pending : .done }
                                  return StoredPlanStep(id: step.id, title: step.title, detail: step.detail, kind: step.kind,
                                                        selected: step.selected, status: status, output: step.output, errorText: step.errorText)
                              },
                              state: running ? .stopped : p.state,
                              userRequest: p.userRequest,
                              target: p.target)
        }
        return StoredMessage(id: message.id,
                             role: message.role,
                             text: message.text,
                             action: message.action,
                             suggestion: suggestion,
                             errorText: message.errorText,
                             mode: message.mode,
                             contextChips: message.contextChips,
                             capturedTarget: message.capturedTarget,
                             plan: plan,
                             retryRequest: message.retryRequest,
                             retryMode: message.retryMode,
                             webSources: message.webSources.isEmpty ? nil : message.webSources,
                             webStateRaw: message.webState == .none ? nil : message.webState.rawValue,
                             webNote: message.webNote)
    }

    private func status(from raw: String) -> SuggestionStatus {
        switch raw {
        case "rejected": return .rejected
        default: return .stale
        }
    }

    private func message(from stored: StoredMessage) -> AIMessage {
        var message = AIMessage(id: stored.id, role: stored.role, text: stored.text, action: stored.action, isStreaming: false, errorText: stored.errorText)
        if let s = stored.suggestion {
            message.suggestion = Suggestion(action: s.action,
                                            originalText: s.originalText,
                                            replacement: s.replacement,
                                            usedNoteIDs: s.usedNoteIDs,
                                            explanation: s.explanation,
                                            rangeLocation: s.rangeLocation,
                                            rangeLength: s.rangeLength,
                                            revision: s.revision,
                                            sectionIDs: s.sectionIDs,
                                            status: status(from: s.status),
                                            titleOverride: s.titleOverride,
                                            skillID: s.skillID,
                                            manifest: s.manifest)
        }
        message.mode = stored.mode
        message.contextChips = stored.contextChips
        message.capturedTarget = stored.capturedTarget
        message.retryRequest = stored.retryRequest
        message.retryMode = stored.retryMode
        message.webSources = stored.webSources ?? []
        message.webState = stored.webStateRaw.flatMap(WebUsageState.init(rawValue:)) ?? .none
        message.webNote = stored.webNote
        if let p = stored.plan {
            let steps = p.steps.map { step in
                AIPlanStep(id: step.id, title: step.title, detail: step.detail, kind: step.kind,
                           selected: step.selected, status: step.status, output: step.output, errorText: step.errorText)
            }
            message.plan = AIPlan(id: p.id, title: p.title, intro: p.intro, steps: steps,
                                  state: p.state == .running ? .stopped : p.state,
                                  userRequest: p.userRequest, contextMarkdown: "", target: p.target)
        }
        return message
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func toDomain(_ stored: StoredConversation) -> AIConversation {
        AIConversation(id: stored.id,
                       title: stored.title,
                       updatedAt: stored.updatedAt,
                       messages: stored.messages.map { message(from: $0) },
                       scope: stored.scope)
    }

    private func toStored(_ conversation: AIConversation) -> StoredConversation {
        StoredConversation(schemaVersion: 2,
                           id: conversation.id,
                           title: conversation.title,
                           updatedAt: conversation.updatedAt,
                           scope: conversation.scope,
                           messages: conversation.messages.map { stored($0) })
    }

    private func writeConversationFiles(_ conversations: [StoredConversation]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for conversation in conversations {
            let data = try encoder().encode(conversation)
            try AtomicFile.write(data, to: conversationURL(conversation.id))
        }
        // 删除不在当前列表中的旧会话文件（超出保留数量或已删除）。
        let keep = Set(conversations.map { "\($0.id).json" })
        if let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json"
                && file.lastPathComponent != "index.json"
                && file.lastPathComponent != "conversations.json"
                && !keep.contains(file.lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }
    }

    func load() -> (conversations: [AIConversation], currentID: String?) {
        let fm = FileManager.default
        var stored: [StoredConversation] = []
        var hasPerFileFormat = fm.fileExists(atPath: indexURL.path)
        if let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json"
                && file.lastPathComponent != "index.json"
                && file.lastPathComponent != "conversations.json" {
                hasPerFileFormat = true
                if let data = try? Data(contentsOf: file),
                   let conversation = try? decoder().decode(StoredConversation.self, from: data) {
                    stored.append(conversation)
                }
            }
        }
        if hasPerFileFormat {
            let currentID = (try? Data(contentsOf: indexURL))
                .flatMap { try? decoder().decode(StoredIndex.self, from: $0) }?.currentID
            let conversations = stored.map { toDomain($0) }.sorted { $0.updatedAt > $1.updatedAt }
            return (conversations, currentID)
        }
        // 旧版单文件：读取后自动拆分，保留读取结果。
        guard let data = try? Data(contentsOf: legacyURL),
              let session = try? decoder().decode(StoredSession.self, from: data) else {
            return ([], nil)
        }
        let legacyStored = session.conversations.map { conversation in
            StoredConversation(schemaVersion: 2,
                               id: conversation.id,
                               title: conversation.title,
                               updatedAt: conversation.updatedAt,
                               scope: conversation.scope,
                               messages: conversation.messages)
        }
        if !legacyStored.isEmpty || session.currentID != nil {
            try? writeConversationFiles(legacyStored)
            if let indexData = try? encoder().encode(StoredIndex(schemaVersion: 2, currentID: session.currentID)) {
                try? AtomicFile.write(indexData, to: indexURL)
            }
            try? fm.removeItem(at: legacyURL)
        }
        let conversations = legacyStored.map { toDomain($0) }
        return (conversations, session.currentID)
    }

    func save(conversations: [AIConversation], currentID: String?) throws {
        let storedConversations = conversations.map { toStored($0) }
        try writeConversationFiles(storedConversations)
        let data = try encoder().encode(StoredIndex(schemaVersion: 2, currentID: currentID))
        try AtomicFile.write(data, to: indexURL)
    }
}
