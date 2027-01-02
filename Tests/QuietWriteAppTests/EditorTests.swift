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
@Suite("Editor")
struct EditorTests {
    static let settings = AppSettings()
    static let theme = AppTheme.paper

    private struct Harness {
        let controller: EditorController
        let textView: CompositionTextView
        let container: EditorContainerView
        let coordinator: EditorView.Coordinator
        let window: NSWindow
    }

    private func makeHarness() -> Harness {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let container = EditorContainerView(frame: frame)
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)

        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 100), textContainer: textContainer)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.drawsBackground = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.textContainerInset = NSSize(width: 0, height: 56)
        tv.configure(settings: Self.settings, theme: Self.theme)

        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)

        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container

        let controller = EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        coordinator.lastSettings = Self.settings
        coordinator.lastTheme = Self.theme
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)
        return Harness(controller: controller, textView: tv, container: container, coordinator: coordinator, window: window)
    }

    @Test func attributedCodecRoundTrip() {
        let doc1 = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .h1, text: "第一章"),
            Paragraph(id: "p2", style: .body, runs: [
                TextRun(text: "正文"),
                TextRun(text: "粗体", attrs: InlineAttrs(bold: true)),
                TextRun(text: "〔《书》p.1〕", attrs: InlineAttrs(citation: CitationRef(noteID: "n1", label: "〔《书》p.1〕"))),
            ]),
            Paragraph(id: "p3", style: .quote, text: "引文"),
        ])
        let doc2 = RichDoc()
        let merged = Scrivenings.merge([("s1", doc1), ("s2", doc2)])
        let attributed = AttributedCodec.build(merged: merged, settings: Self.settings, theme: Self.theme)
        let extracted = AttributedCodec.extract(from: attributed, sectionIDs: ["s1", "s2"], defaultSectionID: "s1")
        #expect(extracted.paragraphs.count == 4)
        let split = Scrivenings.split(extracted, sectionIDs: ["s1", "s2"])
        let back1 = split["s1"]!
        #expect(back1.paragraphs.count == 3)
        #expect(back1.paragraphs[0].style == .h1)
        #expect(back1.paragraphs[0].text == "第一章")
        #expect(back1.paragraphs[1].style == .body)
        #expect(back1.paragraphs[1].text == "正文粗体〔《书》p.1〕")
        #expect(back1.paragraphs[1].runs.contains(where: { $0.attrs?.bold == true && $0.text == "粗体" }))
        #expect(back1.paragraphs[1].citations.first?.noteID == "n1")
        #expect(back1.paragraphs[2].style == .quote)
        #expect(split["s2"]?.paragraphs.count == 1)
        #expect(split["s2"]?.paragraphs[0].text == "")
    }

    @Test func headingStyleOnEmptyDocumentAndAfterReturn() {
        let h = makeHarness()
        let empty = Scrivenings.merge([("s1", RichDoc())])
        h.controller.present(merged: empty, sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        #expect(h.textView.string.isEmpty)

        h.textView.setSelectedRange(NSRange(location: 0, length: 0))
        h.textView.applyParagraphStyle(.h1)
        h.textView.insertText("标题", replacementRange: h.textView.selectedRange())
        h.textView.insertNewline(nil)
        h.textView.insertText("正文", replacementRange: h.textView.selectedRange())

        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs.count == 2)
        #expect(merged.paragraphs[0].paragraph.style == .h1)
        #expect(merged.paragraphs[0].paragraph.text == "标题")
        #expect(merged.paragraphs[0].sectionID == "s1")
        #expect(merged.paragraphs[1].paragraph.style == .body)
        #expect(merged.paragraphs[1].paragraph.text == "正文")
        #expect(h.controller.headings.count == 1)
        #expect(h.controller.headings.first?.title == "标题")
        #expect(h.controller.wordCount == 4)
        #expect(h.controller.docRevision > 0)
    }

    @Test func switchingSessionKeepsEditorAttached() {
        let h = makeHarness()
        let doc1 = RichDoc(paragraphs: [Paragraph(style: .body, text: "第一节内容")])
        h.controller.present(merged: Scrivenings.merge([("s1", doc1)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        #expect(h.textView.string == "第一节内容")
        #expect(h.controller.textView === h.textView)

        var changed: MergedDoc?
        h.controller.onDocumentChanged = { changed = $0 }

        // Switching sections presents a new document without detaching the controller.
        let doc2 = RichDoc(paragraphs: [Paragraph(style: .body, text: "第二节内容")])
        h.controller.present(merged: Scrivenings.merge([("s2", doc2)]), sectionIDs: ["s2"], settings: Self.settings, theme: Self.theme)
        #expect(h.controller.textView === h.textView)
        #expect(h.textView.string == "第二节内容")
        #expect(h.controller.docRevision == 0)

        h.textView.insertText("续写", replacementRange: h.textView.selectedRange())
        #expect(changed != nil)
        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs.allSatisfy { $0.sectionID == "s2" })
        #expect(merged.flattened.plainText.contains("续写"))
    }

    @Test func paragraphStyleKeepsLeadingCitation() {
        let h = makeHarness()
        let citation = CitationRef(noteID: "n1", label: "〔《书》p.1〕")
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, runs: [
                TextRun(text: "〔《书》p.1〕", attrs: InlineAttrs(citation: citation)),
                TextRun(text: "正文"),
            ]),
        ])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        h.textView.setSelectedRange(NSRange(location: 0, length: 0))
        h.textView.applyParagraphStyle(.h2)
        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs[0].paragraph.style == .h2)
        #expect(merged.paragraphs[0].paragraph.citations.first?.noteID == "n1")
        #expect(merged.paragraphs[0].paragraph.text == "〔《书》p.1〕正文")
    }

    @Test func listStylesApplyAndRenderMarkersWithHangingIndent() throws {
        let h = makeHarness()
        let empty = Scrivenings.merge([("s1", RichDoc())])
        h.controller.present(merged: empty, sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        let tv = h.textView
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.applyParagraphStyle(.ordered)
        let longText = "深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺，同时也越来越有价值。"
        tv.insertText(longText, replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        tv.insertText("第二项", replacementRange: tv.selectedRange())

        let merged = try #require(h.controller.currentMerged())
        #expect(merged.paragraphs.count == 2)
        #expect(merged.paragraphs[0].paragraph.style == .ordered)
        #expect(merged.paragraphs[1].paragraph.style == .ordered)
        #expect(merged.paragraphs[0].paragraph.text == longText)
        #expect(merged.paragraphs[1].paragraph.text == "第二项")

        let storage = try #require(tv.textStorage)
        let layout = try #require(tv.layoutManager)
        let container = try #require(tv.textContainer)
        layout.ensureLayout(for: container)
        let ns = storage.string as NSString
        let firstPara = ns.paragraphRange(for: NSRange(location: 0, length: 0))
        let firstGlyphs = layout.glyphRange(forCharacterRange: firstPara, actualCharacterRange: nil)
        var lineStarts: [NSPoint] = []
        layout.enumerateLineFragments(forGlyphRange: firstGlyphs) { _, _, _, glyphs, _ in
            guard glyphs.length > 0 else { return }
            lineStarts.append(layout.location(forGlyphAt: glyphs.location))
        }
        // 长列表项会折成两行：首行正文与第二行首字在水平方向对齐（悬挂缩进）。
        #expect(lineStarts.count >= 2)
        let headIndent = (Self.settings.fontSize * 2.2).rounded()
        for point in lineStarts {
            #expect(abs(point.x - headIndent) < 0.6)
        }

        // 实际绘制验证：正文左侧留白区域出现列表标记，两段各一处。
        tv.frame = NSRect(x: 0, y: 0, width: 800, height: 420)
        tv.drawsBackground = true
        tv.backgroundColor = .white
        tv.needsDisplay = true
        layout.ensureLayout(for: container)
        tv.displayIfNeeded()
        let rep = try #require(tv.bitmapImageRepForCachingDisplay(in: tv.bounds))
        tv.cacheDisplay(in: tv.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / max(1, tv.bounds.width)
        let originX = tv.textContainerOrigin.x
        let x0 = max(0, Int((originX + 4) * scale))
        let x1 = min(rep.pixelsWide, Int((originX + headIndent - 4) * scale))
        var markedRows: [Int] = []
        for y in 0..<rep.pixelsHigh {
            var hasInk = false
            for x in x0..<x1 {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.alphaComponent > 0.2,
                   color.redComponent < 0.92 || color.greenComponent < 0.92 || color.blueComponent < 0.92 {
                    hasInk = true
                    break
                }
            }
            if hasInk { markedRows.append(y) }
        }
        var bands = 0
        var previousRow: Int? = nil
        for row in markedRows {
            if let prev = previousRow, row - prev > 2 { bands += 1 }
            previousRow = row
        }
        if previousRow != nil { bands += 1 }
        #expect(bands == 2)
    }

    @Test func applySuggestionReplacesAndValidates() {
        let h = makeHarness()
        let original = "原始段落。"
        let doc = RichDoc(paragraphs: [Paragraph(style: .body, text: original)])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        let range = NSRange(location: 0, length: (original as NSString).length)
        let note = Note(id: "n1", title: "书")
        let ok = h.controller.applySuggestion(replacement: "改写后的段落，见{{cite:n1}}。",
                                              in: range,
                                              expectedRevision: h.controller.docRevision,
                                              originalText: original,
                                              notesByID: ["n1": note])
        #expect(ok)
        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs[0].paragraph.text == "改写后的段落，见〔《书》〕。")
        #expect(merged.paragraphs[0].paragraph.citations.first?.noteID == "n1")
        #expect(merged.paragraphs[0].sectionID == "s1")

        // Stale revision is rejected.
        let stale = h.controller.applySuggestion(replacement: "不应被应用",
                                                 in: NSRange(location: 0, length: 3),
                                                 expectedRevision: 0,
                                                 originalText: "改写后",
                                                 notesByID: ["n1": note])
        #expect(stale == false)
    }

    @Test func findNavigateReplaceAndReplaceAll() throws {
        let h = makeHarness()
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, text: "苹果 香蕉 苹果"),
            Paragraph(id: "p2", style: .body, text: "Apple 苹果派"),
            Paragraph(id: "p3", style: .body, text: "苹果"),
        ])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]),
                             sectionIDs: ["s1"],
                             settings: Self.settings,
                             theme: Self.theme)
        h.controller.showFindBar()
        #expect(h.controller.isFindBarVisible)
        h.controller.updateFindQuery("苹果")
        #expect(h.controller.findMatchCount == 4)
        #expect(h.controller.findCurrentIndex == 0)
        #expect(h.textView.selectedRange() == NSRange(location: 0, length: 2))

        h.controller.findNext()
        #expect(h.controller.findCurrentIndex == 1)
        h.controller.findPrevious()
        #expect(h.controller.findCurrentIndex == 0)
        h.controller.findPrevious()
        #expect(h.controller.findCurrentIndex == 3)

        // 替换当前命中（定位回第一个再替换）。
        h.controller.findNext()
        #expect(h.controller.findCurrentIndex == 0)
        h.controller.replaceText = "梨"
        h.controller.replaceCurrentMatch()
        #expect(h.textView.string.hasPrefix("梨 香蕉 苹果"))
        #expect(h.controller.findMatchCount == 3)

        // 全部替换。
        h.controller.replaceAllMatches()
        #expect(h.textView.string == "梨 香蕉 梨\nApple 梨派\n梨")
        #expect(h.controller.findMatchCount == 0)

        // 大小写不敏感的英文查找。
        h.controller.updateFindQuery("apple")
        #expect(h.controller.findMatchCount == 1)
        h.controller.replaceText = "青苹果"
        h.controller.replaceAllMatches()
        #expect(h.textView.string.contains("青苹果 梨派"))
        #expect(h.controller.findMatchCount == 0)

        h.controller.hideFindBar()
        #expect(!h.controller.isFindBarVisible)
        #expect(h.controller.findMatchCount == 0)
    }

    @Test func tableRowAndColumnEditingPreservesContent() throws {
        let h = makeHarness()
        var paragraphs: [Paragraph] = [Paragraph(id: "pre", style: .body, text: "前")]
        for r in 0..<2 {
            for c in 0..<2 {
                paragraphs.append(Paragraph(id: "cell-\(r)-\(c)", style: .body, runs: [TextRun(text: "R\(r)C\(c)")], table: TableCellRef(tableID: "tbl1", row: r, column: c, rows: 2, columns: 2)))
            }
        }
        paragraphs.append(Paragraph(id: "post", style: .body, text: "后"))
        h.controller.present(merged: Scrivenings.merge([("s1", RichDoc(paragraphs: paragraphs))]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)

        func select(_ text: String) {
            let ns = h.textView.string as NSString
            let range = ns.range(of: text)
            #expect(range.location != NSNotFound)
            h.textView.setSelectedRange(NSRange(location: range.location + 1, length: 0))
        }
        func tableCells() -> [(text: String, ref: TableCellRef)] {
            h.controller.currentMerged()?.paragraphs.compactMap { mp -> (String, TableCellRef)? in
                guard let ref = mp.paragraph.table else { return nil }
                return (mp.paragraph.text, ref)
            } ?? []
        }

        select("R0C0")
        #expect(h.controller.editTable(.insertRowBelow))
        var cells = tableCells()
        #expect(cells.count == 6)
        #expect(cells.allSatisfy { $0.ref.rows == 3 && $0.ref.columns == 2 })
        #expect(Set(cells.map { "\($0.ref.row)-\($0.ref.column)" }).count == 6)
        #expect(cells.first(where: { $0.text == "R0C0" })?.ref.row == 0)
        #expect(cells.first(where: { $0.text == "R1C1" })?.ref.row == 2)
        #expect(h.controller.currentMerged()?.paragraphs.first?.paragraph.text == "前")
        #expect(h.controller.currentMerged()?.paragraphs.last?.paragraph.text == "后")

        select("R0C0")
        #expect(h.controller.editTable(.insertColumnRight))
        cells = tableCells()
        #expect(cells.count == 9)
        #expect(cells.allSatisfy { $0.ref.rows == 3 && $0.ref.columns == 3 })
        #expect(Set(cells.map { "\($0.ref.row)-\($0.ref.column)" }).count == 9)
        #expect(cells.first(where: { $0.text == "R0C0" })?.ref.column == 0)
        #expect(cells.first(where: { $0.text == "R0C1" })?.ref.column == 2)

        select("R1C1")
        #expect(h.controller.editTable(.deleteColumn))
        cells = tableCells()
        #expect(cells.count == 6)
        #expect(cells.allSatisfy { $0.ref.rows == 3 && $0.ref.columns == 2 })
        #expect(!cells.contains(where: { $0.text == "R1C1" }))
        #expect(cells.contains(where: { $0.text == "R0C0" }))

        select("R0C0")
        #expect(h.controller.editTable(.deleteRow))
        cells = tableCells()
        #expect(cells.count == 4)
        #expect(cells.allSatisfy { $0.ref.rows == 2 && $0.ref.columns == 2 })
        #expect(!cells.contains(where: { $0.text == "R0C0" }))

        // 单行单列时拒绝继续删除行/列，仍可插入列。
        let single = RichDoc(paragraphs: [
            Paragraph(id: "pre2", style: .body, text: "前"),
            Paragraph(id: "only", style: .body, runs: [TextRun(text: "唯一")], table: TableCellRef(tableID: "tbl2", row: 0, column: 0, rows: 1, columns: 1)),
            Paragraph(id: "post2", style: .body, text: "后"),
        ])
        h.controller.present(merged: Scrivenings.merge([("s1", single)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        select("唯一")
        #expect(!h.controller.editTable(.deleteRow))
        #expect(!h.controller.editTable(.deleteColumn))
        #expect(h.controller.editTable(.insertColumnLeft))
        cells = tableCells()
        #expect(cells.count == 2)
        #expect(cells.allSatisfy { $0.ref.columns == 2 && $0.ref.rows == 1 })
    }

    @Test func citationPayloadRoundTripPreservesExcerptHashLocatorAndPending() {
        let excerpt = "那一年，我越来越不相信报表上的增长"
        let hash = CitationExcerpt.hash(excerpt)
        let ref = CitationRef(noteID: "n1",
                              label: "〔《投资日记》〕",
                              excerpt: excerpt,
                              excerptHash: hash,
                              locator: CitationLocator(paragraphID: "p_src", charStart: 12, charEnd: 40))
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, runs: [
                TextRun(text: "前半句"),
                TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
                TextRun(text: "后半句"),
            ]),
            Paragraph(id: "p2", style: .body, runs: [
                TextRun(text: CitationResolver.pending().label, attrs: InlineAttrs(citation: CitationResolver.pending())),
            ]),
        ])
        let attributed = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]), settings: Self.settings, theme: Self.theme)
        let extracted = AttributedCodec.extract(from: attributed, sectionIDs: ["s1"], defaultSectionID: "s1")
        let p1 = extracted.paragraphs[0].paragraph
        let back = p1.citations.first
        #expect(back?.noteID == "n1")
        #expect(back?.excerpt == excerpt)
        #expect(back?.excerptHash == hash)
        #expect(back?.locator == ref.locator)
        #expect(back?.label == ref.label)
        #expect(p1.text == "前半句〔《投资日记》〕后半句")
        let p2 = extracted.paragraphs[1].paragraph
        #expect(p2.citations.first?.isPending == true)
        #expect(p2.citations.first?.noteID == "")
        #expect(p2.text == "〔待补出处〕")

        // 渲染时可按当前资料标题统一标签，而不改动已存摘录。
        let relabeled = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]),
                                              settings: Self.settings,
                                              theme: Self.theme,
                                              citationLabels: ["n1": "〔《新标题》〕"])
        let after = AttributedCodec.extract(from: relabeled, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[0].paragraph
        #expect(after.citations.first?.label == "〔《新标题》〕")
        #expect(after.citations.first?.excerpt == excerpt)
        #expect(after.citations.first?.noteID == "n1")
        #expect(after.text == "前半句〔《新标题》〕后半句")
    }

    @Test func insertCitationKeepsExcerptAndUndoesInOneStep() throws {
        let h = makeHarness()
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, text: "正文结尾")])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        let end = ("正文结尾" as NSString).length
        h.textView.setSelectedRange(NSRange(location: end, length: 0))
        let note = Note(id: "n1", title: "投资日记")
        let excerpt = "那一年，我越来越不相信报表上的增长。"
        #expect(h.controller.insertCitation(note, excerpt: excerpt, locator: CitationLocator(paragraphID: "p_src", charStart: 3, charEnd: 20)))
        let merged = try #require(h.controller.currentMerged())
        let citation = try #require(merged.paragraphs[0].paragraph.citations.first)
        #expect(citation.noteID == "n1")
        #expect(citation.label == "〔《投资日记》〕")
        #expect(citation.excerpt == "那一年，我越来越不相信报表上的增长。")
        #expect(citation.excerptHash == CitationExcerpt.hash("那一年，我越来越不相信报表上的增长。"))
        #expect(citation.locator?.paragraphID == "p_src")
        #expect(merged.paragraphs[0].paragraph.text == "正文结尾〔《投资日记》〕")

        // 单次撤销把引用一并删去
        h.textView.undoManager?.undo()
        let undone = try #require(h.controller.currentMerged())
        #expect(undone.paragraphs[0].paragraph.citations.isEmpty)
        #expect(undone.paragraphs[0].paragraph.text == "正文结尾")

        // 待补出处标记
        h.textView.setSelectedRange(NSRange(location: end, length: 0))
        #expect(h.controller.insertPendingSourceMarker())
        let pendingDoc = try #require(h.controller.currentMerged())
        #expect(pendingDoc.paragraphs[0].paragraph.citations.first?.isPending == true)
        #expect(pendingDoc.paragraphs[0].paragraph.text == "正文结尾〔待补出处〕")
    }

    @Test func updateCitationLabelPreservesExcerptAndKeepsSingleUndoHistory() throws {
        let h = makeHarness()
        let ref = CitationRef(noteID: "n1", label: "〔《旧名》〕", excerpt: "原文片段", excerptHash: CitationExcerpt.hash("原文片段"))
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, runs: [
            TextRun(text: "前面"),
            TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
        ])])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        #expect(h.controller.updateCitationLabel(noteID: "n1", newLabel: "〔《新名》〕"))
        let merged = try #require(h.controller.currentMerged())
        let citation = try #require(merged.paragraphs[0].paragraph.citations.first)
        #expect(citation.label == "〔《新名》〕")
        #expect(citation.excerpt == "原文片段")
        #expect(citation.excerptHash == CitationExcerpt.hash("原文片段"))
        #expect(merged.paragraphs[0].paragraph.text == "前面〔《新名》〕")
        // 不相关 noteID 不触发修改
        #expect(!h.controller.updateCitationLabel(noteID: "n2", newLabel: "〔《无关》〕"))
    }

    @Test func applySuggestionUsesProvidedCitationRefsInsteadOfGlobalNotes() throws {
        let h = makeHarness()
        let original = "原始段落。"
        let doc = RichDoc(paragraphs: [Paragraph(style: .body, text: original)])
        h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)
        let range = NSRange(location: 0, length: (original as NSString).length)
        let excerpt = "那一年，我越来越不相信报表上的增长"
        let sent = CitationRef(noteID: "n1", label: "〔《投资日记》〕", excerpt: excerpt, excerptHash: CitationExcerpt.hash(excerpt))
        let ok = h.controller.applySuggestion(replacement: "改写后的段落，见{{cite:n1}}。",
                                              in: range,
                                              expectedRevision: h.controller.docRevision,
                                              originalText: original,
                                              notesByID: ["n1": Note(id: "n1", title: "投资日记")],
                                              citations: ["n1": sent])
        #expect(ok)
        let merged = try #require(h.controller.currentMerged())
        let citation = try #require(merged.paragraphs[0].paragraph.citations.first)
        #expect(citation.excerpt == excerpt)
        #expect(citation.excerptHash == CitationExcerpt.hash(excerpt))
        #expect(merged.paragraphs[0].paragraph.text == "改写后的段落，见〔《投资日记》〕。")
    }
}

