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
import AppKit
@testable import QuietWrite
import QuietWriteCore

@MainActor
@Suite("Support panel derivation")
struct SupportPanelTests {
    private struct TempHost {
        let model: AppModel
        let root: URL
        let previousRoot: String?

        func cleanup() {
            if let previousRoot {
                UserDefaults.standard.set(previousRoot, forKey: LibraryLayout.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LibraryLayout.defaultsKey)
            }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeHost() -> TempHost {
        // 测试进程不访问系统钥匙串，避免 swift test 弹出密码授权框。
        KeychainStore.enableInMemoryStoreForTesting()
        _ = NSApplication.shared
        let previous = UserDefaults.standard.string(forKey: LibraryLayout.defaultsKey)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-support-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return TempHost(model: AppModel(), root: root, previousRoot: previous)
    }

    private func locatedCitation(noteID: String, noteTitle: String, excerpt: String) -> CitationRef {
        let hash = CitationExcerpt.make(from: excerpt)?.hash
        return CitationRef(noteID: noteID,
                           label: CitationResolver.displayLabel(title: noteTitle),
                           excerpt: excerpt,
                           excerptHash: hash)
    }

    @Test func usedAndPendingAreDerivedFromDocumentCitations() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let note = Note(id: "n1", title: "深度工作", body: "一段话引用片段后文")
        model.notes = [note]
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        let located = locatedCitation(noteID: "n1", noteTitle: "深度工作", excerpt: "引用片段")
        let changed = CitationRef(noteID: "n1", label: "〔《深度工作》〕", excerpt: "已经不存在的摘录", excerptHash: "old")
        let pending = CitationResolver.pending()
        let paragraph = Paragraph(style: .body, runs: [
            TextRun(text: "开头"),
            TextRun(text: located.label, attrs: InlineAttrs(citation: located)),
            TextRun(text: "中间"),
            TextRun(text: changed.label, attrs: InlineAttrs(citation: changed)),
            TextRun(text: pending.label, attrs: InlineAttrs(citation: pending))
        ])
        model.sectionDocs = ["s1": RichDoc(paragraphs: [paragraph])]

        let used = model.supportUsedCitations
        #expect(used.count == 2)
        #expect(used[0].status == .located)
        #expect(used[0].sectionTitle == "第一节")
        #expect(used[0].utf16Location == 2)
        #expect(used[0].label == "〔《深度工作》〕")
        #expect(used[0].excerpt == "引用片段")
        #expect(used[1].status == .changed)
        #expect(used[1].utf16Location == 2 + located.label.utf16.count + 2)

        let pendingItems = model.supportPendingItems
        #expect(pendingItems.count == 2)
        #expect(pendingItems[0].reason == .changed)
        #expect(pendingItems[1].reason == .pending)
    }

    @Test func missingNoteShowsInUsedAndPending() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        let citation = CitationRef(noteID: "ghost", label: "〔《旧书》〕", excerpt: "摘录", excerptHash: "h")
        let paragraph = Paragraph(style: .body, runs: [TextRun(text: citation.label, attrs: InlineAttrs(citation: citation))])
        model.sectionDocs = ["s1": RichDoc(paragraphs: [paragraph])]

        #expect(model.supportUsedCitations.first?.status == .missingNote)
        #expect(model.supportPendingItems.first?.reason == .missingNote)
        #expect(model.supportPendingItems.first?.label == "〔《旧书》〕")
    }

    @Test func legacyCitationCountsAsUsedButNotPending() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        let note = Note(id: "n1", title: "书", body: "正文")
        model.notes = [note]
        model.outline = [OutlineNode(id: "s1", title: "第一节", kind: .section)]
        let legacy = CitationRef(noteID: "n1", label: "〔《书》〕")
        let paragraph = Paragraph(style: .body, runs: [TextRun(text: legacy.label, attrs: InlineAttrs(citation: legacy))])
        model.sectionDocs = ["s1": RichDoc(paragraphs: [paragraph])]

        #expect(model.supportUsedCitations.first?.status == .legacy)
        #expect(model.supportPendingItems.isEmpty)
    }

    @Test func conventionsCrudPersistsInSupportState() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        #expect(model.addConvention(text: "   ", scope: .work) == false)
        #expect(model.addConvention(text: "少用形容词，多用具体名词。", scope: .work))
        #expect(model.support.conventions.count == 1)
        let id = model.support.conventions[0].id
        #expect(model.support.conventions[0].isEnabled)

        model.updateConvention(id: id, isEnabled: false)
        #expect(model.support.conventions[0].isEnabled == false)

        model.updateConvention(id: id, text: "少用形容词。", scope: .section(nodeID: "s1"))
        #expect(model.support.conventions[0].text == "少用形容词。")
        #expect(model.support.conventions[0].scope == .section(nodeID: "s1"))
        #expect(model.support.conventions(for: "s1").isEmpty == true)
        model.updateConvention(id: id, isEnabled: true)
        #expect(model.support.conventions(for: "s1").count == 1)
        #expect(model.support.conventions(for: "s2").isEmpty)

        model.deleteConvention(id: id)
        #expect(model.support.conventions.isEmpty)
    }

    @Test func candidateCitationUsesCurrentNoteTitle() {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        model.notes = [Note(id: "n1", title: "文心", body: "文章有法，而无定法。")]
        let candidate = SupportCandidate(noteID: "n1", excerpt: "文章有法，而无定法。", locator: CitationLocator(paragraphID: "p1", charStart: 0, charEnd: 10), sectionID: "s1")
        let citation = model.citation(for: candidate)
        #expect(citation.label == "〔《文心》〕")
        #expect(citation.excerpt == "文章有法，而无定法。")
        #expect(citation.excerptHash == candidate.excerptHash)
        #expect(citation.locator?.paragraphID == "p1")
        #expect(model.supportNoteTitle(for: "n1") == "文心")

        model.support.candidates = [candidate]
        model.removeSupportCandidate(id: candidate.id)
        #expect(model.support.candidates.isEmpty)
    }
}
