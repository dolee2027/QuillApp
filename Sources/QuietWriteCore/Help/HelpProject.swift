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

/// 内置帮助工程：以真实 `.qwproj` 工程包展示 Quill 的核心用法，同时作为完整工程示例。
/// 首次安装时按当前界面语言生成；之后不自动覆盖用户的编辑，删除后可从「帮助」菜单重建。
public enum HelpProject {
    public static let workID = "work_help"
    public static let projectID = "proj_help"
    public static let researchProjectID = "res_help"
    public static let contentVersion = 1

    private static let citeNoteID = "note_help_cite"

    public static func installed(in libraryRoot: URL) -> WorkInfo? {
        WorkStore.listWorks(in: libraryRoot).first { $0.id == workID }
    }

    @discardableResult
    public static func installIfNeeded(in libraryRoot: URL) throws -> WorkInfo {
        if let existing = installed(in: libraryRoot) { return existing }
        let info = try WorkStore.create(in: libraryRoot, name: L("帮助"), id: workID)
        guard let packageURL = info.packageURL else { return info }
        let layout = LibraryLayout(workPackage: packageURL)
        let projectStore = try ProjectStore.create(in: layout, name: L("帮助文件"), id: projectID)
        let defaultOutline = try projectStore.loadOutline()
        for sid in OutlineTree.sectionIDs(in: defaultOutline) {
            projectStore.deleteDoc(sectionID: sid)
        }
        let outline = blueprintOutline()
        try projectStore.saveOutline(outline)
        for item in blueprintSections() {
            try projectStore.saveDoc(item.doc, sectionID: item.id)
        }
        _ = try projectStore.makeSnapshot(outline: outline)

        let research = ResearchStore(layout: layout)
        _ = try research.createProject(name: L("帮助资料"), id: researchProjectID)
        for note in blueprintNotes() {
            try research.save(note)
            if let doc = note.doc {
                try research.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
            }
        }
        return try WorkStore(packageURL: packageURL).readInfo()
    }

    // MARK: - Blueprint

    private struct HelpSection {
        let id: String
        let title: String
        let doc: RichDoc
    }

    private static func para(_ style: ParagraphStyle, _ text: String) -> Paragraph {
        Paragraph(style: style, text: text)
    }

    private static func doc(_ paragraphs: [Paragraph]) -> RichDoc {
        RichDoc(paragraphs: paragraphs)
    }

    private static func citationParagraph(_ prefix: String, _ ref: CitationRef, _ suffix: String) -> Paragraph {
        Paragraph(style: .body, runs: [
            TextRun(text: prefix),
            TextRun(text: ref.label, attrs: InlineAttrs(citation: ref)),
            TextRun(text: suffix),
        ])
    }

    private static func blueprintOutline() -> [OutlineNode] {
        let entries = blueprintSections()
        let folderTitles = [
            L("第一卷 入门"),
            L("第二卷 写作与资料"),
            L("第三卷 进阶"),
        ]
        var groups: [[OutlineNode]] = Array(repeating: [], count: folderTitles.count)
        for entry in entries {
            let groupIndex: Int
            switch entry.id {
            case "help_welcome", "help_workspace": groupIndex = 0
            case "help_structure", "help_research", "help_ai": groupIndex = 1
            default: groupIndex = 2
            }
            groups[groupIndex].append(OutlineNode(id: entry.id, title: entry.title, kind: .section))
        }
        return zip(folderTitles, groups).map { title, children in
            OutlineNode(title: title, kind: .folder, children: children)
        }
    }

