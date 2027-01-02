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

@Suite("Core Models")
struct CoreModelTests {
    @Test func wordCountChineseAndLatin() {
        #expect(WordCount.count("你好，世界！Hello world 2026") == 4 + 3)
        #expect(WordCount.count("   \n\t") == 0)
    }

    @Test func scriveningsMergeAndSplit() {
        let a = RichDoc(paragraphs: [
            Paragraph(id: "p_a1", style: .h1, text: "第一节"),
            Paragraph(id: "p_a2", style: .body, text: "甲段"),
        ])
        let b = RichDoc(paragraphs: [Paragraph(id: "p_b1", style: .body, text: "乙段")])
        let merged = Scrivenings.merge([(id: "A", doc: a), (id: "B", doc: b)])
        #expect(merged.paragraphs.count == 3)
        #expect(merged.paragraphs.map { $0.sectionID } == ["A", "A", "B"])

        var edited = merged
        edited.paragraphs[2].paragraph.runs = [TextRun(text: "乙段改了")]
        edited.paragraphs.remove(at: 1)
        let split = Scrivenings.split(edited, sectionIDs: ["A", "B"])
        #expect(split["A"]?.paragraphs.map { $0.text } == ["第一节"])
        #expect(split["B"]?.paragraphs.map { $0.text } == ["乙段改了"])
    }

    @Test func scriveningsEmptySectionKeepsEmptyParagraph() {
        let merged = MergedDoc(paragraphs: [MergedParagraph(sectionID: "A", paragraph: Paragraph(id: "p_a", text: "内容"))])
        let split = Scrivenings.split(merged, sectionIDs: ["A", "B"])
        #expect(split["B"]?.paragraphs.count == 1)
        #expect(split["B"]?.paragraphs.first?.text == "")
    }

    @Test func headingExtractorAndCurrentHeading() {
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p_1", style: .h1, text: "总标题"),
            Paragraph(id: "p_2", style: .body, text: "正文一二三"),
            Paragraph(id: "p_3", style: .h2, text: "小节"),
        ])
        let headings = HeadingExtractor.extract(from: doc)
        #expect(headings.map { $0.level } == [1, 2])
        let firstLen = ("总标题" as NSString).length
        let bodyLen = ("正文一二三" as NSString).length
        #expect(headings[0].utf16Location == 0)
        #expect(headings[1].utf16Location == firstLen + 1 + bodyLen + 1)
        #expect(HeadingExtractor.current(in: headings, caretUTF16: 2)?.title == "总标题")
        #expect(HeadingExtractor.current(in: headings, caretUTF16: headings[1].utf16Location + 1)?.title == "小节")
    }

    @Test func markdownRenderAndCitationMarkup() {
        let cite = CitationRef(noteID: "note_1", label: "〔《书》p.8〕")
        let doc = RichDoc(paragraphs: [
            Paragraph(id: "p_aaa", style: .h1, runs: [TextRun(text: "标题")]),
            Paragraph(id: "p_bbb", style: .body, runs: [
                TextRun(text: "句子", attrs: InlineAttrs(bold: true)),
                TextRun(text: cite.label, attrs: InlineAttrs(citation: cite)),
            ]),
        ])
        let md = doc.markdown()
        #expect(md.contains("# 标题"))
        #expect(md.contains("**句子**"))
        #expect(md.contains("{{cite:note_1}}"))
        #expect(doc.textWithCitationLabels().contains("〔《书》p.8〕"))

        let segs = CitationMarkup.segments(in: "前{{cite:note_1}}后") { _ in "标签" }
        #expect(segs.map { $0.noteID } == ["", "note_1", ""])
        #expect(segs.map { $0.label } == ["前", "标签", "后"])
        #expect(CitationMarkup.strip(in: "前{{cite:note_1}}后") { _ in "标签" } == "前标签后")
    }

    @Test func suggestionParser() {
        let raw = """
        好的：
        ```json
        {"replacement":"改好了 {{cite:note_1}}","used_note_ids":["note_1"],"explanation":"更顺"}
        ```
        """
        let parsed = SuggestionParser.parse(raw)
        #expect(parsed?.replacement == "改好了 {{cite:note_1}}")
        #expect(parsed?.usedNoteIDs == ["note_1"])
        #expect(SuggestionParser.parse("普通回复，没有 JSON") == nil)
        let sanitized = SuggestionParser.sanitizeCitations(in: "A{{cite:bad}}B{{cite:note_1}}", knownNoteIDs: ["note_1"])
        #expect(sanitized == "AB{{cite:note_1}}")
    }

    @Test func diffReconstructsNewText() {
        let old = "春眠不觉晓"
        let new = "春眠不觉晓，处处闻啼鸟"
        let segments = DiffEngine.diff(old: old, new: new)
        let rebuiltOld = segments.filter { $0.kind != .insert }.map { $0.text }.joined()
        let rebuiltNew = segments.filter { $0.kind != .delete }.map { $0.text }.joined()
        #expect(rebuiltOld == old)
        #expect(rebuiltNew == new)
    }

    @Test func contextBuilder() {
        let material = RetrievedSnippet(chunkID: 1, noteID: "note_1", book: "深度工作", author: "Cal Newport", page: "87", text: "注意力是稀缺资源", score: 1, cosine: 0.8)
        let ctx = SelectionContext(projectName: "长文", sectionTitle: "第二节", sectionSynopsis: "讨论注意力", outlinePath: ["第一卷", "第二节"], targetText: "原文段落", targetTags: ["p_aaaa"], before: [ContextParagraph(tag: "p_prev", text: "前文")], after: [], materials: [material])
        let md = ContextBuilder.build(ctx)
        #expect(md.contains("## 当前文档：长文 / 第一卷 / 第二节"))
        #expect(md.contains("### 目标段落 [p_aaaa]"))
        #expect(md.contains("[note:note_1] 《深度工作》Cal Newport，p.87：注意力是稀缺资源"))
        #expect(md.contains("不得编造出处"))
    }

    @Test func contextBuilderInjectsRulesTextAndTruncates() {
        let ctx = SelectionContext(projectName: "长文", sectionTitle: "第一节", targetText: "原文段落",
                                   rulesText: "## 引用\n- 只引真正读过的资料")
        let md = ContextBuilder.build(ctx)
        #expect(md.contains("### 作者规则（整库通用，长期生效，优先遵守）"))
        #expect(md.contains("- 只引真正读过的资料"))

        let long = String(repeating: "规", count: ContextBuilder.maxRulesCharacters + 20)
        let truncated = ContextBuilder.build(SelectionContext(projectName: "长文", sectionTitle: "第一节",
                                                              targetText: "原文段落", rulesText: long))
        #expect(truncated.contains("规则过长，已截断"))
        #expect(!truncated.contains(String(repeating: "规", count: ContextBuilder.maxRulesCharacters + 1)))

        let empty = ContextBuilder.build(SelectionContext(projectName: "长文", sectionTitle: "第一节",
                                                          targetText: "原文段落", rulesText: "  \n "))
        #expect(!empty.contains("### 作者规则"))
    }

    @Test func noteBodyTextIsFreeformDoc() {
        // 资料只保留标题 + 正文：正文是一段自由书写的富文本，不再拆成摘录 / 批注字段。
        let note = Note(title: "书", body: "摘录\n\n心得")
        #expect(note.bodyText == "摘录\n\n心得")
        #expect(note.excerpt == note.bodyText)
        #expect(note.annotation == "")
        #expect(note.displayTitle == "书")
        #expect(Note(body: "只有正文").displayTitle == "只有正文")
        #expect(note.kind == .reading)
        #expect(NoteKind.infer(fromFolder: "日常笔记") == .daily)
        #expect(NoteKind.infer(fromFolder: "收录") == .clip)
        #expect(NoteKind.infer(fromFolder: "读书笔记/2026年") == .reading)
    }

    @Test func contextBuilderIncludesAttachmentsAndAttachedNotesAsMaterials() {
        let material = RetrievedSnippet(chunkID: 1, noteID: "note_1", book: "深度工作", author: "Cal Newport", page: "87", text: "注意力是稀缺资源", score: 1, cosine: 0.8)
        let attachments: [AIContextAttachment] = [
            AIContextAttachment(kind: "资料", title: "《文心》夏丏尊", content: "文章有法，而无定法。", noteID: "note_2"),
            AIContextAttachment(kind: "文件", title: "提纲.md", content: "一、开头\n二、结尾", truncated: true),
        ]
        let ctx = SelectionContext(projectName: "长文", sectionTitle: "第二节", targetText: "原文段落", materials: [material], attachments: attachments)
        let md = ContextBuilder.build(ctx)
        #expect(md.contains("### 用户附加的上下文（优先参考，内容如下）"))
        #expect(md.contains("#### 【资料】《文心》夏丏尊"))
        #expect(md.contains("#### 【文件】提纲.md（已截断）"))
        #expect(md.contains("文章有法，而无定法。"))
        #expect(md.contains("[note:note_2] 《文心》夏丏尊：文章有法，而无定法。"))
        #expect(md.contains("[note:note_1] 《深度工作》Cal Newport，p.87：注意力是稀缺资源"))
    }

    @Test func planParserTolerantiOStyleJSON() {
        let raw = """
        先看整体结构：
        ```json
        {"title":"第二节论证调整","intro":"先梳理再补写","steps":[
          {"title":"梳理现有论点","detail":"列出三条主张","kind":"analysis"},
          {"title":"补写转折段","detail":"加入反例","kind":"draft"},
          {"title":"收紧结尾","kind":"revise"},
          {"title":"核对引文出处","kind":"verify"}
        ]}
        ```
        """
        let plan = AIPlanParser.parse(raw)
        #expect(plan?.title == "第二节论证调整")
        #expect(plan?.intro == "先梳理再补写")
        #expect(plan?.steps.count == 4)
        #expect(plan?.steps.map { $0.kind } == [.analysis, .draft, .revise, .verify])
        #expect(plan?.steps[1].detail == "加入反例")
        #expect(plan?.summaryText.contains("补写转折段") == true)
        #expect(AIPlanParser.parse("普通回复") == nil)
        #expect(AIPlanParser.parse("{\"title\":\"空计划\",\"steps\":[]}") == nil)
    }

    @Test func continueWritingActionIsRewriteWithInstruction() {
        #expect(AIAction.continueWriting.title == "续写")
        #expect(AIAction.continueWriting.isRewrite)
        #expect(PromptTemplates.systemPrompt(for: .continueWriting).contains("续写"))
        #expect(PromptTemplates.userPrompt(action: .continueWriting, contextMarkdown: "ctx").contains("改写上面的「目标段落」"))
    }

    @Test func builtInExcerptSkillOnlyOrganizesAndNeverContinues() {
        let skills = AISkillCatalog.builtIn
        let excerpt = skills.first(where: { $0.id == AISkillCatalog.excerptSkillID })
        #expect(excerpt != nil)
        #expect(excerpt?.isBuiltin == true)
        #expect(excerpt?.name == "整理读书摘录")
        #expect(excerpt?.instruction.contains("不得续写") == true)
        #expect(excerpt?.instruction.contains("错别字") == true)
        #expect(excerpt?.instruction.contains("断句") == true)
        #expect(excerpt?.instruction.contains("多余符号") == true)
        #expect(excerpt?.instruction.contains("• ") == true)
        #expect(AIAction.skill.title == "技能")
        #expect(AIAction.skill.isRewrite)
        let skill = excerpt!
        let system = PromptTemplates.skillSystemPrompt(skill)
        #expect(system.contains("整理读书摘录"))
        #expect(system.contains("不得续写"))
        #expect(!system.contains("输出协议"))
        let prompt = PromptTemplates.skillUserPrompt(skill: skill, contextMarkdown: "### 目标段落\n原文", userRequest: "")
        #expect(prompt.contains("目标段落"))
        #expect(prompt.contains("整理读书摘录"))
    }

    @Test func externalSkillDecodesPromptAliasAndSettingsRoundTrip() throws {
        let json = """
        {"name":"测试技能","prompt":"只整理，不续写。","symbol":"sparkles"}
        """
        let decoded = try JSONDecoder().decode(AISkill.self, from: Data(json.utf8))
        #expect(decoded.id.hasPrefix("skill"))
        #expect(decoded.name == "测试技能")
        #expect(decoded.instruction == "只整理，不续写。")
        #expect(decoded.symbolName == "sparkles")
        #expect(decoded.isBuiltin == false)
        #expect(decoded.isValid)

        var settings = AppSettings()
        settings.customSkills = [decoded]
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(settings))
        #expect(roundTrip.customSkills == [decoded])
        // 旧设置没有 customSkills 字段时仍能解码。
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacy.customSkills.isEmpty)
    }

    @Test func focusHighlightSettingsRoundTripAndLegacyDimMigration() throws {
        let defaults = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(defaults.focusHighlight == .off)
        #expect(defaults.focusDimLevel == 0)

        // 旧设置只有淡化值：等价迁移为「段焦点」，保持原有淡化行为。
        let legacyDim = try JSONDecoder().decode(AppSettings.self, from: Data("{\"focusDimLevel\":0.3}".utf8))
        #expect(legacyDim.focusHighlight == .paragraph)
        #expect(legacyDim.focusDimLevel == 0.3)

        // 开启焦点但淡化值为 0 时自动补默认淡化，保证焦点效果立即可见。
        var settings = AppSettings()
        settings.setFocusHighlight(.sentence)
        #expect(settings.focusHighlight == .sentence)
        #expect(settings.focusDimLevel == AppSettings.defaultFocusDimWhenHighlighting)

        for mode in FocusHighlight.allCases {
            var s = AppSettings()
            s.setFocusHighlight(mode)
            let roundTrip = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(s))
            #expect(roundTrip.focusHighlight == mode)
            #expect(roundTrip.focusDimLevel == s.focusDimLevel)
            #expect(!mode.title.isEmpty)
            #expect(!mode.shortTitle.isEmpty)
            #expect(!mode.symbolName.isEmpty)
        }

        #expect(EnglishStrings.table["关闭焦点"] == "Focus Off")
        #expect(EnglishStrings.table["行焦点"] == "Focus Line")
        #expect(EnglishStrings.table["句焦点"] == "Focus Sentence")
        #expect(EnglishStrings.table["段焦点"] == "Focus Paragraph")
        #expect(EnglishStrings.table["焦点"] == "Focus")
        #expect(EnglishStrings.table["打字机"] == "Typewriter")
        #expect(EnglishStrings.table["缩放刻度"] == "Zoom Ruler")
        #expect(EnglishStrings.table["显示缩放刻度与焦点、打字机模式。"] != nil)
    }
}

