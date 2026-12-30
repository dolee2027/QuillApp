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

@Suite("Inline collaboration state machine")
struct InlineCollaborationTests {
    private func session() -> InlineSession {
        let target = AICapturedTarget(location: 0, length: 4, originalText: "测试段落", revision: 1, sectionIDs: ["s1"])
        return InlineSession(target: target, anchor: CGPoint(x: 10, y: 20))
    }

    private func snippet(_ id: Int64, _ text: String) -> RetrievedSnippet {
        RetrievedSnippet(chunkID: id, noteID: "note_\(id)", book: "书", author: "作者", page: "1",
                         text: text, score: 1, cosine: 0.9, paragraphID: "p1", charStart: 0, charEnd: text.utf16.count)
    }

    @Test func commandNavigationAndStart() {
        var s = session()
        #expect(s.handle(.down) == .none)
        #expect(s.highlightedAction == .ponder)
        #expect(s.handle(.up) == .none)
        #expect(s.highlightedAction == .findAccumulation)

        let run = s.handle(.digit(3))
        #expect(run == .run(.polish))
        #expect(s.phase == .running)
        #expect(s.action == .polish)

        let cancel = s.handle(.escape)
        #expect(cancel == .cancelRun)
        #expect(s.phase == .command)
        #expect(s.streamText == "")

        s.input = "只改前半句"
        let submit = s.handle(.submit)
        #expect(submit == .run(.polish))
    }

    @Test func commandEscapeCloses() {
        var s = session()
        #expect(s.handle(.escape) == .close)
    }

    @Test func resultsNavigationAndActions() {
        var s = session()
        s.action = .findAccumulation
        s.phase = .results
        s.results = [snippet(1, "第一条片段"), snippet(2, "第二条片段")]
        s.highlightedResult = 0

        #expect(s.handle(.down) == .none)
        #expect(s.highlightedResult == 1)
        #expect(s.handle(.up) == .none)
        #expect(s.highlightedResult == 0)

        #expect(s.handle(.submit) == .insertResultCitation(0))
        #expect(s.handle(.leaveToSection) == .saveResultCandidate(0))
        #expect(s.handle(.viewOriginal) == .openResult(0))

        #expect(s.handle(.escape) == .none)
        #expect(s.phase == .command)
    }

    @Test func emptyResultsIgnoreActions() {
        var s = session()
        s.phase = .results
        s.emptyReason = .noResults
        #expect(s.handle(.submit) == .none)
        #expect(s.handle(.viewOriginal) == .none)
        #expect(s.handle(.leaveToSection) == .none)
        #expect(s.handle(.down) == .none)
    }

    @Test func previewAcceptsOnSubmitAndDiscardsOnEscape() {
        var s = session()
        s.phase = .preview
        s.suggestion = Suggestion(action: .improve,
                                  originalText: "测试段落",
                                  replacement: "测试过的段落",
                                  usedNoteIDs: [],
                                  explanation: "改了措辞",
                                  rangeLocation: 0,
                                  rangeLength: 4,
                                  revision: 1,
                                  sectionIDs: ["s1"])
        #expect(s.handle(.submit) == .acceptSuggestion)
        #expect(s.handle(.escape) == .none)
        #expect(s.phase == .command)
        #expect(s.suggestion == nil)
    }

    @Test func verificationNavigationAndInsert() {
        var s = session()
        s.action = .verify
        s.phase = .verification
        s.verificationSources = [
            SentSource(noteID: "note_1", label: "〔《甲》〕", excerpt: "一", excerptHash: "h1"),
            SentSource(noteID: "note_2", label: "〔《乙》〕", excerpt: "二", excerptHash: "h2")
        ]
        #expect(s.handle(.down) == .none)
        #expect(s.highlightedSource == 1)
        #expect(s.handle(.submit) == .insertVerificationCitation(1))
        #expect(s.handle(.viewOriginal) == .openVerificationSource(1))
        #expect(s.handle(.escape) == .none)
        #expect(s.phase == .command)
    }

    @Test func errorRetriesLastAction() {
        var s = session()
        s.action = .verify
        s.phase = .error
        s.errorText = "超时"
        let retry = s.handle(.submit)
        #expect(retry == .run(.verify))
        #expect(s.phase == .running)
        #expect(s.errorText == nil)

        s.phase = .error
        s.errorText = "超时"
        #expect(s.handle(.escape) == .none)
        #expect(s.phase == .command)
        #expect(s.errorText == nil)
    }

    @Test func discussionSubmitCloses() {
        var s = session()
        s.action = .ponder
        s.phase = .discussion
        #expect(s.handle(.submit) == .close)
        #expect(s.handle(.escape) == .none)
        #expect(s.phase == .command)
    }
}
