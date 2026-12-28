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

/// 把 AI 会话持久化到当前工程包的 `.quietwrite/ai/conversations.json`。
/// 只保存文本与轻量摘要，不保存附件正文 / 图片数据 / 计划上下文快照，避免会话文件膨胀。
final class AIConversationStore {
    let url: URL

    init(url: URL) {
        self.url = url
    }

    private struct StoredSession: Codable {
        var currentID: String?
        var conversations: [StoredConversation]
    }

    private struct StoredConversation: Codable {
        var id: String
        var title: String
        var updatedAt: Date
        var messages: [StoredMessage]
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
                                          titleOverride: s.titleOverride)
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
                             retryMode: message.retryMode)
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
                                            titleOverride: s.titleOverride)
        }
        message.mode = stored.mode
        message.contextChips = stored.contextChips
        message.capturedTarget = stored.capturedTarget
        message.retryRequest = stored.retryRequest
        message.retryMode = stored.retryMode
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

    func load() -> (conversations: [AIConversation], currentID: String?) {
        guard let data = try? Data(contentsOf: url) else { return ([], nil) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let session = try? decoder.decode(StoredSession.self, from: data) else {
            return ([], nil)
        }
        let conversations = session.conversations.map { stored in
            AIConversation(id: stored.id,
                           title: stored.title,
                           updatedAt: stored.updatedAt,
                           messages: stored.messages.map { message(from: $0) })
        }
        return (conversations, session.currentID)
    }

    func save(conversations: [AIConversation], currentID: String?) throws {
        let storedConversations = conversations.map { conversation in
            StoredConversation(id: conversation.id,
                               title: conversation.title,
                               updatedAt: conversation.updatedAt,
                               messages: conversation.messages.map { stored($0) })
        }
        let session = StoredSession(currentID: currentID, conversations: storedConversations)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(session)
        try AtomicFile.write(data, to: url)
    }
}
