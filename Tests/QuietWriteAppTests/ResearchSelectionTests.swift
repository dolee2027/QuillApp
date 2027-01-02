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
@Suite("Research sidebar selection")
struct ResearchSelectionTests {
    @Test func singleNoteSelectsOnlyThatNoteRow() {
        let model = AppModel()
        let note = Note(id: "n1", title: "思考，快与慢", project: "res", folder: "临时/临时笔记")
        model.workspace = .note(note.id)
        model.currentResearchFolder = note.folder
        model.noteDraft = note
        model.noteSessionIDs = [note.id]
        model.noteSessionTitle = nil
        model.noteSessionFolder = nil

        #expect(model.isNoteRowSelected(note.id))
        #expect(!model.isResearchFolderSelected("临时"))
        #expect(!model.isResearchFolderSelected("临时/临时笔记"))
    }

    @Test func folderSessionSelectsOnlyFolderRow() {
        let model = AppModel()
        let note = Note(id: "n1", title: "思考，快与慢", project: "res", folder: "临时/临时笔记")
        model.workspace = .note(note.id)
        model.currentResearchFolder = "临时"
        model.noteDraft = note
        model.noteSessionIDs = [note.id, "n2"]
        model.noteSessionTitle = "临时"
        model.noteSessionFolder = "临时"

        #expect(model.isResearchFolderSelected("临时"))
        #expect(!model.isNoteRowSelected(note.id))
        #expect(!model.isNoteRowSelected("n2"))
    }

    @Test func multiNoteSessionSelectsOnlyNoteRows() {
        let model = AppModel()
        let first = Note(id: "n1", title: "文心", project: "res", folder: "读书笔记")
        let second = Note(id: "n2", title: "娱乐至死", project: "res", folder: "读书笔记")
        model.workspace = .note(first.id)
        model.currentResearchFolder = "读书笔记"
        model.noteDraft = first
        model.noteSessionIDs = [first.id, second.id]
        model.noteSessionTitle = nil
        model.noteSessionFolder = nil

        #expect(model.isNoteRowSelected(first.id))
        #expect(model.isNoteRowSelected(second.id))
        #expect(!model.isResearchFolderSelected("读书笔记"))
    }

    @Test func writingWorkspaceSelectsOnlyCurrentFolder() {
        let model = AppModel()
        model.workspace = .writing
        model.currentResearchFolder = "读书笔记"

        #expect(model.isResearchFolderSelected("读书笔记"))
        #expect(!model.isResearchFolderSelected("临时"))
        #expect(!model.isNoteRowSelected("n1"))
    }
}