@Suite("Storage")
struct StorageTests {
    private func tempRoot() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qw-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func legacyNoteMarkdownRoundtrip() throws {
        var note = Note(title: "书名：副标题", body: "第一行\n第二行：带冒号")
        note.createdAt = Date(timeIntervalSince1970: 1700000000)
        let md = note.toMarkdown()
        let parsed = Note.parseMarkdown(md)
        #expect(parsed?.id == note.id)
        #expect(parsed?.displayTitle == note.displayTitle)
        #expect(parsed?.bodyText == note.bodyText)
        #expect(parsed?.createdAt == note.createdAt)
        #expect(parsed?.annotation == "")

        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        let projects = try store.loadProjects()
        #expect(projects.contains(where: { $0.id == ResearchStore.defaultProjectID }))
        var expected = note
        expected.project = ResearchStore.defaultProjectID
        expected.folder = "读书笔记"
        note.project = expected.project
        note.folder = expected.folder
        _ = try store.save(note)
        let loaded = try store.loadAll()
        #expect(loaded.first?.id == expected.id)
        #expect(loaded.first?.title == expected.title)
        #expect(loaded.first?.bodyText == expected.bodyText)
        #expect(loaded.first?.folder == expected.folder)
        #expect(store.load(id: note.id)?.title == expected.title)
        #expect(store.load(id: note.id)?.project == expected.project)
        #expect(store.load(id: note.id)?.bodyText == expected.bodyText)
        // v2 真源：sections/<id>.qwdoc.json（{ title, doc }），不再写 .md。
        let libDir = layout.researchProjectDir(ResearchStore.defaultProjectID)
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("outline.json").path))
        let sectionURL = libDir.appendingPathComponent("sections/\(note.id).qwdoc.json")
        #expect(FileManager.default.fileExists(atPath: sectionURL.path))
        let wrapper = try JSONCoding.read(ResearchDocumentFile.self, from: sectionURL)
        #expect(wrapper.schemaVersion == FormatVersion.current)
        #expect(wrapper.title == "书名：副标题")
        #expect(!FileManager.default.fileExists(atPath: libDir.appendingPathComponent("读书笔记/\(note.id).md").path))
    }

    @Test func researchProjectsFoldersAndKinds() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        _ = try store.loadProjects()

        let project = try store.createProject(name: "读书与随想")
        let folders = store.folders(inProject: project.id)
        #expect(folders.contains("读书笔记"))
        #expect(folders.contains("日常笔记"))
        #expect(folders.contains("收录"))

        // 嵌套文件夹：随学笔记 / 综合学习（结构存在 outline.json 里，不再是真实目录）。
        let parent = try store.createFolder(projectID: project.id, name: "随学笔记")
        let child = try store.createFolder(projectID: project.id, parentFolder: parent, name: "综合学习")
        #expect(child == "随学笔记/综合学习")
        let renamed = try store.renameFolder(projectID: project.id, path: child, newName: "综合学习笔记")
        #expect(renamed == "随学笔记/综合学习笔记")
        let libDir = layout.researchProjectDir(project.id)
        #expect(!FileManager.default.fileExists(atPath: libDir.appendingPathComponent("随学笔记").path))

        // 三类资料写进不同文件夹；移动只改结构树，不搬正文文件。
        let reading = Note(title: "深度工作", project: project.id, folder: "读书笔记", body: "摘录一\n\n批注一")
        let daily = Note(title: "今天的三个疑问", project: project.id, folder: "日常笔记", body: "正文内容")
        let clip = Note(title: "长文转载", project: project.id, folder: "随学笔记/综合学习笔记", body: "收录内容\n\n我的想法")
        _ = try store.save(reading)
        _ = try store.save(daily)
        _ = try store.save(clip)

        let all = try store.loadAll()
        #expect(all.count == 3)
        #expect(all.first(where: { $0.id == reading.id })?.folder == "读书笔记")
        #expect(all.first(where: { $0.id == daily.id })?.kind == .daily)
        let loadedClip = all.first(where: { $0.id == clip.id })
        #expect(loadedClip?.kind == .reading) // 自定义文件夹按读书笔记处理
        #expect(loadedClip?.folder == "随学笔记/综合学习笔记")
        #expect(loadedClip?.bodyText == "收录内容\n\n我的想法")
        #expect(loadedClip?.annotation == "")

        var moved = try #require(all.first(where: { $0.id == daily.id }))
        moved.folder = "随学笔记"
        _ = try store.save(moved)
        #expect(try store.loadAll().count == 3)
        #expect(store.load(id: daily.id)?.folder == "随学笔记")
        #expect(FileManager.default.fileExists(atPath: libDir.appendingPathComponent("sections/\(daily.id).qwdoc.json").path))

        moved.folder = ""
        _ = try store.save(moved)
        #expect(try store.loadAll().count == 3)
        #expect(store.load(id: daily.id)?.folder == "")

        try store.deleteFolder(projectID: project.id, path: "随学笔记")
        #expect(store.load(id: clip.id) == nil)
        #expect(store.load(id: daily.id)?.folder == "")
        #expect(try store.loadAll().count == 2)
    }

    @Test func moveResearchFolderMovesSubtreeAndKeepsChildren() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        let project = try store.createProject(name: "移动测试")
        let temporary = try store.createFolder(projectID: project.id,
                                               parentFolder: "读书笔记", name: "临时")
        let nested = try store.createFolder(projectID: project.id,
                                            parentFolder: temporary, name: "临时笔记")
        let note = Note(title: "金字塔原理", project: project.id, folder: nested, body: "正文")
        _ = try store.save(note)
        let archive = try store.createFolder(projectID: project.id, name: "归档")
        let archiveTemporary = try store.createFolder(projectID: project.id,
                                                      parentFolder: archive, name: "临时")
        #expect(archiveTemporary == "归档/临时")

        // 同名冲突时自动重命名，不覆盖已有文件夹。
        let moved = try store.moveFolder(projectID: project.id, path: temporary, toParent: archive)
        #expect(moved == "归档/临时 2")
        #expect(store.load(id: note.id)?.folder == "归档/临时 2/临时笔记")
        #expect(!store.folders(inProject: project.id).contains(temporary))

        // 根目录：拖到根后与读书笔记、归档平级。
        let movedToRoot = try store.moveFolder(projectID: project.id, path: moved, toParent: "")
        #expect(movedToRoot == "临时 2")
        #expect(store.load(id: note.id)?.folder == "临时 2/临时笔记")
        #expect(store.folders(inProject: project.id).contains("临时 2/临时笔记"))

        // 不能移到自身或子文件夹中。
        let rejected = try store.moveFolder(projectID: project.id, path: "临时 2", toParent: "临时 2/临时笔记")
        #expect(rejected == "临时 2")
        #expect(store.load(id: note.id)?.folder == "临时 2/临时笔记")
    }

    @Test func legacyNotesMigrateToDefaultResearchProject() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        try layout.ensureDirectories()
        let legacy = layout.legacyNotesDir
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        var old = Note(title: "旧版读书笔记", body: "旧摘录")
        old.createdAt = Date(timeIntervalSince1970: 1700000000)
        try old.toMarkdown().write(to: legacy.appendingPathComponent("\(old.id).md"), atomically: true, encoding: .utf8)

        let store = ResearchStore(layout: layout)
        let projects = try store.loadProjects()
        #expect(projects.contains(where: { $0.id == ResearchStore.defaultProjectID && $0.name == "我的资料" }))
        let loaded = try store.loadAll()
        #expect(loaded.count == 1)
        #expect(loaded.first?.id == old.id)
        #expect(loaded.first?.project == ResearchStore.defaultProjectID)
        #expect(loaded.first?.folder == "读书笔记")
        #expect(loaded.first?.bodyText == "旧摘录")
        #expect(FileManager.default.fileExists(atPath: legacy.path) == false)
    }

    @Test func legacyMarkdownParsesTitleAndBody() {
        let legacyDaily = """
        ---
        id: "note_legacy_daily"
        type: "daily_note"
        title: "今天的三个疑问"
        created: "2026-12-01T00:00:00Z"
        ---

        ## 正文

        第一段
        第二段
        """
        let parsedDaily = Note.parseMarkdown(legacyDaily)
        #expect(parsedDaily?.displayTitle == "今天的三个疑问")
        #expect(parsedDaily?.bodyText == "第一段\n第二段")

        let legacyReading = """
        ---
        id: "note_legacy_book"
        type: "reading_note"
        book: "深度工作"
        ---

        ## 摘录

        旧摘录
        """
        let parsedBook = Note.parseMarkdown(legacyReading)
        #expect(parsedBook?.displayTitle == "深度工作")
        #expect(parsedBook?.bodyText == "旧摘录")

        let reading = Note(title: "深度工作")
        #expect(reading.citationLabel == "〔《深度工作》〕")
        #expect(reading.sourceLine == "《深度工作》")
    }

    @Test func projectStoreAndSnapshot() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = try ProjectStore.create(in: layout, name: "测试项目")
        let outline = try store.loadOutline()
        let sectionIDs = OutlineTree.sectionIDs(in: outline)
        #expect(sectionIDs.count == 1)
        let doc = RichDoc(paragraphs: [Paragraph(style: .h1, text: "标题"), Paragraph(text: "正文")])
        try store.saveDoc(doc, sectionID: sectionIDs[0])
        #expect(store.loadDoc(sectionID: sectionIDs[0]).paragraphs.map { $0.text } == ["标题", "正文"])
        try store.makeSnapshot(outline: outline)
        let snapshots = try FileManager.default.contentsOfDirectory(at: store.snapshotsDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "objects" }
        #expect(snapshots.count == 1)
        let listed = ProjectStore.listProjects(in: layout)
        #expect(listed.first?.name == "测试项目")
    }

    @Test func snapshotListRestoreDeleteAndPrune() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = try ProjectStore.create(in: layout, name: "快照项目")
        let outline = try store.loadOutline()
        let sectionID = try #require(OutlineTree.sectionIDs(in: outline).first)
        let v1 = RichDoc(paragraphs: [Paragraph(style: .body, text: "第一版")])
        let v2 = RichDoc(paragraphs: [Paragraph(style: .body, text: "第二版")])
        try store.saveDoc(v1, sectionID: sectionID)

        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let firstID = try store.makeSnapshot(outline: outline, date: base)
        try store.saveDoc(v2, sectionID: sectionID)
        let secondID = try store.makeSnapshot(outline: outline, date: base)
        #expect(firstID != secondID)
        #expect(store.listSnapshots().count == 2)
        let list = store.listSnapshots()
        #expect(list.first?.id == secondID)
        #expect(list.first?.sectionCount == 1)

        try store.restoreSnapshot(id: firstID)
        #expect(store.loadDoc(sectionID: sectionID).paragraphs.map { $0.text } == ["第一版"])
        // 恢复前自动为当前状态（第二版）再拍一份快照。
        #expect(store.listSnapshots().count == 3)

        try store.deleteSnapshot(id: secondID)
        #expect(store.listSnapshots().count == 2)
        #expect(store.listSnapshots().contains(where: { $0.id == secondID }) == false)

        for index in 3...24 {
            _ = try store.makeSnapshot(outline: outline, date: base.addingTimeInterval(Double(index)))
        }
        let pruned = store.listSnapshots()
        #expect(pruned.count == 20)
        #expect(pruned.first?.date == base.addingTimeInterval(24))
    }

    @Test func projectTrashMovesAndRestoresSubtree() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = try ProjectStore.create(in: layout, name: "回收测试")
        let outline = try store.loadOutline()
        let folder = try #require(outline.first)
        let section = try #require(folder.children.first)
        let doc = RichDoc.fromPlainText("要恢复的正文")
        try store.saveDoc(doc, sectionID: section.id)
        #expect(store.trashItems().isEmpty)

        // 整卷（含小节正文）移入项目回收站。
        let item = try store.moveToTrash(node: folder, parentID: nil, parentTitle: nil, index: 0, docs: [section.id: doc])
        #expect(item.isFolder)
        #expect(item.sectionCount == 1)
        #expect(item.title == folder.title)
        #expect(!FileManager.default.fileExists(atPath: store.docURL(section.id).path))
        #expect(store.trashItems().map { $0.id } == [item.id])
        #expect(store.trashItems().first?.parentTitle == nil)

        // 恢复后节点与正文都回到原位。
        let restored = try store.restoreFromTrash(itemID: item.id)
        #expect(restored.node == folder)
        #expect(restored.parentID == nil)
        #expect(restored.index == 0)
        #expect(store.loadDoc(sectionID: section.id) == doc)
        #expect(store.trashItems().isEmpty)

        // 单个小节从磁盘正文移入，彻底删除后不可恢复。
        let second = try store.moveToTrash(node: section, parentID: folder.id, parentTitle: folder.title, index: 0, docs: [:])
        #expect(!second.isFolder)
        #expect(second.parentTitle == folder.title)
        #expect(!FileManager.default.fileExists(atPath: store.docURL(section.id).path))
        try store.deleteTrashItem(itemID: second.id)
        #expect(store.trashItems().isEmpty)

        _ = try store.moveToTrash(node: section, parentID: folder.id, parentTitle: folder.title, index: 0, docs: [section.id: doc])
        #expect(store.trashItems().count == 1)
        try store.emptyTrash()
        #expect(store.trashItems().isEmpty)
    }

    @Test func outlineTreeMove() {
        var nodes: [OutlineNode] = [
            OutlineNode(id: "f1", title: "卷", kind: .folder, children: [
                OutlineNode(id: "s1", title: "一", kind: .section),
                OutlineNode(id: "s2", title: "二", kind: .section),
            ]),
        ]
        #expect(OutlineTree.move(&nodes, nodeID: "f1", toParentID: "f1", at: 0) == false)
        #expect(OutlineTree.move(&nodes, nodeID: "s2", toParentID: "f1", at: 0) == true)
        #expect(nodes[0].children.map { $0.id } == ["s2", "s1"])
    }

    @Test func researchTrashMovesAndRestoresNote() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        _ = try store.loadProjects()
        let doc = RichDoc.fromPlainText("可以恢复的正文")
        let note = Note(title: "回收测试", project: ResearchStore.defaultProjectID, folder: "读书笔记", doc: doc)
        _ = try store.save(note)
        try store.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)

        let item = try #require(try store.moveToTrash(id: note.id, title: note.displayTitle))
        #expect(item.noteID == note.id)
        #expect(item.fileCount == 1)
        #expect(store.load(id: note.id) == nil)
        #expect(store.loadRichDoc(id: note.id, project: note.project, folder: note.folder) == nil)
        #expect(store.trashItems().map { $0.id } == [item.id])

        let restored = try #require(try store.restoreFromTrash(itemID: item.id))
        #expect(restored.id == note.id)
        #expect(restored.project == note.project)
        #expect(restored.folder == note.folder)
        #expect(restored.doc == doc)
        #expect(store.trashItems().isEmpty)

        let second = try #require(try store.moveToTrash(id: note.id, title: note.displayTitle))
        try store.deleteTrashItem(itemID: second.id)
        #expect(store.trashItems().isEmpty)
        #expect(store.load(id: note.id) == nil)

        let other = Note(title: "空回收站测试", project: ResearchStore.defaultProjectID, folder: "",
                         body: "另一条")
        _ = try store.save(other)
        _ = try store.moveToTrash(id: other.id, title: other.displayTitle)
        #expect(store.trashItems().count == 1)
        try store.emptyTrash()
        #expect(store.trashItems().isEmpty)
    }

    @Test func researchTrashMovesAndRestoresFolder() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        let project = try #require(try store.loadProjects().first)
        let folder = "读书笔记"
        let note = Note(title: "回收书本", project: project.id, folder: folder,
                        body: "文件夹内资料")
        _ = try store.save(note)

        // 整个文件夹移入资料回收站，恢复后资料与文件夹都回来。
        let folderItem = try #require(try store.moveFolderToTrash(projectID: project.id, path: folder, title: folder))
        #expect(folderItem.kind == .folder)
        #expect(store.load(id: note.id) == nil)
        #expect(store.trashItems().map { $0.kind } == [.folder])
        #expect(try store.restoreFromTrash(itemID: folderItem.id) == nil)
        #expect(store.load(id: note.id)?.id == note.id)
        #expect(store.folders(inProject: project.id).contains(folder))
        #expect(store.trashItems().isEmpty)

        // 单资料库：再次尝试创建第二个资料项目也只会返回已有的唯一资料库。
        let again = try store.createProject(name: "回收项目")
        #expect(again.id == project.id)
        #expect(try store.loadProjects().count == 1)
    }

    @Test func workPackageCreationReadableLayoutAndResearchCopy() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try LibraryLayout.ensureLibraryRoot(root)
        let work = try WorkStore.create(in: root, name: "我的长篇")
        #expect(work.name == "我的长篇")
        let pkg = try #require(work.packageURL)
        #expect(pkg.lastPathComponent == "我的长篇.qwproj")
        #expect(FileManager.default.fileExists(atPath: pkg.appendingPathComponent("work.json").path))
        let layout = LibraryLayout(workPackage: pkg)
        #expect(layout.projectsDir.lastPathComponent == "写作")
        #expect(layout.researchDir.lastPathComponent == "资料")
        #expect(FileManager.default.fileExists(atPath: layout.projectsDir.path))
        #expect(FileManager.default.fileExists(atPath: layout.researchDir.path))
        #expect(FileManager.default.fileExists(atPath: layout.hiddenDir.path))

        // 写作项目在工程包内使用可读文件夹名，id 仍以 project.json 为准。
        let store = try ProjectStore.create(in: layout, name: "第一部小说")
        #expect(store.projectDir.lastPathComponent == "第一部小说")
        #expect(store.projectDir.deletingLastPathComponent() == layout.projectsDir)
        #expect(ProjectStore(layout: layout, projectID: store.projectID).projectDir.resolvingSymlinksInPath() == store.projectDir.resolvingSymlinksInPath())
        #expect(ProjectStore.listProjects(in: layout).map { $0.name } == ["第一部小说"])
        let outline = try store.loadOutline()
        let sid = try #require(OutlineTree.sectionIDs(in: outline).first)
        try store.saveDoc(RichDoc.fromPlainText("工程正文"), sectionID: sid)
        #expect(store.loadDoc(sectionID: sid).paragraphs.first?.text == "工程正文")
        let secondProject = try ProjectStore.create(in: layout, name: "第一部小说")
        #expect(secondProject.projectDir.lastPathComponent == "第一部小说 2")

        // 资料项目同样使用可读文件夹名，research.json 的 id 保持稳定。
        let research = ResearchStore(layout: layout)
        let defaultProject = try #require(try research.loadProjects().first)
        #expect(defaultProject.id == ResearchStore.defaultProjectID)
        #expect(layout.researchProjectDir(defaultProject.id).lastPathComponent == "我的资料")
        let note = Note(title: "工程资料", project: defaultProject.id, folder: "读书笔记", body: "内容")
        _ = try research.save(note)
        #expect(research.load(id: note.id)?.project == defaultProject.id)
        // 一个工程只有唯一资料库：再次 createProject 返回已有资料库，不再创建第二个。
        let created = try research.createProject(name: "第二资料库")
        #expect(created.id == defaultProject.id)
        #expect(try research.loadProjects().count == 1)
        #expect(layout.researchProjectDirs().count == 1)

        // 新建工程时可复制来源工程的唯一资料库。
        let copy = try WorkStore.create(in: root, name: "复制工程", copyResearchFrom: pkg)
        let copyLayout = LibraryLayout(workPackage: try #require(copy.packageURL))
        let copyResearch = ResearchStore(layout: copyLayout)
        #expect(try copyResearch.loadProjects().count == 1)
        #expect(try copyResearch.loadAll().contains(where: { $0.excerpt.contains("内容") }))

        // 重名工程包追加序号；列表只统计 .qwproj 工程。
        let duplicate = try WorkStore.create(in: root, name: "复制工程")
        #expect(duplicate.packageURL?.lastPathComponent == "复制工程 2.qwproj")
        #expect(WorkStore.listWorks(in: root).count == 3)

        // 重命名同步改包名，删除移入隐藏回收目录。
        let renamed = try WorkStore(packageURL: try #require(copy.packageURL)).rename(to: "改名工程")
        #expect(renamed.name == "改名工程")
        #expect(renamed.packageURL?.lastPathComponent == "改名工程.qwproj")
        #expect(WorkStore.listWorks(in: root).first(where: { $0.id == copy.id })?.name == "改名工程")
        let trashed = try WorkStore(packageURL: try #require(renamed.packageURL)).moveToLibraryTrash(libraryRoot: root)
        #expect(FileManager.default.fileExists(atPath: trashed.path))
        #expect(WorkStore.listWorks(in: root).count == 2)
    }

    @Test func legacyLibraryMigratesToDefaultWorkPackageWithBackup() throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacyLayout = LibraryLayout(root: root)
        try legacyLayout.ensureDirectories()
        let legacyStore = try ProjectStore.create(in: legacyLayout, name: "旧项目甲")
        let legacyOutline = try legacyStore.loadOutline()
        let legacySection = try #require(OutlineTree.sectionIDs(in: legacyOutline).first)
        try legacyStore.saveDoc(RichDoc.fromPlainText("旧正文保留"), sectionID: legacySection)

        let legacyResearch = ResearchStore(layout: legacyLayout)
        let resProject = try #require(try legacyResearch.loadProjects().first)
        let oldNote = Note(title: "旧资料书", project: resProject.id, folder: "读书笔记", body: "旧资料内容")
        _ = try legacyResearch.save(oldNote)
        try "{\"theme\":\"ink\"}".write(to: legacyLayout.settingsURL, atomically: true, encoding: .utf8)
        try Data("derived".utf8).write(to: legacyLayout.indexURL)

        #expect(LibraryMigrator.needsMigration(libraryRoot: root))
        let result = try LibraryMigrator.migrateIfNeeded(libraryRoot: root)
        #expect(result.migrated)
        let work = try #require(result.work)
        #expect(work.name == "我的工程")
        let pkg = try #require(work.packageURL)
        #expect(pkg.lastPathComponent == "我的工程.qwproj")
        let backup = try #require(result.backupURL)
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Projects").path))
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("Research").path))
        #expect(FileManager.default.fileExists(atPath: backup.appendingPathComponent("settings.json").path))

        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Projects").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Research").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("settings.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("index.sqlite").path))

        let layout = LibraryLayout(workPackage: pkg)
        let migratedProjects = ProjectStore.listProjects(in: layout)
        #expect(migratedProjects.map { $0.id } == [legacyStore.projectID])
        #expect(migratedProjects.first?.name == "旧项目甲")
        let migratedProjectDir = layout.projectDir(legacyStore.projectID)
        #expect(migratedProjectDir.deletingLastPathComponent().resolvingSymlinksInPath() == layout.projectsDir.resolvingSymlinksInPath())
        #expect(migratedProjectDir.lastPathComponent == "旧项目甲")
        let migratedStore = ProjectStore(layout: layout, projectID: legacyStore.projectID)
        #expect(migratedStore.loadDoc(sectionID: legacySection).paragraphs.first?.text == "旧正文保留")

        let migratedResearch = ResearchStore(layout: layout)
        #expect(try migratedResearch.loadProjects().map { $0.id } == [resProject.id])
        #expect(layout.researchProjectDir(resProject.id).lastPathComponent == "我的资料")
        #expect(migratedResearch.load(id: oldNote.id)?.bodyText == "旧资料内容")

        let settingsURL = LibraryLayout.librarySettingsURL(root)
        #expect(try String(contentsOf: settingsURL, encoding: .utf8).contains("ink"))

        // 幂等：再次运行不再迁移。
        #expect(!LibraryMigrator.needsMigration(libraryRoot: root))
        let again = try LibraryMigrator.migrateIfNeeded(libraryRoot: root)
        #expect(!again.migrated)
        #expect(WorkStore.listWorks(in: root).count == 1)
    }
}

