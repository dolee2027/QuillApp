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

/// 内置帮助工程：以真实 `.qwproj` 工程包展示 Quill 的核心用法，同时作为完整工程示例与调试样例。
/// 内容版本记录在工程包的 `.quietwrite/help-content.json`；打开时若版本较旧会直接重建为新版。
public enum HelpProject {
    public static let workID = "work_help"
    public static let projectID = "proj_help"
    public static let researchProjectID = "res_help"
    public static let contentVersion = 9

    static let noteDeepWork = "note_help_deepwork"
    static let noteAmusing = "note_help_amusing"
    static let notePyramid = "note_help_pyramid"
    static let noteAttention = "note_help_attention"
    static let noteWeb = "note_help_web"
    static let noteAbout = "note_help_about"

    private static let markerFileName = "help-content.json"
    private static let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)

    private struct Marker: Codable {
        var version: Int
    }

    // MARK: - Install / upgrade

    public static func installed(in libraryRoot: URL) -> WorkInfo? {
        WorkStore.listWorks(in: libraryRoot).first { $0.id == workID }
    }

    /// 已安装帮助工程的版本；没有标记文件的旧安装视为版本 0。
    public static func installedVersion(in libraryRoot: URL) -> Int? {
        guard let info = installed(in: libraryRoot), let packageURL = info.packageURL else { return nil }
        let markerURL = LibraryLayout(workPackage: packageURL).hiddenDir.appendingPathComponent(markerFileName)
        guard let data = try? Data(contentsOf: markerURL),
              let marker = try? JSONDecoder().decode(Marker.self, from: data) else { return 0 }
        return marker.version
    }

    public static func needsUpgrade(in libraryRoot: URL) -> Bool {
        guard installed(in: libraryRoot) != nil else { return false }
        return (installedVersion(in: libraryRoot) ?? 0) < contentVersion
    }

    /// 首次安装，或把旧版本帮助工程直接重建为当前版本；返回最新工程信息。
    @discardableResult
    public static func installIfNeeded(in libraryRoot: URL) throws -> WorkInfo {
        if let existing = installed(in: libraryRoot) {
            if (installedVersion(in: libraryRoot) ?? 0) >= contentVersion {
                return existing
            }
            guard let packageURL = existing.packageURL else { return existing }
            try populate(packageURL: packageURL, researchProjectID: researchProjectID, projectID: projectID)
            return (try? WorkStore(packageURL: packageURL).readInfo()) ?? existing
        }
        let info = try WorkStore.create(in: libraryRoot, name: L("帮助"), id: workID)
        guard let packageURL = info.packageURL else { return info }
        try populate(packageURL: packageURL, researchProjectID: researchProjectID, projectID: projectID)
        return try WorkStore(packageURL: packageURL).readInfo()
    }

    /// 供测试使用：在给定工程包内按当前蓝图重建帮助工程内容，并返回生成的引用仓与文档。
    @discardableResult
    public static func rebuildForTesting(packageURL: URL,
                                         researchProjectID: String,
                                         projectID: String) throws -> (workspace: CitationWorkspace, sectionIDs: [String], notes: [Note]) {
        try populate(packageURL: packageURL, researchProjectID: researchProjectID, projectID: projectID)
        let layout = LibraryLayout(workPackage: packageURL)
        let workspace = CitationStore(layout: layout).load().workspace
        let outline = try ProjectStore(layout: layout, projectID: projectID).loadOutline()
        let notes = (try? ResearchStore(layout: layout).loadAll()) ?? []
        return (workspace, OutlineTree.sectionIDs(in: outline), notes)
    }

    private static func populate(packageURL: URL, researchProjectID: String, projectID: String) throws {
        let layout = LibraryLayout(workPackage: packageURL)
        let projectStore: ProjectStore
        if ProjectStore.listProjects(in: layout).contains(where: { $0.id == projectID }) {
            projectStore = ProjectStore(layout: layout, projectID: projectID)
        } else {
            projectStore = try ProjectStore.create(in: layout, name: L("帮助文件"), id: projectID)
        }
        let oldOutline = (try? projectStore.loadOutline()) ?? []
        for sid in OutlineTree.sectionIDs(in: oldOutline) {
            projectStore.deleteDoc(sectionID: sid)
        }

        var builder = CitationBuilder()
        let sections = blueprintSections(builder: &builder)
        let outline = blueprintOutline()
        try projectStore.saveOutline(outline)
        for item in sections {
            try projectStore.saveDoc(item.doc, sectionID: item.id)
        }
        _ = try? projectStore.makeSnapshot(outline: outline)

        let research = ResearchStore(layout: layout)
        _ = try research.createProject(name: L("帮助资料"), id: researchProjectID)
        let notes = blueprintNotes(builder: &builder)
        let desiredNoteIDs = Set(notes.map(\.id))
        // 重建帮助资料时清掉旧版本遗留的示例外资料，避免资料区和当前引用对不上。
        for stale in ((try? research.loadAll()) ?? [])
            where stale.project == researchProjectID && !desiredNoteIDs.contains(stale.id) {
            try? research.delete(id: stale.id)
        }
        for note in notes {
            try research.save(note)
            if let doc = note.doc {
                try research.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
            }
        }

        var workspace = builder.workspace
        workspace.rules = []
        workspace.rulesText = RulePreset.all
            .filter { $0.id == "general" || $0.id == "citation" }
            .map(\.text)
            .joined(separator: "\n\n") + "\n"
        workspace.sources = [
            SourceWork(id: "src_help_deepwork",
                       noteIDs: [noteDeepWork],
                       title: L("深度工作：如何有效使用每一点脑力"),
                       authors: [L("卡尔·纽波特")],
                       kind: .book,
                       confirmed: false,
                       updatedAt: fixedDate),
            SourceWork(id: "src_help_amusing",
                       noteIDs: [noteAmusing],
                       title: L("娱乐至死"),
                       authors: [L("尼尔·波兹曼")],
                       translators: [L("章艳")],
                       publisher: L("中信出版社"),
                       year: "2015",
                       kind: .book,
                       confirmed: true,
                       updatedAt: fixedDate),
            SourceWork(id: "src_help_pyramid",
                       noteIDs: [notePyramid],
                       title: L("金字塔原理：思考、表达和解决问题的逻辑"),
                       authors: [L("芭芭拉·明托")],
                       publisher: L("南海出版公司"),
                       year: "2013",
                       kind: .book,
                       confirmed: true,
                       updatedAt: fixedDate),
            SourceWork(id: "src_help_attention",
                       noteIDs: [noteAttention],
                       title: L("注意力与写作（读书笔记）"),
                       authors: [L("作者自记")],
                       kind: .other,
                       confirmed: true,
                       updatedAt: fixedDate),
            SourceWork(id: "src_help_web",
                       noteIDs: [noteWeb],
                       title: L("网络资料写作示例"),
                       kind: .web,
                       site: "example.org",
                       url: "https://example.org/web-notes",
                       accessDate: "2026-12-31",
                       confirmed: true,
                       updatedAt: fixedDate),
        ]
        // 两条留作候选、尚未引用到正文的原子（用于演示「候选」文件夹）。
        workspace.atoms.append(CitationAtom(id: "atom_help_cand_1",
                                            noteID: noteAttention,
                                            excerpt: L("候选不会自动进正文，只有「用于正文」或手动引用才会产生编号。"),
                                            sectionID: "help_research",
                                            createdAt: fixedDate))
        workspace.atoms.append(CitationAtom(id: "atom_help_cand_2",
                                            noteID: noteWeb,
                                            excerpt: L("网络检索的结果每条都带来源卡片，可以先存为资料再引用。"),
                                            sectionID: "help_web",
                                            createdAt: fixedDate))
        try CitationStore(layout: layout).save(workspace)

        try FileManager.default.createDirectory(at: layout.hiddenDir, withIntermediateDirectories: true)
        let markerData = try JSONEncoder().encode(Marker(version: contentVersion))
        try markerData.write(to: layout.hiddenDir.appendingPathComponent(markerFileName), options: .atomic)
    }

    // MARK: - Citation builder

    private struct CitationBuilder {
        var workspace = CitationWorkspace()
        private var refByKey: [String: String] = [:]
        private var numbers: [String: Int] = [:]
        private var nextAtom = 1
        private var nextRef = 1

        /// 生成（或复用）一个原子与引用，并返回带真实 refID 的标记；编号按首次出现顺序。
        mutating func cite(noteID: String, excerpt: String) -> CitationRef {
            let made = CitationExcerpt.make(from: excerpt) ?? (excerpt, CitationExcerpt.hash(excerpt))
            let key = noteID + "|" + made.hash
            let refID: String
            let number: Int
            if let existing = refByKey[key], let existingNumber = numbers[existing] {
                refID = existing
                number = existingNumber
            } else {
                let atomID = String(format: "atom_help_%02d", nextAtom)
                nextAtom += 1
                workspace.atoms.append(CitationAtom(id: atomID,
                                                    noteID: noteID,
                                                    excerpt: made.excerpt,
                                                    excerptHash: made.hash,
                                                    createdAt: HelpProject.fixedDate))
                let newRef = String(format: "ref_help_%02d", nextRef)
                nextRef += 1
                number = numbers.count + 1
                numbers[newRef] = number
                workspace.references.append(CitationReference(id: newRef, atomID: atomID, createdAt: HelpProject.fixedDate))
                refByKey[key] = newRef
                refID = newRef
            }
            return CitationRef(noteID: noteID,
                               label: "[\(number)]",
                               excerpt: made.excerpt,
                               excerptHash: made.hash,
                               refID: refID)
        }
    }

    // MARK: - Blueprint

    private struct HelpSection {
        let id: String
        let doc: RichDoc
    }

    private enum Quote {
        static let deep1 = "深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺。"
        static let deep2 = "注意力是写作的货币：你把它花在哪里，文章就长成什么样子。"
        static let deep3 = "高质量输出等于时间乘以专注强度。"
        static let post1 = "媒介的形式会塑造我们思考的方式，而不只是承载内容。"
        static let post2 = "一切公众话语都日渐以娱乐的方式出现，并成为一种文化精神。"
        static let minto1 = "结论先行，以上统下，归类分组，逻辑递进。"
        static let minto2 = "条理清晰的文章应当让读者随时知道自己在论证的哪一步。"
        static let attn1 = "相关查询会用选中的整段文字去资料里找最贴近的句子，并给出命中句的前后文。"
        static let attn2 = "把有用的句子留作候选，等真正写到时再决定用不用。"
        static let attn3 = "引用不是装饰：编号按正文阅读顺序自动排，删掉一条，后面的会跟着重排。"
        static let attn4 = "待补出处不用打断写作，先留一个占位，之后再回到待解决里补上。"
        static let attn5 = "同一段原文再次引用会沿用同一个编号，读者不必回头找第二条。"
        static let attn6 = "候选不会自动进正文，只有「用于正文」或手动引用才会产生编号。"
        static let web1 = "网络资料同样可以先存为资料笔记，再在正文里引用。"
        static let web2 = "网络来源在参考文献里写作 [EB/OL]，并标明站点、链接与访问日期。"
        static let web3 = "网络检索的结果每条都带来源卡片，可以先存为资料再引用。"
        static let deep4 = "深度工作不是苦行，而是给重要的事情留出不受打扰的时间块；对写作者来说，保护注意力就是在保护观点的密度。"
    }

    private static func titleFor(_ id: String) -> String {
        switch id {
        case "help_welcome": return L("欢迎使用 Quill")
        case "help_workspace": return L("界面与工作区")
        case "help_research": return L("资料、相关查询与留作候选")
        case "help_cite": return L("添加出处、编号与跳转")
        case "help_pending": return L("待补、核对与参考文献")
        default: return L("联网检索与导出打印")
        }
    }

    private static func blueprintOutline() -> [OutlineNode] {
        let vol1 = OutlineNode(id: "help_vol_1", title: L("第一卷 入门"), kind: .folder, children: [
            OutlineNode(id: "help_welcome", title: titleFor("help_welcome"), kind: .section),
            OutlineNode(id: "help_workspace", title: titleFor("help_workspace"), kind: .section),
        ])
        let vol2 = OutlineNode(id: "help_vol_2", title: L("第二卷 资料与引用"), kind: .folder, children: [
            OutlineNode(id: "help_research", title: titleFor("help_research"), kind: .section),
            OutlineNode(id: "help_cite", title: titleFor("help_cite"), kind: .section),
            OutlineNode(id: "help_pending", title: titleFor("help_pending"), kind: .section),
        ])
        let vol3 = OutlineNode(id: "help_vol_3", title: L("第三卷 进阶"), kind: .folder, children: [
            OutlineNode(id: "help_web", title: titleFor("help_web"), kind: .section),
        ])
        return [vol1, vol2, vol3]
    }

    private static func p(_ id: String, _ style: ParagraphStyle, _ text: String) -> Paragraph {
        Paragraph(id: id, style: style, text: text)
    }

    private static func cited(_ id: String, _ prefix: String, _ ref: CitationRef, _ suffix: String) -> Paragraph {
        Paragraph(id: id, style: .body, runs: [
            TextRun(text: prefix),
            TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
            TextRun(text: suffix),
        ])
    }

    /// 正常写作里的引用：正文先显示被引用的原句（用「」标出），编号 [n] 紧跟在原句后面。
    private static func citedQuote(_ id: String, _ lead: String, _ quote: String, _ ref: CitationRef, _ tail: String) -> Paragraph {
        Paragraph(id: id, style: .body, runs: [
            TextRun(text: lead + L("「") + quote + L("」")),
            TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
            TextRun(text: tail),
        ])
    }

    private static func blueprintSections(builder: inout CitationBuilder) -> [HelpSection] {
        // 第 2 节：界面与工作区
        let cDeep2 = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep2)
        let cAttn2 = builder.cite(noteID: noteAttention, excerpt: Quote.attn2)

        // 第 3 节：资料、相关查询与留作候选
        let cAttn1 = builder.cite(noteID: noteAttention, excerpt: Quote.attn1)
        let cWeb1 = builder.cite(noteID: noteWeb, excerpt: Quote.web1)

        // 第 4 节：添加出处、编号与跳转
        let cDeep1 = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep1)
        let cPost1 = builder.cite(noteID: noteAmusing, excerpt: Quote.post1)
        let cMinto1 = builder.cite(noteID: notePyramid, excerpt: Quote.minto1)
        let cAttn3 = builder.cite(noteID: noteAttention, excerpt: Quote.attn3)

        // 第 5 节：待补、核对与参考文献
        let cAttn4 = builder.cite(noteID: noteAttention, excerpt: Quote.attn4)
        let cDeep4 = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep4)
        let cPost2 = builder.cite(noteID: noteAmusing, excerpt: Quote.post2)
        let cDeep3 = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep3)

        // 第 6 节：联网检索与导出打印（deep1 复用同一个编号）
        let cWeb2 = builder.cite(noteID: noteWeb, excerpt: Quote.web2)
        let cMinto2 = builder.cite(noteID: notePyramid, excerpt: Quote.minto2)
        let cAttn5 = builder.cite(noteID: noteAttention, excerpt: Quote.attn5)
        let cDeep1Again = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep1)
        let pendingRef = CitationResolver.pending()

        let welcome: [Paragraph] = [
            p("help_welcome_01", .h1, L("欢迎使用 Quill")),
            p("help_welcome_02", .body, L("这是 Quill 的使用手册，也是一个真实可编辑的工程：它存于你的文库中，是一个完整的 .qwproj 工程包，内含「帮助文件」写作项目与「帮助资料」资料库。手册按功能分成六节，读完就能上手；从「帮助 → 打开帮助工程」可随时重新进入，旧版本会自动更新为最新手册。")),
            p("help_welcome_03", .quote, L("一页纸，一支笔，和手边刚好出现的材料。")),
            p("help_welcome_04", .body, L("手册同时是一份可直接测试的示例工程：文中的编号引用都连着「帮助资料」里的真实笔记，侧栏「引用」页里能看到候选、已选用、待解决与规则，「生成参考文献」也能直接跑出结果。文中出现的引用片段会先用「」把原句写出来，再紧跟编号，方便你边读说明边点编号核对。")),
            p("help_welcome_05", .bullet, L("「界面与工作区」：侧栏四个页签、引用开关、写作区与专注模式。")),
            p("help_welcome_06", .bullet, L("「资料、相关查询与留作候选」：建立资料库、查找句子、留作候选与引用所选文字。")),
            p("help_welcome_07", .bullet, L("「添加出处、编号与跳转」：先写后连、引用原句、自动编号与点击核对。")),
            p("help_welcome_08", .bullet, L("「待补、核对与参考文献」：缺项不编造，来源作品核对后再采用。")),
            p("help_welcome_09", .bullet, L("「联网检索与导出打印」：需要时自动联网，导出保持同一套编号。")),
        ]

        let workspace: [Paragraph] = [
            p("help_workspace_01", .h1, L("界面与工作区")),
            p("help_workspace_02", .body, L("左侧栏有四个页签：「项目」显示卷 / 章 / 小节的 Binder，「大纲」实时提取当前正文标题，「资料」管理读书笔记与收录，「引用」只列四个文件夹——候选、已选用、待解决、规则。每页底部都有工具条，最下方还有一枚「引用」小开关，可随时显示或隐藏引用栏。")),
            p("help_workspace_03", .body, L("侧栏、中间写作区与右侧 AI 栏之间的竖线都可以拖动改变宽度，双击恢复默认。专注模式（⌥⌘F）收起这些面板，只留一张居中的纸。")),
            citedQuote("help_workspace_04", L("写作区是主要场所：可以单节写作，也可以多选卷/章连续编辑或打开分屏。下面用一句示例资料演示引用在正文里的样子——它引自《深度工作》笔记："), Quote.deep2, cDeep2, L("。点一下这个编号，就会跳到资料原文里的这句并高亮它。")),
            citedQuote("help_workspace_05", L("读到有用的句子，不必当场决定写进哪一段，可以先留作候选。比如示例资料里的这句："), Quote.attn2, cAttn2, L("。留作候选后它会出现在侧栏「引用 → 候选」，不会自动占用正文编号。")),
            p("help_workspace_06", .quote, L("提示：鼠标离开屏幕顶部时，菜单栏与第一排导航栏会自动收起，移回顶沿即恢复。")),
        ]

        let research: [Paragraph] = [
            p("help_research_01", .h1, L("资料、相关查询与留作候选")),
            p("help_research_02", .body, L("资料区按资料项目组织，每条资料分读书笔记、日常笔记与收录三类，与正文共用同一套富文本编辑。上方的几条读书笔记就是示例：它们都围绕「注意力与写作」，每一段都可能被相关查询命中。资料笔记里也可以像项目正文一样添加出处、互相引用：「注意力与写作（读书笔记）」和「关于这份帮助」就通过编号引用了《深度工作》《娱乐至死》《金字塔原理》的句子，点编号即可跳转核对。")),
            citedQuote("help_research_03", L("想找某句话出自哪里、上下文怎么说，可以选中正文或资料里的一段话，右键或拖选浮签选「相关查询」，或在 AI 输入区输入 /相关查询。示例资料里对它的说明是："), Quote.attn1, cAttn1, L("。")),
            p("help_research_04", .body, L("结果出现在 AI 栏：每条给出命中句和前后各一句、0–100 的相关性分数（点分数展开语义、关键词、邻近、使用信号四项因子）。「看原文」会临时打开资料并高亮命中句，按「返回正文」回到原来的小节、选区与滚动位置。")),
            citedQuote("help_research_05", L("从网上保存下来的内容也会放进资料区。示例资料里记着这条原则："), Quote.web1, cWeb1, L("。存为资料后，它和普通资料一样能被检索、引用，并在参考文献里按网络资料排版。")),
            p("help_research_06", .body, L("把相关查询里有用的句子点「留作候选」，它会出现在侧栏「引用 → 候选」里，还不占用正文编号；后面还有两条现成的候选可以试。")),
            p("help_research_07", .body, L("如果在资料里直接看到想引用的句子，只需选中那一部分，右键「把所选留作候选」或点拖选浮签上的「留作候选」，它会进入侧栏「引用 → 候选」。回到正文，在你想插入引文的位置放好光标，再打开引用面板的「候选」点「用于正文」，就会把所选原句和编号一起插入——引文在前、编号在后；点击编号即可跳回资料里的这句话。")),
        ]

        let cite: [Paragraph] = [
            p("help_cite_01", .h1, L("添加出处、编号与跳转")),
            p("help_cite_02", .body, L("主流程是「先写后连」：先把自己的话写顺，再选中要标出处的那句话（或那个数字），右键「添加出处…」或输入 /引用。选择器先给相关查询匹配，其次候选、再次最近使用；选定后编号 [1] 落在所选文字末尾，并建立与资料原文的双向连接。如果引用的原句还没写进正文，可以先把原句写进正文再选中它添加出处，或者直接在资料里选中后「引用所选到正文」。")),
            citedQuote("help_cite_03", L("如果原句已经在正文里，选中它再添加出处即可。比如把《深度工作》笔记里的这句写进正文："), Quote.deep1, cDeep1, L("。选中它并添加出处后，句末就会出现这个可点击的编号；点编号就能跳到资料原文里的这句话。")),
            citedQuote("help_cite_04", L("编号按正文阅读顺序自动排，不需要手动改序号。再看一条来自《娱乐至死》笔记的示例："), Quote.post1, cPost1, L("。无论它插在正文第几段，[n] 都会按出现顺序自动更新。")),
            citedQuote("help_cite_05", L("结构上可以记住八个字，示例资料里这句引自《金字塔原理》笔记："), Quote.minto1, cMinto1, L("。原句在前、编号在后，这也是引用插进正文后的标准样子。")),
            Paragraph(id: "help_cite_06", style: .body, runs: [
                TextRun(text: L("引用多了也不必手改序号，示例资料里的提醒是：「") + Quote.attn3 + L("」")),
                TextRun(text: cAttn3.label, attrs: InlineAttrs(citation: cAttn3)),
                TextRun(text: L("；写正文前先把结构搭好，也只需记住：「") + Quote.minto1 + L("」")),
                TextRun(text: cMinto1.label, attrs: InlineAttrs(citation: cMinto1)),
                TextRun(text: L("。")),
            ]),
            p("help_cite_07", .body, L("点击正文里的编号会跳到资料原文里的那句话并临时高亮；在侧栏「引用 → 已选用」里，每条既有「定位到正文」，也有「看原文」。来源若被改动或缺失，编号仍保留，快照摘录不会丢。")),
            p("help_cite_08", .body, L("不想现在确定出处也没关系：菜单「引用 → 插入待补出处」（⌥⌘P）会留下一个待补占位，之后在「待解决」里补上。")),
        ]

        let pending: [Paragraph] = [
            p("help_pending_01", .h1, L("待补、核对与参考文献")),
            p("help_pending_02", .body, L("侧栏「引用 → 待解决」会集中列出待补出处，以及来源资料被改动、找不到原摘录或来源缺失的引用。下面这条笔记讲的是写作中遇到缺出处时该怎么处理：")),
            citedQuote("help_pending_03", L("写作时遇到一时查不到出处的句子，不必停下来——示例资料里的建议是："), Quote.attn4, cAttn4, L("。本节末尾就放了一个这样的待补占位。")),
            citedQuote("help_pending_05", L("已选用的引用都能核对原文。下面这条来自《深度工作》笔记的示例可以直接对照："), Quote.deep4, cDeep4, L("。在「已选用」里既能定位到它，也能点编号看原文。")),
            citedQuote("help_pending_06", L("并排对照不同观点时，引用会很有用。例如《娱乐至死》笔记里说："), Quote.post2, cPost2, L("。不同观点可以各自带编号，并排放在正文里。")),
            citedQuote("help_pending_07", L("写作与专注的关系，示例资料里还有一个公式："), Quote.deep3, cDeep3, L("。它背后需要的其实是受保护的时间。")),
            Paragraph(id: "help_pending_08", style: .body, runs: [
                TextRun(text: L("如果某句话一时找不到出处，可以先留下占位：")),
                TextRun(text: pendingRef.label, attrs: InlineAttrs(citation: pendingRef)),
                TextRun(text: L("，之后再补上；它不需要 refID，也不会占用编号，补上之后才进入编号序列。")),
            ]),
            p("help_pending_09", .body, L("准备好之后，点「引用」面板顶部的「生成参考文献…」（或菜单 引用 → 生成参考文献…，⌥⌘R）。对话框里可选范围（当前小节 / 所选章节 / 整个项目）与样式（GB/T 7714、APA、MLA、Chicago），看到预览与待补区。")),
            p("help_pending_10", .body, L("来源作品已经从已选用引用归并出来：其中一条故意缺少「出版社 / 年份」，会列在待补区。可以手动补全，也可以用「用模型查证」或「联网核对（Crossref）」把候选填进字段，但只有点「确认采用」才会保存；查不到就保留〔待补：…〕，不自动编造。")),
            p("help_pending_11", .body, L("去向二选一：「插入到文末」（单小节写在节末；多小节或整个项目写入末尾的「参考文献」小节，自动新建或更新）或「写入指定文档」（选已有小节、资料笔记，或新建「参考文献」文档）。生成结果就是普通可编辑正文；再次生成到已有内容的文档会先询问是否覆盖。")),
        ]

        let web: [Paragraph] = [
            p("help_web_01", .h1, L("联网检索与导出打印")),
            p("help_web_02", .body, L("AI 输入区左下角有一个「联网」开关（默认关闭）。打开后，AI 只在问题需要外部信息时自动检索网络：带链接、问最新的事实、核对来源、查一个你不确定的数字，都会先联网再回答；而「把这段改得更简洁」「润色」「续写」这类写作动作不会触发联网。拿不准时，它会先问一下模型自己，再决定搜不搜。")),
            citedQuote("help_web_03", L("联网得到的结果会作为「网络来源」附在回答下方，可以点开原文，也可以一键存为网络资料。进入参考文献时，示例资料里记着这条规则："), Quote.web2, cWeb2, L("。")),
            p("help_web_04", .body, L("联网检索由 Exa 与 Tavily 两家专业搜索服务提供：设置 →「联网检索」里填一次 Key（只保存在本机 ~/.quill/secrets.env，不进钥匙串、不进 App 包），默认优先 Exa，失败时自动切换 Tavily；「核出处」时会两家并行交叉核对。回答里用 [W1]、[W2] 标出网络来源，没有提供的编号不会出现。")),
            citedQuote("help_web_05", L("引用来自本机资料还是网络，最后都要回到写作本身。示例资料里的提醒是："), Quote.minto2, cMinto2, L("。")),
            citedQuote("help_web_06", L("同一段原文再次引用时，编号会自动沿用。示例资料里的说明是："), Quote.attn5, cAttn5, L("。")),
            citedQuote("help_web_07", L("再回到《深度工作》的那句定义——同一段原文再次出现时编号不变，与第 4 节同号："), Quote.deep1, cDeep1Again, L("。同一段话不用编两个号。")),
            p("help_web_08", .body, L("导出与打印（写作菜单 → 导出… / 打印…）会使用同一套编号投影：Markdown、纯文本、Word、PDF 与正文里看到的 [n] 一致；参考文献可以作为普通小节一起导出。")),
            p("help_web_09", .body, L("帮助工程里的资料、引用与来源作品都可以随意修改；同一版本下重新打开会保留你的改动。应用升级带来新版帮助内容时，打开帮助工程会整体更新为最新示例；想长期保留自己的笔记，请另存到别的项目。")),
            p("help_web_10", .quote, L("这份帮助只是开始：工程会逐渐完善，欢迎直接在这里写下你的使用笔记。")),
        ]

        return [
            HelpSection(id: "help_welcome", doc: RichDoc(paragraphs: welcome)),
            HelpSection(id: "help_workspace", doc: RichDoc(paragraphs: workspace)),
            HelpSection(id: "help_research", doc: RichDoc(paragraphs: research)),
            HelpSection(id: "help_cite", doc: RichDoc(paragraphs: cite)),
            HelpSection(id: "help_pending", doc: RichDoc(paragraphs: pending)),
            HelpSection(id: "help_web", doc: RichDoc(paragraphs: web)),
        ]
    }

    private static func noteDoc(_ prefix: String, _ title: String, _ paragraphs: [String]) -> RichDoc {
        var items: [Paragraph] = [Paragraph(id: "\(prefix)_01", style: .h1, text: title)]
        for (index, text) in paragraphs.enumerated() {
            items.append(Paragraph(id: "\(prefix)_\(String(format: "%02d", index + 2))", style: .body, text: text))
        }
        return RichDoc(paragraphs: items)
    }

    private static func noteCited(_ id: String, _ prefix: String, _ quote: String, _ ref: CitationRef, _ suffix: String) -> Paragraph {
        Paragraph(id: id, style: .body, runs: [
            TextRun(text: prefix + L("「") + quote + L("」")),
            TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
            TextRun(text: suffix),
        ])
    }

    /// 资料内部的引用按这条资料自己的阅读顺序编号（[1]、[2]…），与项目正文各自编号、共用引用仓。
    private static func renumberNote(_ noteID: String, _ doc: RichDoc) -> RichDoc {
        let merged = Scrivenings.merge([(noteID, doc)])
        let numbering = CitationProjection.numbering(in: merged)
        guard !numbering.isEmpty else { return doc }
        let applied = CitationProjection.applying(numbering, to: merged)
        return RichDoc(paragraphs: applied.paragraphs.map { $0.paragraph })
    }

    private static func blueprintNotes(builder: inout CitationBuilder) -> [Note] {
        // 资料之间互相引用时复用同一段原文的原子与引用（同一条引用仓记录）。
        let refDeep1 = builder.cite(noteID: noteDeepWork, excerpt: Quote.deep1)
        let refPost1 = builder.cite(noteID: noteAmusing, excerpt: Quote.post1)
        let refMinto1 = builder.cite(noteID: notePyramid, excerpt: Quote.minto1)
        let refAttn2 = builder.cite(noteID: noteAttention, excerpt: Quote.attn2)

        let deepDoc = noteDoc("note_help_deepwork", L("深度工作"), [
            Quote.deep1,
            Quote.deep2,
            Quote.deep3,
            Quote.deep4,
        ])
        let amusingDoc = noteDoc("note_help_amusing", L("娱乐至死"), [
            Quote.post1,
            Quote.post2,
            L("我们选择用什么方式记录和阅读，也在悄悄决定自己能够想多远。"),
        ])
        let pyramidDoc = noteDoc("note_help_pyramid", L("金字塔原理"), [
            Quote.minto1,
            Quote.minto2,
            L("写作前先搭结构，再填材料；每一层都要能回答上一层提出的问题。"),
        ])
        let attentionParagraphs: [Paragraph] = [
            Paragraph(id: "note_help_attention_01", style: .h1, text: L("注意力与写作（读书笔记）")),
            noteCited("note_help_attention_02",
                      L("读《深度工作》时，我先把纽波特给深度工作下的定义抄在这里："),
                      Quote.deep1,
                      refDeep1,
                      L("它解释了为什么写作需要整块时间。")),
            Paragraph(id: "note_help_attention_03", style: .body, text: Quote.attn1),
            Paragraph(id: "note_help_attention_04", style: .body, text: Quote.attn2),
            Paragraph(id: "note_help_attention_05", style: .body, text: Quote.attn3),
            Paragraph(id: "note_help_attention_06", style: .body, text: Quote.attn4),
            Paragraph(id: "note_help_attention_07", style: .body, text: Quote.attn5),
            Paragraph(id: "note_help_attention_08", style: .body, text: Quote.attn6),
            noteCited("note_help_attention_09",
                      L("读《娱乐至死》时，波兹曼提醒我们："),
                      Quote.post1,
                      refPost1,
                      L("这句话也值得贴在书桌前。")),
            noteCited("note_help_attention_10",
                      L("读《金字塔原理》时，结构原则同样适用于资料笔记："),
                      Quote.minto1,
                      refMinto1,
                      L("先有骨架，再往里放证据。")),
        ]
        let attentionDoc = renumberNote(noteAttention, RichDoc(paragraphs: attentionParagraphs))
        let webDoc = noteDoc("note_help_web", L("网络资料写作示例"), [
            Quote.web1,
            Quote.web2,
            Quote.web3,
            L("保存后的网络资料会列在资料区的收录文件夹里，和普通笔记一样可检索。"),
        ])
        let aboutParagraphs: [Paragraph] = [
            Paragraph(id: "note_help_about_01", style: .h1, text: L("关于这份帮助")),
            Paragraph(id: "note_help_about_02", style: .body, text: L("本资料项目展示 Quill 的资料区如何与写作正文配合：资料以富文本保存，可参与相关查询、引用与被选为 AI 上下文。")),
            Paragraph(id: "note_help_about_03", style: .body, text: L("六条资料里既有真实书摘（深度工作、娱乐至死、金字塔原理），也有专门讲写作方法的笔记与网络资料示例。")),
            noteCited("note_help_about_04",
                      L("项目正文与资料笔记共用同一套引用：例如《深度工作》的这条摘录"),
                      Quote.deep1,
                      refDeep1,
                      L("在资料笔记里同样会编号，并且可以点击跳回原文。")),
            noteCited("note_help_about_05",
                      L("写作时留作候选的句子，也可以回到资料里继续引用："),
                      Quote.attn2,
                      refAttn2,
                      L("。")),
        ]
        let aboutDoc = renumberNote(noteAbout, RichDoc(paragraphs: aboutParagraphs))
        return [
            Note(id: noteDeepWork, title: L("深度工作"), project: researchProjectID, folder: L("读书笔记"),
                 body: L("深度工作与注意力。"), doc: deepDoc),
            Note(id: noteAmusing, title: L("娱乐至死"), project: researchProjectID, folder: L("读书笔记"),
                 body: L("媒介与思考方式。"), doc: amusingDoc),
            Note(id: notePyramid, title: L("金字塔原理"), project: researchProjectID, folder: L("读书笔记"),
                 body: L("结构与表达。"), doc: pyramidDoc),
            Note(id: noteAttention, title: L("注意力与写作（读书笔记）"), project: researchProjectID, folder: L("读书笔记"),
                 body: L("相关查询、候选与引用的写作方法笔记。"), doc: attentionDoc),
            Note(id: noteWeb, title: L("网络资料写作示例"), project: researchProjectID, folder: L("收录"),
                 body: L("网络资料如何引用与进入参考文献。"), doc: webDoc),
            Note(id: noteAbout, title: L("关于这份帮助"), project: researchProjectID, folder: "",
                 body: L("关于这份帮助工程与资料区的说明。"), doc: aboutDoc),
        ]
    }
}