    private static func blueprintSections() -> [HelpSection] {
        let cite = CitationRef(noteID: citeNoteID, label: L("〔《深度工作》p.12〕"))
        return [
            HelpSection(id: "help_welcome", title: L("欢迎使用 Quill"), doc: doc([
                para(.h1, L("欢迎使用 Quill")),
                para(.body, L("这就是一份真实可编辑的帮助工程：它存于你的文库中，是一个完整的 .qwproj 工程包，内含一个名为「帮助文件」的写作项目与少量帮助资料。你可以像修改任何文稿一样编辑它，也可以删除后从「帮助 → 打开帮助工程」重新生成。")),
                para(.quote, L("一页纸，一支笔，和手边刚好出现的材料。")),
                para(.h2, L("从这里开始")),
                para(.bullet, L("「界面与工作区」：认识侧栏底栏、写作区与 AI 栏，拖动分隔线调整宽度。")),
                para(.bullet, L("「工程、项目与小节」：了解卷 / 章 / 小节与 Scrivenings 连续编辑。")),
                para(.bullet, L("「资料、摘录与引用」：把资料递到手边，并在正文中保留可跳转的引用。")),
                para(.bullet, L("「AI 写作副驾驶」：上下文、计划模式、多模型与语音输入。")),
                para(.bullet, L("「导出、打印与快照」：选择位置保存文件，并随时回到历史版本。")),
            ])),
            HelpSection(id: "help_workspace", title: L("界面与工作区"), doc: doc([
                para(.h1, L("界面与工作区")),
                para(.body, L("左侧栏有三个页签：「项目」显示卷 / 章 / 小节的 Binder，「大纲」实时提取当前正文标题，「资料」管理读书笔记、日常笔记与收录。每页底部都有工具条，可新建小节或文件夹、折叠全部、打开各自独立的回收站。")),
                para(.body, L("侧栏与中间写作区、写作区与右侧 AI 栏之间的竖线都可以拖动来改变宽度；双击竖线即可恢复默认宽度。专注模式（⌥⌘F）会收起这些面板，只留一张居中的纸。")),
                para(.quote, L("提示：鼠标离开屏幕顶部时，菜单栏与第一排导航栏会自动收起，移回顶沿即恢复。")),
            ])),
            HelpSection(id: "help_structure", title: L("工程、项目与小节"), doc: doc([
                para(.h1, L("工程、项目与小节")),
                para(.body, L("一个工程是一个自包含的 .qwproj 工程包，内含若干写作项目与共用的资料区。两侧项目下拉菜单可切换、新建、打开或关闭工程；工程可整体移动、备份。")),
                para(.body, L("在「项目」页签里，卷 / 章是文件夹，小节是文稿；点击一个卷可将其下所有小节连成一篇连续编辑（Scrivenings）。右侧「结构」视图可同时查看标题、摘要、状态与字数目标。")),
                para(.body, L("删除的小节或卷章会进入「项目回收站」，与「资料回收站」彼此独立，可恢复或彻底删除。")),
            ])),
            HelpSection(id: "help_research", title: L("资料、摘录与引用"), doc: doc([
                para(.h1, L("资料、摘录与引用")),
                para(.body, L("资料区按资料项目组织，每个项目下可建多级文件夹，资料分读书笔记、日常笔记与收录三类，与正文共用同一套富文本编辑与样式工具栏。")),
                citationParagraph(L("写作时，AI 可以依据检索到的资料给出带出处的建议；采纳后正文中会出现可点击的引用锚点，例如 "), cite, L("，点击即可跳回资料原文。")),
                para(.body, L("资料栏里的资料与文件夹可以右键「作为上下文发给 AI」，或直接拖入 AI 输入框，成为这次对话的上下文。")),
            ])),
            HelpSection(id: "help_ai", title: L("AI 写作副驾驶"), doc: doc([
                para(.h1, L("AI 写作副驾驶")),
                para(.body, L("右侧 AI 栏底部是一个完整的写作输入区：自动附带当前选区、段落与小节作为上下文；点 + 打开菜单，可在「@ 添加上下文」里添加当前选区、当前小节、文件或图片与剪贴板内容，在「技能」里搜索并使用技能（如「整理读书摘录」：修正错字、接上断句、清理多余符号并按条目排版，只整理不续写），也可新建或导入外部技能；输入 @ 可提及资料与大纲，输入 / 可调用续写、改进、精简、扩写、查出处等命令。")),
                para(.body, L("底部可切换「标准 / 计划 / 仅回答」模式与已配置的模型，也可点击麦克风进行语音输入。标准模式会参考当前选区与段落；仅回答模式只做问答与核对，不自动附带选区、也不提示插入正文；计划模式会先生成可勾选的步骤，由你确认后逐步执行。AI 不会自动改动正文，所有插入与替换都可 ⌘Z 撤销。")),
                para(.quote, L("设置 →「语言」可切换简体中文与 English，界面与 AI 回复会同步切换。")),
            ])),
            HelpSection(id: "help_export", title: L("导出、打印与快照"), doc: doc([
                para(.h1, L("导出、打印与快照")),
                para(.body, L("工具栏或「写作 → 导出…」可选择范围（当前文档 / 当前卷 / 整个项目）与格式（纯净 Markdown、纯文本、Word、PDF），点击「导出…」后在系统保存面板中选择文件名与位置；导出成功后会提示路径，并可在 Finder 中显示。")),
                para(.body, L("编辑前会自动保存历史快照（「文件 → 历史快照…」），可随时恢复；损坏文件会自动备份而不覆盖原稿。")),
            ])),
            HelpSection(id: "help_shortcuts", title: L("快捷键与效率"), doc: doc([
                para(.h1, L("快捷键与效率")),
                para(.bullet, L("⌥⌘F 进入 / 退出专注模式；⌥⌘O 呼出专注态文档大纲。")),
                para(.bullet, L("⌥⌘1 / 2 / 3 设置标题 1–3；⌥⌘0 正文；⌥⌘Q 引用块。")),
                para(.bullet, L("⌘F 查找与替换；⇧⌘I 导入 Markdown / TXT；⇧⌘H 历史快照。")),
                para(.bullet, L("⌥⌘J 显示 / 隐藏 AI 协作栏；⌥⌘M 开始 / 停止语音输入；⌥⌘B 显示 / 隐藏侧栏。")),
                para(.quote, L("这份帮助只是开始：工程会逐渐完善，欢迎直接在这里写下你的使用笔记。")),
            ])),
        ]
    }

    private static func blueprintNotes() -> [Note] {
        let aboutDoc = doc([
            para(.h1, L("关于这份帮助")),
            para(.body, L("本资料项目展示 Quill 的资料区如何与写作正文配合：资料以富文本保存，可参与检索、引用与被选为 AI 上下文。")),
        ])
        let citeDoc = doc([
            para(.h1, L("引用示例：深度工作")),
            para(.body, L("「注意力是写作的货币」——这条资料用于演示正文中的引用锚点如何跳回资料原文。")),
        ])
        return [
            Note(id: "note_help_about", title: L("关于这份帮助"), project: researchProjectID, folder: "",
                 body: L("关于这份帮助工程与资料区的说明。"), doc: aboutDoc),
            Note(id: citeNoteID, title: L("深度工作"), project: researchProjectID, folder: L("读书笔记"),
                 body: L("注意力是写作的货币。"), doc: citeDoc),
        ]
    }
}