@Suite("Search")
struct SearchTests {
    private func tempIndexURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("qw-index-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("index.sqlite")
    }

    @Test func ftsChineseSubstringSearch() async throws {
        let indexURL = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: indexURL.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: indexURL)
        let note = Note(title: "深度工作", body: "注意力经济时代，深度工作是一种稀缺能力。")
        try await service.indexNote(note, embedder: nil)
        let results = try HybridSearch.search(index: service.index, query: "注意力经济", queryEmbedding: nil)
        #expect(results.first?.noteID == note.id)
        let empty = try HybridSearch.search(index: service.index, query: "", queryEmbedding: nil)
        #expect(empty.isEmpty)
    }

    @Test func hybridVectorSearchAndNoteDedupe() async throws {
        struct KeywordEmbedder: EmbeddingProvider {
            let modelID = "fake:keyword"
            func embed(texts: [String]) async throws -> [[Float]] {
                texts.map { text in
                    if text.contains("注意力") { return [1, 0, 0, 0] }
                    if text.contains("番茄") { return [0, 1, 0, 0] }
                    return [0, 0, 1, 0]
                }
            }
        }
        let indexURL = tempIndexURL()
        defer { try? FileManager.default.removeItem(at: indexURL.deletingLastPathComponent()) }
        let service = try IndexService(indexURL: indexURL)
        let embedder = KeywordEmbedder()
        let relevant = Note(title: "注意力", body: "注意力是稀缺资源，需要保护。")
        let other = Note(title: "种植", body: "番茄需要阳光和水分。")
        try await service.indexNote(relevant, embedder: embedder)
        try await service.indexNote(other, embedder: embedder)
        let queryVector = try await embedder.embed(texts: ["注意力"])
        let results = try HybridSearch.search(index: service.index, query: "如何管理注意力", queryEmbedding: queryVector[0])
        #expect(results.first?.noteID == relevant.id)
        #expect(results.first?.cosine != nil)
        #expect(try service.stats().chunkCount == 2)
        try service.deleteNote(id: relevant.id)
        #expect(try service.stats().chunkCount == 1)
    }

    @Test func chunkerSplitsLongText() {
        let note = Note(title: "长文", body: String(repeating: "字", count: 1200))
        let chunks = NoteChunker.chunks(for: note)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.count <= 520 })
    }
}

