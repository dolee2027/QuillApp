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
import CoreGraphics
import Foundation
@testable import QuietWrite

@Suite("Selection prompt placement")
struct SelectionPromptTests {

    private let container = CGSize(width: 600, height: 400)
    private let prompt = CGSize(width: 180, height: 30)

    @Test("Forward drag anchors the prompt below the selection end")
    func forwardPrefersBelow() {
        let line = CGRect(x: 40, y: 100, width: 300, height: 22)
        let glyph = CGRect(x: 200, y: 100, width: 8, height: 22)
        let result = SelectionPromptPlacement.solve(
            lineRect: line, glyphRect: glyph, containerSize: container, promptSize: prompt, forward: true
        )
        #expect(result.isAbove == false)
        #expect(abs(result.origin.y - (line.maxY + SelectionPromptPlacement.gap)) < 0.01)
        #expect(result.origin.x >= SelectionPromptPlacement.edge)
    }

    @Test("Backward drag anchors the prompt above the selection start")
    func backwardPrefersAbove() {
        let line = CGRect(x: 40, y: 200, width: 300, height: 22)
        let glyph = CGRect(x: 80, y: 200, width: 8, height: 22)
        let result = SelectionPromptPlacement.solve(
            lineRect: line, glyphRect: glyph, containerSize: container, promptSize: prompt, forward: false
        )
        #expect(result.isAbove == true)
        #expect(abs(result.origin.y - (line.minY - SelectionPromptPlacement.gap - prompt.height)) < 0.01)
    }

    @Test("Horizontal position is centered on the glyph and clamped to the container")
    func clampsHorizontally() {
        let line = CGRect(x: 0, y: 100, width: 600, height: 20)
        let leftGlyph = CGRect(x: 0, y: 100, width: 6, height: 20)
        let left = SelectionPromptPlacement.solve(
            lineRect: line, glyphRect: leftGlyph, containerSize: container, promptSize: prompt, forward: true
        )
        #expect(left.origin.x == SelectionPromptPlacement.edge)

        let rightGlyph = CGRect(x: 594, y: 100, width: 6, height: 20)
        let right = SelectionPromptPlacement.solve(
            lineRect: line, glyphRect: rightGlyph, containerSize: container, promptSize: prompt, forward: true
        )
        #expect(abs(right.origin.x - (container.width - prompt.width - SelectionPromptPlacement.edge)) < 0.01)
    }

    @Test("Prompt flips sides when the preferred side lacks room")
    func flipsWhenNoRoom() {
        let bottomLine = CGRect(x: 40, y: 380, width: 300, height: 20)
        let bottomGlyph = CGRect(x: 100, y: 380, width: 8, height: 20)
        let belowNoRoom = SelectionPromptPlacement.solve(
            lineRect: bottomLine, glyphRect: bottomGlyph, containerSize: container, promptSize: prompt, forward: true
        )
        #expect(belowNoRoom.isAbove == true)

        let topLine = CGRect(x: 40, y: 0, width: 300, height: 20)
        let topGlyph = CGRect(x: 100, y: 0, width: 8, height: 20)
        let aboveNoRoom = SelectionPromptPlacement.solve(
            lineRect: topLine, glyphRect: topGlyph, containerSize: container, promptSize: prompt, forward: false
        )
        #expect(aboveNoRoom.isAbove == false)
    }

    @Test("Direction is derived from where the mouse went down")
    func directionFromMouseDown() {
        let range = NSRange(location: 10, length: 8)
        #expect(SelectionPromptPlacement.isForward(mouseDownIndex: 10, selection: range))
        #expect(SelectionPromptPlacement.isForward(mouseDownIndex: 17, selection: range) == false)
        #expect(SelectionPromptPlacement.isForward(mouseDownIndex: 18, selection: range) == false)
    }
}
