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

import SwiftUI
import AppKit
import QuietWriteCore

@main
struct QuietWriteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 660)
                .onOpenURL { url in
                    model.handleOpenWorkURLs([url])
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            QuietWriteCommands(model: model)
        }
    }
}

extension Notification.Name {
    static let quillOpenWorkPackages = Notification.Name("QuillOpenWorkPackages")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 应用尚未完成初始化时收到的工程包（双击 `.qwproj`）先暂存在这里。
    static var pendingWorkURLs: [URL] = []

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if !Self.pendingWorkURLs.isEmpty {
            NotificationCenter.default.post(name: .quillOpenWorkPackages, object: Self.pendingWorkURLs)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let packages = urls.filter { $0.pathExtension.lowercased() == WorkStore.packageExtension || WorkStore.isWorkPackage(at: $0) }
        guard !packages.isEmpty else { return }
        Self.pendingWorkURLs = packages
        NotificationCenter.default.post(name: .quillOpenWorkPackages, object: packages)
    }
}

struct QuietWriteCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("新建工程…")) {
                model.newWorkSheetVisible = true
            }
            Button(L("打开工程…")) {
                model.openWorkFromPanel()
            }
            Button(L("导入资料库…")) {
                model.importResearchSheetVisible = true
            }
            .disabled(model.currentWork == nil)
            Button(L("关闭工程")) {
                model.closeWork()
            }
            .disabled(model.currentWork == nil)
            Divider()
            Button(L("新建项目")) {
                _ = model.createProject(name: L("未命名项目"))
            }
            .keyboardShortcut("n", modifiers: [.command])
            .disabled(model.currentWork == nil)
            Button(L("新建小节")) {
                model.switchToWriting()
                model.addSection()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model.currentProject == nil)
            Button(L("新建读书笔记")) {
                model.newNote(kind: .reading)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(model.currentWork == nil)
            Button(L("新建日常笔记")) {
                model.newNote(kind: .daily)
            }
            .disabled(model.currentWork == nil)
            Button(L("新建收录内容")) {
                model.newNote(kind: .clip)
            }
            .disabled(model.currentWork == nil)
            Divider()
            Button(L("历史快照…")) {
                model.openSnapshotPanel()
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(model.currentProject == nil)
            Button(L("项目回收站…")) {
                model.openTrashPanel(tab: .project)
            }
            .disabled(model.currentProject == nil)
            Divider()
            Button(L("导入 Markdown / TXT…")) {
                model.importDocument()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button(L("查找…")) {
                model.showFind()
            }
            .keyboardShortcut("f", modifiers: [.command])
            .disabled(!model.canEditWritingDocument)

            Divider()
            Menu(L("文本整理")) {
                Button(L("一键基础整理")) { model.tidyCurrentNote(.tidyAll) }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("批量整理全部资料…")) { model.tidyAllResearchNotes() }
                    .disabled(model.notes.isEmpty)
                Divider()
                Button(L("合并多余空行")) { model.tidyCurrentNote(.collapseBlankLines) }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("清理多余空格")) { model.tidyCurrentNote(.normalizeSpacing) }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("修复断行与编号")) { model.tidyCurrentNote(.rejoinBrokenLines) }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("拆分并列编号")) { model.tidyCurrentNote(.splitInlineNumberedItems) }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("清理导出残留")) { model.tidyCurrentNote(.cleanArtifacts) }
                    .disabled(!model.canTidyCurrentNote)
                Divider()
                Button(L("撤销上次整理")) { model.undoLastContentTidy() }
                    .disabled(!model.hasContentTidyBackup())
                Divider()
                Button(L("AI 深度整理…")) { model.startAIContentTidy() }
                    .disabled(!model.canTidyCurrentNote)
                Button(L("应用 AI 整理结果")) { model.applyAIContentTidyResult() }
                    .disabled(!model.canApplyAIContentTidyResult)
            }
        }

        CommandMenu("写作") {
            Button(model.isFocusMode ? L("退出专注模式") : L("专注模式")) {
                model.toggleFocus()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(!model.isFocusMode && !model.canEnterFocus)
            Button(L("专注态文档大纲")) {
                model.toggleFocusOutline()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])
            .disabled(!model.isFocusMode || model.isNoteWorkspace)

            Divider()

            Button(L("标题 1")) { applyStyle(.h1) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button(L("标题 2")) { applyStyle(.h2) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button(L("标题 3")) { applyStyle(.h3) }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Button(L("正文")) { applyStyle(.body) }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Button(L("引用块")) {
                guard model.canEditWritingDocument else { return }
                model.activeEditor.textView?.toggleQuoteParagraph()
            }
            .keyboardShortcut("q", modifiers: [.command, .option])
            Menu(L("列表样式")) {
                Button(L("无（正文）")) { applyStyle(.body) }
                Divider()
                ForEach([ParagraphStyle.bullet, .bulletCircle, .bulletSquare, .bulletDash, .check,
                         .ordered, .orderedParen, .alphaUpper, .alphaLower, .romanUpper, .romanLower], id: \.self) { style in
                    Button("\(style.listSymbol ?? "") \(style.displayName)") { applyStyle(style) }
                }
            }
            .disabled(!model.canEditWritingDocument)

            Divider()

            Button(L("粗体")) {
                guard model.canEditWritingDocument else { return }
                model.activeEditor.textView?.performBold()
            }
            .keyboardShortcut("b", modifiers: [.command])
            Button(L("斜体")) {
                guard model.canEditWritingDocument else { return }
                model.activeEditor.textView?.performItalic()
            }
            .keyboardShortcut("i", modifiers: [.command])

            Divider()

            Button(L("插入图片…")) {
                model.insertImageFromPanel()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(!model.canEditWritingDocument)
            Menu(L("插入表格")) {
                Button(L("2 行 × 2 列")) { model.insertTable(rows: 2, columns: 2) }
                Button(L("2 行 × 3 列")) { model.insertTable(rows: 2, columns: 3) }
                Button(L("3 行 × 3 列")) { model.insertTable(rows: 3, columns: 3) }
                Button(L("3 行 × 4 列")) { model.insertTable(rows: 3, columns: 4) }
                Button(L("4 行 × 4 列")) { model.insertTable(rows: 4, columns: 4) }
                Button(L("5 行 × 3 列")) { model.insertTable(rows: 5, columns: 3) }
            }
            .disabled(!model.canEditWritingDocument)
            Menu(L("表格")) {
                Button(L("在上方插入行")) { model.editTable(.insertRowAbove) }
                Button(L("在下方插入行")) { model.editTable(.insertRowBelow) }
                Button(L("删除行")) { model.editTable(.deleteRow) }
                Divider()
                Button(L("在左侧插入列")) { model.editTable(.insertColumnLeft) }
                Button(L("在右侧插入列")) { model.editTable(.insertColumnRight) }
                Button(L("删除列")) { model.editTable(.deleteColumn) }
            }
            .disabled(!model.canEditWritingDocument)
            Menu(L("图片对齐")) {
                ForEach(ParagraphAlignment.allCases, id: \.self) { alignment in
                    Button(alignment.displayName) { model.applyImageAlignment(alignment) }
                }
            }
            .disabled(!model.canEditWritingDocument)
            Menu(L("图片大小")) {
                Button(L("适应栏宽")) { model.applyImageScale(.fitWidth) }
                Button(L("原始大小")) { model.applyImageScale(.actualSize) }
                Divider()
                Button("75%") { model.applyImageScale(.percent(0.75)) }
                Button("50%") { model.applyImageScale(.percent(0.5)) }
                Divider()
                Button(L("放大 10%")) { model.applyImageScale(.enlarge) }
                Button(L("缩小 10%")) { model.applyImageScale(.shrink) }
            }
            .disabled(!model.canEditWritingDocument)

            Divider()

            Button(L("导出…")) {
                model.exportCurrentDocument()
            }
            .disabled(!model.canEditWritingDocument)
            Button(L("打印…")) {
                model.printCurrentDocument()
            }
            .keyboardShortcut("p", modifiers: [.command])
            .disabled(!model.canEditWritingDocument)
        }

        CommandMenu("引用") {
            Button(L("相关查询")) {
                model.askRelatedQueryFromSelection()
            }
            .keyboardShortcut("g", modifiers: [.command, .option])
            .disabled(model.currentWork == nil)
            Button(L("添加出处…")) {
                model.openCitationPicker()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(!model.settings.enableCitation || model.currentProject == nil)
            Button(L("引用手边文献…")) {
                model.openExternalCitationSheet()
            }
            .disabled(!model.settings.enableCitation || !model.canEditWritingDocument)
            Button(L("插入待补出处")) {
                model.insertPendingSourceMarker()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(!model.canEditWritingDocument || !model.settings.enableCitation)
            Button(L("生成参考文献…")) {
                model.openBibliographyDialog(scope: model.defaultBibliographyScope)
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(!model.settings.enableCitation || model.currentProject == nil)
            Divider()
            Button(model.settings.enableCitation ? L("隐藏引用栏") : L("显示引用栏")) {
                model.toggleCitationSidebar()
            }
        }

        CommandMenu("AI 协作") {
            Button(L("AI 协作栏")) {
                model.toggleAIPanel()
            }
            .keyboardShortcut("j", modifiers: [.command, .option])
            Button(L("把选区加入 AI 对话框")) {
                model.addSelectionToAIComposer()
            }
            .keyboardShortcut("u", modifiers: [.command])
            .disabled(model.currentWork == nil)
            Button(L("新对话（写作助手）")) {
                model.revealAIPanel()
                model.newConversation()
            }
            .disabled(model.currentWork == nil)
            Button(L("语音输入（开始 / 停止）")) {
                model.revealAIPanel()
                model.toggleVoiceInput()
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(model.currentWork == nil)
        }

        CommandMenu("视图") {
            Menu(L("主题")) {
                ForEach(ThemeName.allCases, id: \.self) { name in
                    Button {
                        model.setTheme(name)
                    } label: {
                        if model.settings.theme == name {
                            Label(name.displayName, systemImage: "checkmark")
                        } else {
                            Text(name.displayName)
                        }
                    }
                }
            }
            Button(L("显示 / 隐藏侧栏")) {
                model.toggleSidebar()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
        }

        CommandGroup(replacing: .appSettings) {
            Button(L("设置…")) {
                model.settingsVisible = true
            }
            .keyboardShortcut(",", modifiers: [.command])
        }

        CommandGroup(replacing: .help) {
            Button(L("打开帮助工程")) {
                model.openHelpProject()
            }
        }
    }

    private func applyStyle(_ style: ParagraphStyle) {
        guard model.canEditWritingDocument else { return }
        model.activeEditor.textView?.applyParagraphStyle(style)
        model.activeEditor.makeFirstResponder()
    }
}