@MainActor
@Suite("Rich media")
struct RichMediaTests {
    static let settings = AppSettings()
    static let theme = AppTheme.paper

    private func tempDir(_ prefix: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeTestImage(width: Int, height: Int) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }

    @Test func imageAlignmentAndScaleCodec() {
        let assets = tempDir("qw-image-assets")
        defer { try? FileManager.default.removeItem(at: assets) }
        let ref = ImageRef(id: "img_test", filename: "img_test.png", scale: 0.5, naturalWidth: 1200, naturalHeight: 800)
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, text: "前文"),
            Paragraph(id: "p2", style: .body, alignment: .right, image: ref),
            Paragraph(id: "p3", style: .body, text: "后文"),
        ])
        let attributed = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]), settings: Self.settings, theme: Self.theme, assetsDir: assets)
        let extracted = AttributedCodec.extract(from: attributed, sectionIDs: ["s1"], defaultSectionID: "s1")
        #expect(extracted.paragraphs.count == 3)
        #expect(extracted.paragraphs[0].paragraph.text == "前文")
        #expect(extracted.paragraphs[1].paragraph.image == ref)
        #expect(extracted.paragraphs[1].paragraph.alignment == .right)
        #expect(extracted.paragraphs[1].paragraph.text == "")
        #expect(extracted.paragraphs[2].paragraph.text == "后文")

        let storage = NSTextStorage(attributedString: attributed)
        let imageLoc = ("前文\n" as NSString).length
        let caret = NSRange(location: imageLoc, length: 0)

        // 对齐：只有图片段落会变化，普通段落不受影响。
        #expect(AttributedCodec.applyImageAlignment(.center, in: storage, selection: NSRange(location: 0, length: 0)) == false)
        #expect(AttributedCodec.applyImageAlignment(.left, in: storage, selection: caret))
        let afterAlign = AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1")
        #expect(afterAlign.paragraphs[1].paragraph.alignment == .left)
        #expect(afterAlign.paragraphs[0].paragraph.alignment == nil)

        // 缩放：百分比 / 放大 / 缩小都相对当前显示大小；适应栏宽与原始大小不能超过栏宽。
        let maxWidth: CGFloat = 680
        let maxAllowed = 680.0 / 1200.0
        #expect(AttributedCodec.applyImageScale(.percent(0.25), in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - 0.125) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.enlarge, in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - 0.1375) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.shrink, in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - 0.125) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.percent(8.0), in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - maxAllowed) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.actualSize, in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - maxAllowed) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.percent(0.5), in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - maxAllowed * 0.5) < 0.0001)

        #expect(AttributedCodec.applyImageScale(.fitWidth, in: storage, selection: caret, maxWidth: maxWidth, assetsDir: assets))
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - maxAllowed) < 0.0001)
        #expect(AttributedCodec.applyImageScale(.fitWidth, in: storage, selection: NSRange(location: 0, length: 0), maxWidth: maxWidth, assetsDir: assets) == false)
    }

    @Test func imageScaleAtEndOfDocumentRespondsTo50Percent() {
        let assets = tempDir("qw-image-end")
        defer { try? FileManager.default.removeItem(at: assets) }
        let ref = ImageRef(id: "img_end", filename: "img_end.png", scale: 1.0, naturalWidth: 586, naturalHeight: 328)
        // 图片是最后一段，文本末尾没有换行——菜单点击位置常常落在文末。
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, text: "前文"),
            Paragraph(id: "p2", style: .body, alignment: .center, image: ref),
        ])
        let attributed = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]), settings: Self.settings, theme: Self.theme, assetsDir: assets)
        let storage = NSTextStorage(attributedString: attributed)
        let endCaret = NSRange(location: storage.length, length: 0)

        #expect(AttributedCodec.paragraphRanges(in: storage.string as NSString, range: endCaret).count == 1)
        #expect(AttributedCodec.applyImageAlignment(.right, in: storage, selection: endCaret))
        #expect(AttributedCodec.applyImageScale(.percent(0.5), in: storage, selection: endCaret, maxWidth: 680, assetsDir: assets))

        let extracted = AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1")
        let imagePara = extracted.paragraphs[1].paragraph
        #expect(imagePara.alignment == .right)
        #expect(abs((imagePara.image?.scale ?? 0) - 0.5) < 0.0001)
        #expect(abs((imagePara.image?.displayWidth ?? 0) - 293) < 0.01)
    }

    @Test func thumbnailCacheDownsamplesAndReusesImage() throws {
        let dir = tempDir("qw-thumb")
        defer { try? FileManager.default.removeItem(at: dir) }
        let image = makeTestImage(width: 1600, height: 900)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let url = dir.appendingPathComponent("large.png")
        try png.write(to: url)

        ImageThumbnailCache.shared.setLimitsForTesting(countLimit: 128, totalCostLimit: 256 * 1024 * 1024)
        defer { ImageThumbnailCache.shared.setLimitsForTesting(countLimit: 32, totalCostLimit: 48 * 1024 * 1024) }
        let first = try #require(ImageThumbnailCache.shared.image(at: url, maxPixel: 400))
        let second = try #require(ImageThumbnailCache.shared.image(at: url, maxPixel: 400))
        #expect(first === second)
        #expect(abs(first.size.width - 1600) < 1)
        #expect(abs(first.size.height - 900) < 1)
        #expect((first.representations.first as? NSBitmapImageRep)?.pixelsWide ?? 0 <= 400)
        let info = ImageThumbnailCache.pixelInfo(at: url)
        #expect(info?.width == 1600)
        #expect(info?.height == 900)
    }

    @Test func imageDialogScaleByIDUpdatesLaidOutSize() {
        let assets = tempDir("qw-image-dialog")
        defer { try? FileManager.default.removeItem(at: assets) }
        let ref = ImageRef(id: "img_dialog", filename: "img_dialog.png", scale: 1.0, naturalWidth: 586, naturalHeight: 328)
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .body, text: "前文"),
            Paragraph(id: "p2", style: .body, alignment: .center, image: ref),
        ])
        let attributed = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]), settings: Self.settings, theme: Self.theme, assetsDir: assets)
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        let ns = storage.string as NSString
        let imageIndex = ns.range(of: "\u{FFFC}").location
        let glyphRange = layout.glyphRange(forCharacterRange: NSRange(location: imageIndex, length: 1), actualCharacterRange: nil)
        let beforeRect = layout.boundingRect(forGlyphRange: glyphRange, in: container)

        // 模拟「编辑图像」面板关闭后焦点已不在编辑器：按 id 缩放不依赖选区。
        #expect(AttributedCodec.applyImageScale(imageID: ref.id, scale: 0.5, in: storage, maxWidth: 680, assetsDir: assets))
        layout.ensureLayout(for: container)
        let afterRect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        #expect(abs(beforeRect.width - 586) < 2)
        #expect(abs(afterRect.width - 293) < 2)
        #expect(afterRect.width < beforeRect.width * 0.55)
        #expect(abs((AttributedCodec.extract(from: storage, sectionIDs: ["s1"], defaultSectionID: "s1").paragraphs[1].paragraph.image?.scale ?? 0) - 0.5) < 0.0001)
    }

    @Test func loadedImageRespectsDisplaySizeWhenScaled() throws {
        let assets = tempDir("qw-loaded-image")
        defer { try? FileManager.default.removeItem(at: assets) }
        let image = makeTestImage(width: 1600, height: 900)
        let rep = try #require(image.representations.first as? NSBitmapImageRep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: assets.appendingPathComponent("img_real.png"))

        let ref = ImageRef(id: "img_real", filename: "img_real.png", scale: 0.25, naturalWidth: 1600, naturalHeight: 900)
        let doc = RichDoc(paragraphs: [Paragraph(id: "p1", style: .body, alignment: .center, image: ref)])
        let attributed = AttributedCodec.build(merged: Scrivenings.merge([("s1", doc)]), settings: Self.settings, theme: Self.theme, assetsDir: assets)
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        let attachment = try #require(attributed.attribute(.attachment, at: 0, effectiveRange: nil) as? QWImageAttachment)
        #expect(attachment.attachmentCell is QWImageAttachmentCell)
        #expect(attachment.image != nil)
        #expect(abs((attachment.attachmentCell?.cellSize().width ?? 0) - 400) < 1)

        let glyphRange = layout.glyphRange(forCharacterRange: NSRange(location: 0, length: 1), actualCharacterRange: nil)
        let beforeRect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        #expect(abs(beforeRect.width - 400) < 2)

        #expect(AttributedCodec.applyImageScale(imageID: ref.id, scale: 0.125, in: storage, maxWidth: 680, assetsDir: assets))
        layout.ensureLayout(for: container)
        let afterRect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        #expect(abs(afterRect.width - 200) < 2)
    }

    @Test func missingImageRecoversFromSiblingLibraryAndMigrationBackup() throws {
        let root = tempDir("qw-asset-recovery")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let research = root.appendingPathComponent("资料", isDirectory: true)
        let primaryAssets = research.appendingPathComponent("我的资料/assets", isDirectory: true)
        let siblingAssets = research.appendingPathComponent("写作示例资料/.assets", isDirectory: true)
        let backupAssets = root.appendingPathComponent(".quietwrite/migrations/research-v1-001/旧资料/.assets", isDirectory: true)
        try fm.createDirectory(at: primaryAssets, withIntermediateDirectories: true)
        try fm.createDirectory(at: siblingAssets, withIntermediateDirectories: true)
        try fm.createDirectory(at: backupAssets, withIntermediateDirectories: true)

        let rep = try #require(makeTestImage(width: 40, height: 30).representations.first as? NSBitmapImageRep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: siblingAssets.appendingPathComponent("img_sibling.png"))
        try png.write(to: backupAssets.appendingPathComponent("img_backup.png"))

        let siblingRef = ImageRef(id: "img_sibling", filename: "img_sibling.png", naturalWidth: 40, naturalHeight: 30)
        let backupRef = ImageRef(id: "img_backup", filename: "img_backup.png", naturalWidth: 40, naturalHeight: 30)
        #expect(AttributedCodec.resolveImageURL(ref: siblingRef, assetsDir: primaryAssets)?.lastPathComponent == "img_sibling.png")
        #expect(fm.fileExists(atPath: primaryAssets.appendingPathComponent("img_sibling.png").path))
        #expect(AttributedCodec.loadImage(ref: backupRef, assetsDir: primaryAssets) != nil)
        #expect(fm.fileExists(atPath: primaryAssets.appendingPathComponent("img_backup.png").path))
    }

    @Test func insertImageAndTableInTextView() {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let scroll = NSScrollView(frame: frame)
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 100), textContainer: textContainer)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.drawsBackground = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.configure(settings: Self.settings, theme: Self.theme)
        scroll.documentView = tv
        let container = EditorContainerView(frame: frame)
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        let controller = EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        coordinator.lastSettings = Self.settings
        coordinator.lastTheme = Self.theme
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)

        let assets = tempDir("qw-assets")
        defer { try? FileManager.default.removeItem(at: assets) }
        controller.assetsDir = assets
        let doc = RichDoc(paragraphs: [Paragraph(style: .body, text: "上方正文")])
        controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: Self.settings, theme: Self.theme)

        let image = makeTestImage(width: 400, height: 300)
        #expect(controller.insertImage(image: image))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
        #expect(files.count == 1)

        var merged = controller.currentMerged()!
        guard let imageIndex = merged.paragraphs.firstIndex(where: { $0.paragraph.image != nil }) else {
            Issue.record("图片段落没有被插入")
            return
        }
        let inserted = merged.paragraphs[imageIndex].paragraph
        #expect(merged.paragraphs[imageIndex].sectionID == "s1")
        #expect(inserted.image?.filename == files.first)
        #expect(inserted.image?.naturalWidth == 400)
        #expect(abs((inserted.image?.scale ?? 0) - 1.0) < 0.01)
        #expect(inserted.alignment == .center)
        #expect(merged.paragraphs[0].paragraph.text == "上方正文")

        // 选中图片段落后再对齐、缩放。
        let full = tv.string as NSString
        let imageRange = full.range(of: "\u{FFFC}")
        #expect(imageRange.location != NSNotFound)
        tv.setSelectedRange(imageRange)
        controller.applyImageAlignment(.left)
        controller.applyImageScale(.percent(0.5))
        merged = controller.currentMerged()!
        let updated = merged.paragraphs[imageIndex].paragraph
        #expect(updated.alignment == .left)
        #expect(abs((updated.image?.scale ?? 0) - 0.5) < 0.001)

        // 插入 2×3 表格。
        #expect(controller.insertTable(rows: 2, columns: 3))
        merged = controller.currentMerged()!
        let cells = merged.paragraphs.compactMap { $0.paragraph.table }
        #expect(cells.count == 6)
        #expect(Set(cells.map { $0.tableID }).count == 1)
        #expect(cells.allSatisfy { $0.rows == 2 && $0.columns == 3 })
        #expect(Set(cells.map { "\($0.row)-\($0.column)" }).count == 6)
        #expect(merged.paragraphs.contains(where: { $0.paragraph.image != nil }))

        // 在单元格里删除整张表。
        let liveStorage = try! #require(tv.textStorage)
        var firstCellLocation: Int?
        liveStorage.enumerateAttribute(.qwTableID, in: NSRange(location: 0, length: liveStorage.length), options: []) { value, range, stop in
            if value as? String != nil {
                firstCellLocation = range.location
                stop.pointee = true
            }
        }
        let cellLocation = try! #require(firstCellLocation)
        tv.setSelectedRange(NSRange(location: cellLocation, length: 0))
        tv.deleteCurrentTable()
        merged = controller.currentMerged()!
        #expect(merged.paragraphs.compactMap { $0.paragraph.table }.isEmpty)
        #expect(merged.paragraphs.contains(where: { $0.paragraph.image != nil }))
        #expect(merged.paragraphs.first?.paragraph.text == "上方正文")
    }
}