@Suite("Providers", .serialized)
struct ProviderTests {
    @Test func ollamaEmbedder() async throws {
        MockURLProtocol.handler = { request in
            #expect(request.url?.path.hasSuffix("/api/embed") ?? false)
            let body = #"{"embeddings":[[0.1,0.2],[0.3,0.4]]}"#.data(using: .utf8)!
            return (200, ["Content-Type": "application/json"], body)
        }
        let embedder = OllamaEmbedder(baseURL: URL(string: "http://localhost:11434")!, model: "bge-m3", session: MockURLProtocol.session())
        let vectors = try await embedder.embed(texts: ["甲", "乙"])
        #expect(vectors.count == 2)
        #expect(abs(vectors[0][0] - 0.1) < 0.0001)
        #expect(embedder.modelID == "ollama:bge-m3")
    }

    @Test func openAIChatStreaming() async throws {
        MockURLProtocol.handler = { _ in
            let sse = """
            data: {"choices":[{"delta":{"content":"你好"}}]}

            data: {"choices":[{"delta":{"content":"，世界"}}]}

            data: [DONE]

            """
            return (200, ["Content-Type": "text/event-stream"], sse.data(using: .utf8)!)
        }
        let provider = OpenAICompatibleChat(baseURL: URL(string: "https://example.com/v1")!, model: "gpt-test", apiKey: "k", session: MockURLProtocol.session())
        var text = ""
        for try await chunk in provider.stream(system: "sys", messages: [ChatMessage(role: .user, content: "hi")]) {
            text += chunk
        }
        #expect(text == "你好，世界")
    }

