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
        "从现有工程的资料库复制": "Copy from an existing work's research library",
        "最近工程": "Recent Works",
        "最近项目": "Recent Projects",
        "从最近打开的工程复制": "Copy from a recently opened work",
        "从电脑中选择工程包…": "Choose a work package from disk…",
        "资料来源": "Source",
        "最近打开的工程": "Recently Opened Works",
        "从电脑选择": "Choose from Disk",
        "尚未选择工程包": "No work package selected",
        "浏览…": "Browse…",
        "更改…": "Change…",
        "默认是空白资料区（首次打开会创建「我的资料」）。也可以复制另一个工程的资料库；复制后两边独立演化，互不影响。":
            "The research library starts empty (creating \"My Research\" on first open). You can also copy another work's research library; both copies then evolve independently.",
        "从另一个工程复制其资料库到当前工程。原样复制 id 与内容，复制后两边独立演化，互不影响；仅当前工程资料库为空时可用。":
            "Copy another work's research library into the current work. IDs and content are copied verbatim and both sides evolve independently; available only when the current library is empty.",
        "选择已有工程…": "Choose Existing Work…",
        "选择其他工程…": "Choose Another Work…",
        "重新选择…": "Choose Again…",
        "选择工程包": "Choose Work Package",
        "选择一个 Quill 工程包（.qwproj），把它的资料库复制到新工程": "Choose a Quill work package (.qwproj) to copy its research library into the new work",
        "选择一个 Quill 工程包（.qwproj），把它的资料库复制到当前工程": "Choose a Quill work package (.qwproj) to copy its research library into the current work",
        "已选择「%@」（文库之外）": "Selected \"%@\" (outside the library)",
        "所选位置不是有效的 Quill 工程包（缺少 work.json）": "The chosen location is not a valid Quill work package (work.json missing)",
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
        "只回答问题，不生成改写建议或计划": "Answers questions without generating rewrite suggestions or plans",
        "仅回答模式：只回答问题，不改写正文，也不生成计划":
            "Answer Only mode: answers questions without rewriting your text or generating plans",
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
        "右侧 AI 栏底部是一个完整的写作输入区：默认不带上下文，需要时点 + 或按 ⌘U 添加当前选区、段落或小节，也可添加文件、图片与剪贴板内容；在「技能」里可搜索并使用技能（如「整理读书摘录」：修正错字、接上断句、清理多余符号并按条目排版，只整理不续写），也可新建或导入外部技能；输入 @ 可提及资料与大纲，输入 / 可调用续写、改进、精简、扩写、查出处等命令。输入区上边缘可上下拖动调整高度，双击恢复默认。":
            "The composer at the bottom of the AI panel starts with no context attached. Click + or press ⌘U to add the current selection, paragraph, or section, along with files, images, or clipboard content. Use \"Skill\" to search and run skills (such as Organize Reading Excerpts, which fixes typos, rejoins broken sentences, removes extra symbols, and formats bullet entries without continuing the text), or create and import your own skills. Type @ to mention notes and outline items, or / for commands such as continue, improve, tighten, expand, and verify sources. Drag the top edge of the composer to resize it; double-click to reset.",
        "底部可切换「标准 / 计划 / 仅回答」模式与已配置的模型，也可点击麦克风进行语音输入。标准模式用于自由对话与改写；仅回答模式只做问答与核对，不提示插入正文；计划模式会先生成可勾选的步骤，由你确认后逐步执行。AI 不会自动改动正文，所有插入与替换都可 ⌘Z 撤销。":
            "Choose Standard, Plan, or Answer Only mode and pick any configured model at the bottom, or tap the microphone for voice input. Standard mode is for free conversation and rewriting; Answer Only mode answers questions and checks sources without offering to insert text; Plan mode first drafts checkable steps and runs them only after you approve. AI never edits your manuscript silently, and every insertion or replacement can be undone with ⌘Z.",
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

        // 资料库导入
        "导入资料库": "Import Research Library",
        "导入资料库…": "Import Research Library…",
        "来源工程": "Source Project",
        "不复制（空白资料区）": "Don't Copy (Empty Research)",
        "文库里还没有其他工程可导入。": "There is no other project in the library to import from.",
        "请先打开一个工程": "Open a project first.",
        "请选择一个来源工程": "Please choose a source project.",
        "没有可导入的资料项目": "No research project to import.",
        "已导入 %d 个资料项目": "Imported %d research project(s).",
        "已跳过 %d 个资料项目（当前工程已有同名资料）": "Skipped %d research project(s) — this project already has one with the same ID.",
        "导入资料库失败：%@": "Failed to import the research library: %@",
        "默认是空白资料区（首次打开会创建「我的资料」）。也可以选择一个工程，把它的资料项目复制到新工程里复用；原样复制，复制后两边独立演化，互不影响。":
            "The research area starts empty (\"My Research\" is created on first open). You can also pick one project and copy its research folders into the new one. The copy is verbatim, and afterwards the two evolve independently.",
        "把另一个工程的资料项目复制到当前工程。原样复制 id 与内容，复制后两边独立演化，互不影响；当前工程已有的同名资料不会被覆盖。":
            "Copy another project's research folders into the current one. IDs and content are copied verbatim, and afterwards the two evolve independently. Research with the same ID already in this project is never overwritten.",

        // 单资料库
        "资料库": "Research Library",
        "资料库初始化": "Research Library Setup",
        "资料库 · %@": "Research Library · %@",
        "未命名资料库": "Untitled Research Library",
        "重命名资料库": "Rename Research Library",
        "重命名资料库…": "Rename Research Library…",
        "输入新的资料库名称。": "Enter a new name for the research library.",
        "资料按资料库与文件夹输出为 .md。": "Research notes are written as .md grouped by library and folder.",
        "读书笔记、日常笔记、收录的内容\n都可以放进这个资料库。":
            "Reading notes, daily notes, and clippings\ncan all go into this research library.",
        "资料回收站只属于资料区。删除的资料或文件夹会先移到这里，可恢复到原来的位置。":
            "Research Trash belongs only to the research area. Deleted notes or folders land here first and can be restored to their original location.",
        "当前工程已有资料，不能再导入另一个资料库": "This project already has research notes; another research library cannot be imported.",
        "来源工程没有资料库": "The source project has no research library.",
        "已导入资料库「%@」": "Imported research library \"%@\".",
        "导入失败：还没有资料库": "Import Failed: No Research Library Yet",
        "默认是空白资料区（首次打开会创建「我的资料」）。也可以选择一个工程，把它的资料库原样复制到新工程里；复制后两边独立演化，互不影响。":
            "The research area starts empty (\"My Research\" is created on first open). You can also pick one project and copy its research library into the new one verbatim; afterwards the two evolve independently.",
        "把另一个工程的资料库复制到当前工程。原样复制 id 与内容，复制后两边独立演化，互不影响；当前工程的资料库已有资料时不能导入。":
            "Copy another project's research library into this one. IDs and content are copied verbatim, and afterwards the two evolve independently. Import is only possible while this project's research library is still empty.",
        "日常笔记": "Daily note",

        // AI 技能
        "技能": "Skill",
        "AI 技能": "AI Skills",
        "整理读书摘录": "Organize Reading Excerpts",
        "整理读书笔记": "Organize Reading Notes",
        "修正错字、接上断句、清理多余符号，按条目排版；只整理，不续写。":
            "Fix typos, rejoin broken sentences, remove extra symbols, and format as bullet entries; organize only, never continue writing.",
        "把零散笔记按主题分条整理，保留原文信息；只整理，不续写。":
            "Organize scattered notes into themed bullet entries and keep the original information; organize only, never continue writing.",
        "@ 添加上下文": "@ Add Context",
        "添加上下文或使用技能": "Add context or use a skill",
        "「%@」· 按 Enter 执行，可补充要求…": "\"%@\" · Press Enter to run, or add instructions…",
        "当前选区（%d 字）": "Current Selection (%d words)",
        "当前选区（未选中，使用当前段落）": "Current Selection (nothing selected; uses current paragraph)",
        "搜索技能…": "Search skills…",
        "没有匹配的技能": "No matching skills",
        "新建技能…": "New Skill…",
        "新建技能": "New Skill",
        "导入外部技能…": "Import External Skill…",
        "导入外部技能": "Import External Skill",
        "导入技能文件…": "Import Skill File…",
        "管理技能…": "Manage Skills…",
        "返回": "Back",
        "内置": "Built-in",
        "例如「整理读书摘录」": "For example: Organize Reading Excerpts",
        "简介": "Summary",
        "可选 · 一句话说明这个技能的用途": "Optional · one sentence describing what this skill does",
        "指令": "Instructions",
        "指令会随请求发给 AI；可以写明“只整理、不续写”等要求。":
            "The instructions are sent to the AI with each request; you can specify rules such as \"organize only, never continue writing.\"",
        "正在执行技能…": "Running skill…",
        "技能名称和指令不能为空。": "Skill name and instructions cannot be empty.",
        "无法读取技能文件「%@」。": "Could not read skill file \"%@\".",
        "技能文件格式不正确：需要 JSON，至少包含 name 与 instruction（或 prompt）。":
            "Invalid skill file: it must be JSON containing at least name and instruction (or prompt).",
        "选择技能 JSON 文件（.json 或 .qwskill）": "Choose a skill JSON file (.json or .qwskill)",
        "已导入技能「%@」": "Imported skill \"%@\"",
        "找不到这个技能，请重新选择技能。": "Skill not found. Please choose a skill again.",
        "模型返回的内容为空。": "The model returned empty content.",
        "这个技能已被删除，无法重新生成。": "This skill has been deleted and cannot be regenerated.",
        "在 AI 输入栏的 + → 技能 中选择使用。内置技能开箱可用；自定义技能保存在本机设置里。":
            "Choose a skill from + → Skills in the AI composer. Built-in skills are ready to use; custom skills are stored in local settings.",
        "外部技能文件": "External Skill Files",
        "导入 JSON 格式的技能文件（扩展名 .json 或 .qwskill）。至少包含 name 与 instruction（也可以写 prompt），id、summary、symbol 可选。":
            "Import skill files in JSON format (.json or .qwskill). They must include name and instruction (or prompt); id, summary, and symbol are optional.",
        "示例：": "Example:",

        // 焦点与打字机模式
        "关闭焦点": "Focus Off",
        "焦点关": "Focus Off",
        "行焦点": "Focus Line",
        "句焦点": "Focus Sentence",
        "段焦点": "Focus Paragraph",
        "焦点模式": "Focus Mode",
        "焦点": "Focus",
        "打字机": "Typewriter",
        "缩放刻度": "Zoom Ruler",
        "显示缩放刻度与焦点、打字机模式。": "Shows the zoom ruler, Focus, and Typewriter controls.",
        "%@：%@": "%@: %@",
        "只亮起光标所在的行、句或段，其余文字淡化。": "Keeps only the line, sentence, or paragraph at the caret bright and dims the rest.",

        // 正文标题栏与分屏
        "后退": "Back",
        "前进": "Forward",
        "上一文档": "Previous Document",
        "下一文档": "Next Document",
        "打开分屏": "Open Split View",
        "关闭分屏": "Close Split View",
        "分屏": "Split View",
        "修改文档标题": "Rename Document",
        "至少需要两个小节才能分屏": "At least two sections are needed to split the view.",
        "焦点模式仅在专注模式下生效。": "Focus modes are available only in Focus (full-screen) mode.",
        "内容超过半屏后，输入时让光标所在行保持在屏幕正中。": "Once the text fills more than half the screen, keep the cursor's line centered while typing.",

        // 行高与段间距
        "段间距": "Paragraph Spacing",
        "行距以单倍行高为基准（同 Word）；段间距以字号为单位，有首行缩进时建议 0–0.4，无缩进时建议 0.75–1.0。":
            "Line spacing is a multiple of the font's single line height (like Word); paragraph spacing is a multiple of the font size — 0–0.4 with first-line indent, 0.75–1.0 without.",
        "中文段落首行缩进两字；关闭后建议把段间距调大。":
            "Indent the first line of Chinese paragraphs by two characters; when off, increase paragraph spacing.",

        // 顶部状态胶囊
        "保存异常": "Save Issue",
        "状态与快捷入口": "Status & Quick Actions",
        "关闭状态面板": "Close Status Panel",
        "AI 生成中…": "AI Writing…",
        "正在重建索引…": "Rebuilding Index…",
        "正在检索资料…": "Searching Notes…",
        "引用面板": "Citation Panel",
        "%d 已选用": "%d used",
        "收起": "Collapse",
        "展开": "Expand",
        "退出专注": "Exit Focus",
        "历史 %d": "History %d",
        "%d 份": "%d saved",
        "本节目标 %d 字": "Section Goal: %d words",
        "%d%%": "%d%%",

        // 手边文献直引
        "引用手边文献…": "Cite External Source…",
        "引用手边文献": "Cite External Source",
        "手边文献": "External Source",
        "手边文献出处": "External Source Details",
        "不用先写进资料，直接录入书名与页码引用": "Enter the book details and page directly, without creating a research note first",
        "手边有书、网页或纸质材料时，直接录出处并插入编号，不用先写进资料。":
            "Quoting from a book, webpage, or print source? Enter its details and insert a citation without creating a research note first.",
        "原句或摘录（选填）": "Quoted Passage (optional)",
        "可留空：只引书目（如「参见[3]」）时不需要原句。":
            "Leave empty for a bibliographic-only citation such as \"see [3]\".",
        "页码 / 章节（选填）": "Page / Section (optional)",
        "如 42": "e.g. 42",
        "类型": "Type",
        "书目信息": "Bibliographic Details",
        "书名 / 题名 *": "Book / Title *",
        "如 娱乐至死": "e.g. Amusing Ourselves to Death",
        "作者（逗号分隔）": "Authors (comma-separated)",
        "如 尼尔·波兹曼": "e.g. Neil Postman",
        "出版社": "Publisher",
        "如 中信出版社": "e.g. CITIC Press",
        "年份": "Year",
        "如 2015": "e.g. 2015",
        "ISBN": "ISBN",
        "DOI": "DOI",
        "同时存为资料笔记（可选）": "Also save as a research note (optional)",
        "方便以后做相关查询、喂给 AI；不勾选也不会影响引用与参考文献。":
            "Useful for related queries and AI context; the citation and bibliography work either way.",
        "出处保存在工程引用仓，正文里的编号随文字一起移动、复制、粘贴，不需要先建资料也不会丢。":
            "The source is saved in the project citation store. The number travels with the text when moved, copied, or pasted — no research note required.",
        "粘贴一行参考文献，自动识别字段": "Paste a reference line to fill in the fields",
        "如 尼尔·波兹曼. 娱乐至死[M]. 中信出版社, 2015.":
            "e.g. Postman, N. Amusing Ourselves to Death. CITIC Press, 2015.",
        "AI 识别": "Parse with AI",
        "识别中…": "Parsing…",
        "请先粘贴一行参考文献或书名。": "Paste a reference line or a book title first.",
        "还没有配置 AI 模型，请手动填写书目信息。": "No AI model is configured; please fill in the details manually.",
        "请解析这条参考文献：「%@」。输出字段：title、authors（字符串数组）、translators（字符串数组）、publisher、year、edition、isbn、doi、kind（book/journal/web/other）、site、url、accessDate。":
            "Parse this reference: \"%@\". Output fields: title, authors (string array), translators (string array), publisher, year, edition, isbn, doi, kind (book/journal/web/other), site, url, accessDate.",
        "没有识别出书目字段，请手动填写。": "No bibliographic fields were recognized; please fill them in manually.",
        "已预填识别结果，请逐项核对后点「确认引用」。": "Fields are pre-filled — review them and click \"Cite\".",
        "确认引用": "Cite",
        "请至少填写书名或题名。": "Please enter at least a book or title.",
        "已引用《%@》，并把摘录存进资料库。": "Cited \"%@\" and saved the excerpt to your research notes.",
        "已引用《%@》，出处保存在工程引用仓里。": "Cited \"%@\"; the source is saved in the project citation store.",
        "存为资料笔记失败：%@": "Failed to save as a research note: %@",
        "引用摘录": "Quoted Passage",
        "（书目级引用，未录入原句）": "(Bibliographic citation, no passage recorded)",
        "找不到这条来源作品，正文编号仍保留。": "Source not found; the citation number in the text is kept.",
        "存为资料笔记": "Save as Research Note",
        "第 %@ 页": "p. %@",
        "编辑书目": "Edit Details",

        // AI 输入区默认上下文与高度拖动
        "输入区默认不带上下文；需要时点 + 或按 ⌘U 添加当前选区、段落或小节，也可以把右侧资料与大纲右键或拖进输入框，作为这次对话的上下文。":
            "The composer starts with no context attached. Click + or press ⌘U to add the current selection, paragraph, or section; you can also right-click or drag notes and outline items from the right into the composer for this conversation.",
        "请把我加入上下文的段落改得更凝练、更有节奏。":
            "Please make the paragraph I added as context tighter and more rhythmic.",
        "请帮我梳理加入上下文的这一节的思路与结构：要点、顺序与可以展开的地方。":
            "Please outline the structure of the section I added as context: key points, order, and places to expand.",
        "拖动调整输入区高度，双击恢复默认": "Drag to resize the composer; double-click to reset",

        // 文本整理（编辑菜单子菜单）
        "文本整理": "Text Tidy",
        "一键基础整理": "Basic Tidy",
        "合并多余空行": "Collapse Extra Blank Lines",
        "清理多余空格": "Normalize Spacing",
        "修复断行与编号": "Repair Broken Lines & Numbering",
        "拆分并列编号": "Split Inline Numbered Items",
        "清理导出残留": "Clean Export Artifacts",
        "撤销上次整理": "Undo Last Tidy",
        "AI 深度整理…": "AI Deep Tidy…",
        "请先打开一条资料，再整理内容。": "Open a research note first, then tidy its content.",
        "没有需要整理的内容": "Nothing to tidy",
        "没有可撤销的整理": "No tidy operation to undo",
        "已完成「%@」": "Applied \"%@\"",
        "已撤销上次整理": "Undid the last tidy",
        "已用 AI 整理当前资料": "Tidied the current note with AI",
        "AI 整理结果段落数与原资料不一致，未自动覆盖；请在 AI 栏中核对后手动应用。":
            "The AI result has a different paragraph count than the original note; it was not applied automatically. Review it in the AI panel before applying manually.",
        "AI 整理结果已应用；含引用的 %d 段保持原样。":
            "AI tidy result applied; %d paragraph(s) with citations were kept unchanged.",
        "AI 整理结果生成后，可在「文本整理」中点「应用 AI 整理结果」。":
            "Once the AI result is ready, choose \"Apply AI Tidy Result\" under Text Tidy.",
        "还没有可应用的 AI 整理结果": "No AI tidy result is available yet",
        "应用 AI 整理结果": "Apply AI Tidy Result",
        "AI 深度整理": "AI Deep Tidy",
        "整理导入资料": "Tidy Imported Note",
        "逐段对齐清理 PDF/Markdown 导入造成的断行、孤立编号与乱码；只整理，不改写观点。":
            "Clean up broken lines, orphaned numbering, and artifacts from PDF/Markdown imports paragraph by paragraph; tidy only, never rewrite the author's views.",
        "批量整理全部资料…": "Tidy All Research Notes…",
        "批量整理全部资料？": "Tidy all research notes?",
        "将对当前资料库的 %d 条资料执行「一键基础整理」。执行前自动备份，可一次撤销。":
            "Apply \"Basic Tidy\" to %d note(s) in this library. Everything is backed up first and can be undone in one step.",
        "整理": "Tidy",
        "批量基础整理": "Batch Basic Tidy",
        "资料库里还没有资料": "There are no research notes yet",
        "已整理 %d 条资料；可用「撤销上次整理」恢复。":
            "Tidied %d note(s); choose \"Undo Last Tidy\" to restore.",
        "已撤销上次整理（恢复 %d 条资料）。": "Undid the last tidy (restored %d note(s)).",
        "，并已整理导入内容": ", and tidied the imported content",
        "，并整理 %d 条内容": ", and tidied %d note(s)",
        "导入时整理内容格式": "Tidy content on import",
        "自动清理导出残留、修复断行与并列编号；来源工程包原样不动。":
            "Automatically clean export artifacts and repair broken lines and numbering; the source package is left untouched.",

        // 资料栏排序
        "自然排序": "Natural",
        "按文件名": "By Name",
        "按创建时间": "By Created",
        "升序": "Ascending",
        "降序": "Descending",
        "排序方式": "Sort by",
        "排序方式：%@（%@）": "Sort: %@ (%@)",
        "数字按大小排列，如「书札2」在「书札10」之前": "Numbers sort by value, e.g. \"书札2\" before \"书札10\"",
        "按标题字符顺序排列，如「书札10」在「书札2」之前": "Sorts by title characters, e.g. \"书札10\" before \"书札2\"",
        "按资料的创建时间排列": "Sorts by the note's creation time",
        "；再次点击切换升序 / 降序": "; click again to toggle ascending / descending",

        // 资料连续显示与统一分隔线
        "%@（%d 条资料）": "%@ (%d notes)",
        "%d 条资料": "%d notes",
        "这个文件夹里还没有资料": "No notes in this folder yet",
        "合并显示时请先打开单条资料再整理。": "Open a single note before tidying while multiple notes are shown together.",
        "资料文件夹 · 点击合并显示其中全部资料；拖动可移动位置，右键可新建、重命名或删除；双击可直接改名":
            "Research folder · click to show all its notes as one document; drag to move; right-click to create, rename, or delete; double-click to rename",
        "连续显示全部资料": "Show All Notes as One",
        "与所选资料合并显示（⌘/⇧ 点选）": "Show Together with Selected Notes (⌘/⇧ click)",
        "移到文件夹": "Move to Folder",
        "根目录": "Top Level",
        "移到根目录": "Move to Top Level",
        "不能把文件夹移到它自己或子文件夹里": "A folder cannot be moved into itself or one of its subfolders",
        "已将「%@」移到「%@」": "Moved \"%@\" to \"%@\"",
        "移动文件夹失败：%@": "Failed to move folder: %@",
    ]

    public static let table: [String: String] = baseTable.merging(generatedTable) { base, _ in base }
}