@MainActor
@Suite("Focus paper")
struct FocusPaperTests {
    private func makeHarness(theme: AppTheme) -> (controller: EditorController, container: EditorContainerView, tv: CompositionTextView) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 1312, height: 848)
        let container = EditorContainerView(frame: frame)
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 1312, height: 848), textContainer: textContainer)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 0, height: 56)
        tv.configure(settings: EditorTests.settings, theme: theme)
        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        let controller = EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)
        return (controller: controller, container: container, tv: tv)
    }

    @Test func sheetGeometry() {
        let h = makeHarness(theme: .paper)
        h.container.configure(theme: .paper, showsPaper: true, columnWidth: 680)
        h.container.frame = NSRect(x: 0, y: 0, width: 1312, height: 848)
        let sheet = h.container.sheetRect
        #expect(sheet != nil)
        let expectedWidth = 680 + EditorContainerView.paperMargin * 2
        #expect(sheet?.width == expectedWidth)
        #expect(sheet?.minX == ((1312 - expectedWidth) / 2).rounded())

        h.container.frame = NSRect(x: 0, y: 0, width: 800, height: 848)
        // 窄栏下纸张贴合可视宽度，不再因固定栏宽而裁切或失去纸张。
        #expect(h.container.sheetRect?.width == 800)
        #expect(h.container.sheetRect?.minX == 0)

        h.container.frame = NSRect(x: 0, y: 0, width: 1312, height: 848)
        h.container.configure(theme: .paper, showsPaper: false, columnWidth: 680)
        #expect(h.container.sheetRect == nil)
    }

    @Test func renderPaperPreviewsWhenRequested() {
        guard let dir = ProcessInfo.processInfo.environment["QW_PREVIEW_DIR"], !dir.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .h1, text: "第一章 深度工作的价值"),
            Paragraph(style: .body, text: "写作最奢侈的材料不是灵感，而是一段不被切断的时间。当手机在桌面上震动，当浏览器里还留着七个标签页，我们以为自己仍在思考，其实只是在不同任务之间来回切换。"),
            Paragraph(style: .body, text: "切换是有成本的。每一次重新进入一段复杂论证，都需要把前文的线索重新拾起。碎片化的时间看起来很多，真正能推进一篇长文的却很少。"),
            Paragraph(style: .quote, text: "深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺，同时也越来越有价值。"),
            Paragraph(style: .body, text: "Newport 指出，专注本身就是一种需要训练的稀缺能力。对写作者来说，保护注意力不只是提高效率，更是在保护观点的密度。"),
        ])
        for name in [ThemeName.paper, .snow, .ink, .celadon, .ziye, .juanben, .xingkong, .qingniao] {
            let theme = AppTheme.named(name)
            let h = makeHarness(theme: theme)
            h.tv.qwTheme = theme
            h.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"], settings: EditorTests.settings, theme: theme)
            h.container.configure(theme: theme, showsPaper: true, columnWidth: 680)
            h.container.frame = NSRect(x: 0, y: 0, width: 1312, height: 848)
            h.tv.updateColumnInsets()
            h.container.relayoutTextHeight()
            h.tv.scrollRangeToVisible(NSRange(location: 0, length: 0))
            h.container.layoutSubtreeIfNeeded()
            let size = h.container.bounds.size
            let rep = h.container.bitmapImageRepForCachingDisplay(in: h.container.bounds)
            #expect(rep != nil)
            if let rep {
                h.container.cacheDisplay(in: h.container.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("focus-\(name.rawValue).png"))
                }
            }
            _ = size
        }
    }
}