    @Test func ollamaChatStreaming() async throws {
        MockURLProtocol.handler = { _ in
            let ndjson = "{\"message\":{\"content\":\"第一句\"},\"done\":false}\n{\"message\":{\"content\":\"第二句\"},\"done\":true}\n"
            return (200, ["Content-Type": "application/x-ndjson"], ndjson.data(using: .utf8)!)
        }
        let provider = OllamaChat(baseURL: URL(string: "http://localhost:11434")!, model: "qwen", session: MockURLProtocol.session())
        var text = ""
        for try await chunk in provider.stream(system: nil, messages: [ChatMessage(role: .user, content: "hi")]) {
            text += chunk
        }
        #expect(text == "第一句第二句")
    }

    @Test func ollamaPullProgress() async throws {
        MockURLProtocol.handler = { _ in
            let lines = "{\"status\":\"pulling manifest\"}\n{\"status\":\"downloading\",\"total\":100,\"completed\":50}\n{\"status\":\"success\"}\n"
            return (200, ["Content-Type": "application/x-ndjson"], lines.data(using: .utf8)!)
        }
        let client = OllamaClient(baseURL: URL(string: "http://localhost:11434")!)
        var progress: [OllamaPullProgress] = []
        try await client.pullModel("bge-m3", session: MockURLProtocol.session()) { progress.append($0) }
        #expect(progress.count == 3)
        #expect(progress[1].fraction == 0.5)
    }

    @Test func chatPresetsFillProviderAndModels() {
        let ids = Set(ChatPreset.builtIn.map { $0.id })
        for name in ["openai", "anthropic", "deepseek", "qwen", "zhipu", "moonshot", "ark", "siliconflow", "gemini", "ollama", "custom"] {
            #expect(ids.contains(name))
        }
        for preset in ChatPreset.builtIn where preset.id != ChatPreset.customID {
            #expect(!preset.baseURL.isEmpty)
            #expect(!preset.models.isEmpty)
        }
        #expect(ChatPreset.match(kind: .anthropic, baseURL: "https://api.anthropic.com/v1").id == "anthropic")
        #expect(ChatPreset.match(kind: .openAICompatible, baseURL: "https://api.deepseek.com/v1").id == "deepseek")
        #expect(ChatPreset.match(kind: .ollama, baseURL: "http://127.0.0.1:11434").needsKey == false)
        #expect(ChatPreset.match(kind: .openAICompatible, baseURL: "https://my-proxy.example/v1").id == ChatPreset.customID)
    }

    @Test func visionCapabilityHeuristic() {
        #expect(!ModelCapabilities.supportsVision(kind: .openAICompatible, model: "deepseek-chat"))
        #expect(!ModelCapabilities.supportsVision(kind: .openAICompatible, model: "qwen-plus"))
        #expect(!ModelCapabilities.supportsVision(kind: .ollama, model: "qwen3:8b"))
        #expect(!ModelCapabilities.supportsVision(kind: .ollama, model: "llama3.2"))
        #expect(ModelCapabilities.supportsVision(kind: .openAICompatible, model: "gpt-4o-mini"))
        #expect(ModelCapabilities.supportsVision(kind: .anthropic, model: "claude-sonnet-4-20250514"))
        #expect(ModelCapabilities.supportsVision(kind: .openAICompatible, model: "gemini-2.5-flash"))
        #expect(ModelCapabilities.supportsVision(kind: .openAICompatible, model: "qwen2.5-vl-72b"))
        #expect(ModelCapabilities.supportsVision(kind: .ollama, model: "llava:13b"))
        #expect(ModelCapabilities.supportsVision(kind: .openAICompatible, model: "some-new-model"))
        #expect(!ModelCapabilities.supportsVision(kind: .openAICompatible, model: ""))
    }

    @Test func multimodalChatRequestBodies() async throws {
        let image = ChatImage(mimeType: "image/png", data: Data([0x89, 0x50, 0x4E, 0x47]))
        let message = ChatMessage(role: .user, content: "描述这张图", images: [image])

        MockURLProtocol.handler = { request in
            let body = mockBodyData(request)
            let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let messages = try #require(obj["messages"] as? [[String: Any]])
            let user = try #require(messages.first(where: { $0["role"] as? String == "user" }))
            let parts = try #require(user["content"] as? [[String: Any]])
            #expect(parts.contains(where: { ($0["type"] as? String) == "text" && ($0["text"] as? String) == "描述这张图" }))
            #expect(parts.contains(where: {
                guard ($0["type"] as? String) == "image_url", let imageURL = $0["image_url"] as? [String: Any] else { return false }
                return (imageURL["url"] as? String)?.hasPrefix("data:image/png;base64,") == true
            }))
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"好\"}}]}\n\ndata: [DONE]\n\n"
            return (200, ["Content-Type": "text/event-stream"], sse.data(using: .utf8)!)
        }
        let openAI = OpenAICompatibleChat(baseURL: URL(string: "https://example.com/v1")!, model: "gpt-4o", apiKey: "k", session: MockURLProtocol.session())
        var openAIText = ""
        for try await chunk in openAI.stream(system: "sys", messages: [message]) { openAIText += chunk }
        #expect(openAIText == "好")

        MockURLProtocol.handler = { request in
            let body = mockBodyData(request)
            let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let messages = try #require(obj["messages"] as? [[String: Any]])
            let user = try #require(messages.first(where: { $0["role"] as? String == "user" }))
            let blocks = try #require(user["content"] as? [[String: Any]])
            let imageBlock = try #require(blocks.first(where: { ($0["type"] as? String) == "image" }))
            let source = try #require(imageBlock["source"] as? [String: Any])
            #expect((source["type"] as? String) == "base64")
            #expect((source["media_type"] as? String) == "image/png")
            #expect(!((source["data"] as? String) ?? "").isEmpty)
            let sse = "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"好\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n"
            return (200, ["Content-Type": "text/event-stream"], sse.data(using: .utf8)!)
        }
        let anthropic = AnthropicChat(baseURL: URL(string: "https://api.anthropic.com/v1")!, model: "claude-sonnet-4-20250514", apiKey: "k", session: MockURLProtocol.session())
        var anthropicText = ""
        for try await chunk in anthropic.stream(system: "sys", messages: [message]) { anthropicText += chunk }
        #expect(anthropicText == "好")

        MockURLProtocol.handler = { request in
            let body = mockBodyData(request)
            let obj = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let messages = try #require(obj["messages"] as? [[String: Any]])
            let user = try #require(messages.first(where: { $0["role"] as? String == "user" }))
            #expect(user["content"] as? String == "描述这张图")
            let images = try #require(user["images"] as? [String])
            #expect(images == [Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()])
            let ndjson = "{\"message\":{\"content\":\"好\"},\"done\":true}\n"
            return (200, ["Content-Type": "application/x-ndjson"], ndjson.data(using: .utf8)!)
        }
        let ollama = OllamaChat(baseURL: URL(string: "http://localhost:11434")!, model: "llava", session: MockURLProtocol.session())
        var ollamaText = ""
        for try await chunk in ollama.stream(system: nil, messages: [message]) { ollamaText += chunk }
        #expect(ollamaText == "好")
    }

    @Test func researchStoreRichDocSidecarRoundtrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qw-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let store = ResearchStore(layout: layout)
        _ = try store.loadProjects()
        let doc = RichDoc(paragraphs: [
            Paragraph(style: .h1, text: "我的中国心"),
            Paragraph(style: .body, text: "基本信息"),
        ])
        let note = Note(title: "我的中国心", project: ResearchStore.defaultProjectID, folder: "读书笔记", doc: doc)
        _ = try store.save(note)
        try store.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)

        let loaded = try #require(store.load(id: note.id))
        #expect(loaded.doc == doc)
        #expect(try store.loadAll(includeRichDocs: true).first(where: { $0.id == note.id })?.doc == doc)
        #expect(store.folders(inProject: ResearchStore.defaultProjectID).count == 3)

        var moved = loaded
        moved.folder = ""
        _ = try store.save(moved)
        try store.saveRichDoc(doc, id: moved.id, project: moved.project, folder: moved.folder)
        #expect(store.load(id: note.id)?.doc == doc)
        #expect(store.load(id: note.id)?.folder == "")

        try store.delete(id: note.id)
        #expect(store.load(id: note.id) == nil)
        #expect(store.loadRichDoc(id: note.id, project: note.project, folder: "") == nil)
    }

    @Test func corruptFilesAreBackedUpAndReported() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qw-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = LibraryLayout(root: root)
        let projectStore = try ProjectStore.create(in: layout, name: "损坏测试")
        let outline = try projectStore.loadOutline()
        let sectionID = try #require(OutlineTree.sectionIDs(in: outline).first)
        try projectStore.saveDoc(RichDoc(paragraphs: [Paragraph(style: .body, text: "原始正文")]), sectionID: sectionID)
        try Data("not-json".utf8).write(to: projectStore.docURL(sectionID))

        let docs = projectStore.loadAllDocs(outline: outline)
        #expect(docs[sectionID]?.paragraphs.first?.text == "")
        #expect(projectStore.loadIssues.count == 1)
        let backupName = try #require(projectStore.loadIssues.first?.backup)
        #expect(backupName.contains(".qwdoc.json.corrupt-"))
        #expect(backupName.hasSuffix(".bak"))
        let backupURL = projectStore.sectionsDir.appendingPathComponent(backupName)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        #expect(try String(contentsOf: backupURL, encoding: .utf8) == "not-json")

        // 再次读取同一损坏文件不会重复生成备份。
        _ = projectStore.loadDoc(sectionID: sectionID)
        let backups = try FileManager.default.contentsOfDirectory(atPath: projectStore.sectionsDir.path)
            .filter { $0.contains(".corrupt-") && $0.hasSuffix(".bak") }
        #expect(backups.count == 1)

        // 资料富文本损坏：返回 nil、保留备份并上报。
        let research = ResearchStore(layout: layout)
        _ = try research.loadProjects()
        let note = Note(title: "损坏资料", project: ResearchStore.defaultProjectID, folder: "读书笔记", doc: RichDoc.fromPlainText("正文"))
        _ = try research.save(note)
        let richURL = try research.saveRichDoc(RichDoc.fromPlainText("正文"), id: note.id, project: note.project, folder: note.folder)
        try Data("broken".utf8).write(to: richURL)
        research.resetLoadIssues()
        #expect(research.loadRichDoc(id: note.id, project: note.project, folder: note.folder) == nil)
        #expect(research.loadIssues.count == 1)
        let richBackup = try #require(research.loadIssues.first?.backup)
        #expect(FileManager.default.fileExists(atPath: richURL.deletingLastPathComponent().appendingPathComponent(richBackup).path))

        // 损坏的 research.json 不覆盖写回原文件。
        let projectDir = layout.researchProjectDir(ResearchStore.defaultProjectID)
        let infoURL = projectDir.appendingPathComponent("research.json")
        try Data("bad-json".utf8).write(to: infoURL)
        let projects = try research.loadProjects()
        #expect(projects.contains(where: { $0.id == ResearchStore.defaultProjectID }))
        #expect(try String(contentsOf: infoURL, encoding: .utf8) == "bad-json")
        #expect(research.loadIssues.contains(where: { $0.file == "research.json" }))
        #expect((research.loadIssues.first?.backup ?? "").contains("research.json.corrupt-"))
    }
}

