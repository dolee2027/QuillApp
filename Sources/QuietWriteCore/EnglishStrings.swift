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

/// 中 → 英字符串表。key 为源码中的中文原文（含 printf 占位符）。
public enum EnglishStrings {
    /// 手工校对的基础译文（优先）。
    private static let baseTable: [String: String] = [
        // 基础
        "取消": "Cancel",
        "完成": "Done",
        "关闭": "Close",
        "保存": "Save",
        "删除": "Delete",
        "重命名": "Rename",
        "打开": "Open",
        "导出": "Export",
        "导入": "Import",
        "确定": "OK",
        "新建": "New",

        // 设置
        "设置": "Settings",
        "外观与排版": "Appearance & Typography",
        "AI 写作模型": "AI Writing Models",
        "Ollama 本地模型": "Local Ollama Models",
        "嵌入与检索": "Embedding & Retrieval",
        "资料索引": "Research Index",
        "文库位置": "Library Location",
        "简体中文字面": "Simplified Chinese interface",

        // 语言设置
        "语言": "Language",
        "界面语言": "Interface Language",
        "简体中文": "Simplified Chinese",
        "English": "English",
        "切换后界面立即生效；已有文稿的名称与内容不会改变；英文模式下 AI 回复、导出与新建条目的默认名称也使用英文。":
            "The interface updates immediately. Existing document names and content are unchanged; in English mode, AI replies, exports, and default names for new items also use English.",

        // 侧栏底栏与页签
        "项目": "Project",
        "大纲": "Outline",
        "资料": "Research",
        "新建小节": "New Section",
        "新建卷 / 章": "New Volume / Chapter",
        "新建卷": "New Volume",
        "新建资料": "New Note",
        "新建文件夹": "New Folder",
        "新建写作项目": "New Writing Project",
        "新建资料项目": "New Research Project",
        "重命名资料项目": "Rename Research Project",
        "删除资料项目": "Delete Research Project",
        "新建读书笔记": "New Reading Note",
        "新建日常笔记": "New Daily Note",
        "新建收录内容": "New Clipping",
        "从剪贴板收录": "Clip from Clipboard",
        "项目回收站": "Project Trash",
        "资料回收站": "Research Trash",
        "项目回收站…": "Project Trash…",
        "资料回收站…": "Research Trash…",
        "回收站": "Trash",
        "导入 Markdown / TXT…": "Import Markdown / TXT…",
        "历史快照…": "History Snapshots…",
        "折叠全部": "Collapse All",
        "展开全部": "Expand All",
        "查找…": "Find…",
        "拖动调整宽度，双击恢复默认": "Drag to resize; double-click to reset",
        "全部展开": "Expand All",
        "全部折叠": "Collapse All",
        "更多": "More",
        "未命名项目": "Untitled Project",
        "将把资料项目「%@」及其中的 %d 条资料移到「资料回收站」，之后可在资料栏底部的回收站中恢复。":
            "Move research project \"%@\" and its %d notes to Research Trash? You can restore them from the trash button at the bottom of the Research sidebar.",
        "将把文件夹「%@」及其中的 %d 条资料移到「资料回收站」，之后可在资料栏底部的回收站中恢复。":
            "Move folder \"%@\" and its %d notes to Research Trash? You can restore them from the trash button at the bottom of the Research sidebar.",
        "将把资料「%@」移到「资料回收站」，之后可在资料栏底部的回收站中恢复。":
            "Move note \"%@\" to Research Trash? You can restore it from the trash button at the bottom of the Research sidebar.",

        // 导出
        "导出文档": "Export Document",
        "文件名": "File Name",
        "文件名：": "File Name:",
        "范围": "Scope",
        "格式": "Format",
        "当前文档": "Current Document",
        "当前卷": "Current Volume",
        "整个项目": "Entire Project",
        "导出成功": "Export Successful",
        "在 Finder 中显示": "Reveal in Finder",
        "导出失败": "Export Failed",
        "导出…": "Export…",
        "导出 PDF 失败": "PDF Export Failed",
        "无法生成 PDF 文件": "Could not generate the PDF file.",
        "已导出到 %@": "Exported to %@",
        "已导出到：%@": "Exported to: %@",
        "下一步选择保存位置": "Choose a location in the next dialog",

        // 帮助工程
        "帮助": "Quill Help",
        "帮助文件": "Help",
        "打开帮助工程": "Open Help Project",
        "帮助资料": "Help Notes",
        "已打开帮助工程": "Help project opened",
        "打开帮助工程失败：%@": "Failed to open help project: %@",

        // 通用计数与状态
        "%d 字": "%d words",
        "字数 %d": "%d words",
        "已保存": "Saved",
        "已复制": "Copied",
        "已插入正文": "Inserted into text",
        "无匹配": "No matches",
        "材料 · %d": "Materials · %d",

        // 帮助工程内容
        "欢迎使用 Quill": "Welcome to Quill",
        "一页纸，一支笔，和手边刚好出现的材料。": "A page of paper, a pen, and the materials that happen to be at hand.",
        "这就是一份真实可编辑的帮助工程：它存于你的文库中，是一个完整的 .qwproj 工程包，内含一个名为「帮助文件」的写作项目与少量帮助资料。你可以像修改任何文稿一样编辑它，也可以删除后从「帮助 → 打开帮助工程」重新生成。":
            "This is a real, editable help project stored in your library as a complete .qwproj package, containing a writing project named \"Help\" and a few help notes. Edit it like any manuscript, or delete it and regenerate it from Help → Open Help Project.",
        "从这里开始": "Start Here",
        "「界面与工作区」：认识侧栏底栏、写作区与 AI 栏，拖动分隔线调整宽度。":
            "\"Interface & Workspace\": Meet the sidebar footer, editor, and AI panel; drag dividers to resize.",
        "「工程、项目与小节」：了解卷 / 章 / 小节与 Scrivenings 连续编辑。":
            "\"Works, Projects & Sections\": Learn about volumes, chapters, sections, and Scrivenings.",
        "「资料、摘录与引用」：把资料递到手边，并在正文中保留可跳转的引用。":
            "\"Research & Citations\": Keep notes at hand and leave clickable citations in your text.",
        "「AI 写作副驾驶」：上下文、计划模式、多模型与语音输入。":
            "\"AI Writing Copilot\": Context, Plan mode, multiple models, and voice input.",

        // AI 模式（标准 / 计划 / 仅回答）
        "仅回答": "Answer Only",
        "/仅回答": "/answer",
        "仅回答请求": "Answer-Only Request",
        "自由对话与改写，可一键插入正文": "Free conversation and rewriting, with one-click insert",
        "先列出步骤，再逐步执行": "List steps first, then execute them one by one",
        "只回答问题，不带自动选区上下文": "Answers questions only, without automatic selection context",
        "仅回答模式：只回答问题，不改写正文，也不自动附带选区":
            "Answer Only mode: answers questions without rewriting your text or automatically attaching the selection",
        "切到仅回答模式：只做问答与核对": "Switch to Answer Only mode: Q&A and fact-checking only",
        "只问问题、核对资料或让我解释…（@ 提及 · / 命令）":
            "Ask a question, check sources, or request an explanation… (@ mention · / command)",
        "正在回答…": "Answering…",
        "标准 / 计划 / 仅回答": "Standard / Plan / Answer Only",
        "把选区加入 AI 对话框": "Add Selection to AI Composer",
        "把当前段落加入 AI 对话框": "Add Paragraph to AI Composer",
        "AI 写作": "AI Writing",
        "剪切": "Cut",
        "拷贝": "Copy",
        "粘贴": "Paste",
        "全选": "Select All",
        "标题 2": "Heading 2",
        "标题 3": "Heading 3",
        "对话": "Chat",
        "\n\n当前任务：": "\n\nCurrent task: ",
        "\n\n当前任务：只回答作者的问题、解释概念或核对资料；不要改写、续写或起草正文，不要输出计划或 JSON。回答尽量简洁清楚，必要时用 {{cite:noteID}} 标明依据。":
            "\n\nCurrent task: only answer the author's questions, explain concepts, or check sources; do not rewrite, continue, or draft manuscript text, and do not output a plan or JSON. Keep the answer concise and clear, citing {{cite:noteID}} when evidence is used.",
        "以下是本次提供的参考材料与上下文：\n\n": "Here are the reference materials and context provided for this request:\n\n",
        "分析": "Analysis",
        "起草": "Draft",
        "改写": "Revise",
        "查证": "Verify",
        "写作计划": "Writing Plan",
        "「导出、打印与快照」：选择位置保存文件，并随时回到历史版本。":
            "\"Export, Print & Snapshots\": Save to a chosen location and revisit earlier versions.",
        "界面与工作区": "Interface & Workspace",
        "左侧栏有三个页签：「项目」显示卷 / 章 / 小节的 Binder，「大纲」实时提取当前正文标题，「资料」管理读书笔记、日常笔记与收录。每页底部都有工具条，可新建小节或文件夹、折叠全部、打开各自独立的回收站。":
            "The left sidebar has three tabs: Project (the volume / chapter / section Binder), Outline (live headings from the current text), and Research (reading notes, daily notes, and clippings). Each tab has a footer bar to create sections or folders, collapse all, and open its own trash.",
        "侧栏与中间写作区、写作区与右侧 AI 栏之间的竖线都可以拖动来改变宽度；双击竖线即可恢复默认宽度。专注模式（⌥⌘F）会收起这些面板，只留一张居中的纸。":
            "Drag the dividers between the sidebar, editor, and AI panel to resize them; double-click a divider to reset. Focus mode (⌥⌘F) hides the panels and leaves a single centered sheet of paper.",
        "提示：鼠标离开屏幕顶部时，菜单栏与第一排导航栏会自动收起，移回顶沿即恢复。":
            "Tip: when the pointer leaves the top of the screen, the menu bar and first navigation row hide automatically; move back to the top edge to reveal them.",
        "工程、项目与小节": "Works, Projects & Sections",
        "一个工程是一个自包含的 .qwproj 工程包，内含若干写作项目与共用的资料区。两侧项目下拉菜单可切换、新建、打开或关闭工程；工程可整体移动、备份。":
            "A work is a self-contained .qwproj package containing writing projects and a shared research area. Use the project menus to switch, create, open, or close works; the whole package can be moved or backed up.",
        "在「项目」页签里，卷 / 章是文件夹，小节是文稿；点击一个卷可将其下所有小节连成一篇连续编辑（Scrivenings）。右侧「结构」视图可同时查看标题、摘要、状态与字数目标。":
            "In the Project tab, volumes and chapters are folders and sections are documents. Click a volume to edit all its sections continuously (Scrivenings). The Outline Table view shows titles, synopses, status, and word targets together.",
        "删除的小节或卷章会进入「项目回收站」，与「资料回收站」彼此独立，可恢复或彻底删除。":
            "Deleted sections or volumes go to Project Trash, separate from Research Trash, where they can be restored or permanently deleted.",
        "资料、摘录与引用": "Research & Citations",
        "资料区按资料项目组织，每个项目下可建多级文件夹，资料分读书笔记、日常笔记与收录三类，与正文共用同一套富文本编辑与样式工具栏。":
            "Research is organized into projects with nested folders and three kinds of notes: reading, daily, and clippings. It shares the same rich-text editor and formatting toolbar as your manuscript.",
        "写作时，AI 可以依据检索到的资料给出带出处的建议；采纳后正文中会出现可点击的引用锚点，例如 ":
            "While writing, AI can suggest revisions grounded in retrieved notes; once accepted, a clickable citation anchor such as ",
        "〔《深度工作》p.12〕": "[Deep Work, p. 12]",
        "，点击即可跳回资料原文。": " appears in your text and jumps back to the source note.",
        "资料栏里的资料与文件夹可以右键「作为上下文发给 AI」，或直接拖入 AI 输入框，成为这次对话的上下文。":
            "Right-click a note or folder in Research and choose \"Send to AI as Context\", or drag it straight into the AI composer.",
        "AI 写作副驾驶": "AI Writing Copilot",
        "右侧 AI 栏底部是一个完整的写作输入区：自动附带当前选区、段落与小节作为上下文，可通过 + 菜单或 @ 提及添加资料、大纲、文本文件或图片；输入 / 可调用续写、改进、精简、扩写、查出处等命令。":
            "The composer at the bottom of the AI panel automatically includes the current selection, paragraph, and section as context. Use + or @ to add notes, outline items, text files, or images; type / for commands such as continue, improve, tighten, expand, and verify sources.",
        "底部可切换「标准 / 计划 / 仅回答」模式与已配置的模型，也可点击麦克风进行语音输入。标准模式会参考当前选区与段落；仅回答模式只做问答与核对，不自动附带选区、也不提示插入正文；计划模式会先生成可勾选的步骤，由你确认后逐步执行。AI 不会自动改动正文，所有插入与替换都可 ⌘Z 撤销。":
            "Choose Standard, Plan, or Answer Only mode and pick any configured model at the bottom, or tap the microphone for voice input. Standard mode uses the current selection and paragraph as context; Answer Only mode answers questions and checks sources without automatically attaching the selection or offering to insert text; Plan mode first drafts checkable steps and runs them only after you approve. AI never edits your manuscript silently, and every insertion or replacement can be undone with ⌘Z.",
        "设置 →「语言」可切换简体中文与 English，界面与 AI 回复会同步切换。":
            "Settings → Language switches between Simplified Chinese and English for both the interface and AI replies.",
        "导出、打印与快照": "Export, Print & Snapshots",
        "工具栏或「写作 → 导出…」可选择范围（当前文档 / 当前卷 / 整个项目）与格式（纯净 Markdown、纯文本、Word、PDF），点击「导出…」后在系统保存面板中选择文件名与位置；导出成功后会提示路径，并可在 Finder 中显示。":
            "Use the toolbar or Write → Export… to choose a scope (current document / current volume / entire project) and format (clean Markdown, plain text, Word, PDF), then pick a name and location in the system save dialog. On success, Quill shows the path and offers to reveal the file in Finder.",
        "编辑前会自动保存历史快照（「文件 → 历史快照…」），可随时恢复；损坏文件会自动备份而不覆盖原稿。":
            "Quill takes snapshots before editing (File → History Snapshots…) that you can restore at any time; damaged files are backed up instead of being overwritten.",
        "快捷键与效率": "Shortcuts & Efficiency",
        "⌥⌘F 进入 / 退出专注模式；⌥⌘O 呼出专注态文档大纲。":
            "⌥⌘F enters / exits Focus mode; ⌥⌘O reveals the focus document outline.",
        "⌥⌘1 / 2 / 3 设置标题 1–3；⌥⌘0 正文；⌥⌘Q 引用块。":
            "⌥⌘1 / 2 / 3 apply Heading 1–3; ⌥⌘0 Body; ⌥⌘Q Quote.",
        "⌘F 查找与替换；⇧⌘I 导入 Markdown / TXT；⇧⌘H 历史快照。":
            "⌘F Find & Replace; ⇧⌘I Import Markdown / TXT; ⇧⌘H History Snapshots.",
        "⌥⌘J 显示 / 隐藏 AI 协作栏；⌥⌘M 开始 / 停止语音输入；⌥⌘B 显示 / 隐藏侧栏。":
            "⌥⌘J show / hide the AI panel; ⌥⌘M start / stop voice input; ⌥⌘B show / hide the sidebar.",
        "这份帮助只是开始：工程会逐渐完善，欢迎直接在这里写下你的使用笔记。":
            "This help is just a beginning: the project will grow with Quill, and you are welcome to write your own notes right here.",
        "关于这份帮助": "About This Help",
        "关于这份帮助工程与资料区的说明。": "Notes about this help project and the research area.",
        "本资料项目展示 Quill 的资料区如何与写作正文配合：资料以富文本保存，可参与检索、引用与被选为 AI 上下文。":
            "This research project shows how Quill's research area works with your manuscript: notes are saved as rich text, searchable, citable, and selectable as AI context.",
        "引用示例：深度工作": "Citation Example: Deep Work",
        "「注意力是写作的货币」——这条资料用于演示正文中的引用锚点如何跳回资料原文。":
            "\"Attention is the currency of writing\" — this note demonstrates how a citation anchor in your text jumps back to the source.",
        "注意力是写作的货币。": "Attention is the currency of writing.",
        "深度工作": "Deep Work",
        "第一卷 入门": "Volume 1: Getting Started",
        "第二卷 写作与资料": "Volume 2: Writing & Research",
        "第三卷 进阶": "Volume 3: Going Further",

        // 数据格式版本
        "工程包": "project package",
        "这个%@由更新版本的 Quill 创建（格式版本 %d，本版支持到 %d），请升级 Quill 后再打开，以免破坏数据。":
            "This %@ was created by a newer version of Quill (format version %d; this build supports up to %d). Upgrade Quill before opening it so your data is not damaged.",
        "这个%@的格式版本过旧（%d，本版最低支持 %d），请用最新版本打开并按提示升级。":
            "This %@ uses an outdated format version (%d; this build requires %d or newer). Open it with the latest version and follow the upgrade prompt.",

        // Markdown 投影
        "Markdown 投影": "Markdown Projection",
        "把工程包内的小节与资料自动镜像为普通 .md 文件，便于 Git 版本控制、外部阅读与格式兜底。正文真源仍是 .qwdoc.json，投影单向输出、绝不反向覆盖。":
            "Automatically mirror sections and research notes in the project package as plain .md files for Git history, external reading, and a format fallback. The .qwdoc.json files remain the source of truth; projection is one-way and never overwrites your writing.",
        "自动维护 Markdown 投影": "Maintain Markdown projection automatically",
        "保存正文、调整大纲或资料后自动增量更新；内容未变的文件不会重写。":
            "Incrementally updates after saving text, outline changes, or research edits; unchanged files are never rewritten.",
        "同时投影资料区": "Also project research notes",
        "资料按资料项目与文件夹输出为 .md。": "Research notes are written as .md grouped by research project and folder.",
        "每份文件开头加一级标题": "Add a level-1 heading at the top of each file",
        "当前投影位置": "Current projection location",
        "选择外部目录…": "Choose External Folder…",
        "放回工程包内": "Store Inside Project Package",
        "立即同步": "Sync Now",
        "指向 Git 仓库或 iCloud Drive 目录，即可获得版本历史、多机同步与外部备份；Quill 只管理其中「Quill投影」子目录，不会动你自己的文件。":
            "Point to a Git repository or iCloud Drive folder for version history, multi-device sync, and external backup. Quill only manages its own \"Quill投影\" subfolder and never touches your other files.",
        "选择一个外部文件夹存放 Markdown 投影（例如 Git 仓库或 iCloud Drive 目录）":
            "Choose a folder for Markdown projection (for example a Git repository or iCloud Drive folder)",
        "Markdown 投影已关闭": "Markdown projection is off",
        "投影完成：%d 份 Markdown（写入 %d，清理 %d）": "Projection complete: %d Markdown files (%d written, %d removed)",
        "投影失败：%@": "Projection failed: %@",

        // 资料区专注模式
        "当前资料总字数": "Current Note Word Count",
    ]

    public static let table: [String: String] = baseTable.merging(generatedTable) { base, _ in base }
}