@MainActor
@Suite("Focus window")
struct FocusWindowTests {
    @Test func enterAndExitRestoreWindow() {
        _ = NSApplication.shared
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame QuietWriteMainWindow")
        let originalMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let originalFrame = NSRect(x: 120, y: 140, width: 900, height: 600)
        let window = NSWindow(contentRect: originalFrame, styleMask: originalMask, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let controller = FocusController()
        controller.attach(window: window, background: .white)
        #expect(window.collectionBehavior == [.fullScreenNone])
        #expect(controller.isActive == false)

        controller.enter()
        #expect(controller.isActive)
        #expect(window.styleMask == [.borderless])
        #expect(window.isMovableByWindowBackground == false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))

        // Entering again while active is a no-op.
        controller.enter()
        #expect(window.styleMask == [.borderless])

        controller.exit()
        #expect(controller.isActive == false)
        #expect(window.styleMask == originalMask)
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        #expect(abs(window.frame.width - originalFrame.width) < 1)
        #expect(abs(window.frame.height - originalFrame.height) < 1)
        #expect(window.collectionBehavior == [.fullScreenNone])

        // Exiting without entering is harmless.
        controller.exit()
        #expect(window.styleMask == originalMask)
        window.orderOut(nil)
    }

    @Test func normalChromeHideRevealsAndRestores() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame QuietWriteMainWindow")
        let originalOptions = NSApp.presentationOptions
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let controller = FocusController()

        // 最大化窗口：隐藏时补满菜单栏位置，恢复时还原。
        let maximizedFrame = screen.visibleFrame
        let maxWindow = NSWindow(contentRect: maximizedFrame, styleMask: style, backing: .buffered, defer: false)
        maxWindow.isReleasedWhenClosed = false
        controller.attach(window: maxWindow, background: .white)
        defer {
            controller.setNormalChromeHidden(false)
            maxWindow.orderOut(nil)
            NSApp.presentationOptions = originalOptions
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame QuietWriteMainWindow")
        }

        controller.setNormalChromeHidden(true)
        for kind in buttons {
            #expect(maxWindow.standardWindowButton(kind)?.isHidden == true)
        }
        #expect(NSApp.presentationOptions.contains(.autoHideMenuBar))
        if screen.frame.maxY - screen.visibleFrame.maxY > 1 {
            #expect(abs(maxWindow.frame.maxY - screen.frame.maxY) < 1)
            #expect(abs(maxWindow.frame.minY - maximizedFrame.minY) < 1)
        }

        controller.setNormalChromeHidden(false)
        for kind in buttons {
            #expect(maxWindow.standardWindowButton(kind)?.isHidden == false)
        }
        #expect(!NSApp.presentationOptions.contains(.autoHideMenuBar))
        #expect(abs(maxWindow.frame.height - maximizedFrame.height) < 1)
        #expect(abs(maxWindow.frame.minY - maximizedFrame.minY) < 1)

        // 非最大化窗口：只隐藏菜单栏与红绿灯，窗口位置保持不变。
        let smallFrame = NSRect(x: 120, y: 140, width: 600, height: 400)
        let smallWindow = NSWindow(contentRect: smallFrame, styleMask: style, backing: .buffered, defer: false)
        smallWindow.isReleasedWhenClosed = false
        controller.attach(window: smallWindow, background: .white)
        // attach 会按 autosave 名恢复上一窗口的 frame，这里显式设回非最大化尺寸。
        smallWindow.setFrame(smallFrame, display: false)
        defer {
            controller.setNormalChromeHidden(false)
            smallWindow.orderOut(nil)
        }

        controller.setNormalChromeHidden(true)
        for kind in buttons {
            #expect(smallWindow.standardWindowButton(kind)?.isHidden == true)
        }
        #expect(abs(smallWindow.frame.width - smallFrame.width) < 1)
        #expect(abs(smallWindow.frame.height - smallFrame.height) < 1)

        controller.setNormalChromeHidden(false)
        for kind in buttons {
            #expect(smallWindow.standardWindowButton(kind)?.isHidden == false)
        }
        #expect(abs(smallWindow.frame.width - smallFrame.width) < 1)
        #expect(abs(smallWindow.frame.height - smallFrame.height) < 1)
    }
}

