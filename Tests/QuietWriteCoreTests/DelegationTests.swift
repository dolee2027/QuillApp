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
@testable import QuietWriteCore

@Suite("Delegation policy and sent context manifest")
struct DelegationTests {
    @Test func delegatePoliciesSetRetrievalAndOutputDefaults() {
        let find = DelegatePolicy.policy(for: .findAccumulation)
        #expect(find.retrieval == .local(limit: 3))
        #expect(find.output == .sources)
        #expect(find.usesModel == false)
        #expect(find.includesNeighbors == false)

        let ponder = DelegatePolicy.policy(for: .ponder)
        #expect(ponder.retrieval == .none)
        #expect(ponder.output == .discussion)
        #expect(ponder.includesNeighbors == true)
        #expect(ponder.usesModel)

        let polish = DelegatePolicy.policy(for: .polish)
        #expect(polish.retrieval == .none)
        #expect(polish.output == .suggestion)
        #expect(polish.includesNeighbors)

        let verify = DelegatePolicy.policy(for: .verify)
        #expect(verify.retrieval == .local(limit: 3))
        #expect(verify.output == .verification)
        #expect(verify.usesModel)

        for delegate in QuickDelegate.allCases {
            #expect(QuickDelegate.forDigit(delegate.digit) == delegate)
            #expect(delegate.digit >= 1 && delegate.digit <= 4)
        }
    }

    @Test func manifestSanitizesCitationsAgainstSentSourcesOnly() {
        let manifest = SentContextManifest(sources: [
            SentSource(noteID: "note_1", label: "〔《深度工作》〕", excerpt: "注意力是稀缺资源", excerptHash: "h1")
        ])
        let raw = "结论{{cite:note_1}}成立，但{{cite:note_2}}没送出。"
        let cleaned = SuggestionParser.sanitizeCitations(in: raw, manifest: manifest)
        #expect(cleaned == "结论{{cite:note_1}}成立，但没送出。")
    }

    @Test func manifestBuiltFromMaterialsAndAttachments() {
        let note1 = Note(id: "note_1", title: "深度工作", body: "注意力是稀缺资源")
        let note2 = Note(id: "note_2", title: "文心", body: "文章有法，而无定法。")
        let notesByID = ["note_1": note1, "note_2": note2]
        let material = RetrievedSnippet(chunkID: 1, noteID: "note_1", book: "深度工作", author: "Cal Newport",
                                        page: "87", text: "注意力是稀缺资源", score: 1, cosine: 0.8,
                                        paragraphID: "p3", charStart: 5, charEnd: 13)
        let attachment = AIContextAttachment(kind: L("资料"), title: "文心", content: "文章有法，而无定法。", noteID: "note_2")
        let manifest = SentContextManifest.make(materials: [material], attachments: [attachment], notesByID: notesByID)

        #expect(manifest.sources.count == 2)
        #expect(manifest.noteIDs == ["note_1", "note_2"])
        let first = manifest.source(for: "note_1")
        #expect(first?.excerpt == "注意力是稀缺资源")
        #expect(first?.locator?.paragraphID == "p3")
        #expect(first?.citation.excerptHash == CitationExcerpt.make(from: "注意力是稀缺资源")?.hash)
        #expect(first?.citation.locator?.charStart == 5)
        let second = manifest.source(for: "note_2")
        #expect(second?.truncated == false)
        #expect(second?.citation.excerpt == "文章有法，而无定法。")
        let map = manifest.citationsByNoteID()
        #expect(map["note_1"]?.label == CitationResolver.displayLabel(title: "深度工作"))
    }

    @Test func manifestAndSuggestionRoundTripThroughJSON() throws {
        let manifest = SentContextManifest(sources: [
            SentSource(noteID: "note_1", label: "〔《文心》〕", excerpt: "文章有法，而无定法。",
                       excerptHash: "abc", locator: CitationLocator(paragraphID: "p1", charStart: 0, charEnd: 8), truncated: true)
        ])
        let data = try JSONCoding.encode(manifest)
        let decoded = try JSONCoding.decode(SentContextManifest.self, from: data)
        #expect(decoded == manifest)
    }

    @Test func contextBuilderInjectsOnlyEnabledConventions() {
        let enabled = WritingConvention(text: "少用形容词，多用具体名词。", scope: .work, isEnabled: true)
        let disabled = WritingConvention(text: "这条已关闭。", scope: .work, isEnabled: false)
        let context = SelectionContext(projectName: "书稿", sectionTitle: "第一节",
                                       targetText: "目标段落。", conventions: [enabled, disabled])
        let built = ContextBuilder.build(context)
        #expect(built.contains("### 写作约定"))
        #expect(built.contains("- 少用形容词，多用具体名词。"))
        #expect(!built.contains("这条已关闭。"))
    }

    @Test func contextBuilderOmitsConventionsWhenNone() {
        let context = SelectionContext(projectName: "书稿", sectionTitle: "第一节", targetText: "目标段落。")
        let built = ContextBuilder.build(context)
        #expect(!built.contains("写作约定"))
    }

    @Test func delegatePromptsMatchTheirOutput() {
        let polishSystem = PromptTemplates.delegateSystemPrompt(.polish)
        #expect(polishSystem.contains("\"replacement\""))
        let verifyPrompt = PromptTemplates.delegateUserPrompt(delegate: .verify, contextMarkdown: "上下文")
        #expect(verifyPrompt.contains("可引用材料"))
        let ponderPrompt = PromptTemplates.delegateUserPrompt(delegate: .ponder, contextMarkdown: "上下文")
        #expect(!ponderPrompt.contains("replacement"))
        let verifySystem = PromptTemplates.delegateSystemPrompt(.verify)
        #expect(verifySystem.contains("不得编造"))
    }
}