final class ExportTests {
    @Test func markdownAndDocxExportKeepStructure() throws {
        let doc = MergedDoc(paragraphs: [
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p1", style: .h1, runs: [TextRun(text: "第一章")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p2", style: .bullet, runs: [TextRun(text: "要点")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p3", style: .body, runs: [
                TextRun(text: "加粗", attrs: InlineAttrs(bold: true)),
                TextRun(text: "与斜体", attrs: InlineAttrs(italic: true)),
                TextRun(text: "〔", attrs: InlineAttrs(citation: CitationRef(noteID: "n1", label: "《深度工作》")))
            ])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p4", style: .body, runs: [TextRun(text: "A|B")], table: TableCellRef(tableID: "t1", row: 0, column: 0, rows: 1, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p5", style: .body, runs: [TextRun(text: "值 <1>")], table: TableCellRef(tableID: "t1", row: 0, column: 1, rows: 1, columns: 2)))
        ])
        let md = DocumentExporter.markdown(doc, title: "示例", citationLabels: ["n1": "《深度工作》p.87"])
        #expect(md.contains("# 示例"))
        #expect(md.contains("# 第一章"))
        #expect(md.contains("- 要点"))
        #expect(md.contains("**加粗**"))
        #expect(md.contains("*与斜体*"))
        #expect(md.contains("〔《深度工作》p.87〕"))
        #expect(md.contains("| A\\|B | 值 <1> |"))

        let data = try DocumentExporter.docx(doc, title: "示例", citationLabels: ["n1": "《深度工作》p.87"])
        #expect(data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04])) // ZIP local header
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("[Content_Types].xml"))
        #expect(text.contains("word/document.xml"))
        #expect(text.contains("Heading1"))
        #expect(text.contains("&lt;1&gt;")) // XML 转义
    }

    @Test func exportTablesListsAndImagesInPlace() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("qw-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: tmp.appendingPathComponent("ok.png"))

        let doc = MergedDoc(paragraphs: [
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p0", style: .body, runs: [TextRun(text: "表前")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p1", style: .body, runs: [
                TextRun(text: "表头", attrs: InlineAttrs(bold: true)),
                TextRun(text: "\n副行", attrs: InlineAttrs(italic: true))
            ], table: TableCellRef(tableID: "t1", row: 0, column: 0, rows: 2, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p2", style: .body, runs: [TextRun(text: "右")], table: TableCellRef(tableID: "t1", row: 0, column: 1, rows: 2, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p3", style: .body, runs: [TextRun(text: "下")], table: TableCellRef(tableID: "t1", row: 1, column: 0, rows: 2, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p4", style: .body, runs: [TextRun(text: "尾")], table: TableCellRef(tableID: "t1", row: 1, column: 1, rows: 2, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p5", style: .body, runs: [TextRun(text: "表后")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p6", style: .ordered, runs: [TextRun(text: "第一")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p7", style: .ordered, runs: [TextRun(text: "第二")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p8", style: .orderedParen, runs: [TextRun(text: "甲")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p9", style: .alphaUpper, runs: [TextRun(text: "A项")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p10", style: .romanLower, runs: [TextRun(text: "小")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(style: .body, runs: [], alignment: .right, image: ImageRef(filename: "ok.png", naturalWidth: 100, naturalHeight: 50))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(style: .body, runs: [], image: ImageRef(filename: "ok.png", naturalWidth: 100, naturalHeight: 50))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(style: .body, runs: [], image: ImageRef(filename: "missing.png", naturalWidth: 100, naturalHeight: 50))),
        ])

        let md = DocumentExporter.markdown(doc)
        #expect(md.contains("表前\n\n| **表头**<br>*副行* | 右 |\n| --- | --- |\n| 下 | 尾 |\n\n表后"))
        #expect(md.contains("1. 第一\n2. 第二"))
        #expect(md.contains("1) 甲"))
        #expect(md.contains("A. A项"))
        #expect(md.contains("i. 小"))

        let data = try DocumentExporter.docx(doc, assetsDir: tmp)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("word/numbering.xml"))
        #expect(text.contains("<w:numPr>"))
        #expect(text.contains(#"<w:numId w:val="6"/>"#))
        #expect(text.contains(#"<w:numId w:val="7"/>"#))
        #expect(text.contains(#"<w:numId w:val="8"/>"#))
        #expect(text.contains(#"<w:numId w:val="11"/>"#))

        let beforeRange = try #require(text.range(of: "表前"))
        let tableRange = try #require(text.range(of: "<w:tbl>"))
        let afterRange = try #require(text.range(of: "表后"))
        #expect(beforeRange.lowerBound < tableRange.lowerBound)
        #expect(tableRange.lowerBound < afterRange.lowerBound)

        #expect(text.contains("<w:br/>"))
        #expect(text.contains("<w:r><w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">表头</w:t></w:r>"))
        #expect(text.contains("<w:r><w:rPr><w:i/></w:rPr><w:t xml:space=\"preserve\">副行</w:t></w:r>"))

        #expect(text.contains("word/media/image1.png"))
        #expect(text.contains(#"<wp:docPr id="1""#))
        #expect(text.contains(#"<wp:docPr id="2""#))
        #expect(text.contains(#"<w:jc w:val="right"/>"#))
        #expect(text.contains("〔图片缺失：missing.png〕"))
        #expect(!text.contains("word/media/missing"))
        #expect(!text.contains(#"Target="media/missing.png""#))
        #expect(text.components(separatedBy: "word/media/image1.png").count == 3)
    }

    @Test func plainTextExportKeepsReadableContentWithoutMarkup() throws {
        let doc = MergedDoc(paragraphs: [
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p1", style: .h1, runs: [TextRun(text: "第一章")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p2", style: .body, runs: [
                TextRun(text: "加粗", attrs: InlineAttrs(bold: true)),
                TextRun(text: "与斜体", attrs: InlineAttrs(italic: true)),
                TextRun(text: "〔", attrs: InlineAttrs(citation: CitationRef(noteID: "n1", label: "《深度工作》")))
            ])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p3", style: .bullet, runs: [TextRun(text: "要点")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p4", style: .ordered, runs: [TextRun(text: "第一")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p5", style: .ordered, runs: [TextRun(text: "第二")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p6", style: .body, runs: [TextRun(text: "表头")], table: TableCellRef(tableID: "t1", row: 0, column: 0, rows: 1, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p7", style: .body, runs: [TextRun(text: "值")], table: TableCellRef(tableID: "t1", row: 0, column: 1, rows: 1, columns: 2))),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(style: .body, runs: [], image: ImageRef(filename: "ok.png", naturalWidth: 100, naturalHeight: 50))),
        ])
        let text = DocumentExporter.plainText(doc, title: "示例", citationLabels: ["n1": "《深度工作》p.87"])
        #expect(text.hasPrefix("示例\n\n第一章\n\n"))
        #expect(text.contains("加粗与斜体〔《深度工作》p.87〕"))
        #expect(text.contains("● 要点"))
        #expect(text.contains("1. 第一\n2. 第二"))
        #expect(text.contains("表头\t值"))
        #expect(text.contains("[图片：ok.png]"))
        #expect(!text.contains("**"))
        #expect(!text.contains("#"))
        #expect(!text.contains("- [ ]"))
    }

    @Test func docxUsesQuillPublicationStyleWithHeaderAndFooter() throws {
        let doc = MergedDoc(paragraphs: [
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p1", style: .h1, runs: [TextRun(text: "第一章 起点")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p2", style: .h2, runs: [TextRun(text: "第一节")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p3", style: .body, runs: [TextRun(text: "正文段落。")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p4", style: .quote, runs: [TextRun(text: "引用。")])),
            MergedParagraph(sectionID: "s1", paragraph: Paragraph(id: "p5", style: .body, runs: [TextRun(text: "单元格")], table: TableCellRef(tableID: "t1", row: 0, column: 0, rows: 1, columns: 1))),
        ])
        let data = try DocumentExporter.docx(doc, headerText: "我的书稿")
        let text = String(decoding: data, as: UTF8.self)
        // 包结构：页眉、页脚及其关系与内容类型。
        #expect(text.contains("word/header1.xml"))
        #expect(text.contains("word/footer1.xml"))
        #expect(text.contains(#"<w:headerReference w:type="default""#))
        #expect(text.contains(#"<w:footerReference w:type="default""#))
        #expect(text.contains("header+xml"))
        #expect(text.contains("footer+xml"))
        #expect(text.contains("我的书稿"))
        #expect(text.contains(#"<w:fldSimple w:instr=" PAGE ""#))
        #expect(text.contains(#"<w:fldSimple w:instr=" NUMPAGES ""#))
        #expect(text.contains("第 "))
        #expect(text.contains(" 页 / 共 "))
        // 正文：宋体 12pt、1.5 倍行距、首行缩进 2 字符、两端对齐。
        #expect(text.contains(#"w:eastAsia="Songti SC""#))
        #expect(text.contains(#"<w:sz w:val="24"/>"#))
        #expect(text.contains(#"w:line="360" w:lineRule="auto""#))
        #expect(text.contains(#"w:firstLine="480" w:firstLineChars="200""#))
        #expect(text.contains(#"<w:jc w:val="both"/>"#))
        // 章节标题：黑体加粗，一级标题居中。
        #expect(text.contains(#"w:eastAsia="Heiti SC""#))
        #expect(text.contains(#"<w:outlineLvl w:val="0"/>"#))
        #expect(text.contains(#"<w:jc w:val="center"/>"#))
        #expect(text.contains("TableText"))
        #expect(text.contains("ListParagraph"))
    }
}

final class ImportTests {
    @Test func markdownImportBuildsRichDoc() {
        let md = """
        # 第一章 开始

        普通段落第一行
        第二行。

        ## 小节标题

        > 引用 **重点**

        - 实心项
        * 星号项
        - [ ] 待办项

        1. 第一项
        2. 第二项
        1) 括号编号

        ### 三级标题

        正文含 **加粗**、*斜体* 与 ***粗斜体***，以及 snake_case 不应斜体。

        `code` 保持原样。

        #### 四级标题

        结尾段落。
        """
        let result = MarkdownImporter.importDocument(text: md, fileName: "notes.md")
        #expect(result.title == "第一章 开始")
        let doc = result.doc
        #expect(doc.paragraphs.map { $0.style } == [
            .h1, .body, .h2, .quote, .bullet, .bullet, .check, .ordered, .ordered, .orderedParen, .h3, .body, .body, .body, .body
        ])
        #expect(doc.paragraphs[1].text == "普通段落第一行第二行。")
        #expect(doc.paragraphs[11].runs.contains(where: { $0.text == "加粗" && $0.attrs?.bold == true }))
        #expect(doc.paragraphs[11].runs.contains(where: { $0.text == "斜体" && $0.attrs?.italic == true }))
        #expect(doc.paragraphs[11].runs.contains(where: { $0.text == "粗斜体" && $0.attrs?.bold == true && $0.attrs?.italic == true }))
        #expect(doc.paragraphs[11].text.contains("snake_case"))
        #expect(doc.paragraphs[12].text == "`code` 保持原样。")
        #expect(doc.paragraphs[13].style == .body)
        #expect(doc.paragraphs[13].text == "四级标题")
        #expect(doc.paragraphs[14].text == "结尾段落。")
    }

    @Test func plainTextImportSplitsParagraphsByBlankLines() {
        let txt = "第一段第一行\n第一段第二行\n\nSecond line one\nsecond line two\n\n\n第三段"
        let result = MarkdownImporter.importDocument(text: txt, fileName: "草稿.txt")
        #expect(result.title == "草稿")
        let doc = result.doc
        #expect(doc.paragraphs.count == 3)
        #expect(doc.paragraphs[0].text == "第一段第一行第一段第二行")
        #expect(doc.paragraphs[1].text == "Second line one second line two")
        #expect(doc.paragraphs[2].text == "第三段")
        #expect(doc.paragraphs.allSatisfy { $0.style == .body })
    }

    @Test func importFileReadsMarkdownWithFallbackTitle() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qw-import-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try "没有一级标题的正文。".write(to: url, atomically: true, encoding: .utf8)
        let result = try MarkdownImporter.importFile(at: url)
        #expect(result.title == url.deletingPathExtension().lastPathComponent)
        #expect(result.doc.paragraphs.first?.text == "没有一级标题的正文。")
    }
}