@MainActor
@Suite("Pasteboard images", .serialized)
struct PasteboardImageTests {
    private struct Harness {
        let controller: EditorController
        let textView: CompositionTextView
        let window: NSWindow
    }

    private func makeHarness() -> Harness {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        let container = EditorContainerView(frame: frame)
        let scroll = NSScrollView(frame: frame)
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 900, height: 100), textContainer: textContainer)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.configure(settings: AppSettings(), theme: AppTheme.paper)
        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        let controller = EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)
        return Harness(controller: controller, textView: tv, window: window)
    }

    private func tempDir(_ prefix: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func pngData(width: Int = 200, height: Int = 120) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return Data()
        }
        return png
    }

    @Test func pasteClipboardImageEvenWhenPasteboardAlsoHasString() {
        let h = makeHarness()
        let assets = tempDir("qw-paste-image")
        defer { try? FileManager.default.removeItem(at: assets) }
        h.controller.assetsDir = assets
        h.controller.present(merged: Scrivenings.merge([("s1", RichDoc())]), sectionIDs: ["s1"],
                             settings: AppSettings(), theme: .paper)

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData(), forType: NSPasteboard.PasteboardType("public.png"))
        pb.setString("https://example.com/photo.png", forType: .string)
        h.textView.paste(nil)

        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs.contains { $0.paragraph.image != nil })
        #expect(!merged.paragraphs.contains { $0.paragraph.text.contains("example.com") })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
        #expect(files.count == 1)
    }

    @Test func copyAndPasteTextWithImageBetweenEditors() {
        let settings = AppSettings()
        let theme = AppTheme.paper
        let src = makeHarness()
        let dst = makeHarness()
        let srcAssets = tempDir("qw-copy-src")
        let dstAssets = tempDir("qw-copy-dst")
        defer {
            try? FileManager.default.removeItem(at: srcAssets)
            try? FileManager.default.removeItem(at: dstAssets)
        }
        src.controller.assetsDir = srcAssets
        dst.controller.assetsDir = dstAssets
        let ref = ImageRef(id: "img_old", filename: "img_old.png", scale: 0.4,
                           naturalWidth: 800, naturalHeight: 600)
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p1", style: .h1, text: "标题"),
            Paragraph(id: "p2", style: .body, text: "配图说明"),
            Paragraph(id: "p3", style: .body, alignment: .right, image: ref),
        ])
        let png = pngData(width: 800, height: 600)
        try? png.write(to: srcAssets.appendingPathComponent(ref.filename))
        src.controller.present(merged: Scrivenings.merge([("s1", doc)]), sectionIDs: ["s1"],
                               settings: settings, theme: theme)
        src.textView.setSelectedRange(NSRange(location: 0, length: (src.textView.string as NSString).length))
        src.textView.copy(nil)

        dst.controller.present(merged: Scrivenings.merge([("s2", RichDoc())]), sectionIDs: ["s2"],
                               settings: settings, theme: theme)
        dst.textView.paste(nil)

        let merged = dst.controller.currentMerged()!
        #expect(merged.paragraphs.contains { $0.paragraph.text == "标题" && $0.paragraph.style == .h1 })
        #expect(merged.paragraphs.contains { $0.paragraph.text == "配图说明" })
        let imagePara = merged.paragraphs.first { $0.paragraph.image != nil }?.paragraph
        #expect(imagePara?.alignment == .right)
        #expect(abs((imagePara?.image?.scale ?? 0) - 0.4) < 0.001)
        let dstFiles = (try? FileManager.default.contentsOfDirectory(atPath: dstAssets.path)) ?? []
        #expect(dstFiles.count == 1)
        #expect(dstFiles.first != ref.filename)
    }

    @Test func pasteExternalHTMLWithImage() {
        let h = makeHarness()
        let assets = tempDir("qw-paste-html")
        defer { try? FileManager.default.removeItem(at: assets) }
        h.controller.assetsDir = assets
        h.controller.present(merged: Scrivenings.merge([("s1", RichDoc())]), sectionIDs: ["s1"],
                             settings: AppSettings(), theme: .paper)

        let html = """
        <html><head><meta charset="utf-8"></head><body><p>外部图文</p><p><img src="data:image/png;base64,\(pngData().base64EncodedString())"></p><p>结尾</p></body></html>
        """
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(Data(html.utf8), forType: .html)
        pb.setString("外部图文\n\n结尾", forType: .string)
        h.textView.paste(nil)

        let merged = h.controller.currentMerged()!
        #expect(merged.paragraphs.contains { $0.paragraph.text.contains("外部图文") })
        #expect(merged.paragraphs.contains { $0.paragraph.text.contains("结尾") })
        #expect(merged.paragraphs.contains { $0.paragraph.image != nil })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []
        #expect(files.count == 1)
    }
}

