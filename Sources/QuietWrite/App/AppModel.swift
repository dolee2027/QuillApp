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
import Combine
import UniformTypeIdentifiers
import QuietWriteCore

/// 回收站面板页签：写作项目与资料各自独立的回收站。
enum TrashTab: String, CaseIterable, Identifiable {
    case project
    case research

    var id: String { rawValue }

    var title: String {
        switch self {
        case .project: return "项目回收站"
        case .research: return "资料回收站"
        }
    }
}

/// 悬停提示气泡的锚点（窗口坐标，位于控件下方居中）。
struct HoverTip: Equatable {
    /// 控件实例标识：同一文案的多个按钮互不误清。
    let id: UUID
    let text: String
    let x: CGFloat
    let y: CGFloat
    /// 控件在屏幕坐标系中的 frame，用于全局鼠标移动时判定离开。
    let rect: CGRect
}

@MainActor
final class AppModel: ObservableObject {
    // MARK: - Settings & library
    @Published var settings: AppSettings
    @Published private(set) var libraryRoot: URL
    @Published var works: [WorkInfo] = []
    /// 「最近工程」菜单排序：按最近打开在前（复用 recentWorkPaths 的打开顺序），没记录过的保持原有列表顺序。
    var worksByRecentUse: [WorkInfo] {
        let paths = settings.recentWorkPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        return works.sorted { lhs, rhs in
            let lp = lhs.packageURL.map { paths.firstIndex(of: $0.standardizedFileURL.path) } ?? nil
            let rp = rhs.packageURL.map { paths.firstIndex(of: $0.standardizedFileURL.path) } ?? nil
            let li = lp ?? Int.max
            let ri = rp ?? Int.max
            if li != ri { return li < ri }
            let lo = works.firstIndex(where: { $0.id == lhs.id }) ?? Int.max
            let ro = works.firstIndex(where: { $0.id == rhs.id }) ?? Int.max
            return lo < ro
        }
    }
    @Published var currentWork: WorkInfo? = nil
    @Published var newWorkSheetVisible = false {
        didSet { if newWorkSheetVisible { topBarVisible = true } }
    }
    @Published var importResearchSheetVisible = false {
        didSet { if importResearchSheetVisible { topBarVisible = true } }
    }
    @Published var projects: [ProjectInfo] = []
    /// 「项目」菜单排序：当前工程内的项目按最近使用在前；没记录过的保持原有列表顺序。
    var projectsByRecentUse: [ProjectInfo] {
        let ids = settings.recentProjectIDs[currentWork?.id ?? ""] ?? []
        return projects.sorted { lhs, rhs in
            let li = ids.firstIndex(of: lhs.id) ?? Int.max
            let ri = ids.firstIndex(of: rhs.id) ?? Int.max
            if li != ri { return li < ri }
            let lo = projects.firstIndex(where: { $0.id == lhs.id }) ?? Int.max
            let ro = projects.firstIndex(where: { $0.id == rhs.id }) ?? Int.max
            return lo < ro
        }
    }
    @Published var currentProject: ProjectInfo? = nil
    @Published var showWelcome: Bool = false

    // MARK: - Content
    @Published var outline: [OutlineNode] = []
    @Published var sectionDocs: [String: RichDoc] = [:]
    @Published var notes: [Note] = []
    @Published var noteDraft: Note?
    @Published var noteDraftDirty = false
    /// 资料编辑器当前呈现的资料 ID：单条时只有一个，合并显示（文件夹 / 多选）时为多条。
    @Published var noteSessionIDs: [String] = []
    /// 合并显示来自文件夹时的文件夹名；多选资料时为空。
    @Published var noteSessionTitle: String?
    /// 合并显示来自文件夹时的文件夹路径，用于侧栏高亮该文件夹。
    @Published var noteSessionFolder: String?
    /// 资料栏多选中被选中的资料 ID（与合并显示的来源对应）。
    @Published var researchSelectedNoteIDs: [String] = []
    /// 合并会话中各条资料的最新正文；用于拆回各自文件与判断哪些需要落盘。
    var noteSessionDocs: [String: RichDoc] = [:]
    var noteSessionBaseline: [String: RichDoc] = [:]

    // MARK: - 资料区
    @Published var researchProjects: [ResearchProjectInfo] = []
    @Published var currentResearchID: String = ""
    @Published var researchFolders: [String] = []
    @Published var currentResearchFolder: String = ""
    @Published var trashedNotes: [TrashItem] = []
    @Published var projectTrashItems: [ProjectTrashItem] = []
    @Published var trashPanelTab: TrashTab = .research
    @Published var trashPanelVisible = false {
        didSet { if trashPanelVisible { topBarVisible = true } }
    }
    @Published var snapshots: [SnapshotInfo] = []
    @Published var snapshotPanelVisible = false {
        didSet { if snapshotPanelVisible { topBarVisible = true } }
    }

    // MARK: - UI state
    @Published var workspace: WorkspaceMode = .writing
    @Published var sidebarTab: SidebarTab = .project
    @Published var sidebarVisible = true
    @Published var aiPanelVisible = false
    @Published var settingsVisible = false {
        didSet { if settingsVisible { topBarVisible = true } }
    }
    @Published var selectedNodeID: String?
    /// Binder 多选（式样：多个卷章可同时显示）。
    @Published var selectedBinderNodes: [String] = []
    /// 多卷会话中，每个卷第一小节对应的卷标题，用于绘制分隔标示。
    @Published var volumeLabelsBySection: [String: String] = [:]
    @Published var selectedNoteID: String?
    @Published var renamingNodeID: String?
    @Published var isFocusMode = false
    /// 专注态下为刘海屏摄像头区域让出的顶部高度（屏幕坐标，0 表示无刘海）。
    @Published var focusTopInset: CGFloat = 0
    @Published var isFocusOutlineVisible = false
    @Published var focusBarVisible = false
    @Published var statusText = "已保存" {
        didSet { handleStatusTextChange(statusText) }
    }
    @Published var statusToast: StatusToast?
    private var statusToastTask: Task<Void, Never>?
    private var statusVersion = 0
    @Published var imageEditorRef: ImageRef? {
        didSet { if imageEditorRef != nil { topBarVisible = true } }
    }
    @Published var imageEditorMaxWidth: CGFloat = CGFloat(AppSettings.defaultColumnWidth)
    @Published var hoverTip: HoverTip?
    /// 第一排顶部导航栏是否可见；同时驱动系统菜单栏与标题栏红绿灯按钮的自动隐藏。
    @Published var topBarVisible = true {
        didSet {
            guard oldValue != topBarVisible, !isFocusMode else { return }
            focus.setNormalChromeHidden(!topBarVisible)
        }
    }
    private var topBarsHideTask: Task<Void, Never>?

    func clearHoverTip() { hoverTip = nil }

    // MARK: - Status toast

    private func handleStatusTextChange(_ text: String) {
        statusVersion += 1
        let version = statusVersion
        statusToastTask?.cancel()
        statusToastTask = nil
        if text == "已保存" || text == L("正在保存…") {
            statusToast = nil
            return
        }
        let isError = text.contains(L("失败")) || text.contains(L("找不到"))
            || text.contains(L("无法")) || text.contains(L("没有可收录"))
        showStatusToast(text, isError: isError, version: version)
    }

    /// 显式设置状态提示（损坏文件等提示即使不含「失败」也按错误常驻显示）。
    func setStatus(_ text: String, error: Bool = false) {
        statusVersion += 1
        let version = statusVersion
        statusToastTask?.cancel()
        statusToastTask = nil
        if !error && (text == "已保存" || text == L("正在保存…")) {
            statusToast = nil
            return
        }
        showStatusToast(text, isError: error, version: version)
    }

