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

@Suite("Research Sorting")
struct ResearchSortingTests {
    private func note(_ id: String, _ title: String, day: Int) -> Note {
        Note(id: id,
             title: title,
             project: "res_test",
             folder: "",
             createdAt: Date(timeIntervalSince1970: TimeInterval(day) * 86_400))
    }

    @Test func naturalAndNameDifferOnNumbers() {
        let notes = [
            note("a", "书札10：J", day: 1),
            note("b", "书札2：B", day: 2),
            note("c", "书札1：A", day: 3),
        ]
        let natural = ResearchSorting.sortedNotes(notes, field: .natural, ascending: true)
        #expect(natural.map(\.id) == ["c", "b", "a"])
        let byName = ResearchSorting.sortedNotes(notes, field: .name, ascending: true)
        #expect(byName.map(\.id) == ["c", "a", "b"])
        let naturalDesc = ResearchSorting.sortedNotes(notes, field: .natural, ascending: false)
        #expect(naturalDesc.map(\.id) == ["a", "b", "c"])
    }

    @Test func createdSortsByDateAndRespectsDirection() {
        let notes = [
            note("a", "C", day: 1),
            note("b", "A", day: 3),
            note("c", "B", day: 2),
        ]
        let asc = ResearchSorting.sortedNotes(notes, field: .created, ascending: true)
        #expect(asc.map(\.id) == ["a", "c", "b"])
        let desc = ResearchSorting.sortedNotes(notes, field: .created, ascending: false)
        #expect(desc.map(\.id) == ["b", "c", "a"])
    }

    @Test func equalKeysUseStableTieBreak() {
        let older = note("a", "同名", day: 1)
        let newer = note("b", "同名", day: 1)
        for field in ResearchSortField.allCases {
            for ascending in [true, false] {
                let sorted = ResearchSorting.sortedNotes([newer, older], field: field, ascending: ascending)
                #expect(sorted.map(\.id) == ["a", "b"])
            }
        }
    }

    @Test func emptyTitleFallsBackToDisplayTitle() {
        let blank = Note(id: "z", title: "", project: "res_test", folder: "",
                         createdAt: Date(timeIntervalSince1970: 0), body: "书札3：正文首行")
        let titled = note("a", "书札1：A", day: 1)
        let natural = ResearchSorting.sortedNotes([blank, titled], field: .natural, ascending: true)
        #expect(natural.first?.id == "a")
    }

    @Test func settingsSortDefaultsAndLegacyDecode() throws {
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{\"theme\":\"ink\"}".utf8))
        #expect(legacy.researchSortField == .natural)
        #expect(legacy.researchSortAscending == true)

        var edited = legacy
        edited.researchSortField = .created
        edited.researchSortAscending = false
        let data = try JSONEncoder().encode(edited)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(back.researchSortField == .created)
        #expect(back.researchSortAscending == false)

        #expect(ResearchSortField.natural.defaultAscending == true)
        #expect(ResearchSortField.name.defaultAscending == true)
        #expect(ResearchSortField.created.defaultAscending == false)
    }
}