@Suite("Settings")
struct SettingsTests {
    @Test func missingFieldsDecodeToDefaultValues() throws {
        let json = "{\"theme\":\"ink\"}"
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.theme == .ink)
        #expect(settings.fontSize == AppSettings.defaultFontSize)
        #expect(settings.columnWidth == AppSettings.defaultColumnWidth)
        #expect(settings.focusDimLevel == AppSettings.defaultFocusDimLevel)
        #expect(settings.fontSize == 17 && settings.columnWidth == 620 && settings.focusDimLevel == 0)
        #expect(settings.lineHeight == AppSettings.defaultLineHeight)
        #expect(settings.paragraphSpacing == AppSettings.defaultParagraphSpacing)
    }

    @Test func legacyLineHeightIsConvertedToLineHeightMultipleSemantics() throws {
        let json = "{\"lineHeight\":1.75}"
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.lineHeightScaleVersion == AppSettings.currentLineHeightScaleVersion)
        #expect(settings.lineHeight == 1.25)
    }

    @Test func currentLineHeightIsPreservedAndParagraphSpacingRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(url: dir.appendingPathComponent("settings.json"))
        var changed = AppSettings()
        changed.lineHeight = 1.55
        changed.paragraphSpacing = 0.8
        try store.save(changed)
        let loaded = store.load()
        #expect(loaded == changed)
        #expect(loaded.lineHeight == 1.55)
        #expect(loaded.paragraphSpacing == 0.8)
    }

    @Test func defaultSettingsRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qw-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(url: dir.appendingPathComponent("settings.json"))
        #expect(store.load() == AppSettings())
        var changed = AppSettings()
        changed.theme = .celadon
        changed.fontSize = 21
        changed.columnWidth = 760
        changed.focusDimLevel = 0.4
        try store.save(changed)
        #expect(store.load() == changed)
    }

    @Test func listMarkerTextAndNumbering() {
        #expect(ListMarker.text(style: .ordered, index: 1) == "1.")
        #expect(ListMarker.text(style: .orderedParen, index: 3) == "3)")
        #expect(ListMarker.text(style: .alphaUpper, index: 27) == "A.")
        #expect(ListMarker.text(style: .alphaLower, index: 2) == "b.")
        #expect(ListMarker.text(style: .romanUpper, index: 4) == "IV.")
        #expect(ListMarker.text(style: .romanLower, index: 9) == "ix.")
        #expect(ListMarker.text(style: .bullet, index: 5) == "●")
        #expect(ListMarker.text(style: .bulletDash, index: 5) == "–")
        #expect(ListMarker.text(style: .check, index: 5) == "☐")
        #expect(ListMarker.isNumbered(.ordered))
        #expect(ListMarker.isNumbered(.romanLower))
        #expect(!ListMarker.isNumbered(.bullet))
        #expect(!ListMarker.isNumbered(.check))
        #expect(!ListMarker.isNumbered(.body))
        #expect(!ListMarker.isNumbered(.h1))
    }

    @Test func legacyChatConfigMigratesToChatProfile() throws {
        let json = """
        {"chat":{"kind":"openai","baseURL":"https://api.deepseek.com/v1","model":"deepseek-chat"}}
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.chatProfiles.count == 1)
        let profile = try #require(settings.activeChatProfile)
        #expect(profile.kind == .openAICompatible)
        #expect(profile.presetID == "deepseek")
        #expect(profile.model == "deepseek-chat")
        #expect(profile.baseURL == "https://api.deepseek.com/v1")
        #expect(settings.activeChatProfileID == profile.id)
        #expect(settings.aiMode == .standard)

        var updated = settings
        updated.chatProfiles.append(ChatProfile(name: "Claude", presetID: "anthropic", kind: .anthropic, baseURL: "https://api.anthropic.com/v1", model: "claude-sonnet-4-20250514"))
        updated.activeChatProfileID = updated.chatProfiles.last?.id
        updated.syncChatFromActiveProfile()
        #expect(updated.chat.kind == .anthropic)
        #expect(updated.chat.model == "claude-sonnet-4-20250514")
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(updated))
        #expect(roundTrip.chatProfiles == updated.chatProfiles)
        #expect(roundTrip.activeChatProfileID == updated.activeChatProfileID)
        #expect(roundTrip.chat == updated.chat)
        #expect(roundTrip.aiMode == .standard)
    }

    @Test func aiInteractionModeThreeStatesAndEnglishCoverage() throws {
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacy.aiMode == .standard)
        #expect(AIInteractionMode.allCases == [.standard, .plan, .answerOnly])

        for mode in AIInteractionMode.allCases {
            var settings = AppSettings()
            settings.aiMode = mode
            let roundTrip = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(settings))
            #expect(roundTrip.aiMode == mode)
            #expect(!mode.title.isEmpty)
            #expect(!mode.symbolName.isEmpty)
            #expect(!mode.subtitle.isEmpty)
            #expect(!mode.help.isEmpty)
        }

        // 直接检查英文表（避免并行测试之间修改全局 L10n.language）。
        #expect(EnglishStrings.table["标准"] == "Standard")
        #expect(EnglishStrings.table["计划"] == "Plan")
        #expect(EnglishStrings.table["仅回答"] == "Answer Only")
        #expect(EnglishStrings.table["仅回答请求"] == "Answer-Only Request")
        #expect(EnglishStrings.table["正在回答…"] == "Answering…")
        #expect(EnglishStrings.table["/仅回答"] == "/answer")
        #expect(EnglishStrings.table["标准 / 计划 / 仅回答"] == "Standard / Plan / Answer Only")
        #expect(EnglishStrings.table["以下是本次提供的参考材料与上下文：\n\n"] != nil)
        #expect(PromptTemplates.answerOnlySystemPrompt().contains("只回答作者的问题"))
        #expect(!PromptTemplates.answerOnlySystemPrompt().contains("输出协议"))
    }

    @Test func helpProjectInstallsAsCompleteExample() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qw-help-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let info = try HelpProject.installIfNeeded(in: root)
        let package = try #require(info.packageURL)
        #expect(FileManager.default.fileExists(atPath: package.appendingPathComponent("work.json").path))
        let again = try HelpProject.installIfNeeded(in: root)
        #expect(again.id == info.id)

        let layout = LibraryLayout(workPackage: package)
        let projectDir = try #require(try FileManager.default.contentsOfDirectory(at: layout.projectsDir, includingPropertiesForKeys: nil).first)
        let outline = try JSONCoding.read([OutlineNode].self, from: projectDir.appendingPathComponent("outline.json"))
        #expect(OutlineTree.sectionIDs(in: outline).count >= 6)
        let welcome = try JSONCoding.read(RichDoc.self, from: projectDir.appendingPathComponent("sections/help_welcome.qwdoc.json"))
        #expect(welcome.plainText.contains("Quill"))
        let web = try JSONCoding.read(RichDoc.self, from: projectDir.appendingPathComponent("sections/help_web.qwdoc.json"))
        #expect(web.plainText.contains("Exa"))
        #expect(web.plainText.contains("参考文献"))
    }

    @Test func numericFormatPlaceholdersMatchEnglishTable() {
        // 状态栏/专注底栏曾因把 Int 传给 %@ 导致点击全屏按钮闪退。
        #expect(LF("· 目标 %d", 1200) == "· 目标 1,200")
        #expect(LF("目标 %d", 1200) == "目标 1,200")
        #expect(EnglishStrings.table["· 目标 %d"] == "· Target %d")
        #expect(EnglishStrings.table["目标 %d"] == "Target %d")

        for (key, value) in EnglishStrings.table {
            // "M月d日" 是日期格式模板，不是 printf 格式串。
            guard key != "M月d日" else { continue }
            #expect(L10n.formatSpecifiers(in: key) == L10n.formatSpecifiers(in: value),
                    "占位符不一致：\(key) -> \(value)")
        }
    }

    @Test func formatVersionRejectsNewerAndOlderPackages() throws {
        #expect(FormatVersion.current >= 1)
        #expect(FormatVersion.minimumSupported <= FormatVersion.current)

        #expect(throws: FormatVersionError.self) {
            try FormatVersion.validate(FormatVersion.current + 1, kind: L("工程包"))
        }
        #expect(throws: FormatVersionError.self) {
            try FormatVersion.validate(FormatVersion.minimumSupported - 1, kind: L("工程包"))
        }
        #expect(throws: Never.self) {
            try FormatVersion.validate(FormatVersion.current, kind: L("工程包"))
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-format-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let created = try WorkStore.create(in: root, name: "格式测试")
        #expect(created.schemaVersion == FormatVersion.current)
        let package = try #require(created.packageURL)
        let store = WorkStore(packageURL: package)
        #expect(try store.readInfo().schemaVersion == FormatVersion.current)

        // 模拟「由更新版本 Quill 写出的工程包」：必须拒绝打开，避免旧版写坏新格式。
        var future = try store.readInfo()
        future.schemaVersion = FormatVersion.current + 5
        try store.saveInfo(future)
        #expect(throws: FormatVersionError.self) { try store.readInfo() }

        // 正文文件同理：版本过新时不加载，并记录问题（不生成 .corrupt 备份）。
        let layout = LibraryLayout(workPackage: package)
        let project = try ProjectStore.create(in: layout, name: "版本项目")
        let sectionID = try #require(project.readInfo().id)
        var doc = RichDoc(paragraphs: [Paragraph(style: .body, text: "正文")])
        doc.schemaVersion = FormatVersion.current + 3
        try project.saveDoc(doc, sectionID: sectionID)
        project.resetLoadIssues()
        let loaded = project.loadDoc(sectionID: sectionID)
        #expect(loaded.plainText.isEmpty)
        #expect(project.loadIssues.count == 1)
        #expect(project.loadIssues.first?.backup == nil)
        #expect(project.loadIssues.first?.reason.contains("格式版本") == true)
    }

    @Test func markdownProjectionIsIncrementalAndSafeWithExternalFolder() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("qw-projection-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let work = try WorkStore.create(in: root, name: "投影工程")
        let package = try #require(work.packageURL)
        let layout = LibraryLayout(workPackage: package)
        let project = try ProjectStore.create(in: layout, name: "书稿")

        let sections = [
            OutlineNode(id: "s1", title: "开场", kind: .section),
            OutlineNode(id: "s2", title: "引文", kind: .section),
        ]
        let outline = [
            OutlineNode(id: "v1", title: "第一卷", kind: .folder, children: sections)
        ]
        try project.saveOutline(outline)
        let doc1 = RichDoc(paragraphs: [Paragraph(style: .h2, text: "雾起"), Paragraph(style: .body, text: "第一段文字。")])
        let doc2 = RichDoc(paragraphs: [Paragraph(style: .quote, text: "注意力是写作的货币")])
        try project.saveDoc(doc1, sectionID: "s1")
        try project.saveDoc(doc2, sectionID: "s2")

        let settings = ProjectionSettings()
        let inputs = [ProjectProjection(name: "书稿", outline: outline, docs: ["s1": doc1, "s2": doc2])]
        let research = [ResearchProjection(project: "读书", folder: "子目录", title: "摘录", id: "n123456", doc: doc2)]

        let first = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: settings,
                                                 projects: inputs, research: research)
        #expect(first.written == 3)
        #expect(first.total == 3)
        let rootURL = MarkdownProjection.rootURL(for: layout, workName: work.name, settings: settings)
        let sec1 = rootURL.appendingPathComponent("写作/书稿/第一卷/01-开场.md")
        let quote = try String(contentsOf: sec1, encoding: .utf8)
        #expect(quote.contains("# 开场"))
        #expect(quote.contains("## 雾起"))
        #expect(quote.contains("第一段文字。"))
        #expect(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("资料/读书/子目录/摘录-123456.md").path))

        // 内容未变时不重写，避免 Git 出现无意义提交。
        let second = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: settings,
                                                  projects: inputs, research: research)
        #expect(second.written == 0)
        #expect(second.removed == 0)

        // 只修改一小节，只重写该文件。
        let edited = RichDoc(paragraphs: [Paragraph(style: .body, text: "改写后的段落。")])
        let third = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: settings,
                                                 projects: [ProjectProjection(name: "书稿", outline: outline, docs: ["s1": edited, "s2": doc2])],
                                                 research: research)
        #expect(third.written == 1)
        #expect(try String(contentsOf: sec1, encoding: .utf8).contains("改写后的段落。"))

        // 删除小节后清理多余的 .md。
        let fourth = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: settings,
                                                  projects: [ProjectProjection(name: "书稿", outline: [outline[0]], docs: ["s1": edited])],
                                                  research: research)
        #expect(fourth.removed == 1)
        #expect(!FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("写作/书稿/第一卷/02-引文.md").path))

        // 正文首段已经是与小节同名的 H1 时，不再重复添加一级标题。
        let leadingTitleDoc = RichDoc(paragraphs: [Paragraph(style: .h1, text: "开场"), Paragraph(style: .body, text: "正文")])
        let sixth = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: settings,
                                                 projects: [ProjectProjection(name: "书稿", outline: [outline[0]], docs: ["s1": leadingTitleDoc])],
                                                 research: research)
        #expect(sixth.written == 1)
        let headingCount = (try String(contentsOf: sec1, encoding: .utf8))
            .components(separatedBy: "# 开场").count - 1
        #expect(headingCount == 1)

        // 外部目录：只使用独立的「Quill投影」子目录，不删除用户自己的文件。
        let external = root.appendingPathComponent("my-git-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let userFile = external.appendingPathComponent("README.md")
        try AtomicFile.writeString("# 我自己的仓库说明\n", to: userFile)
        let extSettings = ProjectionSettings(externalDirectory: external.path)
        let extRoot = MarkdownProjection.rootURL(for: layout, workName: work.name, settings: extSettings)
        #expect(extRoot.path.hasPrefix(external.path + "/Quill投影/"))
        let fifth = try MarkdownProjection.sync(layout: layout, workName: work.name, settings: extSettings,
                                                 projects: [ProjectProjection(name: "书稿", outline: [outline[0]], docs: ["s1": edited])],
                                                 research: research)
        #expect(fifth.total == 2)
        #expect(try String(contentsOf: userFile, encoding: .utf8).contains("我自己的仓库说明"))
    }
}

func mockBodyData(_ request: URLRequest) -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) throws -> (Int, [String: String], Data))?

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, headers, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