@MainActor
@Suite("Pane and column width")
struct PaneLayoutTests {
    @Test func effectivePaneWidthsAlwaysLeaveCenterRoom() {
        for available in [1600.0, 1200.0, 1000.0, 900.0, 816.0, 700.0, 600.0] {
            let widths = PaneMetrics.effective(sidebar: 420, ai: 640, sidebarVisible: true,
                                               aiVisible: true, available: available)
            #expect(widths.sidebar >= 0)
            #expect(widths.ai >= 0)
            #expect(widths.sidebar + widths.ai + PaneMetrics.minCenterWidth <= available + 0.001)
        }
    }

    @Test func dragClampLeavesRoomForOtherPaneAndCenter() {
        let maxSidebar = PaneMetrics.maxSidebarWidth(available: 900, ai: 356)
        #expect(maxSidebar + 356 + PaneMetrics.minCenterWidth <= 900 + 0.001)
        let maxAI = PaneMetrics.maxAIWidth(available: 1000, sidebar: 248)
        #expect(248 + maxAI + PaneMetrics.minCenterWidth <= 1000 + 0.001)
    }

    @Test func textViewFitsColumnIntoNarrowCenterPane() {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 420, height: 600)
        let scroll = NSScrollView(frame: frame)
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 100), textContainer: container)
        tv.configure(settings: AppSettings(), theme: AppTheme.paper)
        scroll.documentView = tv
        tv.updateColumnInsets()
        #expect(container.size.width <= 420 - 80 + 0.5)
        #expect(tv.textContainerInset.width + container.size.width <= 420 + 0.5)
    }
}

