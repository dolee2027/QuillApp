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

import Testing
import Foundation
@testable import QuietWrite
import QuietWriteCore

@Suite("AI Conversation Storage")
struct AIConversationStoreTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-ai-conv-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func splitsConversationsIntoPerIDFilesWithScope() throws {
        let dir = tempDir().appendingPathComponent("ai", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let store = AIConversationStore(directory: dir)
        let conv = AIConversation(id: "conv_a",
                                  title: "资料讨论",
                                  updatedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                  messages: [AIMessage(id: "m1", role: .user, text: "你好")],
                                  scope: AIConversationScope(area: "research", nodeID: "note_1"))
        try store.save(conversations: [conv], currentID: conv.id)

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(files.contains("conv_a.json"))
        #expect(files.contains("index.json"))
        #expect(files.contains("conversations.json") == false)

        let loaded = AIConversationStore(directory: dir).load()
        #expect(loaded.currentID == conv.id)
        #expect(loaded.conversations.count == 1)
        #expect(loaded.conversations.first?.title == "资料讨论")
        #expect(loaded.conversations.first?.messages.first?.text == "你好")
        #expect(loaded.conversations.first?.scope == AIConversationScope(area: "research", nodeID: "note_1"))
    }

    @Test func migratesLegacySingleFileIntoPerIDFiles() throws {
        let dir = tempDir().appendingPathComponent("ai", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy: [String: Any] = [
            "currentID": "conv_old",
            "conversations": [[
                "id": "conv_old",
                "title": "旧会话",
                "updatedAt": "2026-12-20T08:00:00Z",
                "messages": [[
                    "id": "m1",
                    "role": "user",
                    "text": "旧消息",
                    "contextChips": [],
                ]],
            ]],
        ]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        try data.write(to: dir.appendingPathComponent("conversations.json"))

        let store = AIConversationStore(directory: dir)
        let loaded = store.load()
        #expect(loaded.currentID == "conv_old")
        #expect(loaded.conversations.first?.title == "旧会话")
        #expect(loaded.conversations.first?.messages.first?.text == "旧消息")

        // 旧单文件已拆分并移除；再次读取从独立文件恢复。
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(files.contains("conv_old.json"))
        #expect(files.contains("index.json"))
        #expect(files.contains("conversations.json") == false)
        let again = AIConversationStore(directory: dir).load()
        #expect(again.currentID == "conv_old")
        #expect(again.conversations.count == 1)
    }
}