    private func showStatusToast(_ text: String, isError: Bool, version: Int) {
        statusToast = StatusToast(text: text, isError: isError)
        guard !isError else { return }
        statusToastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.statusVersion == version else { return }
                self.statusToast = nil
            }
        }
    }

    func dismissStatusToast() {
        statusToastTask?.cancel()
        statusToastTask = nil
        statusToast = nil
    }

    /// 汇总损坏文件提示：保留备份位置，错误级常驻直到用户关闭。
    func reportStorageIssues(_ issues: [StorageIssue]) {
        guard !issues.isEmpty else { return }
        var lines = Set(issues.map(\.summary))
        if let current = statusToast, current.isError, current.text.hasPrefix(L("有文件读取异常")) {
            for line in current.text.components(separatedBy: "\n").dropFirst() where !line.isEmpty {
                lines.insert(line)
            }
        }
        let text = L("有文件读取异常（原文件已另存备份）：\n") + lines.sorted().joined(separator: "\n")
        setStatus(text, error: true)
    }

    // MARK: - AI
    @Published var messages: [AIMessage] = []
    @Published var isStreamingAI = false
    @Published var ambientResults: [RetrievedSnippet] = []
    @Published var materialHintCount = 0
    // 相关查询：结果在 AI 栏展示，分数由检索实时计算。
    @Published var relatedQueryText = ""
    @Published var relatedResults: [RetrievedSnippet] = []
    @Published var relatedQueryLoading = false
    @Published var relatedNotice: String? = nil
    @Published var relatedReturnContext: RelatedReturnContext? = nil
    /// 当前正在「看原文」的命中卡片 id；只有这条卡片显示「返回正文」。
    @Published var relatedActiveHitID: Int64? = nil
    var relatedTask: Task<Void, Never>? = nil
    @Published var webSearchChecking = false
    @Published var webSearchTestMessage = ""
    /// 测试用：注入假的联网检索路由；正式运行保持 nil。
    var webSearchRouterOverride: WebSearchRouter? = nil
    @Published var showMaterialsExpanded = false
    @Published var composerText = ""
    @Published var composerContext: [AIContextItem] = []
    @Published var activeSkillID: String? = nil
    @Published var requestedSettingsPage: SettingsPage? = nil
    @Published var aiNotice: String? = nil
    @Published var archivedConversations: [AIConversation] = []
    @Published var currentConversationID: String = IDGen.new("conv")
    @Published var aiConversationTitle: String = L("新对话")
    let voiceInput = VoiceInputController()
    var voiceBaseText = ""
    var aiPersistTask: Task<Void, Never>?

    // MARK: - Index / models
    @Published var indexing = false
    @Published var indexProgress: Double? = nil
    @Published var indexMessage = ""
    @Published var indexStats: IndexStats?
    @Published var lastIndexError: String?
    @Published var ollamaState: OllamaState = .unknown
    @Published var ollamaModels: [OllamaModel] = []
    @Published var pullingModel: String? = nil
    @Published var pullProgressText = ""
    @Published var pullProgressFraction: Double? = nil
    @Published var modelSettingsMessage = ""

    // MARK: - Services
    let editor = EditorController()
    /// 资料区复用同一套富文本编辑器与工具栏，只是内容与创作区独立保存。
    let noteEditor = EditorController()
    /// 分屏窗格的独立编辑器：与主编辑器并排显示另一篇小节，各存各的正文。
    let splitEditor = EditorController()
    /// 是否开启分屏（只在写作区非专注模式下显示）。
    @Published var isSplitView = false
    /// 分屏窗格当前显示的小节 id（不会与主窗格会话重复）。
    @Published var splitSectionID: String?
    /// 正文标题栏的后退 / 前进历史。
    @Published var backStack: [DocumentLocation] = []
    @Published var forwardStack: [DocumentLocation] = []
    private var isHistoryNavigating = false
    let focus = FocusController()
    var layout: LibraryLayout
    var settingsStore: SettingsStore
    var projectStore: ProjectStore?
    var researchStore: ResearchStore
    private var indexService: IndexService?
    /// 当前作品的写作支撑（候选摘录与作者约定），真源是 `写作/<书名>/support.json`。
    @Published var support: WritingSupportFile = WritingSupportFile()
    /// 库级引用仓（原子、引用、规则、来源作品），真源是工程包内的 `引用/` 目录。
    @Published var citations: CitationWorkspace = CitationWorkspace()
    @Published var citationPickerRequest: CitationPickerRequest? = nil
    /// 主区域正在显示的引用管理面板；nil 表示正常显示正文/大纲/资料。
    @Published var citationPanelCategory: CitationCategory? = nil
    /// 从引用面板点「定位到正文 / 看原文」暂时离开后，记住原来的类别，供顶部「返回引用」恢复。
    @Published var citationSuspendedCategory: CitationCategory? = nil
    /// 引用面板的范围与搜索词：返回面板时原样恢复。
    @Published var citationPanelScope: CitationScope = .currentSection
    @Published var citationPanelQuery: String = ""
    /// 打开引用面板前的工作区位置；关闭面板时恢复到这里。
    var citationPanelOrigin: RelatedReturnContext? = nil
    /// 规则文本防抖落盘任务。
    var citationRulesSaveTask: Task<Void, Never>? = nil
    @Published var bibliographyRequest: BibliographyRequest? = nil
    /// 「引用手边文献」录入表：不依赖资料笔记，出处直接进工程引用仓。
    @Published var externalCitationSheetVisible = false
    /// 点击手边文献 `[n]` 时展示的出处卡片。
    @Published var externalCitationDetail: ExternalCitationDetail? = nil

    var currentSessionIDs: [String] = []
    /// AI 深度整理的最近一次请求：用于把逐段对齐的回复安全应用回原资料。
    var aiTidyNoteID: String? = nil
    var aiTidyMessageBaseline = 0
    private var snapshotTakenThisSession = false
    private var didStart = false
    private var queryEmbeddingCache: [String: [Float]] = [:]
    private var pendingReindexNoteIDs = Set<String>()

    private var saveTask: Task<Void, Never>?
    private var outlineSaveTask: Task<Void, Never>?
    private var noteSaveTask: Task<Void, Never>?
    var projectionTask: Task<Void, Never>?
    private var ambientTask: Task<Void, Never>?
    var aiTask: Task<Void, Never>?
    /// 测试用：注入假的聊天模型；正式运行保持 nil。
    var chatProviderOverride: ChatProvider? = nil
    private var focusBarTask: Task<Void, Never>?
    private var edgeShowTask: Task<Void, Never>?
    private var mouseMonitor: Any?
    private var escapeMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    // MARK: - Init

    init(initialLanguageOverride: AppLanguage? = nil) {
        let root = LibraryLayout.resolvedRoot().standardizedFileURL
        self.libraryRoot = root
        // 旧版文库自动迁移：「Projects/ + Research/ + settings.json + index.sqlite」→「我的工程.qwproj」。
        var migrationMessage: String? = nil
        do {
            let result = try LibraryMigrator.migrateIfNeeded(libraryRoot: root)
            if result.migrated { migrationMessage = result.message }
        } catch {
            migrationMessage = LF("旧文库迁移失败：%@", error.localizedDescription)
        }
        try? LibraryLayout.ensureLibraryRoot(root)
        let closedLayout = LibraryLayout(workPackage: Self.closedWorkPackageURL(libraryRoot: root))
        self.layout = closedLayout
        let settingsStore = SettingsStore(url: LibraryLayout.librarySettingsURL(root))
        self.settingsStore = settingsStore
        let isFirstLaunch = !FileManager.default.fileExists(atPath: settingsStore.url.path)
        var loaded = settingsStore.load()
        if let override = initialLanguageOverride {
            loaded.language = override
            try? settingsStore.save(loaded)
        } else if isFirstLaunch {
            loaded.language = AppLanguage.suggestedForSystem()
            try? settingsStore.save(loaded)
        }
        L10n.language = loaded.language
        self.settings = loaded
        self.researchStore = ResearchStore(layout: closedLayout)
        self.researchProjects = []
        self.notes = []
        self.currentResearchID = ""
        self.researchFolders = []
        self.indexService = nil
        self.indexStats = nil
        self.works = WorkStore.listWorks(in: root)
        self.currentWork = nil
        self.projects = []
        bootstrap()
        if !AppDelegate.pendingWorkURLs.isEmpty {
            let pending = AppDelegate.pendingWorkURLs
            AppDelegate.pendingWorkURLs = []
            handleOpenWorkURLs(pending)
        }
        if let migrationMessage {
            statusText = migrationMessage
        }
    }

    /// 关闭工程后用于承载空状态的占位布局（位于文库隐藏目录，不写入任何可见数据）。
    private static func closedWorkPackageURL(libraryRoot: URL) -> URL {
        LibraryLayout.hiddenLibraryDir(libraryRoot).appendingPathComponent("no-work", isDirectory: true)
    }

    deinit {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func bootstrap() {
        KeychainStore.migrateAccessibility()
        migrateLegacyChatKeyIfNeeded()
        setupCallbacks()
        setupObservers()
        setupMouseMonitor()
        if let savedTab = SidebarTab.fromStored(settings.lastSidebarTab) {
            sidebarTab = savedTab == .support && !settings.enableCitation ? .project : savedTab
        }
        // 优先打开上次的工程；否则打开文库内最近创建的工程；一个工程都没有时停在工程首页。
        if let lastID = settings.lastWorkID, let work = works.first(where: { $0.id == lastID }) {
            openWork(work, announce: false)
        } else if let first = works.first {
            openWork(first, announce: false)
        } else {
            showWelcome = true
        }
    }

    private func setupCallbacks() {
        setupVoiceCallbacks()
        editor.onDocumentChanged = { [weak self] merged in
            self?.editorProduced(merged)
        }
        editor.onCitationClicked = { [weak self] citation in
            self?.openCitation(citation)
        }
        editor.onEscapeRequested = { [weak self] in
            self?.handleEscape() ?? false
        }
        editor.onEditImage = { [weak self] ref in
            guard let self else { return }
            self.imageEditorMaxWidth = CGFloat(self.settings.columnWidth)
            self.imageEditorRef = ref
        }
        editor.onAIAction = { [weak self] action in
            self?.runSelectionAction(action)
        }
        editor.onAddSelectionToAI = { [weak self] in
            self?.addSelectionToAIComposer()
        }
        editor.onRelatedQuery = { [weak self] in
            self?.askRelatedQueryFromSelection()
        }
        editor.onPickCitation = { [weak self] in
            self?.openCitationPicker()
        }
        editor.onExternalCitation = { [weak self] in
            self?.openExternalCitationSheet()
        }

        noteEditor.onDocumentChanged = { [weak self] merged in
            self?.noteEditorProduced(merged)
        }
        noteEditor.onCitationClicked = { [weak self] citation in
            self?.openCitation(citation)
        }
        noteEditor.onEscapeRequested = { [weak self] in
            self?.handleEscape() ?? false
        }
        noteEditor.onEditImage = { [weak self] ref in
            guard let self else { return }
            self.imageEditorMaxWidth = CGFloat(self.settings.columnWidth)
            self.imageEditorRef = ref
        }
        noteEditor.onAIAction = { [weak self] action in
            self?.runSelectionAction(action)
        }
        noteEditor.onAddSelectionToAI = { [weak self] in
            self?.addSelectionToAIComposer()
        }
        noteEditor.onRelatedQuery = { [weak self] in
            self?.askRelatedQueryFromSelection()
        }
        noteEditor.onPickCitation = { [weak self] in
            self?.openCitationPicker()
        }
        noteEditor.onExternalCitation = { [weak self] in
            self?.openExternalCitationSheet()
        }
        noteEditor.onSaveSelectionAsCandidate = { [weak self] in
            self?.saveSelectedNoteTextAsCandidate()
        }

        splitEditor.onDocumentChanged = { [weak self] merged in
            self?.splitEditorProduced(merged)
        }
        splitEditor.onEscapeRequested = { [weak self] in
            self?.handleEscape() ?? false
        }
        splitEditor.onCitationClicked = { [weak self] citation in
            self?.openCitation(citation)
        }
    }

    private func setupObservers() {
        let resign = NotificationCenter.default.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.clearHoverTip()
                self?.flushAllNow()
            }
        }
        let terminate = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.focus.restoreNormalChromeBeforeTerminate()
                self?.flushAllNow()
            }
        }
        let active = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if self?.currentWork == nil { self?.refreshWorks() } else { self?.refreshNotesFromDisk() }
            }
        }
        let openWork = NotificationCenter.default.addObserver(forName: .quillOpenWorkPackages, object: nil, queue: .main) { [weak self] note in
            let urls = note.object as? [URL] ?? []
            Task { @MainActor in self?.handleOpenWorkURLs(urls) }
        }
        observers = [resign, terminate, active, openWork]
    }

    private func setupMouseMonitor() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in self?.handleMouseMoved(event) }
            return event
        }
        // Esc：查找条其次；否则专注态下退出回普通视图。
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            guard event.keyCode == 53 else { return event }
            if self.activeEditor.isFindBarVisible {
                let editing = self.focus.window?.firstResponder as? NSTextView
                if editing?.hasMarkedText() == true { return event }
                Task { @MainActor in self.activeEditor.hideFindBar() }
                return nil
            }
            if let editing = self.focus.window?.firstResponder as? NSTextView, editing.hasMarkedText() {
                return event
            }
            if self.voiceInput.isBusy {
                Task { @MainActor in self.voiceInput.stop() }
                return nil
            }
            if self.aiPanelVisible, self.isStreamingAI {
                Task { @MainActor in self.stopStreaming() }
                return nil
            }
            guard self.isFocusMode, self.editor.textView?.hasMarkedText() != true else { return event }
            Task { @MainActor in self.exitFocus() }
            return nil
        }
    }

    var theme: AppTheme { AppTheme.named(settings.theme) }

    // MARK: - Window

    func configure(window: NSWindow) {
        focus.attach(window: window, background: theme.nsWindowBackground)
    }

    // MARK: - Startup

    func start() async {
        guard !didStart else { return }
        didStart = true
        refreshIndexStats()
        if (indexStats?.chunkCount ?? 0) == 0, !notes.isEmpty {
            await rebuildIndex()
        }
        await refreshOllama()
    }

    // MARK: - Settings

    var isNoteWorkspace: Bool {
        if case .note = workspace { return true }
        return false
    }

    /// 资料区是否处于多条资料合并显示（Scrivenings）。
    var isNoteGroupSession: Bool {
        isNoteWorkspace && noteSessionIDs.count > 1
    }

    /// 资料区是否正在以「文件夹」为单位合并显示（文件夹视图只高亮文件夹行本身）。
    var isNoteFolderSession: Bool {
        isNoteWorkspace && noteSessionFolder != nil
    }

    /// 当前资料工作区在标题栏 / 导出名 / AI 面板中显示的名称。
    var noteWorkspaceTitle: String {
        if isNoteGroupSession {
            if let title = noteSessionTitle, !title.isEmpty {
                return LF("%@（%d 条资料）", title, noteSessionIDs.count)
            }
            return LF("%d 条资料", noteSessionIDs.count)
        }
        return noteDraft?.displayTitle ?? "资料"
    }

    private func clearNoteSessionState() {
        noteSessionIDs = []
        noteSessionTitle = nil
        noteSessionFolder = nil
        noteSessionDocs = [:]
        noteSessionBaseline = [:]
        researchSelectedNoteIDs = []
    }

    /// 资料栏某一行是否应显示选中态（文件夹合并视图只高亮文件夹，不再同时高亮资料）。
    func isNoteRowSelected(_ noteID: String) -> Bool {
        guard isNoteWorkspace else { return false }
        if isNoteFolderSession { return false }
        if isNoteGroupSession { return noteSessionIDs.contains(noteID) }
        if noteDraft?.id == noteID { return true }
        return noteSessionIDs.count == 1 && noteSessionIDs[0] == noteID
    }

    /// 资料栏某个文件夹行是否应显示选中态：文件夹视图选中对应文件夹，单条资料 / 多选资料时不高亮文件夹。
    func isResearchFolderSelected(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if isNoteWorkspace {
            return isNoteFolderSession && noteSessionFolder == path
        }
        return currentResearchFolder == path
    }

    func applySettings(_ newSettings: AppSettings) {
        let old = settings
        guard newSettings != old else { return }
        L10n.language = newSettings.language
        settings = newSettings
        try? settingsStore.save(newSettings)
        // 关闭引用后不应继续停在「引用」页签或引用面板上；若面板占着主区域，先恢复正文/资料。
        if !newSettings.enableCitation {
            if sidebarTab == .support { sidebarTab = .project }
            if citationPanelCategory != nil { closeCitationPanel() }
        }
        focus.setBackground(theme.nsWindowBackground)
        if editor.textView != nil {
            editor.applyPresentation(settings: newSettings, theme: theme)
        }
        if noteEditor.textView != nil {
            noteEditor.applyPresentation(settings: newSettings, theme: theme)
        }
        if splitEditor.textView != nil {
            splitEditor.applyPresentation(settings: newSettings, theme: theme)
        }
        if old.embedding != newSettings.embedding || old.chat != newSettings.chat {
            queryEmbeddingCache.removeAll()
        }
        if old.autoHideTopBars && !newSettings.autoHideTopBars {
            topBarsHideTask?.cancel()
            topBarsHideTask = nil
            topBarVisible = true
        }
    }

    /// 拖动面板分隔线时只更新内存与视图，不触发编辑器重排；拖动结束再持久化。
    func setSidebarWidth(_ width: Double, persist: Bool = false) {
        settings.sidebarWidth = width
        if persist { try? settingsStore.save(settings) }
    }

    func setAIWidth(_ width: Double, persist: Bool = false) {
        settings.aiPanelWidth = width
        if persist { try? settingsStore.save(settings) }
    }

    func setAIComposerHeight(_ height: Double, persist: Bool = false) {
        settings.aiComposerHeight = height
        if persist { try? settingsStore.save(settings) }
    }

    func applyModelSettings(chat: ChatConfig, chatKey: String, embedding: EmbeddingConfig, embeddingKey: String) {
        var s = settings
        let presetID = ChatPreset.match(kind: chat.kind, baseURL: chat.baseURL).id
        if let idx = s.chatProfiles.firstIndex(where: { $0.id == s.activeChatProfileID }) {
            s.chatProfiles[idx].kind = chat.kind
            s.chatProfiles[idx].baseURL = chat.baseURL
            s.chatProfiles[idx].model = chat.model
            s.chatProfiles[idx].presetID = presetID
        } else {
            let profile = ChatProfile(config: chat, presetID: presetID)
            s.chatProfiles.append(profile)
            s.activeChatProfileID = profile.id
        }
        s.chat = chat
        s.embedding = embedding
        let profileAccount = s.activeChatProfile.map { KeychainStore.chatKeyAccount(forProfile: $0.id) } ?? KeychainStore.chatKeyAccount
        let chatKeySaved = KeychainStore.save(chatKey, account: profileAccount)
        if s.activeChatProfile?.id == s.chatProfiles.first?.id {
            _ = KeychainStore.save(chatKey, account: KeychainStore.chatKeyAccount)
        }
        let embeddingKeySaved = KeychainStore.save(embeddingKey, account: KeychainStore.embeddingKeyAccount)
        let oldEmbedding = settings.embedding
        applySettings(s)
        queryEmbeddingCache.removeAll()
        if !chatKeySaved || !embeddingKeySaved {
            modelSettingsMessage = L("模型设置已保存，但 API Key 写入本机钥匙串失败，请检查钥匙串访问权限后重试")
            setStatus(L("API Key 写入本机钥匙串失败，请检查钥匙串访问权限后重试"), error: true)
            return
        }
        modelSettingsMessage = L("模型设置已保存")
        if oldEmbedding != embedding, let embedder = currentEmbedder() {
            _ = embedder
            modelSettingsMessage = L("模型设置已保存 · 如嵌入模型有变化，请重建索引")
        }
    }

    /// 切换侧栏页签并持久化，避免直接改 `sidebarTab` 导致重启后丢失。
    func selectSidebarTab(_ tab: SidebarTab, refresh: Bool = true, reseedCitationScope: Bool = true) {
        let enteringCitation = tab == .support && sidebarTab != .support
        sidebarTab = tab
        if enteringCitation, reseedCitationScope {
            syncCitationScopeToSelection()
        }
        if refresh && tab == .research {
            refreshNotesFromDisk()
        }
        if settings.lastSidebarTab != tab.rawValue {
            var s = settings
            s.lastSidebarTab = tab.rawValue
            settings = s
            try? settingsStore.save(s)
        }
    }

    func setLibraryRoot(_ url: URL) {
        flushAllNow()
        persistAIConversationsNow()
        resetWorkState()
        LibraryLayout.setResolvedRoot(url)
        let root = url.standardizedFileURL
        var migrationMessage: String? = nil
        do {
            let result = try LibraryMigrator.migrateIfNeeded(libraryRoot: root)
            if result.migrated { migrationMessage = result.message }
        } catch {
            migrationMessage = LF("旧文库迁移失败：%@", error.localizedDescription)
        }
        try? LibraryLayout.ensureLibraryRoot(root)
        self.libraryRoot = root
        let closedLayout = LibraryLayout(workPackage: Self.closedWorkPackageURL(libraryRoot: root))
        self.layout = closedLayout
        self.researchStore = ResearchStore(layout: closedLayout)
        self.currentWork = nil
        self.settingsStore = SettingsStore(url: LibraryLayout.librarySettingsURL(root))
        // 新文库只提供工程/项目/页签选择；外观、检索与模型设置沿用当前设置。
        let librarySettings = settingsStore.load()
        var s = settings
        s.lastWorkID = librarySettings.lastWorkID
        s.lastProjectID = librarySettings.lastProjectID
        s.lastResearchProjectID = librarySettings.lastResearchProjectID
        s.lastSidebarTab = librarySettings.lastSidebarTab
        s.recentWorkPaths = librarySettings.recentWorkPaths
        self.settings = s
        try? settingsStore.save(s)
        if let savedTab = SidebarTab.fromStored(s.lastSidebarTab) {
            sidebarTab = savedTab
        }
        self.works = WorkStore.listWorks(in: root)
        if let lastID = s.lastWorkID, let work = works.first(where: { $0.id == lastID }) {
            openWork(work, announce: false)
        } else if let first = works.first {
            openWork(first, announce: false)
        } else {
            showWelcome = true
        }
        if let migrationMessage {
            statusText = migrationMessage
        }
    }

    // MARK: - Works（工程包）

    /// 文库之外最近打开过的工程包记录（首页显示，便于重新打开）。
    var externalRecentWorks: [WorkInfo] {
        let libraryPaths = Set(works.compactMap { $0.packageURL?.standardizedFileURL.path })
        var seen = Set<String>()
        var result: [WorkInfo] = []
        for path in settings.recentWorkPaths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard !libraryPaths.contains(url.path), !seen.contains(url.path), WorkStore.isWorkPackage(at: url) else { continue }
            guard let info = try? WorkStore(packageURL: url).readInfo() else { continue }
            seen.insert(url.path)
            result.append(info)
        }
        return result
    }

    func refreshWorks() {
        works = WorkStore.listWorks(in: libraryRoot)
    }

    /// 关闭当前工程、清空所有界面状态，停在工程首页。
    func closeWork() {
        guard currentWork != nil else { return }
        flushAllNow()
        persistAIConversationsNow()
        saveTask?.cancel(); saveTask = nil
        outlineSaveTask?.cancel(); outlineSaveTask = nil
        noteSaveTask?.cancel(); noteSaveTask = nil
        ambientTask?.cancel(); ambientTask = nil
        if isFocusMode { exitFocus() }
        resetWorkState()
        let closedLayout = LibraryLayout(workPackage: Self.closedWorkPackageURL(libraryRoot: libraryRoot))
        self.layout = closedLayout
        self.researchStore = ResearchStore(layout: closedLayout)
        self.currentWork = nil
        self.workspace = .writing
        self.showWelcome = true
        self.topBarVisible = true
        var s = settings
        s.lastWorkID = nil
        self.settings = s
        try? settingsStore.save(s)
        statusText = L("已关闭工程")
    }

    private func resetWorkState() {
        projectStore = nil
        currentProject = nil
        support = WritingSupportFile()
        citations = CitationWorkspace()
        citationPickerRequest = nil
        citationPanelCategory = nil
        citationSuspendedCategory = nil
        citationPanelOrigin = nil
        citationPanelScope = .currentSection
        citationPanelQuery = ""
        relatedReturnContext = nil
        relatedActiveHitID = nil
        clearRelatedQuery()
        outline = []
        sectionDocs = [:]
        selectedNodeID = nil
        selectedBinderNodes = []
        volumeLabelsBySection = [:]
        currentSessionIDs = []
        notes = []
        researchProjects = []
        researchFolders = []
        currentResearchID = ""
        currentResearchFolder = ""
        trashedNotes = []
        projectTrashItems = []
        snapshots = []
        noteDraft = nil
        selectedNoteID = nil
        noteDraftDirty = false
        clearNoteSessionState()
        indexService = nil
        indexStats = nil
        indexMessage = ""
        editor.assetsDir = nil
        editor.resetForNewDocument()
        noteEditor.detach()
        splitEditor.assetsDir = nil
        splitEditor.detach()
        isSplitView = false
        splitSectionID = nil
        clearNavigationHistory()
        workspace = .writing
        resetAIStateForWorkChange()
        ambientResults = []
        materialHintCount = 0
        showMaterialsExpanded = false
        renamingNodeID = nil
        snapshotTakenThisSession = false
    }

    /// 新建工程（文库内 `<工程名>.qwproj`）；可从另一个工程复制它的唯一资料库（文库内按 ID，文库外按包路径）。
    /// 建好后自动打开并带一个初始写作项目。
    @discardableResult
    func createWork(name: String,
                    copyResearchFrom sourceWorkID: String? = nil,
                    copyResearchFromPackageURL sourcePackageURL: URL? = nil) -> WorkInfo? {
        flushAllNow()
        let source = sourcePackageURL
            ?? sourceWorkID.flatMap { id in works.first(where: { $0.id == id })?.packageURL }
        do {
            let info = try WorkStore.create(in: libraryRoot,
                                            name: name,
                                            copyResearchFrom: source)
            refreshWorks()
            openWork(info, announce: false)
            guard currentWork?.id == info.id else { return nil }
            if projects.isEmpty {
                _ = createProject(name: L("未命名项目"))
            }
            newWorkSheetVisible = false
            statusText = LF("已新建工程「%@」", info.name)
            return info
        } catch {
            statusText = LF("新建工程失败：%@", error.localizedDescription)
            return nil
        }
    }

    /// 可作为资料库来源的其他工程：排除当前工程与内置帮助工程，按最近使用排序。
    var importSourceWorks: [WorkInfo] {
        let excluded = [currentWork?.id, HelpProject.workID].compactMap { $0 }
        return worksByRecentUse.filter { !excluded.contains($0.id) }
    }

    /// 当前工程的资料库里是否已有用户内容（决定导入 UI 是否显示挂载文件夹选项）。
    var targetLibraryHasContent: Bool {
        guard let current = currentWork, let targetURL = current.packageURL else { return false }
        return WorkStore.researchLibraryHasContent(in: LibraryLayout(workPackage: targetURL))
    }

    /// 把来源工程的资料库导入当前工程：资料库为空时整体复制；已有内容时合并挂载到指定文件夹下。
    @discardableResult
    func importResearchLibrary(from sourceWorkID: String, mountFolderName: String? = nil,
                               tidyOnImport: Bool = true) -> Bool {
        guard let source = works.first(where: { $0.id == sourceWorkID }), let sourceURL = source.packageURL else {
            statusText = L("请选择一个来源工程")
            return false
        }
        return importResearchLibrary(fromPackageURL: sourceURL,
                                     mountFolderName: mountFolderName,
                                     tidyOnImport: tidyOnImport)
    }

    /// 同上，但来源可以是文库之外的任意工程包路径（文件对话框选择的）。
    @discardableResult
    func importResearchLibrary(fromPackageURL sourceURL: URL, mountFolderName: String? = nil,
                               tidyOnImport: Bool = true) -> Bool {
        guard let current = currentWork, let targetURL = current.packageURL else {
            statusText = L("请先打开一个工程")
            return false
        }
        guard WorkStore.isWorkPackage(at: sourceURL) else {
            statusText = L("所选位置不是有效的 Quill 工程包（缺少 work.json）")
            return false
        }
        let wantsMerge = targetLibraryHasContent
        do {
            if wantsMerge {
                let mount = (mountFolderName ?? L("外脑")).trimmingCharacters(in: .whitespacesAndNewlines)
                let layout = LibraryLayout(workPackage: targetURL)
                let store = ResearchStore(layout: layout)
                let used = try store.importAndMerge(from: sourceURL,
                                                    mountFolderName: mount,
                                                    tidyContent: tidyOnImport)
                refreshNotesFromDisk()
                statusText = LF("已把资料库合并到「%@」文件夹", used)
                    + (tidyOnImport ? L("，并已整理导入内容") : "")
            } else {
                let layout = LibraryLayout(workPackage: targetURL)
                let report = try WorkStore.importResearchLibrary(from: sourceURL, into: layout)
                var tidied = 0
                if tidyOnImport, let dir = layout.researchProjectDirs().first {
                    tidied = ResearchStore(layout: layout).tidyLibraryContent(in: dir)
                }
                currentResearchID = ""
                refreshNotesFromDisk()
                statusText = LF("已导入资料库「%@」", report.libraryName)
                    + (tidied > 0 ? LF("，并整理 %d 条内容", tidied) : "")
            }
            Task { await rebuildIndex() }
            return true
        } catch {
            statusText = LF("导入资料库失败：%@", error.localizedDescription)
            return false
        }
    }

    /// 导入一个外部文件夹的 .md 文件到当前资料库：目录结构原样映射为文件夹树，
    /// 整体挂到指定文件夹下（默认「外脑」）；图片随引用收进资料库。
    @discardableResult
    func importMarkdownFolder(at folder: URL, mountFolderName: String? = nil) -> Bool {
        guard let current = currentWork, let targetURL = current.packageURL else {
            statusText = L("请先打开一个工程")
            return false
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            statusText = L("所选位置不是有效的文件夹")
            return false
        }
        do {
            let layout = LibraryLayout(workPackage: targetURL)
            let report = try ResearchStore(layout: layout)
                .importMarkdownFolder(from: folder, mountFolderName: mountFolderName ?? L("外脑"))
            refreshNotesFromDisk()
            var status = LF("已导入 %d 条资料、%d 张图片", report.imported, report.imagesCollected)
            if report.skippedExisting > 0 {
                status += LF("，跳过重复 %d 条", report.skippedExisting)
            }
            if !report.missingImages.isEmpty {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyyMMdd-HHmmss"
                let reportURL = layout.hiddenDir
                    .appendingPathComponent("import-report-\(formatter.string(from: Date())).txt")
                let lines = [LF("缺失图片引用 %d 处：", report.missingImages.count)] + report.missingImages
                try? lines.joined(separator: "\n").write(to: reportURL, atomically: true, encoding: .utf8)
                status += LF("；缺失 %d 处图片引用（报告：%@）",
                             report.missingImages.count,
                             (reportURL.path as NSString).abbreviatingWithTildeInPath)
            }
            statusText = status
            Task { await rebuildIndex() }
            return true
        } catch {
            statusText = LF("导入 Markdown 文件夹失败：%@", error.localizedDescription)
            return false
        }
    }

    /// 从「帮助」菜单打开内置帮助工程；首次自动安装到文库根，不改变上次写作工程记录。
    /// 旧版本的帮助工程直接重建为最新示例（不询问），并顺带重建检索索引，方便马上试相关查询。
    func openHelpProject() {
        flushAllNow()
        do {
            let upgrading = HelpProject.needsUpgrade(in: libraryRoot)
            let info = try HelpProject.installIfNeeded(in: libraryRoot)
            refreshWorks()
            openWork(info, announce: false, persistAsLast: false)
            if projects.contains(where: { $0.id == HelpProject.projectID }) {
                openProject(id: HelpProject.projectID)
            }
            selectSidebarTab(.project, refresh: false)
            statusText = upgrading ? L("帮助工程已更新为最新示例") : L("已打开帮助工程")
            Task { [weak self] in
                await self?.rebuildIndex()
            }
        } catch {
            statusText = LF("打开帮助工程失败：%@", error.localizedDescription)
        }
    }

    func openWork(id: String) {
        guard let work = works.first(where: { $0.id == id }) else { return }
        openWork(work)
    }

    /// 打开文库外或任意位置的工程包（`.qwproj` 或含 `work.json` 的文件夹）。
    func openWork(at packageURL: URL) {
        let url = packageURL.standardizedFileURL
        guard let info = try? WorkStore(packageURL: url).readInfo() else {
            statusText = L("打开工程失败：所选位置不是有效的 Quill 工程包（缺少 work.json）")
            return
        }
        openWork(info)
    }

    private func openWork(_ work: WorkInfo, announce: Bool = true, persistAsLast: Bool = true) {
        guard let packageURL = work.packageURL?.standardizedFileURL else { return }
        flushAllNow()
        persistAIConversationsNow()
        resetWorkState()
        do {
            let layout = LibraryLayout(workPackage: packageURL)
            try layout.ensureDirectories()
            let info = try WorkStore(packageURL: packageURL).readInfo()
            self.layout = layout
            self.researchStore = ResearchStore(layout: layout)
            let loadedResearch = (try? researchStore.loadProjects()) ?? []
            self.researchProjects = loadedResearch
            self.notes = (try? researchStore.loadAll()) ?? []
            let initialIssues = researchStore.loadIssues
            let citationLoad = CitationStore(layout: layout).load()
            self.citations = citationLoad.workspace
            let citationIssues = citationLoad.issues
            let researchID = Self.resolveResearchID(preferred: settings.lastResearchProjectID, projects: loadedResearch)
            self.currentResearchID = researchID
            self.researchFolders = researchStore.folders(inProject: researchID)
            self.trashedNotes = researchStore.trashItems()
            self.indexService = try? IndexService(indexURL: layout.indexURL)
            self.indexStats = try? indexService?.stats()
            self.projects = ProjectStore.listProjects(in: layout)
            self.currentWork = info
            loadAIConversations()
            // 工程没有任何写作项目时仍显示工程首页（可从首页新建项目 / 加载示例 / 关闭工程）。
            self.showWelcome = projects.isEmpty
            // 记录当前工程与最近打开路径
            var s = settings
            if persistAsLast { s.lastWorkID = info.id }
            var recent = s.recentWorkPaths.filter { $0 != packageURL.path }
            recent.insert(packageURL.path, at: 0)
            s.recentWorkPaths = Array(recent.prefix(10))
            self.settings = s
            try? settingsStore.save(s)
            if let last = s.lastProjectID, projects.contains(where: { $0.id == last }) {
                openProject(id: last)
            } else if let first = projects.first {
                openProject(id: first.id)
            }
            if !initialIssues.isEmpty { reportStorageIssues(initialIssues) }
            if !citationIssues.isEmpty { reportStorageIssues(citationIssues) }
            if announce && (currentProject != nil || projects.isEmpty) {
                statusText = LF("已打开工程「%@」", info.name)
            }
            scheduleProjectionSync()
        } catch {
            statusText = LF("打开工程失败：%@", error.localizedDescription)
        }
    }

    /// 弹出系统文件选择框打开任意位置的工程包。
    func openWorkFromPanel() {
        let panel = NSOpenPanel()
        panel.title = L("打开工程")
        panel.message = L("选择一个 Quill 工程包（.qwproj）")
        panel.prompt = L("打开")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.canCreateDirectories = false
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                var target = url
                if !WorkStore.isWorkPackage(at: target) {
                    // 若选中的是包含单个工程包的普通文件夹，则进一步查找其中的 .qwproj。
                    let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                    if let pkg = children.first(where: { $0.pathExtension.lowercased() == WorkStore.packageExtension && WorkStore.isWorkPackage(at: $0) }) {
                        target = pkg
                    }
                }
                self?.openWork(at: target)
            }
        }
        if let window = focus.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    /// 在 Finder 中显示当前工程包。
    func revealCurrentWorkInFinder() {
        guard let url = currentWork?.packageURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 从系统「打开方式 / 双击工程包」收到工程包路径。
    func handleOpenWorkURLs(_ urls: [URL]) {
        guard let first = urls.first(where: { WorkStore.isWorkPackage(at: $0) || $0.pathExtension.lowercased() == WorkStore.packageExtension }) else { return }
        if currentWork?.packageURL?.standardizedFileURL != first.standardizedFileURL {
            openWork(at: first)
        }
    }

    /// 重命名当前工程（同步重命名 `.qwproj` 包）。
    func renameCurrentWork(to newName: String) {
        guard let packageURL = currentWork?.packageURL else { return }
        do {
            let updated = try WorkStore(packageURL: packageURL).rename(to: newName)
            refreshWorks()
            currentWork = updated
            var s = settings
            s.lastWorkID = updated.id
            if let newPath = updated.packageURL?.path {
                var recent = s.recentWorkPaths.filter { $0 != packageURL.path && $0 != newPath }
                recent.insert(newPath, at: 0)
                s.recentWorkPaths = Array(recent.prefix(10))
            }
            settings = s
            try? settingsStore.save(s)
            statusText = LF("工程已重命名为「%@」", updated.name)
        } catch {
            statusText = LF("重命名工程失败：%@", error.localizedDescription)
        }
    }

    /// 弹出系统对话框重命名当前工程。
    func promptRenameCurrentWork() {
        guard let work = currentWork else { return }
        let alert = NSAlert()
        alert.messageText = L("重命名工程")
        alert.informativeText = L("输入新的工程名称，工程包文件名（.qwproj）会同步更新。")
        alert.addButton(withTitle: L("保存"))
        alert.addButton(withTitle: L("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = work.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { renameCurrentWork(to: trimmed) }
        }
    }

    /// 重命名当前写作项目（更新 project.json 名称；项目目录名用 id，不受影响）。
    func renameCurrentProject(to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store = projectStore, var info = currentProject,
              !trimmed.isEmpty, trimmed != info.name else { return }
        do {
            info.name = trimmed
            try store.saveInfo(info)
            currentProject = info
            projects = ProjectStore.listProjects(in: layout)
            statusText = LF("已重命名项目为「%@」", trimmed)
        } catch {
            statusText = LF("重命名项目失败：%@", error.localizedDescription)
        }
    }

    /// 弹窗输入新名称重命名当前写作项目（左上角菜单「项目 → 重命名当前项目…」）。
    func promptRenameCurrentProject() {
        guard let project = currentProject else { return }
        let alert = NSAlert()
        alert.messageText = L("重命名项目")
        alert.informativeText = L("输入新的项目名称。")
        alert.addButton(withTitle: L("保存"))
        alert.addButton(withTitle: L("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = project.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            renameCurrentProject(to: field.stringValue)
        }
    }

    /// 确认后把工程包移入文库隐藏回收目录。
    func confirmMoveWorkToTrash(id: String) {
        guard let work = works.first(where: { $0.id == id }), let packageURL = work.packageURL else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = LF("删除工程「%@」？", work.name)
        alert.informativeText = LF("工程包（%@）会整个移到文库隐藏回收目录 .quietwrite/trash/，不再显示在工程列表中。", packageURL.lastPathComponent)
        alert.addButton(withTitle: L("移到回收目录"))
        alert.addButton(withTitle: L("取消"))
        if alert.runModal() == .alertFirstButtonReturn {
            moveWorkToTrash(id: id)
        }
    }

    /// 把指定工程包移入文库隐藏回收目录（只允许文库内的工程）。
    func moveWorkToTrash(id: String) {
        guard let work = works.first(where: { $0.id == id }), let packageURL = work.packageURL else { return }
        let wasCurrent = currentWork?.id == id
        if wasCurrent {
            flushAllNow()
            persistAIConversationsNow()
            resetWorkState()
            let closedLayout = LibraryLayout(workPackage: Self.closedWorkPackageURL(libraryRoot: libraryRoot))
            self.layout = closedLayout
            self.researchStore = ResearchStore(layout: closedLayout)
            self.currentWork = nil
        }
        do {
            _ = try WorkStore(packageURL: packageURL).moveToLibraryTrash(libraryRoot: libraryRoot)
            refreshWorks()
            if wasCurrent {
                showWelcome = true
                var s = settings
                s.lastWorkID = nil
                settings = s
                try? settingsStore.save(s)
            }
            statusText = LF("已将工程「%@」移入文库隐藏回收目录", work.name)
        } catch {
            statusText = LF("删除工程失败：%@", error.localizedDescription)
        }
    }

    // MARK: - Projects
    // MARK: - Projects

    @discardableResult
    func createProject(name: String) -> ProjectInfo? {
        guard currentWork != nil else {
            statusText = L("请先打开或新建一个工程")
            return nil
        }
        flushAllNow()
        do {
            let store = try ProjectStore.create(in: layout, name: name)
            projects = ProjectStore.listProjects(in: layout)
            let info = try store.readInfo()
            openProject(id: info.id)
            return info
        } catch {
            statusText = LF("新建项目失败：%@", error.localizedDescription)
            return nil
        }
    }

    func openProject(id: String) {
        saveEditorNow()
        saveOutlineNow()
        flushNoteDraftIfNeeded()
        let store = ProjectStore(layout: layout, projectID: id)
        do {
            // 先完整读取并校验，成功后再切换状态，避免损坏项目把当前工作区留在半切换状态。
            let info = try store.readInfo()
            let loadedOutline = try store.loadOutline()
            var loadedDocs = store.loadAllDocs(outline: loadedOutline)
            let loadedSupport = store.loadSupport()
            let docIssues = store.loadIssues
            // 旧数据迁移：写作支撑候选 → 原子；正文里的旧式引用 → 原子 + 引用（每个项目只升级一次）。
            var citationWorkspace = citations
            let upgradedSections = CitationMigration.migrateProject(support: loadedSupport,
                                                                    docs: &loadedDocs,
                                                                    sectionIDs: OutlineTree.sectionIDs(in: loadedOutline),
                                                                    projectID: id,
                                                                    workspace: &citationWorkspace)
            if citationWorkspace != citations {
                citations = citationWorkspace
                saveCitations()
                for sid in upgradedSections {
                    if let doc = loadedDocs[sid] { try? store.saveDoc(doc, sectionID: sid) }
                }
            }
            projectStore = store
            currentProject = info
            editor.assetsDir = store.assetsDir
            splitEditor.assetsDir = store.assetsDir
            outline = loadedOutline
            sectionDocs = loadedDocs
            support = loadedSupport
            selectedNodeID = nil
            workspace = .writing
            currentSessionIDs = []
            messages = []
            ambientResults = []
            materialHintCount = 0
            showMaterialsExpanded = false
            noteDraft = nil
            selectedNoteID = nil
            noteDraftDirty = false
            clearNoteSessionState()
            renamingNodeID = nil
            snapshotTakenThisSession = false
            citationPanelCategory = nil
            citationSuspendedCategory = nil
            citationPanelOrigin = nil
            citationPanelQuery = ""
            citationPanelScope = .currentSection
            // 切换写作项目后不保留上一个项目的后退 / 前进记录，避免跨项目串内容。
            clearNavigationHistory()
            var s = settings
            s.lastProjectID = id
            // 记录本工程内项目的最近使用顺序（新→旧），供左上角菜单「项目」列表排序。
            let workKey = currentWork?.id ?? ""
            var recentIDs = s.recentProjectIDs[workKey] ?? []
            recentIDs.removeAll { $0 == id }
            recentIDs.insert(id, at: 0)
            s.recentProjectIDs[workKey] = Array(recentIDs.prefix(12))
            settings = s
            try? settingsStore.save(s)
            refreshProjectTrash()
            if let first = OutlineTree.sectionIDs(in: outline).first {
                openSession(sectionIDs: [first], selected: first)
            } else {
                editor.detach()
            }
            statusText = "已保存"
            reportStorageIssues(docIssues)
            showWelcome = false
            scheduleProjectionSync()
        } catch {
            let issue = store.loadIssues.last?.summary
            let detail = issue ?? error.localizedDescription
            statusText = LF("打开项目失败：%@", detail)
        }
    }

    func reopenCurrentProject() {
        guard let id = currentProject?.id else { return }
        openProject(id: id)
    }

    // MARK: - Writing support

    func saveSupport() {
        guard let store = projectStore else { return }
        do {
            try store.saveSupport(support)
        } catch {
            statusText = LF("保存写作支撑失败：%@", error.localizedDescription)
        }
    }

    func updateSupport(_ transform: (inout WritingSupportFile) -> Void) {
        var next = support
        transform(&next)
        support = next
        saveSupport()
    }

    // MARK: - Outline & Binder

    func node(id: String) -> OutlineNode? {
        OutlineTree.node(in: outline, id: id)
    }

    func parentID(of id: String) -> String? {
        OutlineTree.index(in: outline, of: id)?.parentID
    }

    var outlineRows: [OutlineRow] {
        func walk(_ nodes: [OutlineNode], depth: Int, path: [String]) -> [OutlineRow] {
            var result: [OutlineRow] = []
            for node in nodes {
                let newPath = path + [node.title]
                result.append(OutlineRow(node: node, depth: depth, path: newPath))
                if node.kind == .folder {
                    result.append(contentsOf: walk(node.children, depth: depth + 1, path: newPath))
                }
            }
            return result
        }
        return walk(outline, depth: 0, path: [])
    }

    var selectedFolderIsEmpty: Bool {
        guard let sel = selectedNodeID, let node = node(id: sel), node.kind == .folder else { return false }
        return OutlineTree.sectionIDs(in: node.children).isEmpty
    }

    var currentBreadcrumb: String {
        guard let sel = selectedNodeID, let path = OutlineTree.path(in: outline, to: sel) else { return currentSessionIDs.isEmpty ? "" : L("连续编辑") }
        return path.map { $0.title }.joined(separator: " / ")
    }

    var currentNoteBreadcrumb: String {
        guard let draft = noteDraft else { return "资料" }
        var parts = ["资料", researchProjectName(draft.project)]
        if let folder = noteSessionFolder, !folder.isEmpty { parts.append(folder) }
        else if !draft.folder.isEmpty { parts.append(draft.folder) }
        parts.append(isNoteGroupSession ? LF("%d 条资料", noteSessionIDs.count) : draft.displayTitle)
        return parts.joined(separator: " / ")
    }

    var currentSectionTitle: String {
        guard let sel = selectedNodeID, let node = node(id: sel) else { return "" }
        return node.title
    }

    func wordCount(forSection id: String) -> Int {
        sectionDocs[id]?.wordCount ?? 0
    }

    func totalWordCount() -> Int {
        OutlineTree.sectionIDs(in: outline).reduce(0) { $0 + wordCount(forSection: $1) }
    }

    func beginRenaming(_ id: String) {
        renamingNodeID = id
    }

    func updateNodeTitle(_ id: String, _ title: String) {
        OutlineTree.update(&outline, id: id) { $0.title = title }
        scheduleOutlineSave()
    }

    func finishRenaming() {
        renamingNodeID = nil
        saveOutlineNow()
    }

    private func resolvedParent(inParent hint: String?) -> String? {
        if let hint, let node = node(id: hint) {
            return node.kind == .folder ? hint : OutlineTree.index(in: outline, of: hint)?.parentID
        }
        guard let sel = selectedNodeID, let node = node(id: sel) else { return nil }
        if node.kind == .folder { return sel }
        return OutlineTree.index(in: outline, of: sel)?.parentID
    }

    func addSection(parentID: String? = nil, siblingOf: String? = nil) {
        saveEditorNow()
        let parent: String?
        if let siblingOf, let loc = OutlineTree.index(in: outline, of: siblingOf) {
            parent = loc.parentID
        } else {
            parent = resolvedParent(inParent: parentID)
        }
        let section = OutlineNode(title: L("新小节"), kind: .section)
        let insertIndex: Int?
        if let siblingOf, let loc = OutlineTree.index(in: outline, of: siblingOf) {
            insertIndex = loc.index + 1
        } else {
            insertIndex = nil
        }
        guard OutlineTree.insert(&outline, section, parentID: parent, at: insertIndex) else { return }
        let doc = RichDoc()
        sectionDocs[section.id] = doc
        try? projectStore?.saveDoc(doc, sectionID: section.id)
        try? projectStore?.saveOutline(outline)
        selectSidebarTab(.project)
        renamingNodeID = section.id
        openSession(sectionIDs: [section.id], selected: section.id)
    }

    func addFolder(parentID: String? = nil) {
        saveEditorNow()
        let parent = resolvedParent(inParent: parentID)
        let folder = OutlineNode(title: L("新卷"), kind: .folder)
        guard OutlineTree.insert(&outline, folder, parentID: parent, at: nil) else { return }
        try? projectStore?.saveOutline(outline)
        selectSidebarTab(.project)
        renamingNodeID = folder.id
        selectedNodeID = folder.id
        currentSessionIDs = []
        workspace = .writing
        ambientResults = []
        materialHintCount = 0
        editor.detach()
    }

    func updateSynopsis(_ id: String, _ text: String) {
        OutlineTree.update(&outline, id: id) { $0.synopsis = text }
        scheduleOutlineSave()
    }

    func updateStatus(_ id: String, _ status: SectionStatus) {
        OutlineTree.update(&outline, id: id) { $0.status = status }
        scheduleOutlineSave()
    }

    func updateWordTarget(_ id: String, _ target: Int?) {
        OutlineTree.update(&outline, id: id) { node in
            if let target, target > 0 { node.wordTarget = target } else { node.wordTarget = nil }
        }
        scheduleOutlineSave()
    }

    func saveOutlineNow() {
        outlineSaveTask?.cancel()
        outlineSaveTask = nil
        try? projectStore?.saveOutline(outline)
        scheduleProjectionSync()
    }

    private func scheduleOutlineSave() {
        outlineSaveTask?.cancel()
        outlineSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            self?.saveOutlineNow()
        }
    }

    /// 把小节或整棵卷 / 章移到当前项目的回收站（可恢复），不再直接删除。
    func deleteNode(_ id: String) {
        guard let node = node(id: id) else { return }
        saveEditorNow()
        guard let store = projectStore else { return }
        let removedSectionIDs = Set(OutlineTree.sectionIDs(in: [node]))
        let location = OutlineTree.index(in: outline, of: id)
        let parentTitle = location?.parentID.flatMap { self.node(id: $0)?.title }
        do {
            _ = try? store.makeSnapshot(outline: outline)
            _ = try store.moveToTrash(node: node,
                                      parentID: location?.parentID,
                                      parentTitle: parentTitle,
                                      index: location?.index ?? 0,
                                      docs: sectionDocs)
        } catch {
            statusText = LF("移到回收站失败：%@", error.localizedDescription)
            return
        }
        guard OutlineTree.remove(&outline, id: id) != nil else { return }
        for sid in removedSectionIDs {
            sectionDocs.removeValue(forKey: sid)
        }
        try? store.saveOutline(outline)
        if renamingNodeID == id { renamingNodeID = nil }
        if let splitID = splitSectionID, removedSectionIDs.contains(splitID) {
            if let next = splitCandidateIDs.first {
                splitSectionID = next
                presentSplit(sectionID: next)
            } else {
                isSplitView = false
                splitSectionID = nil
                splitEditor.detach()
            }
        }
        let affected = selectedNodeID == id || !removedSectionIDs.isDisjoint(with: Set(currentSessionIDs))
        if affected {
            if let first = OutlineTree.sectionIDs(in: outline).first {
                openSession(sectionIDs: [first], selected: first)
            } else {
                selectedNodeID = nil
                currentSessionIDs = []
                workspace = .writing
                editor.detach()
            }
        }
        statusText = LF("已将「%@」移到项目回收站", node.title)
        refreshProjectTrash()
    }

    func dropNode(_ draggedID: String, onto targetID: String) {
        guard draggedID != targetID, let dragged = node(id: draggedID), let target = node(id: targetID) else { return }
        if target.kind == .folder {
            if target.id == dragged.id { return }
            var copy = outline
            if OutlineTree.move(&copy, nodeID: draggedID, toParentID: target.id, at: nil) {
                outline = copy
                saveOutlineNow()
            }
        } else if let targetLoc = OutlineTree.index(in: outline, of: targetID) {
            var insertIndex = targetLoc.index
            if let sourceLoc = OutlineTree.index(in: outline, of: draggedID), sourceLoc.parentID == targetLoc.parentID, sourceLoc.index < targetLoc.index {
                insertIndex -= 1
            }
            var copy = outline
            if OutlineTree.move(&copy, nodeID: draggedID, toParentID: targetLoc.parentID, at: insertIndex) {
                outline = copy
                saveOutlineNow()
            }
        }
    }

    func dropToRoot(_ draggedID: String) {
        var copy = outline
        if OutlineTree.move(&copy, nodeID: draggedID, toParentID: nil, at: nil) {
            outline = copy
            saveOutlineNow()
        }
    }

    // MARK: - Editor sessions

    var hasActiveSession: Bool {
        !currentSessionIDs.isEmpty && !selectedFolderIsEmpty
    }

    /// 当前活跃的文本编辑器（资料区与创作区共用同一套编辑与工具栏逻辑）。
    var activeEditor: EditorController {
        isNoteWorkspace ? noteEditor : editor
    }

    /// 当前是否处于可编辑正文的状态（用于菜单项启用/禁用）。
    var canEditWritingDocument: Bool {
        (workspace == .writing && hasActiveSession) || isNoteWorkspace
    }

    /// 是否允许进入专注模式：写作区需已打开项目，资料区需已打开工程。
    var canEnterFocus: Bool {
        !settingsVisible && (isNoteWorkspace ? currentWork != nil : currentProject != nil)
    }

    var citationLabelMap: [String: String] {
        var map: [String: String] = [:]
        for note in notes {
            map[note.id] = CitationResolver.displayLabel(for: note)
        }
        return map
    }

    private     var currentExportName: String {
        if isNoteWorkspace { return isNoteGroupSession ? noteWorkspaceTitle : (noteDraft?.displayTitle ?? "资料") }
        return currentBreadcrumb.components(separatedBy: " / ").last.map {
            $0.isEmpty ? (currentProject?.name ?? L("正文")) : $0
        } ?? (currentProject?.name ?? L("正文"))
    }

    /// 打开查找条；在大纲视图下先切回写作区。
    func showFind() {
        if workspace == .outline {
            switchToWriting()
        }
        activeEditor.showFindBar()
    }

    /// 当前选中节点所属的卷（文件夹）内全部小节；多选时取所选节点的小节并集。
    private var currentVolumeSectionIDs: [String] {
        if selectedBinderNodes.count > 1 {
            var ids: [String] = []
            for id in selectedBinderNodes {
                guard let n = node(id: id) else { continue }
                let sids = n.kind == .section ? [id] : OutlineTree.sectionIDs(in: n.children)
                for sid in sids where !ids.contains(sid) { ids.append(sid) }
            }
            return ids
        }
        guard let sel = selectedNodeID, let n = node(id: sel) else { return currentSessionIDs }
        if n.kind == .folder { return OutlineTree.sectionIDs(in: n.children) }
        if let pid = parentID(of: sel), let parent = node(id: pid), parent.kind == .folder {
            return OutlineTree.sectionIDs(in: parent.children)
        }
        return [sel]
    }

    private var currentVolumeTitle: String {
        guard let sel = selectedNodeID, let n = node(id: sel) else { return L("当前卷") }
        if n.kind == .folder { return n.title }
        if let pid = parentID(of: sel), let parent = node(id: pid), parent.kind == .folder { return parent.title }
        return n.title
    }

    private func mergedDoc(forSectionIDs ids: [String]) -> MergedDoc {
        let pairs = ids.map { sid -> (String, RichDoc) in
            if let doc = sectionDocs[sid] { return (sid, doc) }
            let loaded = projectStore?.loadDoc(sectionID: sid) ?? RichDoc()
            sectionDocs[sid] = loaded
            return (sid, loaded)
        }
        return Scrivenings.merge(pairs)
    }

    /// 导出多小节时为每个小节插入以标题命名的一级章节标题（正文已有同名 H1 时不重复）。
    private func exportDoc(forSectionIDs ids: [String]) -> MergedDoc {
        let merged = mergedDoc(forSectionIDs: ids)
        guard ids.count > 1 else { return merged }
        let grouped = Dictionary(grouping: merged.paragraphs, by: { $0.sectionID })
        var paragraphs: [MergedParagraph] = []
        for sid in ids {
            guard let content = grouped[sid] else { continue }
            if let title = node(id: sid)?.title.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                let first = content.first?.paragraph
                let alreadyTitled = first?.style == .h1
                    && first?.text.trimmingCharacters(in: .whitespacesAndNewlines) == title
                if !alreadyTitled {
                    paragraphs.append(MergedParagraph(sectionID: sid,
                                                      paragraph: Paragraph(style: .h1, runs: [TextRun(text: title)])))
                }
            }
            paragraphs.append(contentsOf: content)
        }
        return MergedDoc(paragraphs: paragraphs.isEmpty ? merged.paragraphs : paragraphs)
    }

    func exportCurrentDocument() {
        flushAllNow()
        guard canEditWritingDocument, let merged = activeEditor.currentMerged() else { return }
        var scopes: [ExportScopeOption] = [
            ExportScopeOption(title: L("当前文档"), defaultName: currentExportName, document: merged)
        ]
        if !isNoteWorkspace {
            let volumeIDs = currentVolumeSectionIDs
            let allIDs = OutlineTree.sectionIDs(in: outline)
            if volumeIDs.count > 1, volumeIDs != allIDs {
                let volumeName = currentVolumeTitle
                scopes.append(ExportScopeOption(title: LF("当前卷（%@，%d 节）", volumeName, volumeIDs.count),
                                                defaultName: volumeName,
                                                document: exportDoc(forSectionIDs: volumeIDs)))
            }
            if allIDs.count > 1 {
                let projectName = currentProject?.name ?? L("整个项目")
                scopes.append(ExportScopeOption(title: LF("整个项目（%@，%d 节）", projectName, allIDs.count),
                                                defaultName: projectName,
                                                document: exportDoc(forSectionIDs: allIDs)))
            }
        }
        ExportController.presentExportSheet(scopes: scopes,
                                             title: nil,
                                             citationLabels: citationLabelMap,
                                             assetsDir: activeEditor.assetsDir,
                                             settings: settings,
                                             theme: theme,
                                             from: focus.window) { [weak self] url in
            Task { @MainActor in self?.handleExportedFile(url: url) }
        }
    }

    private func handleExportedFile(url: URL) {
        var s = settings
        s.lastExportDirectory = url.deletingLastPathComponent().path
        settings = s
        try? settingsStore.save(s)
        setStatus(LF("已导出到 %@", url.path))
        let alert = NSAlert()
        alert.messageText = L("导出成功")
        alert.informativeText = LF("已导出到：%@", url.path)
        alert.addButton(withTitle: L("在 Finder 中显示"))
        alert.addButton(withTitle: L("完成"))
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func printCurrentDocument() {
        flushAllNow()
        guard canEditWritingDocument, let merged = activeEditor.currentMerged() else { return }
        ExportController.printDocument(document: merged,
                                       citationLabels: citationLabelMap,
                                       settings: settings,
                                       theme: theme,
                                       assetsDir: activeEditor.assetsDir,
                                       from: focus.window)
    }

    func selectNode(_ id: String) {
        guard let node = node(id: id) else { return }
        selectedBinderNodes = [id]
        volumeLabelsBySection = [:]
        if node.kind == .section {
            selectSection(id)
        } else {
            let ids = OutlineTree.sectionIDs(in: node.children)
            let labels = sectionLabels(for: ids)
            volumeLabelsBySection = labels
            openSession(sectionIDs: ids, selected: id, volumeLabels: labels)
        }
    }

    /// 同时选中多个卷 / 小节并在右侧连续显示，卷与卷之间以标示线分隔。
    func selectNodes(_ ids: [String]) {
        let unique = ids.filter { node(id: $0) != nil }
        guard !unique.isEmpty else { return }
        selectedBinderNodes = unique
        var sections: [String] = []
        for id in unique {
            guard let node = node(id: id) else { continue }
            let sids = node.kind == .section ? [id] : OutlineTree.sectionIDs(in: node.children)
            for sid in sids where !sections.contains(sid) {
                sections.append(sid)
            }
        }
        let labels = sectionLabels(for: sections)
        volumeLabelsBySection = labels
        openSession(sectionIDs: sections, selected: unique.first, volumeLabels: labels)
    }

    /// 合并显示时为每篇文档准备分隔线题名（文档标题）；只有一篇时不画分隔线。
    private func sectionLabels(for sectionIDs: [String]) -> [String: String] {
        guard sectionIDs.count > 1 else { return [:] }
        var labels: [String: String] = [:]
        for sid in sectionIDs {
            if let title = node(id: sid)?.title, !title.isEmpty { labels[sid] = title }
        }
        return labels
    }

    func selectSection(_ id: String) {
        recordNavigation(to: .section(id))
        flushNoteDraftIfNeeded()
        selectedBinderNodes = [id]
        volumeLabelsBySection = [:]
        openSession(sectionIDs: [id], selected: id)
        DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
    }

    func openSession(sectionIDs: [String], selected: String?, volumeLabels: [String: String] = [:], saveChanges: Bool = true) {
        if saveChanges { saveEditorNow() }
        flushNoteDraftIfNeeded()
        relatedReturnContext = nil
        relatedActiveHitID = nil
        relatedTask?.cancel()
        citationPanelCategory = nil
        noteEditor.detach()
        clearNoteSessionState()
        selectedNodeID = selected
        workspace = .writing
        currentSessionIDs = sectionIDs
        ambientResults = []
        materialHintCount = 0
        showMaterialsExpanded = false
        ambientTask?.cancel()
        guard !sectionIDs.isEmpty, let store = projectStore else {
            editor.detach()
            return
        }
        var pairs: [(String, RichDoc)] = []
        for sid in sectionIDs {
            let doc = sectionDocs[sid] ?? store.loadDoc(sectionID: sid)
            sectionDocs[sid] = doc
            pairs.append((sid, doc))
        }
        let effectiveLabels = volumeLabels.isEmpty && sectionIDs.count > 1
            ? sectionLabels(for: sectionIDs)
            : volumeLabels
        volumeLabelsBySection = effectiveLabels
        let merged = Scrivenings.merge(pairs)
        editor.present(merged: merged, sectionIDs: sectionIDs, settings: settings, theme: theme, volumeLabels: effectiveLabels)
        reconcileSplitWithPrimary()
        DispatchQueue.main.async { [weak self] in
            self?.editor.makeFirstResponder()
        }
    }

    private func editorProduced(_ merged: MergedDoc) {
        guard !currentSessionIDs.isEmpty else { return }
        let split = Scrivenings.split(merged, sectionIDs: currentSessionIDs)
        for (sid, doc) in split {
            sectionDocs[sid] = doc
        }
        editor.applyCitationNumbers(CitationProjection.numbering(in: merged))
        statusText = L("正在保存…")
        scheduleSave()
    }

    private func splitEditorProduced(_ merged: MergedDoc) {
        guard isSplitView, let sid = splitSectionID else { return }
        if let doc = Scrivenings.split(merged, sectionIDs: [sid])[sid] {
            sectionDocs[sid] = doc
        }
        statusText = L("正在保存…")
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
            self?.saveEditorNow()
        }
    }

    func saveEditorNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let store = projectStore, !currentSessionIDs.isEmpty else {
            statusText = "已保存"
            return
        }
        var docs: [String: RichDoc] = [:]
        if let merged = editor.currentMerged() {
            docs = Scrivenings.split(merged, sectionIDs: currentSessionIDs)
        } else {
            for sid in currentSessionIDs {
                docs[sid] = sectionDocs[sid] ?? store.loadDoc(sectionID: sid)
            }
        }
        // 分屏窗格的小节不在主会话里，单独从分屏编辑器取正文保存。
        if isSplitView, let sid = splitSectionID, !currentSessionIDs.contains(sid) {
            if let merged = splitEditor.currentMerged(),
               let doc = Scrivenings.split(merged, sectionIDs: [sid])[sid] {
                docs[sid] = doc
            } else {
                docs[sid] = sectionDocs[sid] ?? store.loadDoc(sectionID: sid)
            }
        }
        var snapshotError: String?
        do {
            // 首次写入磁盘前先拍快照：快照记录的是这次编辑之前的状态。
            if !snapshotTakenThisSession {
                snapshotTakenThisSession = true
                do {
                    _ = try store.makeSnapshot(outline: outline)
                } catch {
                    snapshotError = error.localizedDescription
                }
            }
            for (sid, doc) in docs {
                sectionDocs[sid] = doc
                try store.saveDoc(doc, sectionID: sid)
            }
            scheduleProjectionSync()
            if let snapshotError {
                statusText = LF("已保存（快照失败：%@）", snapshotError)
            } else {
                statusText = "已保存"
            }
        } catch {
            statusText = LF("保存失败：%@", error.localizedDescription)
        }
    }

    func flushAllNow() {
        saveEditorNow()
        saveOutlineNow()
        saveNoteEditorNow()
        flushCitationRulesIfNeeded()
    }

    // MARK: - Workspace navigation

    func switchMainMode(_ mode: MainMode) {
        switch mode {
        case .writing:
            if workspace == .writing && !currentSessionIDs.isEmpty && !selectedFolderIsEmpty { return }
            flushNoteDraftIfNeeded()
            noteEditor.detach()
            if let sel = selectedNodeID, let node = node(id: sel) {
                let ids = node.kind == .section ? [sel] : OutlineTree.sectionIDs(in: node.children)
                let labels = sectionLabels(for: ids)
                volumeLabelsBySection = labels
                openSession(sectionIDs: ids, selected: sel, volumeLabels: labels)
            } else if let first = OutlineTree.sectionIDs(in: outline).first {
                openSession(sectionIDs: [first], selected: first)
            } else {
                workspace = .writing
                currentSessionIDs = []
                editor.detach()
            }
            DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
        case .outline:
            if workspace == .outline { return }
            saveEditorNow()
            flushNoteDraftIfNeeded()
            workspace = .outline
            editor.detach()
            noteEditor.detach()
        }
    }

    func switchToWriting() {
        switchMainMode(.writing)
    }

    func returnToWriting() {
        flushNoteDraftIfNeeded()
        noteEditor.detach()
        if let sel = selectedNodeID, let node = node(id: sel) {
            let ids = node.kind == .section ? [sel] : OutlineTree.sectionIDs(in: node.children)
            if ids.isEmpty {
                workspace = .writing
                currentSessionIDs = []
                editor.detach()
                return
            }
            let labels = sectionLabels(for: ids)
            volumeLabelsBySection = labels
            openSession(sectionIDs: ids, selected: sel, volumeLabels: labels)
        } else if let first = OutlineTree.sectionIDs(in: outline).first {
            openSession(sectionIDs: [first], selected: first)
        } else {
            workspace = .writing
            currentSessionIDs = []
            editor.detach()
        }
        DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
    }

    func jumpToHeading(_ item: HeadingItem) {
        if workspace == .outline {
            switchToWriting()
        }
        activeEditor.requestJump(toUTF16: item.utf16Location)
    }

    // MARK: - 正文标题栏、相邻切换、导航历史与分屏

    /// 清空正文标题栏的后退 / 前进历史；切换工程或写作项目时调用。
    private func clearNavigationHistory() {
        backStack.removeAll()
        forwardStack.removeAll()
        isHistoryNavigating = false
    }

    private var currentDocumentLocation: DocumentLocation? {
        if isNoteWorkspace {
            if isNoteGroupSession { return nil }
            if let id = noteDraft?.id ?? selectedNoteID { return .note(id) }
            return nil
        }
        guard workspace == .writing,
              let id = selectedNodeID,
              currentSessionIDs == [id],
              let node = node(id: id),
              node.kind == .section else { return nil }
        return .section(id)
    }

    private func recordNavigation(to target: DocumentLocation) {
        guard !isHistoryNavigating else { return }
        guard let current = currentDocumentLocation, current != target else { return }
        backStack.append(current)
        if backStack.count > 60 { backStack.removeFirst(backStack.count - 60) }
        forwardStack.removeAll()
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func goBack() {
        guard let target = backStack.popLast() else { return }
        if let current = currentDocumentLocation { forwardStack.append(current) }
        navigateHistory(to: target)
    }

    func goForward() {
        guard let target = forwardStack.popLast() else { return }
        if let current = currentDocumentLocation { backStack.append(current) }
        navigateHistory(to: target)
    }

    private func navigateHistory(to target: DocumentLocation) {
        isHistoryNavigating = true
        defer { isHistoryNavigating = false }
        switch target {
        case .section(let id):
            guard node(id: id) != nil else { return }
            selectSection(id)
        case .note(let id):
            openNote(id: id)
        }
    }

    func documentTitle(in pane: DocumentPane) -> String {
        switch pane {
        case .split:
            guard let id = splitSectionID, let node = node(id: id) else { return "" }
            return node.title
        case .primary:
            if isNoteWorkspace { return noteWorkspaceTitle }
            if let id = selectedNodeID, let node = node(id: id) { return node.title }
            return currentSessionIDs.isEmpty ? "" : L("连续编辑")
        }
    }

    func documentKey(in pane: DocumentPane) -> String {
        switch pane {
        case .split:
            return "split-\(splitSectionID ?? "")"
        case .primary:
            if isNoteWorkspace {
                if isNoteGroupSession { return "note-group-\(noteSessionIDs.joined(separator: ","))" }
                return "note-\(noteDraft?.id ?? selectedNoteID ?? "")"
            }
            return "writing-\(selectedNodeID ?? "")-\(currentSessionIDs.joined(separator: ","))"
        }
    }

    func canRenameDocument(in pane: DocumentPane) -> Bool {
        switch pane {
        case .split:
            guard let id = splitSectionID, let node = node(id: id) else { return false }
            return node.kind == .section
        case .primary:
            if isNoteWorkspace { return noteDraft != nil && !isNoteGroupSession }
            guard let id = selectedNodeID, currentSessionIDs == [id], let node = node(id: id) else { return false }
            return node.kind == .section
        }
    }

    func renameDocument(in pane: DocumentPane, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch pane {
        case .split:
            guard let id = splitSectionID, node(id: id) != nil else { return }
            OutlineTree.update(&outline, id: id) { $0.title = trimmed }
            saveOutlineNow()
            statusText = LF("已重命名为「%@」", trimmed)
        case .primary:
            if isNoteWorkspace {
                if let id = noteDraft?.id ?? selectedNoteID { renameNote(id: id, title: trimmed) }
            } else if let id = selectedNodeID, currentSessionIDs == [id], node(id: id)?.kind == .section {
                OutlineTree.update(&outline, id: id) { $0.title = trimmed }
                saveOutlineNow()
                statusText = LF("已重命名为「%@」", trimmed)
            }
        }
    }

    private func sectionID(after id: String, offset: Int) -> String? {
        let ids = OutlineTree.sectionIDs(in: outline)
        guard let idx = ids.firstIndex(of: id) else { return nil }
        let target = idx + offset
        guard ids.indices.contains(target) else { return nil }
        return ids[target]
    }

    /// 分屏窗格可用的小节：按 Binder 顺序排除主窗格正在显示的小节。
    private var splitCandidateIDs: [String] {
        OutlineTree.sectionIDs(in: outline).filter { !currentSessionIDs.contains($0) }
    }

    func canStepDocument(in pane: DocumentPane, offset: Int) -> Bool {
        switch pane {
        case .split:
            guard isSplitView, let id = splitSectionID else { return false }
            let ids = splitCandidateIDs
            guard let idx = ids.firstIndex(of: id) else { return false }
            return ids.indices.contains(idx + offset)
        case .primary:
            if isNoteWorkspace {
                if isNoteGroupSession { return false }
                guard let id = noteDraft?.id ?? selectedNoteID else { return false }
                let ids = notes.filter { $0.project == currentResearchID }.map(\.id)
                guard let idx = ids.firstIndex(of: id) else { return false }
                return ids.indices.contains(idx + offset)
            }
            guard let id = selectedNodeID, currentSessionIDs == [id] else { return false }
            return sectionID(after: id, offset: offset) != nil
        }
    }

    func stepDocument(in pane: DocumentPane, offset: Int) {
        switch pane {
        case .split:
            guard isSplitView, let id = splitSectionID else { return }
            let ids = splitCandidateIDs
            guard let idx = ids.firstIndex(of: id), ids.indices.contains(idx + offset) else { return }
            selectSplitSection(ids[idx + offset])
        case .primary:
            if isNoteWorkspace {
                if isNoteGroupSession { return }
                guard let id = noteDraft?.id ?? selectedNoteID else { return }
                let ids = notes.filter { $0.project == currentResearchID }.map(\.id)
                guard let idx = ids.firstIndex(of: id), ids.indices.contains(idx + offset) else { return }
                openNote(id: ids[idx + offset])
                return
            }
            guard let id = selectedNodeID, currentSessionIDs == [id],
                  let target = sectionID(after: id, offset: offset) else { return }
            selectSection(target)
        }
    }

    var canOpenSplitView: Bool {
        workspace == .writing && !isNoteWorkspace && !splitCandidateIDs.isEmpty
    }

    func toggleSplitView() {
        if isSplitView { closeSplitView() } else { openSplitView() }
    }

    func openSplitView() {
        guard workspace == .writing, !isNoteWorkspace else { return }
        let candidates = splitCandidateIDs
        guard !candidates.isEmpty else {
            statusText = L("至少需要两个小节才能分屏")
            return
        }
        let allIDs = OutlineTree.sectionIDs(in: outline)
        let anchor = selectedNodeID ?? currentSessionIDs.first ?? ""
        var target = candidates.first ?? ""
        if let idx = allIDs.firstIndex(of: anchor),
           let nextID = allIDs.dropFirst(idx + 1).first(where: { candidates.contains($0) }) {
            target = nextID
        }
        isSplitView = true
        splitSectionID = target
        presentSplit(sectionID: target)
        DispatchQueue.main.async { [weak self] in self?.splitEditor.makeFirstResponder() }
    }

    func closeSplitView() {
        saveEditorNow()
        isSplitView = false
        splitSectionID = nil
        splitEditor.detach()
        DispatchQueue.main.async { [weak self] in self?.editor.makeFirstResponder() }
    }

    func selectSplitSection(_ id: String) {
        guard isSplitView, id != splitSectionID,
              !currentSessionIDs.contains(id), node(id: id)?.kind == .section else { return }
        saveEditorNow()
        splitSectionID = id
        presentSplit(sectionID: id)
        DispatchQueue.main.async { [weak self] in self?.splitEditor.makeFirstResponder() }
    }

    private func presentSplit(sectionID id: String) {
        guard let store = projectStore, let node = node(id: id), node.kind == .section else { return }
        let doc = sectionDocs[id] ?? store.loadDoc(sectionID: id)
        sectionDocs[id] = doc
        splitEditor.assetsDir = editor.assetsDir
        splitEditor.present(merged: Scrivenings.merge([(id, doc)]), sectionIDs: [id], settings: settings, theme: theme)
    }

    /// 分屏视图重新出现（例如从大纲 / 资料区切回写作区）时，把分屏小节内容重新交给编辑器。
    func reloadSplitEditorIfNeeded() {
        guard isSplitView, workspace == .writing, let id = splitSectionID else { return }
        presentSplit(sectionID: id)
    }

    /// 主窗格切换到别的小节后，保证分屏窗格不会与主会话显示同一篇（避免两边互相覆盖保存）。
    private func reconcileSplitWithPrimary() {
        guard isSplitView else { return }
        if let id = splitSectionID, node(id: id) != nil, !currentSessionIDs.contains(id) { return }
        let candidates = splitCandidateIDs
        guard let next = candidates.first else {
            closeSplitView()
            return
        }
        splitSectionID = next
        presentSplit(sectionID: next)
    }

    // MARK: - 资料区（唯一资料库、文件夹与三类资料）

    private static func resolveResearchID(preferred: String?, projects: [ResearchProjectInfo]) -> String {
        if let preferred, projects.contains(where: { $0.id == preferred }) { return preferred }
        return projects.first?.id ?? ""
    }

    var currentResearch: ResearchProjectInfo? {
        researchProjects.first(where: { $0.id == currentResearchID }) ?? researchProjects.first
    }

    var currentResearchName: String {
        currentResearch?.name ?? "我的资料"
    }

    func researchProjectName(_ id: String) -> String {
        researchProjects.first(where: { $0.id == id })?.name ?? currentResearchName
    }

    /// 切换资料栏排序字段/方向：轻量写回设置，不触发编辑器重排（仅影响显示顺序）。
    func setResearchSort(field: ResearchSortField, ascending: Bool) {
        guard settings.researchSortField != field || settings.researchSortAscending != ascending else { return }
        var s = settings
        s.researchSortField = field
        s.researchSortAscending = ascending
        settings = s
        try? settingsStore.save(s)
    }

    private func persistResearchSelection() {
        var s = settings
        s.lastResearchProjectID = currentResearchID
        settings = s
        try? settingsStore.save(s)
    }

    private func reloadResearchFolders() {
        researchFolders = researchStore.folders(inProject: currentResearchID)
        if !currentResearchFolder.isEmpty, !researchFolders.contains(currentResearchFolder) {
            currentResearchFolder = ""
        }
    }

    func refreshNotesFromDisk() {
        guard currentWork != nil else { return }
        if let loadedProjects = try? researchStore.loadProjects() {
            researchProjects = loadedProjects
            if !researchProjects.contains(where: { $0.id == currentResearchID }) {
                currentResearchID = Self.resolveResearchID(preferred: currentResearchID, projects: researchProjects)
                persistResearchSelection()
            }
        }
        reloadResearchFolders()
        guard let loaded = try? researchStore.loadAll() else { return }
        if !noteDraftDirty {
            notes = loaded
            if case .note(let id) = workspace, let refreshed = loaded.first(where: { $0.id == id }) {
                noteDraft = refreshed
            }
        }
        reportStorageIssues(researchStore.loadIssues)
        refreshIndexStats()
        scheduleProjectionSync()
    }

    /// 重命名唯一的资料库。
    func renameResearchLibrary(name: String) {
        do {
            try researchStore.renameProject(id: currentResearchID, name: name)
            researchProjects = try researchStore.loadProjects()
        } catch {
            statusText = LF("重命名失败：%@", error.localizedDescription)
        }
    }

    func selectResearchFolder(_ folder: String) {
        currentResearchFolder = folder
    }

    /// 点击资料文件夹：把该文件夹（含子文件夹）内的全部资料连成一篇显示。
    func openResearchFolder(_ folder: String) {
        let prefix = folder + "/"
        let inFolder = notes.filter {
            $0.project == currentResearchID && ($0.folder == folder || $0.folder.hasPrefix(prefix))
        }
        let sorted = ResearchSorting.sortedNotes(inFolder,
                                                 field: settings.researchSortField,
                                                 ascending: settings.researchSortAscending)
        let name = folder.split(separator: "/").last.map(String.init) ?? folder
        guard !sorted.isEmpty else {
            currentResearchFolder = folder
            researchSelectedNoteIDs = []
            statusText = L("这个文件夹里还没有资料")
            return
        }
        presentResearchSession(ids: sorted.map(\.id), title: name, folder: folder)
    }

    /// 资料栏 ⌘/⇧ 多选：切换一条资料是否在合并显示中。
    func toggleResearchNoteSelection(_ id: String) {
        var ids = researchSelectedNoteIDs
        if ids.isEmpty, isNoteWorkspace, !isNoteGroupSession, let current = noteDraft?.id {
            ids = [current]
        }
        if let idx = ids.firstIndex(of: id) {
            ids.remove(at: idx)
        } else {
            ids.append(id)
        }
        if ids.isEmpty {
            researchSelectedNoteIDs = []
            return
        }
        selectResearchNotes(ids)
    }

    /// 多选若干资料：按当前排序连成一篇显示；只剩一条时退回单条资料。
    func selectResearchNotes(_ ids: [String]) {
        let unique = ids.filter { candidate in notes.contains { $0.id == candidate } }
        guard !unique.isEmpty else { return }
        if unique.count == 1 {
            researchSelectedNoteIDs = []
            openNote(id: unique[0])
            return
        }
        let selectedNotes = notes.filter { unique.contains($0.id) }
        let sorted = ResearchSorting.sortedNotes(selectedNotes,
                                                 field: settings.researchSortField,
                                                 ascending: settings.researchSortAscending)
        presentResearchSession(ids: sorted.map(\.id), title: nil, folder: nil)
    }

    /// 资料合并显示时分隔线上的题名：若资料正文开头已带同名标题，就不再重复标注，只画轻线。
    private func separatorTitle(for note: Note, doc: RichDoc) -> String {
        let title = note.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = doc.paragraphs.first(where: {
            $0.image == nil && $0.table == nil && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return title }
        if first.style.isHeading,
           first.text.trimmingCharacters(in: .whitespacesAndNewlines) == title {
            return ""
        }
        return title
    }

    /// 把一组资料按顺序合并呈现在资料编辑器中，每条资料之间以轻分隔线标注标题。
    func presentResearchSession(ids: [String], title: String?, folder: String?) {
        guard !ids.isEmpty else { return }
        if isNoteWorkspace, noteSessionIDs == ids, noteSessionTitle == title, noteSessionFolder == folder {
            return
        }
        saveEditorNow()
        flushNoteDraftIfNeeded()
        relatedReturnContext = nil
        relatedActiveHitID = nil
        relatedTask?.cancel()
        citationPanelCategory = nil

        var resolved: [Note] = []
        var docs: [String: RichDoc] = [:]
        var pairs: [(String, RichDoc)] = []
        var labels: [String: String] = [:]
        for id in ids {
            guard var note = notes.first(where: { $0.id == id }) ?? researchStore.load(id: id) else { continue }
            let existing = note.doc ?? researchStore.loadRichDoc(id: note.id, project: note.project, folder: note.folder)
            let doc = existing ?? RichDoc.fromPlainText(note.bodyText)
            note.doc = doc
            resolved.append(note)
            docs[id] = doc
            pairs.append((id, doc))
            labels[id] = separatorTitle(for: note, doc: doc)
        }
        guard let primary = resolved.first else { return }
        if let idx = notes.firstIndex(where: { $0.id == primary.id }) { notes[idx].doc = primary.doc }
        for note in resolved.dropFirst() {
            if let idx = notes.firstIndex(where: { $0.id == note.id }) { notes[idx].doc = note.doc }
        }
        if !primary.project.isEmpty, researchProjects.contains(where: { $0.id == primary.project }),
           currentResearchID != primary.project {
            currentResearchID = primary.project
            reloadResearchFolders()
            persistResearchSelection()
        }
        if let folder {
            currentResearchFolder = folder
        } else {
            currentResearchFolder = primary.folder
        }
        selectSidebarTab(.research, refresh: false)
        workspace = .note(primary.id)
        selectedNoteID = primary.id
        noteDraft = primary
        noteDraftDirty = false
        noteSessionIDs = resolved.map(\.id)
        noteSessionTitle = title
        noteSessionFolder = folder
        noteSessionDocs = docs
        noteSessionBaseline = docs
        researchSelectedNoteIDs = folder == nil ? resolved.map(\.id) : []
        noteSaveTask?.cancel()

        let projectID = researchProjects.contains(where: { $0.id == primary.project }) ? primary.project : currentResearchID
        let assets = layout.researchAssetsDir(projectID)
        try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        noteEditor.assetsDir = assets
        noteEditor.present(merged: Scrivenings.merge(pairs),
                           sectionIDs: noteSessionIDs,
                           settings: settings,
                           theme: theme,
                           volumeLabels: labels.count > 1 ? labels : [:])
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isNoteWorkspace, let current = self.noteEditor.currentMerged() else { return }
            let numbering = CitationProjection.numbering(in: current)
            if !numbering.isEmpty { self.noteEditor.applyCitationNumbers(numbering) }
        }
        DispatchQueue.main.async { [weak self] in self?.noteEditor.makeFirstResponder() }
    }

    /// 从磁盘重新载入当前资料会话（批量整理 / 撤销后刷新编辑器）。
    func reloadCurrentNoteSessionFromDisk() {
        guard isNoteWorkspace else { return }
        if isNoteGroupSession {
            let ids = noteSessionIDs
            let title = noteSessionTitle
            let folder = noteSessionFolder
            noteSessionIDs = []
            presentResearchSession(ids: ids, title: title, folder: folder)
            return
        }
        guard let id = noteDraft?.id ?? noteSessionIDs.first,
              let refreshed = notes.first(where: { $0.id == id }) ?? researchStore.load(id: id),
              let doc = refreshed.doc ?? researchStore.loadRichDoc(id: id,
                                                                   project: refreshed.project,
                                                                   folder: refreshed.folder) else { return }
        noteDraft = refreshed
        noteDraftDirty = false
        noteSessionIDs = [id]
        noteSessionTitle = nil
        noteSessionFolder = nil
        noteSessionDocs = [id: doc]
        noteSessionBaseline = [id: doc]
        noteEditor.present(merged: Scrivenings.merge([(id, doc)]),
                           sectionIDs: [id], settings: settings, theme: theme)
    }

    /// 新建资料（读书笔记 / 日常笔记 / 收录）；默认放进当前选中的文件夹。
    func newNote(kind: NoteKind = .reading, presetExcerpt: String = "", inFolder: String? = nil) {
        guard currentWork != nil else {
            statusText = L("请先打开或新建一个工程")
            return
        }
        saveEditorNow()
        flushNoteDraftIfNeeded()
        if currentResearchID.isEmpty || !researchProjects.contains(where: { $0.id == currentResearchID }) {
            currentResearchID = Self.resolveResearchID(preferred: currentResearchID, projects: researchProjects)
        }
        guard !currentResearchID.isEmpty else { return }
        let folder = inFolder ?? (currentResearchFolder.isEmpty ? kind.displayName : currentResearchFolder)
        let doc = presetExcerpt.isEmpty ? RichDoc() : RichDoc.fromPlainText(presetExcerpt)
        let note = Note(project: currentResearchID, folder: folder, doc: doc)
        do {
            _ = try researchStore.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
            let saved = try researchStore.save(note)
            notes.insert(saved, at: 0)
        } catch {
            statusText = LF("新建资料失败：%@", error.localizedDescription)
            return
        }
        selectSidebarTab(.research, refresh: false)
        openNote(id: note.id)
    }

    func newClipFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            statusText = L("剪贴板里没有可收录的文本")
            return
        }
        newNote(kind: .clip, presetExcerpt: text)
    }

    // MARK: - 资料项目内的文件夹

    @discardableResult
    func createResearchFolder(parentFolder: String? = nil, name: String) -> String? {
        guard !currentResearchID.isEmpty else { return nil }
        let parent = parentFolder ?? currentResearchFolder
        do {
            let path = try researchStore.createFolder(projectID: currentResearchID, parentFolder: parent, name: name)
            reloadResearchFolders()
            currentResearchFolder = path
            return path
        } catch {
            statusText = LF("新建文件夹失败：%@", error.localizedDescription)
            return nil
        }
    }

    func renameResearchFolder(path: String, newName: String) {
        flushNoteDraftIfNeeded()
        do {
            let newPath = try researchStore.renameFolder(projectID: currentResearchID, path: path, newName: newName)
            let loaded = try researchStore.loadAll()
            notes = loaded
            reloadResearchFolders()
            if currentResearchFolder == path {
                currentResearchFolder = newPath
            }
            if let openID = selectedNoteID, let refreshed = loaded.first(where: { $0.id == openID }) {
                noteDraft = refreshed
                noteDraftDirty = false
            }
        } catch {
            statusText = LF("重命名文件夹失败：%@", error.localizedDescription)
        }
    }

    func deleteResearchFolder(path: String) {
        guard !path.isEmpty, !currentResearchID.isEmpty else { return }
        flushNoteDraftIfNeeded()
        let prefix = path + "/"
        let removedNoteIDs = notes.filter { $0.project == currentResearchID && ($0.folder == path || $0.folder.hasPrefix(prefix)) }.map { $0.id }
        // 文件夹的标题使用最后一级名称，恢复到原项目路径。
        let folderName = path.split(separator: "/").last.map(String.init) ?? path
        do {
            try researchStore.moveFolderToTrash(projectID: currentResearchID, path: path, title: folderName)
            for id in removedNoteIDs {
                try? indexService?.deleteNote(id: id)
            }
            notes.removeAll { removedNoteIDs.contains($0.id) }
            reloadResearchFolders()
            refreshTrash()
            if currentResearchFolder == path || currentResearchFolder.hasPrefix(prefix) {
                currentResearchFolder = ""
            }
            if let openID = selectedNoteID, removedNoteIDs.contains(openID) {
                noteDraft = nil
                selectedNoteID = nil
                noteDraftDirty = false
                clearNoteSessionState()
                returnToWriting()
            }
            refreshIndexStats()
            statusText = LF("已将文件夹「%@」移到资料回收站", path)
        } catch {
            statusText = LF("删除文件夹失败：%@", error.localizedDescription)
        }
    }

    func openNote(id: String, related: Bool = false) {
        if workspace == .note(id), !isNoteGroupSession, noteSessionTitle == nil, noteSessionFolder == nil { return }
        if !related {
            relatedReturnContext = nil
            relatedActiveHitID = nil
        }
        citationPanelCategory = nil
        recordNavigation(to: .note(id))
        saveEditorNow()
        flushNoteDraftIfNeeded()
        researchSelectedNoteIDs = []
        guard var note = notes.first(where: { $0.id == id }) ?? researchStore.load(id: id) else {
            statusText = L("找不到这条资料")
            return
        }
        researchStore.resetLoadIssues()
        let existingDoc = note.doc ?? researchStore.loadRichDoc(id: note.id, project: note.project, folder: note.folder)
        let docLoadIssues = researchStore.loadIssues
        // 富文本损坏时只按旧文本兜底显示并提示备份位置，不自动把损坏文件覆盖成迁移结果。
        let needsDocMigration = existingDoc == nil && docLoadIssues.isEmpty
        let doc = existingDoc ?? RichDoc.fromPlainText(note.bodyText)
        note.doc = doc
        if !note.project.isEmpty, researchProjects.contains(where: { $0.id == note.project }), currentResearchID != note.project {
            currentResearchID = note.project
            reloadResearchFolders()
            persistResearchSelection()
        }
        currentResearchFolder = note.folder
        selectSidebarTab(.research, refresh: false)
        workspace = .note(id)
        selectedNoteID = id
        noteDraft = note
        noteDraftDirty = needsDocMigration
        noteSessionIDs = [id]
        noteSessionTitle = nil
        noteSessionFolder = nil
        noteSessionDocs = [id: doc]
        noteSessionBaseline = [id: doc]
        noteSaveTask?.cancel()

        let projectID = researchProjects.contains(where: { $0.id == note.project }) ? note.project : currentResearchID
        let assets = layout.researchAssetsDir(projectID)
        try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        noteEditor.assetsDir = assets
        noteEditor.present(merged: Scrivenings.merge([(note.id, doc)]), sectionIDs: [note.id], settings: settings, theme: theme)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isNoteWorkspace, let current = self.noteEditor.currentMerged() else { return }
            let numbering = CitationProjection.numbering(in: current)
            if !numbering.isEmpty { self.noteEditor.applyCitationNumbers(numbering) }
        }
        if needsDocMigration { saveNoteEditorNow() }
        reportStorageIssues(docLoadIssues)
        DispatchQueue.main.async { [weak self] in self?.noteEditor.makeFirstResponder() }
    }

    /// 点击正文里的引用：定位到资料中的摘录；来源缺失或已改动时保留快照并如实提示。
    func openCitation(_ citation: CitationRef) {
        if let refID = citation.refID, !refID.isEmpty {
            openNumberedCitation(refID: refID)
            return
        }
        if citation.isPending {
            statusText = L("这一处还缺出处")
            return
        }
        let note = notes.first(where: { $0.id == citation.noteID }) ?? researchStore.load(id: citation.noteID)
        let resolved = CitationResolver.resolve(citation, note: note)
        switch resolved.status {
        case .pending:
            statusText = L("这一处还缺出处")
        case .missingNote:
            if let excerpt = resolved.excerpt, !excerpt.isEmpty {
                statusText = LF("来源已缺失，仍保留采用时的摘录：「%@」", excerpt)
            } else {
                statusText = L("来源已缺失")
            }
        case .changed:
            if let excerpt = resolved.excerpt, !excerpt.isEmpty {
                statusText = LF("来源已改动，未找到原摘录：「%@」", excerpt)
            } else {
                statusText = L("来源已改动，未找到原摘录")
            }
            openNote(id: citation.noteID)
        case .located:
            openNote(id: citation.noteID)
            if let start = resolved.charStart, let end = resolved.charEnd, end >= start {
                let target = NSRange(location: start, length: max(0, end - start))
                DispatchQueue.main.async { [weak self] in
                    self?.noteEditor.jump(toUTF16: target.location, length: target.length)
                }
            }
        case .legacy:
            openNote(id: citation.noteID)
        case .bibliographic:
            externalCitationDetail = ExternalCitationDetail(
                atomID: citation.refID ?? "",
                sourceID: citation.sourceID ?? "",
                excerpt: citation.excerpt ?? "",
                page: citation.locator?.page ?? ""
            )
        }
    }

    /// 资料改名后同步所有写作小节里的引用标签（保留摘录与定位）。
    private func syncCitationLabelsInProject(noteID: String, label: String) {
        let openIDs = Set(currentSessionIDs)
        if editor.textView != nil {
            editor.updateCitationLabel(noteID: noteID, newLabel: label)
            if let merged = editor.currentMerged(), !currentSessionIDs.isEmpty {
                let split = Scrivenings.split(merged, sectionIDs: currentSessionIDs)
                for (sid, doc) in split { sectionDocs[sid] = doc }
            }
        }
        if isSplitView, let splitID = splitSectionID, splitEditor.textView != nil {
            splitEditor.updateCitationLabel(noteID: noteID, newLabel: label)
            if let merged = splitEditor.currentMerged() {
                let split = Scrivenings.split(merged, sectionIDs: [splitID])
                for (sid, doc) in split { sectionDocs[sid] = doc }
            }
        }
        guard let store = projectStore else { return }
        for sid in OutlineTree.sectionIDs(in: outline) where !openIDs.contains(sid) {
            let current = sectionDocs[sid] ?? store.loadDoc(sectionID: sid)
            guard current.citationNoteIDs().contains(noteID) else { continue }
            let updated = current.applyingCitationLabel(noteID: noteID, label: label)
            if updated != current {
                sectionDocs[sid] = updated
                try? store.saveDoc(updated, sectionID: sid)
            }
        }
        for sid in openIDs {
            if let doc = sectionDocs[sid] {
                try? store.saveDoc(doc, sectionID: sid)
            }
        }
    }

    /// 资料编辑器的正文变化时同步更新资料的纯文本派生并延迟保存。
    private func noteEditorProduced(_ merged: MergedDoc) {
        guard isNoteWorkspace else { return }
        if isNoteGroupSession {
            let numbering = CitationProjection.numbering(in: merged)
            if !numbering.isEmpty {
                noteEditor.applyCitationNumbers(numbering)
            }
            let current = noteEditor.currentMerged() ?? merged
            let split = Scrivenings.split(current, sectionIDs: noteSessionIDs)
            for (id, doc) in split { noteSessionDocs[id] = doc }
            if var draft = noteDraft, let doc = split[draft.id] {
                draft.doc = doc
                noteDraft = draft
            }
            noteDraftDirty = true
            statusText = L("正在保存…")
            scheduleNoteSave()
            return
        }
        guard var draft = noteDraft else { return }
        // 资料里的引用和项目正文一样按阅读顺序投影成 [n]（保留引用载荷）。
        let numbering = CitationProjection.numbering(in: merged)
        if !numbering.isEmpty {
            noteEditor.applyCitationNumbers(numbering)
        }
        let current = noteEditor.currentMerged() ?? merged
        let doc = RichDoc(paragraphs: current.paragraphs.map { $0.paragraph })
        draft.doc = doc
        noteDraft = draft
        noteDraftDirty = true
        statusText = L("正在保存…")
        scheduleNoteSave()
    }

    private func scheduleNoteSave() {
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNoteEditorNow()
        }
    }

    /// 更新资料元数据（例如侧栏重命名），不改变正文。
    func updateNoteDraft(_ mutate: (inout Note) -> Void) {
        guard var draft = noteDraft else { return }
        mutate(&draft)
        noteDraft = draft
        noteDraftDirty = true
        noteSaveTask?.cancel()
        noteSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            self?.saveNoteEditorNow()
        }
    }

    func saveNoteEditorNow() {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        if isNoteGroupSession {
            saveNoteSessionNow()
            return
        }
        guard var draft = noteDraft, noteDraftDirty else { return }
        if isNoteWorkspace, let merged = noteEditor.currentMerged(), !merged.paragraphs.isEmpty {
            let doc = RichDoc(paragraphs: merged.paragraphs.map { $0.paragraph })
            draft.doc = doc
            // 新资料若还没命名，取正文第一行作为侧栏标题与引用标签。
            if draft.title.trimmedForNote.isEmpty {
                let firstLine = doc.plainText.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty } ?? ""
                if !firstLine.isEmpty {
                    draft.title = String(firstLine.prefix(80))
                }
            }
            noteDraft = draft
        }
        do {
            if let doc = draft.doc {
                try researchStore.saveRichDoc(doc, id: draft.id, project: draft.project, folder: draft.folder)
                noteSessionDocs[draft.id] = doc
                noteSessionBaseline[draft.id] = doc
            }
            let saved = try researchStore.save(draft)
            noteDraft = saved
            noteDraftDirty = false
            if let idx = notes.firstIndex(where: { $0.id == saved.id }) {
                notes[idx] = saved
            } else {
                notes.insert(saved, at: 0)
            }
            notes.sort { $0.createdAt > $1.createdAt }
            scheduleReindex(note: saved)
            scheduleProjectionSync()
            statusText = "已保存"
        } catch {
            statusText = LF("资料保存失败：%@", error.localizedDescription)
        }
    }

    /// 合并显示时把编辑器内容拆回各条资料，只写入有改动的那些。
    private func saveNoteSessionNow() {
        guard noteDraftDirty else { return }
        if isNoteWorkspace, let merged = noteEditor.currentMerged(), !merged.paragraphs.isEmpty {
            let split = Scrivenings.split(merged, sectionIDs: noteSessionIDs)
            for (id, doc) in split { noteSessionDocs[id] = doc }
        }
        var savedNotes: [Note] = []
        var failed = false
        for id in noteSessionIDs {
            guard let doc = noteSessionDocs[id], noteSessionBaseline[id] != doc else { continue }
            guard let idx = notes.firstIndex(where: { $0.id == id }) else { continue }
            let note = notes[idx]
            do {
                try researchStore.saveRichDoc(doc, id: note.id, project: note.project, folder: note.folder)
                noteSessionBaseline[id] = doc
                notes[idx].doc = doc
                savedNotes.append(notes[idx])
            } catch {
                failed = true
                statusText = LF("资料保存失败：%@", error.localizedDescription)
            }
        }
        if let draftID = noteDraft?.id, let idx = notes.firstIndex(where: { $0.id == draftID }) {
            noteDraft = notes[idx]
        }
        guard !failed else { return }
        noteDraftDirty = false
        if !savedNotes.isEmpty {
            for note in savedNotes { scheduleReindex(note: note) }
            scheduleProjectionSync()
            statusText = "已保存"
        }
    }

    func saveNoteDraftNow() { saveNoteEditorNow() }

    func flushNoteDraftIfNeeded() {
        if noteDraftDirty {
            saveNoteEditorNow()
        }
    }

    /// 修改资料在侧栏与引用中的标题，不触碰正文。
    func renameNote(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isNoteGroupSession { saveNoteEditorNow() }
        if noteDraft?.id == id { flushNoteDraftIfNeeded() }
        guard var note = notes.first(where: { $0.id == id }) else { return }
        note.title = trimmed
        do {
            let saved = try researchStore.save(note)
            if let idx = notes.firstIndex(where: { $0.id == id }) { notes[idx] = saved }
            if noteDraft?.id == id { noteDraft = saved }
            if isNoteGroupSession, noteSessionIDs.contains(id) {
                let ids = noteSessionIDs
                let sessionTitle = noteSessionTitle
                let sessionFolder = noteSessionFolder
                noteSessionIDs = []
                presentResearchSession(ids: ids, title: sessionTitle, folder: sessionFolder)
            }
            scheduleReindex(note: saved)
            syncCitationLabelsInProject(noteID: id, label: CitationResolver.displayLabel(for: saved))
            statusText = LF("已重命名为「%@」", trimmed)
        } catch {
            statusText = LF("重命名失败：%@", error.localizedDescription)
        }
    }

    func deleteNote(noteID: String) {
        let target = notes.first(where: { $0.id == noteID })
        let wasGroupSession = isNoteGroupSession
        let wasInSession = isNoteWorkspace && noteSessionIDs.contains(noteID)
        if wasGroupSession && wasInSession { saveNoteEditorNow() }
        noteSaveTask?.cancel()
        noteSaveTask = nil
        do {
            try researchStore.moveToTrash(id: noteID, title: target?.displayTitle ?? L("未命名资料"))
            notes.removeAll { $0.id == noteID }
            noteSessionDocs.removeValue(forKey: noteID)
            noteSessionBaseline.removeValue(forKey: noteID)
            researchSelectedNoteIDs.removeAll { $0 == noteID }
            try? indexService?.deleteNote(id: noteID)
            refreshIndexStats()
            if wasGroupSession && wasInSession {
                let remaining = noteSessionIDs.filter { $0 != noteID }
                let sessionTitle = noteSessionTitle
                let sessionFolder = noteSessionFolder
                noteSessionIDs = []
                noteDraft = nil
                noteDraftDirty = false
                selectedNoteID = nil
                if remaining.isEmpty {
                    noteSessionTitle = nil
                    noteSessionFolder = nil
                    noteEditor.detach()
                    returnToWriting()
                } else if remaining.count == 1 {
                    presentResearchSession(ids: remaining, title: nil, folder: nil)
                } else {
                    presentResearchSession(ids: remaining, title: sessionTitle, folder: sessionFolder)
                }
                statusText = LF("已移到最近删除「%@」", target?.displayTitle ?? "资料")
                refreshTrash()
                return
            }
            if selectedNoteID == noteID || workspace == .note(noteID) {
                noteDraft = nil
                selectedNoteID = nil
                noteDraftDirty = false
                clearNoteSessionState()
                noteEditor.detach()
                returnToWriting()
            }
            statusText = LF("已移到最近删除「%@」", target?.displayTitle ?? "资料")
            refreshTrash()
        } catch {
            statusText = LF("删除资料失败：%@", error.localizedDescription)
        }
    }

    func refreshTrash() {
        trashedNotes = researchStore.trashItems()
    }

    func refreshProjectTrash() {
        projectTrashItems = projectStore?.trashItems() ?? []
    }

    func openTrashPanel(tab: TrashTab = .research) {
        refreshTrash()
        refreshProjectTrash()
        trashPanelTab = tab
        trashPanelVisible = true
    }

    // MARK: 项目回收站

    func restoreTrashedProjectItem(itemID: String) {
        guard let store = projectStore else { return }
        do {
            let restored = try store.restoreFromTrash(itemID: itemID)
            // 原父节点可能已被删除或不再是卷 / 章：此时放回根目录。
            var targetParent = restored.parentID
            if let pid = targetParent, node(id: pid)?.kind != .folder {
                targetParent = nil
            }
            if !OutlineTree.insert(&outline, restored.node, parentID: targetParent, at: restored.index) {
                OutlineTree.insert(&outline, restored.node, parentID: nil, at: nil)
            }
            let sectionIDs = OutlineTree.sectionIDs(in: [restored.node])
            for sid in sectionIDs {
                sectionDocs[sid] = store.loadDoc(sectionID: sid)
            }
            try? store.saveOutline(outline)
            refreshProjectTrash()
            if let first = sectionIDs.first {
                openSession(sectionIDs: [first], selected: first)
            }
            statusText = LF("已恢复「%@」", restored.node.title)
        } catch {
            statusText = LF("恢复失败：%@", error.localizedDescription)
            refreshProjectTrash()
        }
    }

    func permanentlyDeleteProjectTrashItem(itemID: String) {
        guard let store = projectStore else { return }
        do {
            try store.deleteTrashItem(itemID: itemID)
            refreshProjectTrash()
            statusText = L("已彻底删除")
        } catch {
            statusText = LF("彻底删除失败：%@", error.localizedDescription)
        }
    }

    func emptyProjectTrash() {
        guard let store = projectStore else { return }
        do {
            try store.emptyTrash()
            refreshProjectTrash()
            statusText = L("项目回收站已清空")
        } catch {
            statusText = LF("清空失败：%@", error.localizedDescription)
        }
    }

    func refreshSnapshots() {
        snapshots = projectStore?.listSnapshots() ?? []
    }

    func openSnapshotPanel() {
        flushAllNow()
        guard projectStore != nil else { return }
        refreshSnapshots()
        snapshotPanelVisible = true
    }

    func restoreSnapshot(id: String) {
        guard let store = projectStore, let projectID = currentProject?.id else {
            statusText = L("恢复快照失败：当前没有打开的项目")
            return
        }
        // 先停止自动保存并清空当前编辑会话，避免把旧内容写回刚恢复的文件。
        saveTask?.cancel()
        saveTask = nil
        outlineSaveTask?.cancel()
        outlineSaveTask = nil
        editor.detach()
        currentSessionIDs = []
        do {
            try store.restoreSnapshot(id: id)
            snapshotTakenThisSession = false
            openProject(id: projectID)
            refreshSnapshots()
            statusText = L("已恢复到快照")
        } catch {
            statusText = LF("恢复快照失败：%@", error.localizedDescription)
            // 尝试重新打开当前项目，避免界面停在已分离状态。
            openProject(id: projectID)
        }
    }

    func deleteSnapshot(id: String) {
        guard let store = projectStore else { return }
        do {
            try store.deleteSnapshot(id: id)
            refreshSnapshots()
            statusText = L("已删除该快照")
        } catch {
            statusText = LF("删除快照失败：%@", error.localizedDescription)
        }
    }

    /// 从资料回收站恢复：资料回到原项目与文件夹，文件夹 / 资料项目整体回到原位置。
    func restoreTrashedResearchItem(itemID: String) {
        let item = trashedNotes.first(where: { $0.id == itemID })
        do {
            let restored = try researchStore.restoreFromTrash(itemID: itemID)
            switch item?.kind ?? .note {
            case .note:
                guard let restored else {
                    statusText = L("恢复资料失败：找不到恢复后的文件")
                    refreshTrash()
                    return
                }
                if let idx = notes.firstIndex(where: { $0.id == restored.id }) {
                    notes[idx] = restored
                } else {
                    notes.insert(restored, at: 0)
                }
                scheduleReindex(note: restored)
                statusText = LF("已恢复「%@」", restored.displayTitle)
            case .folder, .project:
                let previousIDs = Set(notes.map { $0.id })
                refreshNotesFromDisk()
                for note in notes where !previousIDs.contains(note.id) {
                    scheduleReindex(note: note)
                }
                statusText = LF("已恢复「%@」", item?.title ?? "")
            }
            refreshTrash()
            refreshIndexStats()
        } catch {
            statusText = LF("恢复失败：%@", error.localizedDescription)
            refreshTrash()
        }
    }

    func permanentlyDeleteTrashedNote(itemID: String) {
        do {
            try researchStore.deleteTrashItem(itemID: itemID)
            refreshTrash()
            statusText = L("已彻底删除")
        } catch {
            statusText = LF("彻底删除失败：%@", error.localizedDescription)
        }
    }

    func emptyTrash() {
        do {
            try researchStore.emptyTrash()
            refreshTrash()
            statusText = L("资料回收站已清空")
        } catch {
            statusText = LF("清空失败：%@", error.localizedDescription)
        }
    }

    func moveNoteToFolder(noteID: String, folder: String) {
        if noteDraft?.id == noteID {
            flushNoteDraftIfNeeded()
        }
        guard var note = notes.first(where: { $0.id == noteID }) else { return }
        guard note.folder != folder else { return }
        note.folder = folder
        do {
            var saved = try researchStore.save(note)
            if let doc = note.doc {
                try researchStore.saveRichDoc(doc, id: saved.id, project: saved.project, folder: folder)
                saved.doc = doc
            }
            if let idx = notes.firstIndex(where: { $0.id == noteID }) {
                notes[idx] = saved
            }
            if noteDraft?.id == noteID {
                noteDraft = saved
                currentResearchFolder = saved.folder
            }
            statusText = LF("已移到「%@」", folder.isEmpty ? "根目录" : folder)
        } catch {
            statusText = LF("移动失败：%@", error.localizedDescription)
        }
    }

    /// 移动资料文件夹（含其中全部子文件夹与资料）到目标文件夹；`parentPath` 为空表示根目录。
    func moveResearchFolder(path: String, toParent parentPath: String) {
        guard !path.isEmpty else { return }
        if parentPath == path || parentPath.hasPrefix(path + "/") {
            statusText = L("不能把文件夹移到它自己或子文件夹里")
            return
        }
        flushNoteDraftIfNeeded()
        do {
            let oldPath = path
            let newPath = try researchStore.moveFolder(projectID: currentResearchID,
                                                       path: oldPath,
                                                       toParent: parentPath)
            guard newPath != oldPath else { return }
            let loaded = try researchStore.loadAll()
            let oldPrefix = oldPath + "/"
            if currentResearchFolder == oldPath || currentResearchFolder.hasPrefix(oldPrefix) {
                currentResearchFolder = newPath + currentResearchFolder.dropFirst(oldPath.count)
            }
            if let folder = noteSessionFolder, folder == oldPath || folder.hasPrefix(oldPrefix) {
                noteSessionFolder = newPath + folder.dropFirst(oldPath.count)
            }
            notes = loaded
            reloadResearchFolders()
            if let draftID = noteDraft?.id, let refreshed = loaded.first(where: { $0.id == draftID }) {
                noteDraft = refreshed
            }
            let name = oldPath.split(separator: "/").last.map(String.init) ?? oldPath
            let target = parentPath.isEmpty ? L("根目录") : parentPath
            statusText = LF("已将「%@」移到「%@」", name, target)
        } catch {
            statusText = LF("移动文件夹失败：%@", error.localizedDescription)
        }
    }

    /// 资料侧栏拖放：接受资料（`ai-note:<id>`）与文件夹（`ai-folder:<path>`），移到目标文件夹（空串为根目录）。
    @discardableResult
    func dropResearchItems(_ items: [String], into folder: String) -> Bool {
        guard let first = items.first else { return false }
        if first.hasPrefix("ai-note:") {
            let noteID = String(first.dropFirst("ai-note:".count))
            guard notes.contains(where: { $0.id == noteID }) else { return false }
            moveNoteToFolder(noteID: noteID, folder: folder)
            return true
        }
        if first.hasPrefix("ai-folder:") {
            let path = String(first.dropFirst("ai-folder:".count))
            guard !path.isEmpty, path != folder, !folder.hasPrefix(path + "/") else { return false }
            moveResearchFolder(path: path, toParent: folder)
            return true
        }
        return false
    }

    func backlinks(for noteID: String) -> [BacklinkItem] {
        var result: [BacklinkItem] = []
        for row in outlineRows where row.node.kind == .section {
            guard let doc = sectionDocs[row.node.id], doc.citationNoteIDs().contains(noteID) else { continue }
            result.append(BacklinkItem(sectionID: row.node.id, title: row.path.joined(separator: " / ")))
        }
        return result
    }

    // MARK: - 图片与表格

    func insertImageFromPanel() {
        guard canEditWritingDocument else { return }
        let panel = NSOpenPanel()
        panel.title = L("插入图片")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let self else { return }
                if !self.activeEditor.insertImageFile(at: url) {
                    self.statusText = L("插入图片失败")
                }
            }
        }
        if let window = focus.window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    func insertTable(rows: Int, columns: Int) {
        guard canEditWritingDocument else { return }
        _ = activeEditor.insertTable(rows: rows, columns: columns)
    }

    // MARK: - 导入 Markdown / TXT

    func importDocument() {
        let panel = NSOpenPanel()
        panel.title = L("导入 Markdown / TXT")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let txt = UTType(filenameExtension: "txt") { types.append(txt) }
        panel.allowedContentTypes = types
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.confirmImport(from: url) }
        }
        if let window = focus.window {
            panel.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(panel.runModal())
        }
    }

    private func confirmImport(from url: URL) {
        let result: MarkdownImporter.Result
        do {
            result = try MarkdownImporter.importFile(at: url)
        } catch {
            setStatus(LF("导入失败：%@", error.localizedDescription), error: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("导入为…")
        alert.informativeText = LF("文件：%@", url.lastPathComponent)
        alert.addButton(withTitle: currentProject.map { LF("新小节（%@）", $0.name) } ?? L("新小节（请先新建项目）"))
        alert.addButton(withTitle: LF("新资料（%@）", currentResearchName))
        alert.addButton(withTitle: L("取消"))
        if currentProject == nil { alert.buttons[0].isEnabled = false }
        if researchProjects.isEmpty { alert.buttons[1].isEnabled = false }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            importIntoCurrentProject(result: result, fileName: url.lastPathComponent)
        case .alertSecondButtonReturn:
            importIntoCurrentResearch(result: result, fileName: url.lastPathComponent)
        default:
            break
        }
    }

    private func importIntoCurrentProject(result: MarkdownImporter.Result, fileName: String) {
        guard let store = projectStore else {
            setStatus(L("导入失败：没有打开的创作项目"), error: true)
            return
        }
        saveEditorNow()
        let title = result.title.isEmpty ? L("导入的文档") : result.title
        let section = OutlineNode(title: title, kind: .section)
        let parent = resolvedParent(inParent: nil)
        guard OutlineTree.insert(&outline, section, parentID: parent, at: nil) else {
            setStatus(L("导入失败：无法创建新小节"), error: true)
            return
        }
        do {
            try store.saveDoc(result.doc, sectionID: section.id)
            sectionDocs[section.id] = result.doc
            try store.saveOutline(outline)
        } catch {
            _ = OutlineTree.remove(&outline, id: section.id)
            sectionDocs.removeValue(forKey: section.id)
            store.deleteDoc(sectionID: section.id)
            setStatus(LF("导入失败：%@", error.localizedDescription), error: true)
            return
        }
        selectSidebarTab(.project)
        selectSection(section.id)
        setStatus(LF("已导入为小节「%@」", title))
    }

    private func importIntoCurrentResearch(result: MarkdownImporter.Result, fileName: String) {
        saveEditorNow()
        flushNoteDraftIfNeeded()
        if currentResearchID.isEmpty || !researchProjects.contains(where: { $0.id == currentResearchID }) {
            currentResearchID = Self.resolveResearchID(preferred: currentResearchID, projects: researchProjects)
        }
        guard !currentResearchID.isEmpty else {
            setStatus(L("导入失败：还没有资料库"), error: true)
            return
        }
        let title = result.title.isEmpty ? L("导入的文档") : result.title
        let note = Note(title: title, project: currentResearchID, folder: currentResearchFolder, doc: result.doc)
        do {
            _ = try researchStore.saveRichDoc(result.doc, id: note.id, project: note.project, folder: note.folder)
            let saved = try researchStore.save(note)
            notes.insert(saved, at: 0)
        } catch {
            setStatus(LF("导入失败：%@", error.localizedDescription), error: true)
            return
        }
        selectSidebarTab(.research, refresh: false)
        openNote(id: note.id)
        setStatus(LF("已导入为资料「%@」", title))
    }

    func editTable(_ command: TableEditCommand) {
        guard canEditWritingDocument else { return }
        _ = activeEditor.editTable(command)
    }

    func applyImageAlignment(_ alignment: ParagraphAlignment) {
        guard canEditWritingDocument else { return }
        activeEditor.applyImageAlignment(alignment)
    }

    func applyImageScale(_ command: ImageScaleCommand) {
        guard canEditWritingDocument else { return }
        activeEditor.applyImageScale(command)
    }

    func applyImageExactScale(_ scale: Double) {
        guard let id = imageEditorRef?.id, canEditWritingDocument else { return }
        activeEditor.applyImageScale(imageID: id, scale: scale)
    }

    var currentImageRef: ImageRef? {
        canEditWritingDocument ? activeEditor.textView?.currentImageRef : nil
    }

    func dismissImageEditor() {
        imageEditorRef = nil
    }

    // MARK: - Indexing & embeddings

    func currentEmbedder() -> EmbeddingProvider? {
        EmbeddingProviderFactory.make(config: settings.embedding, apiKey: KeychainStore.read(account: KeychainStore.embeddingKeyAccount))
    }

    func currentChatProvider() -> ChatProvider? {
        if let override = chatProviderOverride { return override }
        return ChatProviderFactory.make(config: activeChatConfig, apiKey: activeChatKey)
    }

    var embedderSignature: String {
        IndexService.signature(embedder: currentEmbedder())
    }

    var indexModelMismatch: Bool {
        guard let stats = indexStats, stats.chunkCount > 0 else { return false }
        let current = currentEmbedder()
        if current == nil { return stats.embedModel != nil && stats.embedModel != "fts-only" }
        return (stats.embedModel ?? "") != embedderSignature
    }

    var isChatConfigured: Bool {
        !activeChatConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var chatModelLabel: String {
        guard isChatConfigured else { return L("未配置模型") }
        if let profile = settings.activeChatProfile {
            return "\(profile.providerName) · \(profile.model)"
        }
        return "\(activeChatConfig.kind.displayName) · \(activeChatConfig.model)"
    }

    private var ollamaBaseURL: URL {
        if settings.embedding.kind == .ollama, let url = URL(string: settings.embedding.baseURL), !settings.embedding.baseURL.isEmpty {
            return url
        }
        let chat = activeChatConfig
        if chat.kind == .ollama, let url = URL(string: chat.baseURL), !chat.baseURL.isEmpty {
            return url
        }
        return URL(string: "http://127.0.0.1:11434")!
    }

    func refreshIndexStats() {
        indexStats = try? indexService?.stats()
    }

    private func scheduleReindex(note: Note) {
        if indexing {
            pendingReindexNoteIDs.insert(note.id)
            return
        }
        Task { [weak self] in
            guard let self, let service = self.indexService else { return }
            let embedder = self.currentEmbedder()
            do {
                _ = try await service.indexNote(note, embedder: embedder)
                self.refreshIndexStats()
            } catch {
                self.lastIndexError = LF("资料索引失败（已退回关键词索引）：%@", error.localizedDescription)
                _ = try? await service.indexNote(note, embedder: nil)
                self.refreshIndexStats()
            }
        }
    }

    func rebuildIndex() async {
        guard !indexing, let service = indexService else { return }
        indexing = true
        lastIndexError = nil
        indexProgress = 0
        indexMessage = L("准备索引…")
        let notesSnapshot = notes
        let embedder = currentEmbedder()
        queryEmbeddingCache.removeAll()
        do {
            let chunks = try await service.rebuild(notes: notesSnapshot, embedder: embedder) { [weak self] done, total in
                Task { @MainActor in
                    guard let self else { return }
                    self.indexMessage = total > 0 ? LF("正在索引 %d/%d 条资料", done, total) : L("暂无资料")
                    self.indexProgress = total > 0 ? Double(done) / Double(total) : 1
                }
            }
            let stats = try service.stats()
            indexStats = stats
            indexProgress = 1
            if notesSnapshot.isEmpty {
                indexMessage = L("还没有资料可索引")
            } else {
                indexMessage = LF("索引完成 · %d 块 / %d 条资料", chunks, stats.noteCount)
            }
        } catch {
            lastIndexError = LF("索引失败：%@", error.localizedDescription)
            indexMessage = L("索引失败")
            indexStats = try? service.stats()
        }
        indexing = false
        if !pendingReindexNoteIDs.isEmpty {
            let ids = pendingReindexNoteIDs
            pendingReindexNoteIDs.removeAll()
            for id in ids {
                if let note = notes.first(where: { $0.id == id }) {
                    scheduleReindex(note: note)
                }
            }
        }
    }

    func refreshOllama() async {
        ollamaState = .checking
        let client = OllamaClient(baseURL: ollamaBaseURL)
        do {
            let models = try await client.listModels()
            ollamaModels = models
            ollamaState = .available
        } catch {
            ollamaModels = []
            ollamaState = .unavailable(error.localizedDescription)
        }
    }

    func pullOllamaModel(_ name: String) async {
        guard pullingModel == nil else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            pullProgressText = L("请填写模型名称")
            return
        }
        pullingModel = trimmed
        pullProgressText = LF("准备下载 %@…", trimmed)
        pullProgressFraction = nil
        let client = OllamaClient(baseURL: ollamaBaseURL)
        do {
            try await client.pullModel(trimmed) { [weak self] progress in
                Task { @MainActor in
                    guard let self else { return }
                    self.pullProgressText = progress.displayText
                    self.pullProgressFraction = progress.fraction
                }
            }
            pullProgressText = LF("下载完成：%@", trimmed)
            pullProgressFraction = 1
        } catch {
            pullProgressText = LF("下载失败：%@", error.localizedDescription)
            pullProgressFraction = nil
        }
        pullingModel = nil
        await refreshOllama()
    }

    func searchMaterials(for query: String, limit: Int, usageByNote: [String: Int]? = nil) async -> [RetrievedSnippet] {
        guard let service = indexService else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var vector: [Float]? = nil
        if let embedder = currentEmbedder() {
            let key = embedder.modelID + "|" + String(trimmed.prefix(800))
            if let cached = queryEmbeddingCache[key] {
                vector = cached
            } else if let vectors = try? await embedder.embed(texts: [String(trimmed.prefix(800))]), let first = vectors.first {
                if queryEmbeddingCache.count > 120 { queryEmbeddingCache.removeAll() }
                queryEmbeddingCache[key] = first
                vector = first
            }
        }
        do {
            return try HybridSearch.search(index: service.index, query: trimmed, queryEmbedding: vector, limit: limit, usageByNote: usageByNote)
        } catch {
            return []
        }
    }

    // MARK: - Ambient materials

    /// 写作时的资料检索只由作者发起（例如原位协作条里的「找积累」或 AI 栏请求），
    /// 不再在光标停顿后自动检索、悄悄递上提示。
    private func clearAmbientHints() {
        ambientTask?.cancel()
        ambientTask = nil
        if materialHintCount != 0 { materialHintCount = 0 }
        if !ambientResults.isEmpty { ambientResults = [] }
    }

    func toggleRetrieval() {
        var s = settings
        s.enableRetrieval.toggle()
        applySettings(s)
        if !s.enableRetrieval {
            clearAmbientHints()
            showMaterialsExpanded = false
        }
    }

    func toggleCooperativeMode() {
        var s = settings
        s.cooperativeMode.toggle()
        applySettings(s)
        if !s.cooperativeMode {
            clearAmbientHints()
        }
    }

    func openMaterialsFromHint() {
        guard !ambientResults.isEmpty else { return }
        showMaterialsExpanded = true
        withAnimation(.easeOut(duration: 0.2)) { aiPanelVisible = true }
    }

    // MARK: - AI collaboration

    func sendChat(_ text: String) {
        if voiceInput.isBusy { voiceInput.cancel() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let skill = activeSkill
        guard !trimmed.isEmpty || skill != nil else { return }
        let items = composerContext
        aiNotice = nil
        if items.contains(where: { $0.kind == .image }),
           !ModelCapabilities.supportsVision(kind: activeChatConfig.kind, model: activeChatConfig.model) {
            aiNotice = LF("当前模型「%@」不支持图片，请先在底部模型菜单切换视觉模型。", activeChatConfig.model)
            return
        }
        composerContext = []
        activeSkillID = nil
        if let skill {
            let requestText = trimmed.isEmpty ? skill.displayName : trimmed
            startAIRequest(action: .skill,
                           userText: requestText,
                           explicitTargetRange: nil,
                           attachments: items,
                           mode: .standard,
                           includeAutoContext: true,
                           skill: skill)
            return
        }
        startAIRequest(action: .chat,
                       userText: trimmed,
                       explicitTargetRange: nil,
                       attachments: items,
                       mode: settings.aiMode,
                       includeAutoContext: false)
    }

    func runSelectionAction(_ action: AIAction) {
        let range = activeEditor.contextTargetRange()
        let items = composerContext
        composerContext = []
        startAIRequest(action: action,
                       userText: action.title,
                       explicitTargetRange: range,
                       attachments: items,
                       mode: .standard,
                       includeAutoContext: true)
    }

    /// 对已忽略/失效的建议重新生成：优先复用原目标范围，原文已变化则提示重新选中。
    func regenerateSuggestion(messageID: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }),
              let suggestion = messages[idx].suggestion else { return }
        let range = NSRange(location: suggestion.rangeLocation, length: suggestion.rangeLength)
        guard activeEditor.textView != nil, activeEditor.text(in: range) == suggestion.originalText else {
            messages[idx].errorText = L("原文已发生变化，请重新选中要处理的文字后再生成。")
            return
        }
        let isContinue = suggestion.action == .continueWriting
        let skill: AISkill? = suggestion.action == .skill ? skill(withID: suggestion.skillID) : nil
        if suggestion.action == .skill, skill == nil {
            messages[idx].errorText = L("这个技能已被删除，无法重新生成。")
            return
        }
        startAIRequest(action: suggestion.action,
                       userText: suggestion.action == .skill ? (skill?.displayName ?? suggestion.action.title) : suggestion.action.title,
                       explicitTargetRange: isContinue ? NSRange(location: suggestion.rangeLocation, length: 0) : range,
                       attachments: composerContext,
                       mode: .standard,
                       includeAutoContext: true,
                       skill: skill)
    }

    private func paragraphIndex(forUTF16 location: Int, in merged: MergedDoc) -> Int {
        var offset = 0
        for (index, item) in merged.paragraphs.enumerated() {
            let length = item.paragraph.utf16ContentLength
            if location <= offset + length { return index }
            offset += length + 1
        }
        return max(0, merged.paragraphs.count - 1)
    }

    func buildRequestContext(action: AIAction,
                             userText: String,
                             targetRange: NSRange,
                             attachments: [AIContextAttachment],
                             includeAutoContext: Bool,
                             delegate: QuickDelegate? = nil,
                             webSources: [WebSource] = []) async -> (contextMarkdown: String, targetText: String, manifest: SentContextManifest) {
        let policy = delegate.map { DelegatePolicy.policy(for: $0) }
        let includesNeighbors = policy?.includesNeighbors ?? true
        let fallback: MergedDoc
        if isNoteWorkspace {
            let doc = noteDraft?.doc ?? RichDoc.fromPlainText(noteDraft?.bodyText ?? "")
            fallback = Scrivenings.merge([(noteDraft?.id ?? "note", doc)])
        } else {
            fallback = Scrivenings.merge(currentSessionIDs.map { ($0, sectionDocs[$0] ?? RichDoc()) })
        }
        let merged = activeEditor.currentMerged() ?? fallback
        let targetText = includeAutoContext && activeEditor.textView != nil ? activeEditor.text(in: targetRange) : ""
        let paragraphs = merged.paragraphs
        var before: [ContextParagraph] = []
        var after: [ContextParagraph] = []
        var targetTags: [String] = []
        var sectionID = currentSessionIDs.first ?? (noteDraft?.id ?? "")
        var sectionTitle = currentSectionTitle
        var synopsis = ""
        var pathTitles: [String] = currentBreadcrumb.isEmpty ? [] : [currentBreadcrumb]
        var fullSectionMarkdown: String? = nil
        if includeAutoContext {
            if !paragraphs.isEmpty {
                let startIndex = min(max(0, paragraphIndex(forUTF16: targetRange.location, in: merged)), paragraphs.count - 1)
                let endLocation = targetRange.length > 0 ? targetRange.location + targetRange.length - 1 : targetRange.location
                let endIndex = min(max(startIndex, paragraphIndex(forUTF16: endLocation, in: merged)), paragraphs.count - 1)
                targetTags = paragraphs[startIndex...endIndex].map { $0.paragraph.contextTag }
                if includesNeighbors, startIndex > 0 {
                    for i in max(0, startIndex - 2)..<startIndex {
                        let p = paragraphs[i]
                        before.append(ContextParagraph(tag: p.paragraph.contextTag, text: p.paragraph.text, style: p.paragraph.style))
                    }
                }
                if includesNeighbors, endIndex + 1 < paragraphs.count {
                    for i in (endIndex + 1)..<min(paragraphs.count, endIndex + 3) {
                        let p = paragraphs[i]
                        after.append(ContextParagraph(tag: p.paragraph.contextTag, text: p.paragraph.text, style: p.paragraph.style))
                    }
                }
                sectionID = paragraphs[startIndex].sectionID
                let sectionNode = OutlineTree.node(in: outline, id: sectionID) ?? (selectedNodeID.flatMap { node(id: $0) })
                if let path = OutlineTree.path(in: outline, to: sectionID)?.map({ $0.title }), !path.isEmpty {
                    pathTitles = path
                }
                sectionTitle = sectionNode?.title ?? currentSectionTitle
                synopsis = sectionNode?.synopsis ?? ""
                if settings.includeSectionInContext, includesNeighbors {
                    let sectionParagraphs = paragraphs.filter { $0.sectionID == sectionID }.map { $0.paragraph }
                    fullSectionMarkdown = RichDoc(paragraphs: sectionParagraphs).markdown(includeParagraphTags: false)
                }
            }
        } else {
            let sectionNode = OutlineTree.node(in: outline, id: sectionID) ?? (selectedNodeID.flatMap { node(id: $0) })
            sectionTitle = sectionNode?.title ?? currentSectionTitle
            synopsis = sectionNode?.synopsis ?? ""
            if let path = OutlineTree.path(in: outline, to: sectionID)?.map({ $0.title }), !path.isEmpty {
                pathTitles = path
            }
        }
        var materials: [RetrievedSnippet] = []
        if let policy {
            // 委托策略决定是否检索：找积累/核出处只查本机资料，推敲/改表达不检索。
            if case .local(let limit) = policy.retrieval, (indexStats?.chunkCount ?? 0) > 0 {
                let trimmedQuery = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedQuery.count >= 4 {
                    materials = await searchMaterials(for: trimmedQuery, limit: limit)
                }
            }
        } else if settings.enableRetrieval, (indexStats?.chunkCount ?? 0) > 0 {
            var query = targetText
            if action == .chat {
                query = userText + "\n" + String(targetText.prefix(300))
            }
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedQuery.count >= 4 {
                materials = await searchMaterials(for: trimmedQuery, limit: 4)
            }
        }
        let conventions = support.conventions(for: isNoteWorkspace ? nil : sectionID)
        let context = SelectionContext(projectName: currentProject?.name ?? L("未命名项目"),
                                       sectionTitle: sectionTitle,
                                       sectionSynopsis: synopsis,
                                       outlinePath: pathTitles,
                                       targetText: targetText,
                                       targetTags: targetTags,
                                       before: before,
                                       after: after,
                                       fullSectionMarkdown: fullSectionMarkdown,
                                       materials: materials,
                                       attachments: attachments,
                                       rulesText: citations.rulesText,
                                       conventions: conventions,
                                       webSources: webSources)
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let manifest = SentContextManifest.make(materials: materials, attachments: attachments, notesByID: notesByID)
        return (ContextBuilder.build(context), targetText, manifest)
    }

    func friendlyError(_ error: Error) -> String {
        if let provider = error as? ProviderError { return provider.message }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost:
                return L("无法连接到模型服务，请检查网络或 Base URL 设置。")
            case NSURLErrorTimedOut:
                return L("请求超时，请稍后重试。")
            case NSURLErrorNotConnectedToInternet:
                return L("当前没有网络连接。")
            default:
                return LF("网络错误：%@", ns.localizedDescription)
            }
        }
        return error.localizedDescription
    }

    /// 检查当前模型配置与 Key；不满足时把错误写入 `messages` 并返回 nil。
    func validateChatReady(appendToMessages: Bool) -> ChatProvider? {
        guard isChatConfigured, let provider = currentChatProvider() else {
            if appendToMessages {
                messages.append(AIMessage(role: .assistant, text: "", errorText: L("尚未配置聊天模型。请到 设置 → AI 模型 中填写 API Key 或选择本地 Ollama 模型，或在底部模型菜单中添加一个模型。")))
            }
            return nil
        }
        if activeChatConfig.kind != .ollama, activeChatKey.isEmpty {
            if appendToMessages {
                messages.append(AIMessage(role: .assistant, text: "", errorText: LF("请先在 设置 → AI 模型 或底部模型菜单中填写 %@ 的 API Key。", activeChatConfig.kind.displayName)))
            }
            return nil
        }
        return provider
    }

    func startAIRequest(action: AIAction,
                                userText: String,
                                explicitTargetRange: NSRange?,
                                attachments: [AIContextItem],
                                mode: AIInteractionMode,
                                includeAutoContext: Bool,
                                skill: AISkill? = nil,
                                delegate: QuickDelegate? = nil) {
        guard !isStreamingAI else { return }
        // 找积累只查本机资料，不调用模型、不展开右栏。
        if delegate == .findAccumulation { return }
        if delegate == nil {
            withAnimation(.easeOut(duration: 0.2)) { aiPanelVisible = true }
        }
        if action == .skill, skill == nil {
            messages.append(AIMessage(role: .assistant, text: "", errorText: L("找不到这个技能，请重新选择技能。")))
            return
        }
        let editorReady = activeEditor.textView != nil
        let rawRange = explicitTargetRange ?? activeEditor.contextTargetRange()
        let applyRange: NSRange
        let contextRange: NSRange
        if action == .continueWriting {
            let loc: Int
            if let explicit = explicitTargetRange {
                loc = explicit.location
            } else if editorReady {
                let sel = activeEditor.selectedRange()
                loc = sel.length > 0 ? sel.upperBound : sel.location
            } else {
                loc = rawRange.location
            }
            applyRange = NSRange(location: loc, length: 0)
            contextRange = editorReady ? activeEditor.paragraphRange(containing: loc) : rawRange
        } else {
            applyRange = rawRange
            contextRange = rawRange
        }
        let targetTextForApply = editorReady ? activeEditor.text(in: applyRange) : ""
        let contextTargetText = editorReady ? activeEditor.text(in: contextRange) : ""
        if (action.isRewrite || action == .verifySource) && contextTargetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(AIMessage(role: .assistant, text: "", errorText: L("请先选中要处理的文字，或把光标放在一个段落里。")))
            return
        }
        guard let provider = validateChatReady(appendToMessages: true) else { return }

        let isPlan = mode == .plan && action == .chat
        let isAnswerOnly = mode == .answerOnly && action == .chat
        let revisionAtRequest = activeEditor.docRevision
        let sectionIDsAtRequest = isNoteWorkspace ? (noteDraft?.id.isEmpty == false ? [noteDraft?.id ?? ""] : []) : currentSessionIDs

        var captured: AICapturedTarget? = nil
        if action == .chat, editorReady {
            let sel = activeEditor.selectedRange()
            if sel.length > 0 {
                captured = AICapturedTarget(location: sel.location, length: sel.length, originalText: activeEditor.text(in: sel), revision: revisionAtRequest, sectionIDs: sectionIDsAtRequest)
            }
        }

        // Conversation history (only used for plain chat / plan generation).
        var history: [ChatMessage] = []
        if action == .chat || isPlan {
            for message in messages.suffix(6) where message.errorText == nil && !message.isStreaming {
                if message.role == .user, !message.text.isEmpty {
                    history.append(ChatMessage(role: .user, content: message.text))
                } else if message.role == .assistant {
                    let content = message.plan?.title ?? message.suggestion?.explanation ?? message.text
                    if !content.isEmpty {
                        history.append(ChatMessage(role: .assistant, content: content))
                    }
                }
            }
        }

        let resolvedAttachments = resolveAttachments(attachments)
        let images = resolveImages(attachments)
        var summaries = contextSummaries(for: attachments)
        if action == .skill, let skill {
            summaries.insert(AIContextChipSummary(kind: L("技能"),
                                                  title: skill.displayName,
                                                  symbolName: skill.symbolName,
                                                  truncated: false), at: 0)
        }
        updateConversationTitleIfNeeded(for: userText)

        var userMessage = AIMessage(role: .user, text: userText)
        userMessage.mode = mode
        userMessage.contextChips = summaries
        messages.append(userMessage)
        isStreamingAI = true
        scheduleAIPersist()

        let assistantID = IDGen.new("ai")
        var placeholder = AIMessage(id: assistantID, role: .assistant, text: "", action: action, isStreaming: true)
        placeholder.mode = mode
        placeholder.capturedTarget = captured
        placeholder.retryRequest = userText
        placeholder.retryMode = mode
        messages.append(placeholder)
        scheduleAIPersist()

        aiTask = Task { [weak self] in
            guard let self else { return }
            let web = await self.resolveWebSearch(action: action,
                                                   userText: userText,
                                                   targetText: contextTargetText,
                                                   delegate: delegate) { [weak self] in
                guard let self, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                self.messages[idx].webState = .searching
                self.messages[idx].webNote = L("正在联网检索…")
            }
            if Task.isCancelled {
                self.finishAssistantPlaceholder(id: assistantID)
                return
            }
            if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                self.messages[idx].webSources = web.sources
                self.messages[idx].webState = web.state
                self.messages[idx].webNote = web.note
            }
            let built = await self.buildRequestContext(action: action,
                                                       userText: userText,
                                                       targetRange: contextRange,
                                                       attachments: resolvedAttachments,
                                                       includeAutoContext: includeAutoContext,
                                                       delegate: delegate,
                                                       webSources: web.sources)
            if Task.isCancelled {
                self.finishAssistantPlaceholder(id: assistantID)
                return
            }
            let system: String
            let prompt: String
            if let delegate {
                system = PromptTemplates.delegateSystemPrompt(delegate)
                prompt = PromptTemplates.delegateUserPrompt(delegate: delegate,
                                                            contextMarkdown: built.contextMarkdown,
                                                            userRequest: action == .chat ? userText : nil)
            } else if isPlan {
                system = PromptTemplates.planSystemPrompt()
                prompt = PromptTemplates.planUserPrompt(contextMarkdown: built.contextMarkdown, userRequest: userText)
            } else if action == .skill, let skill {
                system = PromptTemplates.skillSystemPrompt(skill)
                prompt = PromptTemplates.skillUserPrompt(skill: skill, contextMarkdown: built.contextMarkdown, userRequest: userText)
            } else if isAnswerOnly {
                system = PromptTemplates.answerOnlySystemPrompt()
                prompt = PromptTemplates.answerOnlyUserPrompt(contextMarkdown: built.contextMarkdown, userRequest: userText)
            } else {
                system = PromptTemplates.systemPrompt(for: action)
                prompt = PromptTemplates.userPrompt(action: action, contextMarkdown: built.contextMarkdown, userRequest: userText)
            }
            var wire: [ChatMessage] = []
            if action == .chat || isPlan { wire = history }
            wire.append(ChatMessage(role: .user, content: prompt, images: images))
            var accumulated = ""
            do {
                for try await chunk in provider.stream(system: system, messages: wire) {
                    if Task.isCancelled { break }
                    accumulated += chunk
                    if !isPlan, let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                        self.messages[idx].text = accumulated
                    }
                }
                if Task.isCancelled {
                    self.finishAssistantPlaceholder(id: assistantID)
                    return
                }
                let finalText = web.sources.isEmpty
                    ? accumulated
                    : WebMarkers.sanitize(accumulated, sourceCount: web.sources.count)
                self.completeAIResponse(id: assistantID,
                                        accumulated: finalText,
                                        action: action,
                                        isPlan: isPlan,
                                        contextMarkdown: built.contextMarkdown,
                                        userRequest: userText,
                                        targetText: targetTextForApply,
                                        applyRange: applyRange,
                                        revisionAtRequest: revisionAtRequest,
                                        sectionIDsAtRequest: sectionIDsAtRequest,
                                        captured: captured,
                                        skill: skill,
                                        manifest: built.manifest,
                                        delegate: delegate)
            } catch is CancellationError {
                self.finishAssistantPlaceholder(id: assistantID)
                return
            } catch {
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].isStreaming = false
                    self.messages[idx].errorText = self.friendlyError(error)
                }
            }
            self.isStreamingAI = false
            self.aiTask = nil
            self.scheduleAIPersist()
        }
    }

    /// 联网检索 / 上下文构建期间被取消：把占位的气泡收尾，不留下「正在联网」。
    private func finishAssistantPlaceholder(id: String) {
        if let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].isStreaming = false
            if messages[idx].text.isEmpty { messages[idx].text = L("已停止") }
            if messages[idx].webState == .searching {
                messages[idx].webState = .failed
                messages[idx].webNote = L("已停止联网检索。")
            }
        }
        isStreamingAI = false
        aiTask = nil
        scheduleAIPersist()
    }

    private func completeAIResponse(id: String,
                                    accumulated: String,
                                    action: AIAction,
                                    isPlan: Bool,
                                    contextMarkdown: String,
                                    userRequest: String,
                                    targetText: String,
                                    applyRange: NSRange,
                                    revisionAtRequest: Int,
                                    sectionIDsAtRequest: [String],
                                    captured: AICapturedTarget?,
                                    skill: AISkill? = nil,
                                    manifest: SentContextManifest,
                                    delegate: QuickDelegate? = nil) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx].isStreaming = false
        if isPlan {
            if let draft = AIPlanParser.parse(accumulated) {
                let steps = draft.steps.map { AIPlanStep(title: $0.title, detail: $0.detail, kind: $0.kind) }
                messages[idx].plan = AIPlan(title: draft.title, intro: draft.intro, steps: steps, state: .ready,
                                            userRequest: userRequest, contextMarkdown: contextMarkdown, target: captured)
                messages[idx].text = draft.intro
                messages[idx].action = .chat
            } else {
                messages[idx].text = accumulated
                messages[idx].errorText = L("模型没有按计划格式返回，已按普通回复显示。")
            }
            return
        }
        if action == .skill {
            let replacement = sanitizeAIOutput(accumulated, manifest: manifest).trimmingCharacters(in: .whitespacesAndNewlines)
            if replacement.isEmpty {
                messages[idx].text = accumulated
                messages[idx].errorText = L("模型返回的内容为空。")
                return
            }
            messages[idx].suggestion = Suggestion(action: .skill,
                                                  originalText: targetText,
                                                  replacement: replacement,
                                                  usedNoteIDs: [],
                                                  explanation: "",
                                                  rangeLocation: applyRange.location,
                                                  rangeLength: applyRange.length,
                                                  revision: revisionAtRequest,
                                                  sectionIDs: sectionIDsAtRequest,
                                                  titleOverride: skill?.displayName ?? L("技能"),
                                                  skillID: skill?.id,
                                                  manifest: manifest)
            messages[idx].text = ""
            return
        }
        if action.isRewrite {
            if let draft = SuggestionParser.parse(accumulated) {
                let replacement = SuggestionParser.sanitizeCitations(in: draft.replacement, manifest: manifest).trimmingCharacters(in: .whitespacesAndNewlines)
                if replacement.isEmpty {
                    messages[idx].text = accumulated
                    messages[idx].errorText = L("模型返回的改写内容为空。")
                    return
                }
                let used = draft.usedNoteIDs.filter { manifest.noteIDs.contains($0) }
                messages[idx].suggestion = Suggestion(action: action,
                                                      originalText: targetText,
                                                      replacement: replacement,
                                                      usedNoteIDs: used,
                                                      explanation: draft.explanation,
                                                      rangeLocation: applyRange.location,
                                                      rangeLength: applyRange.length,
                                                      revision: revisionAtRequest,
                                                      sectionIDs: sectionIDsAtRequest,
                                                      manifest: manifest)
                messages[idx].text = draft.explanation.isEmpty ? L("建议已生成") : draft.explanation
            } else {
                messages[idx].text = accumulated
                messages[idx].errorText = L("模型没有按建议格式返回，已按普通回复显示（无法一键应用）。")
            }
        } else {
            messages[idx].text = sanitizeAIOutput(accumulated, manifest: manifest)
        }
    }

    func stopStreaming() {
        guard isStreamingAI else { return }
        aiTask?.cancel()
        aiTask = nil
        for index in messages.indices {
            if var plan = messages[index].plan, plan.state == .running {
                for stepIdx in plan.steps.indices where plan.steps[stepIdx].status == .running {
                    plan.steps[stepIdx].status = plan.steps[stepIdx].output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .pending : .done
                }
                plan.state = .stopped
                messages[index].plan = plan
                messages[index].isStreaming = false
                messages[index].errorText = L("已停止")
                continue
            }
            guard messages[index].isStreaming else { continue }
            messages[index].isStreaming = false
            if messages[index].text.isEmpty {
                messages[index].text = L("已停止")
            } else if messages[index].action?.isRewrite == true && messages[index].suggestion == nil {
                messages[index].errorText = L("已停止生成")
            }
        }
        isStreamingAI = false
        scheduleAIPersist()
    }

    func acceptSuggestion(messageID: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
        guard var suggestion = messages[idx].suggestion, suggestion.status == .pending else { return }
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let ok = activeEditor.applySuggestion(replacement: suggestion.replacement,
                                        in: NSRange(location: suggestion.rangeLocation, length: suggestion.rangeLength),
                                        expectedRevision: suggestion.revision,
                                        originalText: suggestion.originalText,
                                        notesByID: notesByID,
                                        citations: suggestion.manifest?.citationsByNoteID() ?? [:])
        if ok {
            suggestion.status = .accepted
            messages[idx].suggestion = suggestion
            if !suggestion.explanation.isEmpty {
                messages[idx].text = suggestion.explanation
            }
            statusText = L("正在保存…")
        } else {
            suggestion.status = .stale
            messages[idx].suggestion = suggestion
            messages[idx].errorText = L("正文或资料已发生变化，这条建议已失效，请重新生成。")
        }
        scheduleAIPersist()
    }

    func rejectSuggestion(messageID: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
        guard var suggestion = messages[idx].suggestion, suggestion.status == .pending else { return }
        suggestion.status = .rejected
        messages[idx].suggestion = suggestion
        scheduleAIPersist()
    }

    func insertCitation(noteID: String) {
        insertCitation(noteID: noteID, excerpt: nil, locator: nil)
    }

    func insertCitation(noteID: String, excerpt: String?, locator: CitationLocator?) {
        guard canEditWritingDocument else { return }
        let note = notes.first(where: { $0.id == noteID }) ?? researchStore.load(id: noteID)
        guard let note else { return }
        if activeEditor.insertCitation(note, excerpt: excerpt, locator: locator) {
            DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
        }
    }

    /// 在当前光标插入待补出处占位（从菜单或浮层调用）。
    func insertPendingSourceMarker() {
        guard canEditWritingDocument else { return }
        if activeEditor.insertPendingSourceMarker() {
            DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
        }
    }

    // MARK: - Focus mode

    func toggleSidebar() {
        withAnimation(.easeOut(duration: 0.2)) { sidebarVisible.toggle() }
    }

    func setTheme(_ name: ThemeName) {
        var s = settings
        s.theme = name
        applySettings(s)
    }

    func cycleTheme() {
        let all = ThemeName.allCases
        let index = all.firstIndex(of: settings.theme) ?? 0
        setTheme(all[(index + 1) % all.count])
    }

    func toggleAIPanel() {
        if aiPanelVisible { voiceInput.cancel() }
        withAnimation(.easeOut(duration: 0.2)) { aiPanelVisible.toggle() }
        if aiPanelVisible, ollamaState == .unknown {
            Task { await refreshOllama() }
        }
    }

    /// 打开设置，可指定初始分类（例如从 AI 栏技能菜单跳到「AI 技能」）。
    func openSettings(page: SettingsPage? = nil) {
        requestedSettingsPage = page
        topBarVisible = true
        settingsVisible = true
    }

    func toggleFocus() {
        if isFocusMode { exitFocus() } else { enterFocus() }
    }

    func enterFocus() {
        guard !isFocusMode, canEnterFocus else { return }
        if isSplitView { saveEditorNow() }
        flushNoteDraftIfNeeded()
        if !isNoteWorkspace, workspace == .outline {
            switchMainMode(.writing)
        }
        focusBarTask?.cancel()
        focusBarTask = nil
        isFocusOutlineVisible = false
        topBarsHideTask?.cancel()
        topBarsHideTask = nil
        topBarVisible = true
        withAnimation(.easeOut(duration: UIAssets.focusTransition)) {
            isFocusMode = true
            focusBarVisible = false
        }
        focus.enter()
        focusTopInset = focus.topSafeInset
        DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
    }

    func exitFocus() {
        guard isFocusMode else { return }
        focusBarTask?.cancel()
        focusBarTask = nil
        isFocusOutlineVisible = false
        withAnimation(.easeOut(duration: 0.2)) {
            isFocusMode = false
            focusBarVisible = false
        }
        focus.exit()
        focusTopInset = 0
        DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
    }

    func toggleFocusOutline() {
        // 专注态大纲来自写作项目的章节树，资料区不显示。
        guard isFocusMode, !isNoteWorkspace else { return }
        withAnimation(.easeOut(duration: 0.18)) { isFocusOutlineVisible.toggle() }
    }

    func closeFocusOutline() {
        withAnimation(.easeOut(duration: 0.18)) { isFocusOutlineVisible = false }
    }

    func handleEscape() -> Bool {
        guard isFocusMode else { return false }
        exitFocus()
        return true
    }

    private func handleMouseMoved(_ event: NSEvent) {
        // 悬停提示：鼠标一旦离开对应控件的 frame（例如被菜单/窗口切换打断），立即收起。
        if let tip = hoverTip, let win = event.window {
            let screenPoint = win.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
            if !tip.rect.insetBy(dx: -6, dy: -6).contains(screenPoint) {
                hoverTip = nil
            }
        }

        // Word 式顶部自动隐藏：鼠标离开窗口顶部后，第一排导航栏（项目菜单 / 视图切换 / 主题 / 专注 / AI / 设置）、
        // 系统菜单栏（Quill / 文件 / 编辑 …）与红绿灯标题栏按钮一起收起；第二排文档工具栏始终保留。
        // 鼠标移回屏幕/窗口顶沿时恢复；唤回热区保留得很窄，避免操作第二排工具栏时误把顶部顶出来。
        if !isFocusMode && !settingsVisible && settings.autoHideTopBars,
           let win = focus.window, win.isVisible, win.attachedSheet == nil {
            let point: NSPoint
            if event.window === win {
                point = event.locationInWindow
            } else {
                // 鼠标移到系统菜单栏等非主窗口区域时，事件坐标不属于主窗口。
                point = win.convertPoint(fromScreen: NSEvent.mouseLocation)
            }
            let h = win.frame.height
            let y = point.y
            let keepVisibleZone = h - UIAssets.topBarHeight - 8
            let revealZone = h - 10
            if topBarVisible {
                if y >= keepVisibleZone {
                    topBarsHideTask?.cancel()
                    topBarsHideTask = nil
                } else if topBarsHideTask == nil {
                    topBarsHideTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 550_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run { self?.topBarVisible = false }
                    }
                }
            } else if y >= revealZone {
                topBarsHideTask?.cancel()
                topBarsHideTask = nil
                withAnimation(.easeOut(duration: 0.16)) { topBarVisible = true }
            }
        }

        guard isFocusMode, event.window != nil || focus.window != nil else { return }
        let point = event.locationInWindow
        // 全屏底栏：鼠标移到底部时出现，离开底部后自动收起；停在底栏上操作时不会收起。
        if point.y <= 120 {
            focusBarTask?.cancel()
            focusBarTask = nil
            if !focusBarVisible {
                withAnimation(.easeOut(duration: 0.18)) { focusBarVisible = true }
            }
        } else if focusBarVisible && focusBarTask == nil {
            focusBarTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.isFocusMode else { return }
                    withAnimation(.easeOut(duration: 0.2)) { self.focusBarVisible = false }
                }
            }
        }
        if workspace == .writing {
            if point.x <= 3 {
                if !isFocusOutlineVisible, edgeShowTask == nil {
                    edgeShowTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        if Task.isCancelled { return }
                        await MainActor.run {
                            guard let self else { return }
                            if self.isFocusMode { self.toggleFocusOutline() }
                            self.edgeShowTask = nil
                        }
                    }
                }
            } else if point.x > 14 {
                edgeShowTask?.cancel()
                edgeShowTask = nil
            }
        }
    }

    // MARK: - Sample project

    /// 示例资料写入当前工程唯一的资料库，不再创建独立的「写作示例资料」项目。
    private func ensureSampleNotes() {
        guard let library = try? researchStore.loadLibrary() else { return }
        let pid = library.id
        func readingSample(id: String, title: String, excerpt: String, annotation: String) -> Note {
            Note(id: id, title: L(title), project: pid, folder: "读书笔记",
                 body: annotation.isEmpty ? L(excerpt) : L(excerpt) + "\n\n" + L(annotation))
        }
        let samples: [Note] = [
            readingSample(id: "note_sample_1", title: "深度工作",
                          excerpt: "深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺，同时也越来越有价值。",
                          annotation: "注意力是当下最稀缺的生产资料。"),
            readingSample(id: "note_sample_2", title: "思考，快与慢",
                          excerpt: "系统一快速、自动地运行，系统二则缓慢、费力，需要集中注意力。",
                          annotation: "写作时需要主动调动系统二，避免被直觉牵着走。"),
            readingSample(id: "note_sample_3", title: "娱乐至死",
                          excerpt: "媒介的形式会塑造我们思考的方式，而不只是承载内容。",
                          annotation: "长文的结构本身也在塑造读者的注意力。"),
            readingSample(id: "note_sample_4", title: "写作这回事",
                          excerpt: "写作是心灵感应，作者把画面清晰地传递给读者。",
                          annotation: "具体的细节比抽象的概括更有力量。"),
            readingSample(id: "note_sample_5", title: "金字塔原理",
                          excerpt: "结论先行，以上统下，归类分组，逻辑递进。",
                          annotation: "非虚构写作的段落也可以遵循这个顺序。"),
            readingSample(id: "note_sample_6", title: "文心",
                          excerpt: "写作是把思想用文字表达出来，须先有清晰的思考，才有清楚的文字。",
                          annotation: "想清楚再写，比边写边想更省力。"),
            Note(id: "note_sample_clip", title: L("注意力经济：为什么注意力成了最稀缺的资源"), project: pid, folder: "收录",
                 body: L("当平台把用户的停留时长当作商品来交易，专注就从一个个人选择问题，变成了一场不对称的争夺。") + "\n\n" + L("可以放在第一章开头，用来说明注意力如何被一步步商品化。")),
            Note(id: "note_sample_daily", title: L("读《深度工作》时的三个疑问"), project: pid, folder: "日常笔记",
                 body: L("第一，深度工作时间一定要靠整块时间吗？第二，碎片时间能不能用来做收集和整理，而不是写作？第三，如何衡量一天的深度工作是否达标？")),
        ]
        var changed = false
        for (index, sample) in samples.enumerated() {
            var note = sample
            note.createdAt = Date().addingTimeInterval(-Double(index) * 3600)
            if let existing = notes.first(where: { $0.id == sample.id }) {
                if existing.project != pid || existing.folder != sample.folder || existing.title != sample.title {
                    var moved = existing
                    moved.project = pid
                    moved.folder = sample.folder
                    moved.title = sample.title
                    _ = try? researchStore.save(moved)
                    changed = true
                }
            } else {
                _ = try? researchStore.save(note)
                changed = true
            }
        }
        if changed {
            researchProjects = (try? researchStore.loadProjects()) ?? researchProjects
            notes = (try? researchStore.loadAll()) ?? notes
        }
        currentResearchID = pid
        currentResearchFolder = ""
        reloadResearchFolders()
        persistResearchSelection()
    }

    private func sampleRichDoc(title: String, paragraphs: [String], quote: String? = nil, citationParagraph: [TextRun]? = nil) -> RichDoc {
        var items: [Paragraph] = []
        items.append(Paragraph(style: .h1, text: title))
        for text in paragraphs {
            items.append(Paragraph(style: .body, text: text))
        }
        if let quote {
            items.append(Paragraph(style: .quote, text: quote))
        }
        if let citationParagraph {
            items.append(Paragraph(style: .body, runs: citationParagraph))
        }
        return RichDoc(paragraphs: items)
    }

    func loadSampleProject() async {
        flushAllNow()
        if currentWork == nil {
            do {
                let info = try WorkStore.create(in: libraryRoot, name: L("示例工程"))
                refreshWorks()
                openWork(info, announce: false)
            } catch {
                statusText = LF("载入示例失败：%@", error.localizedDescription)
                return
            }
        }
        ensureSampleNotes()
        do {
            let store = try ProjectStore.create(in: layout, name: L("写作示例：注意力与长文"))
            let s1 = OutlineNode(title: L("第一章 深度工作的价值"), kind: .section, synopsis: L("从注意力稀缺谈起，说明为什么深度工作值得付出。"), status: .draft, wordTarget: 700)
            let s2 = OutlineNode(title: L("第二章 分心之后"), kind: .section, synopsis: L("社交媒体与碎片信息如何切碎我们的思考。"), status: .draft, wordTarget: 700)
            let s3 = OutlineNode(title: L("第三章 从笔记到长文"), kind: .section, synopsis: L("把读书笔记变成长文论证的三个步骤。"), status: .revising, wordTarget: 900)
            let f1 = OutlineNode(title: L("第一卷 注意力为什么稀缺"), kind: .folder, children: [s1, s2])
            let f2 = OutlineNode(title: L("第二卷 写作的方法"), kind: .folder, children: [s3])
            let citeLabel = L("〔《深度工作》p.87〕")
            let citeExcerpt1 = L("深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺，同时也越来越有价值。")
            let doc1 = sampleRichDoc(
                title: L("第一章 深度工作的价值"),
                paragraphs: [
                    L("写作最奢侈的材料不是灵感，而是一段不被切断的时间。当手机在桌面上震动，当浏览器里还留着七个标签页，我们以为自己仍在思考，其实只是在不同任务之间来回切换。"),
                    L("切换是有成本的。每一次重新进入一段复杂论证，都需要把前文的线索重新拾起。碎片化的时间看起来很多，真正能推进一篇长文的却很少。"),
                ],
                quote: L("深度工作是一种在无干扰状态下进行专注职业活动的能力，这种能力正变得越来越稀缺，同时也越来越有价值。"),
                citationParagraph: [
                    TextRun(text: L("Newport 指出，专注本身就是一种需要训练的稀缺能力。")),
                    TextRun(text: citeLabel, attrs: InlineAttrs(citation: CitationRef(noteID: "note_sample_1", label: citeLabel, excerpt: citeExcerpt1, excerptHash: CitationExcerpt.hash(CitationExcerpt.normalize(citeExcerpt1))))),
                    TextRun(text: L("对写作者来说，保护注意力不只是提高效率，更是在保护观点的密度。")),
                ]
            )
            let citeLabel2 = L("〔《娱乐至死》p.42〕")
            let citeExcerpt2 = L("媒介的形式会塑造我们思考的方式，而不只是承载内容。")
            let doc2 = sampleRichDoc(
                title: L("第二章 分心之后"),
                paragraphs: [
                    L("分心不是意志力问题，而是环境设计问题。一个提示音足以打断正在形成的句子，一次“只看一眼”的刷新会带走刚建立起来的论证节奏。"),
                ],
                quote: citeExcerpt2,
                citationParagraph: [
                    TextRun(text: L("Postman 的提醒在今天依然成立：")),
                    TextRun(text: citeLabel2, attrs: InlineAttrs(citation: CitationRef(noteID: "note_sample_3", label: citeLabel2, excerpt: citeExcerpt2, excerptHash: CitationExcerpt.hash(CitationExcerpt.normalize(citeExcerpt2))))),
                    TextRun(text: L("我们选择用什么方式记录和阅读，也在悄悄决定自己能够想多远。")),
                ]
            )
            let citeLabel3 = L("〔《金字塔原理》p.18〕")
            let citeExcerpt3 = L("结论先行，以上统下，归类分组，逻辑递进。")
            let doc3 = sampleRichDoc(
                title: L("第三章 从笔记到长文"),
                paragraphs: [
                    L("不少人的笔记里躺着许多漂亮的句子，却从未变成自己的文章。问题往往不在于记得不够，而在于缺少一条把摘录、批注与论证连接起来的路径。"),
                    L("可以先从结论写起，再把支撑结论的材料挂在每个分论点下面。摘录负责提供证据，批注负责说明它与你的关系，正文负责把两者变成连续的推理。"),
                ],
                quote: citeExcerpt3,
                citationParagraph: [
                    TextRun(text: L("一条好的长文结构，应当让读者随时知道自己在论证的哪一步。")),
                    TextRun(text: citeLabel3, attrs: InlineAttrs(citation: CitationRef(noteID: "note_sample_5", label: citeLabel3, excerpt: citeExcerpt3, excerptHash: CitationExcerpt.hash(CitationExcerpt.normalize(citeExcerpt3))))),
                    TextRun(text: L("这也正是富文本标题与大纲视图存在的意义。")),
                ]
            )
            try store.saveDoc(doc1, sectionID: s1.id)
            try store.saveDoc(doc2, sectionID: s2.id)
            try store.saveDoc(doc3, sectionID: s3.id)
            try store.saveOutline([f1, f2])
            _ = try? store.makeSnapshot(outline: [f1, f2])
            projects = ProjectStore.listProjects(in: layout)
            openProject(id: store.projectID)
            await rebuildIndex()
        } catch {
            statusText = LF("载入示例失败：%@", error.localizedDescription)
        }
    }
}