@MainActor
@Suite("Focus mode")
struct FocusModeTests {
    @Test func sentenceRangeSplitsChineseAndEnglishSentences() {
        let zh = "第一句。第二句！第三句？" as NSString
        let para = NSRange(location: 0, length: zh.length)
        let first = CompositionTextView.sentenceRange(containing: 2, in: para, string: zh)
        #expect(first == NSRange(location: 0, length: 4))
        let second = CompositionTextView.sentenceRange(containing: 6, in: para, string: zh)
        #expect(second == NSRange(location: 4, length: 4))
        let third = CompositionTextView.sentenceRange(containing: 10, in: para, string: zh)
        #expect(third == NSRange(location: 8, length: 4))
        // 光标紧跟句号（新句子起点）时，应落在新句子上。
        let afterPeriod = CompositionTextView.sentenceRange(containing: 4, in: para, string: zh)
        #expect(afterPeriod == NSRange(location: 4, length: 4))

        let en = "Hello world. Dr. Smith said \"Hi!\" Done." as NSString
        let enPara = NSRange(location: 0, length: en.length)
        let firstEn = CompositionTextView.sentenceRange(containing: 2, in: enPara, string: en)
        #expect(firstEn == NSRange(location: 0, length: 13))
        let middle = CompositionTextView.sentenceRange(containing: 15, in: enPara, string: en)
        #expect(middle.length > 13)
        #expect(en.substring(with: middle).contains("Dr. Smith"))
    }

    @Test func configurePropagatesFocusHighlightAndTypewriter() {
        _ = NSApplication.shared
        let container = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        let layout = NSLayoutManager()
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 680, height: 100), textContainer: container)
        var settings = AppSettings()
        settings.setFocusHighlight(.line)
        settings.typewriterScrolling = false
        tv.configure(settings: settings, theme: AppTheme.paper)
        #expect(tv.focusHighlight == .line)
        // 焦点淡化只在全屏专注模式下生效。
        #expect(tv.isFocusPresentation == false)
        #expect(tv.focusDimLevel == AppSettings.defaultFocusDimWhenHighlighting)
        #expect(tv.isTypewriterEnabled == false)

        settings.setFocusHighlight(.off)
        settings.typewriterScrolling = true
        tv.configure(settings: settings, theme: AppTheme.paper)
        #expect(tv.focusHighlight == .off)
        #expect(tv.isTypewriterEnabled == true)
    }

    @Test func sentenceFocusBrightensLineContainingNewSentenceAfterPeriod() {
        // 同一视觉行前半是旧句子、后半是句号后的新句子；行片段的字符范围从旧句子开始。
        let fragChars = NSRange(location: 0, length: 20)
        let newSentence = NSRange(location: 8, length: 12)
        #expect(CompositionTextView.isLineBright(mode: .sentence,
                                                 caretGlyph: 8,
                                                 glyphs: NSRange(location: 0, length: 20),
                                                 fragChars: fragChars,
                                                 brightRange: newSentence))
        #expect(!CompositionTextView.isLineBright(mode: .sentence,
                                                  caretGlyph: 8,
                                                  glyphs: NSRange(location: 0, length: 20),
                                                  fragChars: NSRange(location: 0, length: 7),
                                                  brightRange: newSentence))
        #expect(CompositionTextView.isLineBright(mode: .paragraph,
                                                 caretGlyph: 8,
                                                 glyphs: NSRange(location: 0, length: 20),
                                                 fragChars: fragChars,
                                                 brightRange: NSRange(location: 12, length: 5)))
        #expect(!CompositionTextView.isLineBright(mode: .off,
                                                  caretGlyph: 8,
                                                  glyphs: NSRange(location: 0, length: 20),
                                                  fragChars: fragChars,
                                                  brightRange: newSentence))
    }

    @Test func typewriterScrollCentersCaretOnlyAfterCrossingMidScreen() {
        // 内容不足半屏：光标在上半屏时不滚动。
        #expect(CompositionTextView.typewriterTargetY(caretMidY: 120, visibleHeight: 600, documentHeight: 600) == 0)
        #expect(CompositionTextView.typewriterTargetY(caretMidY: 299, visibleHeight: 600, documentHeight: 600) == 0)
        // 超过半屏后，目标滚动位置让光标行落在视口正中。
        #expect(CompositionTextView.typewriterTargetY(caretMidY: 400, visibleHeight: 600, documentHeight: 2000) == 100)
        // 文末有半屏留白时，最后一行也能居中而不是被夹到底部。
        #expect(CompositionTextView.typewriterTargetY(caretMidY: 1500, visibleHeight: 600, documentHeight: 1900) == 1200)
        // 没有留白空间时会被文档高度夹住，光标停在视口底部（说明留白的必要性）。
        #expect(CompositionTextView.typewriterTargetY(caretMidY: 1500, visibleHeight: 600, documentHeight: 1500) == 900)
    }

    @Test func typewriterViewportStaysStillDuringMarkedTextComposition() {
        // 模拟输入法组字：NSTextView 在组字期间会按自然文本高度回调 setConstrainedFrameSize，
        // 若把文末留白压掉，NSClipView 会立刻夹回滚动位置，导致候选框随每次组字上下跳动。
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let container = EditorContainerView(frame: frame)
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let textContainer = NSTextContainer(size: NSSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0
        layout.addTextContainer(textContainer)

        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 100), textContainer: textContainer)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.drawsBackground = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.textContainerInset = NSSize(width: 0, height: 56)

        var settings = AppSettings()
        settings.typewriterScrolling = true
        tv.configure(settings: settings, theme: AppTheme.paper)

        scroll.documentView = tv
        container.scrollView = scroll
        container.textView = tv
        container.addSubview(scroll)

        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container

        let controller = EditorController()
        let coordinator = EditorView.Coordinator(controller: controller)
        coordinator.lastSettings = settings
        coordinator.lastTheme = AppTheme.paper
        tv.delegate = coordinator
        controller.attach(textView: tv, container: container)

        let paras = (0..<40).map { Paragraph(style: .body, text: "第\($0)段文字内容，用来测试打字机滚动效果是否稳定。") }
        let merged = Scrivenings.merge([("s1", RichDoc(paragraphs: paras))])
        controller.present(merged: merged, sectionIDs: ["s1"], settings: settings, theme: AppTheme.paper)

        let length = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: length, length: 0))
        container.relayoutTextHeight()
        tv.scrollCaretToTypewriter()
        let clip = scroll.contentView
        let origin = clip.bounds.origin.y
        let docHeight = tv.frame.height
        #expect(origin > 0)
        // 光标行位于视口正中。
        let caretLine = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: length - 1), effectiveRange: nil)
        #expect(abs(caretLine.midY + tv.textContainerOrigin.y - origin - scroll.contentSize.height * 0.5) < 1)

        for pinyin in ["n", "ni", "nih", "niha", "nihao"] {
            tv.setMarkedText(pinyin, selectedRange: NSRange(location: (pinyin as NSString).length, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(abs(clip.bounds.origin.y - origin) < 0.5)
            #expect(abs(tv.frame.height - docHeight) < 0.5)
        }
        tv.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(abs(clip.bounds.origin.y - origin) < 0.5)
        #expect(abs(tv.frame.height - docHeight) < 0.5)
    }
}

@MainActor
@Suite("Document header and split", .serialized)
struct DocumentHeaderTests {
    private struct Host {
        let model: AppModel
        let root: URL
        let previous: String?

        func cleanup() {
            if let previous {
                UserDefaults.standard.set(previous, forKey: LibraryLayout.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: LibraryLayout.defaultsKey)
            }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeHost() -> Host {
        KeychainStore.enableInMemoryStoreForTesting()
        _ = NSApplication.shared
        let previous = UserDefaults.standard.string(forKey: LibraryLayout.defaultsKey)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-header-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        LibraryLayout.setResolvedRoot(root)
        return Host(model: AppModel(), root: root, previous: previous)
    }

    @Test func renameNavigateHistoryAndSplitView() throws {
        let host = makeHost()
        defer { host.cleanup() }
        let model = host.model
        _ = model.createWork(name: "标题栏测试")

        model.addSection()
        let firstID = try #require(model.selectedNodeID)
        model.renameDocument(in: .primary, to: "第一节")
        #expect(model.documentTitle(in: .primary) == "第一节")

        model.addSection()
        let secondID = try #require(model.selectedNodeID)
        model.renameDocument(in: .primary, to: "第二节")
        #expect(model.documentTitle(in: .primary) == "第二节")
        #expect(model.node(id: firstID)?.title == "第一节")

        // 相邻文档切换（上一 / 下一）与后退 / 前进历史。
        model.selectSection(firstID)
        #expect(model.canStepDocument(in: .primary, offset: 1))
        model.stepDocument(in: .primary, offset: 1)
        #expect(model.selectedNodeID == secondID)
        #expect(model.canGoBack)
        model.goBack()
        #expect(model.selectedNodeID == firstID)
        #expect(model.canGoForward)
        model.goForward()
        #expect(model.selectedNodeID == secondID)

        // 分屏：打开后右栏显示另一篇小节，可独立改名，且不会与主窗格重复。
        model.selectSection(firstID)
        #expect(model.canOpenSplitView)
        model.toggleSplitView()
        #expect(model.isSplitView)
        #expect(model.splitSectionID == secondID)
        #expect(model.documentTitle(in: .split) == "第二节")
        model.renameDocument(in: .split, to: "第二节改名")
        #expect(model.node(id: secondID)?.title == "第二节改名")
        #expect(model.documentTitle(in: .primary) == "第一节")

        // 主窗格切到分屏正在显示的小节时，分屏自动换一篇，避免两边互相覆盖保存。
        model.selectSection(secondID)
        #expect(model.splitSectionID != secondID)
        #expect(model.splitSectionID != nil)

        model.toggleSplitView()
        #expect(!model.isSplitView)
        #expect(model.splitSectionID == nil)
    }

    @Test func focusDimmingOnlyAppliesInFocusPresentation() {
        _ = NSApplication.shared
        let tv = CompositionTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        var settings = AppSettings()
        settings.setFocusHighlight(.paragraph)
        tv.configure(settings: settings, theme: AppTheme.paper)
        #expect(tv.focusHighlight == .paragraph)
        #expect(tv.isFocusPresentation == false)
        tv.isFocusPresentation = true
        #expect(tv.isFocusPresentation)
    }
}
