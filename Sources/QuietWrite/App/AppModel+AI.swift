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
import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import QuietWriteCore

/// 自动附带的上下文提示（Composer 顶部显示，不可单独编辑，发送前后可关闭）。
struct AIAutoContextChip: Identifiable, Equatable {
    let id: String
    let kind: AIContextKind
    let title: String
}

/// AI 写作副驾驶在 App 状态层的扩展：上下文条目、模型配置、会话持久化、计划执行、
/// 语音输入回调与把产出写回正文。推理与上下文协议在 `QuietWriteCore`。
extension AppModel {
    static let aiContextSectionLimit = 8000
    static let aiContextNoteLimit = 6000
    static let aiContextFileLimit = 12000
    static let aiContextTotalBudget = 24000
    static let aiContextMaxItems = 16

    // MARK: - Active model profile

    var activeChatConfig: ChatConfig {
        settings.activeChatProfile?.config ?? settings.chat
    }

    var activeChatKey: String {
        if let profile = settings.activeChatProfile {
            let own = KeychainStore.read(account: KeychainStore.chatKeyAccount(forProfile: profile.id))
            if !own.isEmpty { return own }
            if settings.chatProfiles.first?.id == profile.id {
                return KeychainStore.read(account: KeychainStore.chatKeyAccount)
            }
            return ""
        }
        return KeychainStore.read(account: KeychainStore.chatKeyAccount)
    }

    /// 启动时把旧版单一聊天 Key 迁移到第一个模型配置，旧账户保留兼容。
    func migrateLegacyChatKeyIfNeeded() {
        guard let first = settings.chatProfiles.first else {
            if !settings.chat.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let profile = ChatProfile(config: settings.chat)
                var s = settings
                s.chatProfiles = [profile]
                s.activeChatProfileID = profile.id
                applySettings(s)
                let legacy = KeychainStore.read(account: KeychainStore.chatKeyAccount)
                if !legacy.isEmpty {
                    _ = KeychainStore.save(legacy, account: KeychainStore.chatKeyAccount(forProfile: profile.id))
                }
            }
            return
        }
        let profileAccount = KeychainStore.chatKeyAccount(forProfile: first.id)
        guard KeychainStore.read(account: profileAccount).isEmpty else { return }
        let legacy = KeychainStore.read(account: KeychainStore.chatKeyAccount)
        guard !legacy.isEmpty else { return }
        _ = KeychainStore.save(legacy, account: profileAccount)
    }

    func profileKey(profileID: String) -> String {
        let own = KeychainStore.read(account: KeychainStore.chatKeyAccount(forProfile: profileID))
        if !own.isEmpty { return own }
        if settings.chatProfiles.first?.id == profileID {
            return KeychainStore.read(account: KeychainStore.chatKeyAccount)
        }
        return ""
    }

    @discardableResult
    func saveProfileKey(profileID: String, key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = KeychainStore.save(trimmed, account: KeychainStore.chatKeyAccount(forProfile: profileID))
        if settings.chatProfiles.first?.id == profileID {
            _ = KeychainStore.save(trimmed, account: KeychainStore.chatKeyAccount)
        }
        return ok
    }

    func profileDisplayLabel(_ profile: ChatProfile) -> String {
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? profile.providerName : "\(profile.providerName) · \(model)"
    }

    /// 切换当前使用的模型配置（底部模型菜单与设置页共用）。
    func selectChatProfile(id: String) {
        guard settings.chatProfiles.contains(where: { $0.id == id }) else { return }
        guard settings.activeChatProfileID != id else { return }
        var s = settings
        s.activeChatProfileID = id
        s.syncChatFromActiveProfile()
        applySettings(s)
        aiNotice = nil
    }

    /// 新建一套模型配置；默认设为当前。
    @discardableResult
    func addChatProfile(presetID: String,
                        name: String = "",
                        kind: ChatProviderKind? = nil,
                        baseURL: String? = nil,
                        model: String? = nil,
                        apiKey: String? = nil,
                        activate: Bool = true) -> String {
        let custom = ChatPreset.builtIn.first(where: { $0.id == ChatPreset.customID })!
        let preset = ChatPreset.builtIn.first(where: { $0.id == presetID }) ?? custom
        let resolvedKind = kind ?? preset.kind
        let rawBase = baseURL ?? preset.baseURL
        let trimmedBase = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = trimmedBase.isEmpty ? resolvedKind.defaultBaseURL : trimmedBase
        let trimmedModel = (model ?? preset.models.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = ChatProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                  presetID: preset.id,
                                  kind: resolvedKind,
                                  baseURL: resolvedBase,
                                  model: trimmedModel)
        var s = settings
        s.chatProfiles.append(profile)
        if activate || s.activeChatProfileID == nil {
            s.activeChatProfileID = profile.id
        }
        s.syncChatFromActiveProfile()
        applySettings(s)
        if let apiKey {
            if !saveProfileKey(profileID: profile.id, key: apiKey) {
                modelSettingsMessage = L("API Key 写入本机钥匙串失败，请检查钥匙串访问权限后重试")
            }
        }
        return profile.id
    }

    /// 更新已有模型配置（设置页编辑任意一套配置）。`apiKey == nil` 表示不修改已保存的 Key。
    @discardableResult
    func updateChatProfile(id: String,
                           name: String,
                           presetID: String,
                           kind: ChatProviderKind,
                           baseURL: String,
                           model: String,
                           apiKey: String? = nil,
                           activate: Bool = false) -> Bool {
        var s = settings
        guard let idx = s.chatProfiles.firstIndex(where: { $0.id == id }) else { return false }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = trimmedBase.isEmpty ? kind.defaultBaseURL : trimmedBase
        s.chatProfiles[idx].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        s.chatProfiles[idx].presetID = presetID
        s.chatProfiles[idx].kind = kind
        s.chatProfiles[idx].baseURL = resolvedBase
        s.chatProfiles[idx].model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if activate || s.activeChatProfileID == nil || !s.chatProfiles.contains(where: { $0.id == s.activeChatProfileID }) {
            s.activeChatProfileID = id
        }
        s.syncChatFromActiveProfile()
        applySettings(s)
        if let apiKey {
            return saveProfileKey(profileID: id, key: apiKey)
        }
        return true
    }

    func deleteChatProfile(id: String) {
        var s = settings
        guard s.chatProfiles.count > 1, let idx = s.chatProfiles.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = s.activeChatProfileID == id
        let wasFirst = idx == 0
        s.chatProfiles.remove(at: idx)
        KeychainStore.delete(account: KeychainStore.chatKeyAccount(forProfile: id))
        if wasActive || !s.chatProfiles.contains(where: { $0.id == s.activeChatProfileID }) {
            s.activeChatProfileID = s.chatProfiles.first?.id
        }
        s.syncChatFromActiveProfile()
        applySettings(s)
        if wasFirst, let first = s.chatProfiles.first {
            let own = KeychainStore.read(account: KeychainStore.chatKeyAccount(forProfile: first.id))
            _ = KeychainStore.save(own, account: KeychainStore.chatKeyAccount)
        }
    }

    // MARK: - Composer context

    var autoContextChips: [AIAutoContextChip] {
        guard !suppressAutoContextForNextSend,
              (hasActiveSession || isNoteWorkspace),
              activeEditor.textView != nil else { return [] }
        var chips: [AIAutoContextChip] = []
        if activeEditor.selectionLength > 0 {
            chips.append(AIAutoContextChip(id: "auto-selection", kind: .selection, title: LF("选区 %d 字", activeEditor.selectionLength)))
        } else {
            let paragraph = activeEditor.currentParagraphText.trimmingCharacters(in: .whitespacesAndNewlines)
            if paragraph.count >= 2 {
                chips.append(AIAutoContextChip(id: "auto-paragraph", kind: .selection, title: L("当前段落")))
            }
        }
        if isNoteWorkspace {
            let title = noteDraft?.displayTitle ?? ""
            if !title.isEmpty {
                chips.append(AIAutoContextChip(id: "auto-section", kind: .section, title: L("当前资料")))
            }
        } else if !currentSectionTitle.isEmpty {
            chips.append(AIAutoContextChip(id: "auto-section", kind: .section, title: LF("小节 · %@", currentSectionTitle)))
        }
        return chips
    }

    /// 移除自动上下文（只影响下一次发送）。
    func dismissAutoContext() {
        suppressAutoContextForNextSend = true
    }

    private func contextDedupeKey(_ item: AIContextItem) -> String {
        switch item.kind {
        case .selection, .clipboard:
            return item.kind.rawValue
        case .section, .outlineNode, .note:
            return "\(item.kind.rawValue)|\(item.referenceID ?? item.noteID ?? item.title)"
        case .material:
            return "material|\(item.noteID ?? "")|\(item.title)|\(item.content.prefix(48))"
        case .file:
            return "file|\(item.fileURL?.path ?? item.title)"
        case .image:
            return "image|\(item.title)|\(item.image?.data.count ?? 0)|\(item.thumbnailData?.count ?? 0)"
        case .message:
            return "message|\(item.referenceID ?? item.title)"
        }
    }

    func addContextItem(_ item: AIContextItem) {
        let key = contextDedupeKey(item)
        composerContext.removeAll { contextDedupeKey($0) == key }
        composerContext.append(item)
        while composerContext.count > Self.aiContextMaxItems {
            composerContext.removeFirst()
        }
        if aiNotice != nil { aiNotice = nil }
    }

    func removeContextItem(id: String) {
        composerContext.removeAll { $0.id == id }
    }

    func clearComposerContext() {
        composerContext = []
    }

    /// 把当前选区（无选区时退回当前段落）加入 AI 输入区，并展开 AI 栏（⌘U / 右键菜单）。
    func addSelectionToAIComposer() {
        revealAIPanel()
        addSelectionContext()
    }

    // MARK: - Skills

    /// 全部可用技能：内置技能在前，用户新建 / 导入的技能在后。
    var allSkills: [AISkill] {
        AISkillCatalog.builtIn + settings.customSkills
    }

    var activeSkill: AISkill? {
        skill(withID: activeSkillID)
    }

    func skill(withID id: String?) -> AISkill? {
        AISkillCatalog.skill(withID: id, custom: settings.customSkills)
    }

    func setActiveSkill(id: String?) {
        if let id, skill(withID: id) != nil {
            activeSkillID = id
            if aiNotice != nil { aiNotice = nil }
        } else {
            activeSkillID = nil
        }
    }

    func clearActiveSkill() {
        activeSkillID = nil
    }

    /// 新建自定义技能并设为当前待用技能；名称或指令为空时不保存。
    @discardableResult
    func addCustomSkill(name: String,
                        summary: String = "",
                        instruction: String,
                        symbolName: String = "wand.and.stars") -> AISkill? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedInstruction.isEmpty else {
            aiNotice = L("技能名称和指令不能为空。")
            return nil
        }
        let trimmedSymbol = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let skill = AISkill(name: trimmedName,
                            summary: trimmedSummary,
                            instruction: trimmedInstruction,
                            symbolName: trimmedSymbol.isEmpty ? "wand.and.stars" : trimmedSymbol,
                            isBuiltin: false)
        var s = settings
        s.customSkills.append(skill)
        applySettings(s)
        activeSkillID = skill.id
        aiNotice = nil
        return skill
    }

    func deleteCustomSkill(id: String) {
        var s = settings
        s.customSkills.removeAll { $0.id == id }
        applySettings(s)
        if activeSkillID == id { activeSkillID = nil }
    }

    /// 读取外部技能文件（JSON / .qwskill）并导入为自定义技能。
    @discardableResult
    func importSkill(from url: URL) -> AISkill? {
        guard let data = try? Data(contentsOf: url) else {
            aiNotice = LF("无法读取技能文件「%@」。", url.lastPathComponent)
            return nil
        }
        guard var skill = try? JSONDecoder().decode(AISkill.self, from: data), skill.isValid else {
            aiNotice = L("技能文件格式不正确：需要 JSON，至少包含 name 与 instruction（或 prompt）。")
            return nil
        }
        skill.isBuiltin = false
        skill.name = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        skill.summary = skill.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        skill.instruction = skill.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if skill.id.hasPrefix("builtin.") || self.skill(withID: skill.id) != nil {
            skill.id = IDGen.new("skill")
        }
        var s = settings
        s.customSkills.append(skill)
        applySettings(s)
        activeSkillID = skill.id
        aiNotice = nil
        statusText = LF("已导入技能「%@」", skill.displayName)
        return skill
    }

    func importSkillFileFromPanel() {
        let panel = NSOpenPanel()
        panel.title = L("导入外部技能")
        panel.message = L("选择技能 JSON 文件（.json 或 .qwskill）")
        panel.prompt = L("导入")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        var types: [UTType] = [.json]
        if let skillType = UTType(filenameExtension: "qwskill") {
            types.append(skillType)
        }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = importSkill(from: url)
    }

    func addSelectionContext() {
        guard activeEditor.textView != nil else {
            aiNotice = L("请先打开一节正文或一条资料。")
            return
        }
        let sel = activeEditor.selectedRange()
        if sel.length > 0 {
            let text = activeEditor.text(in: sel).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let (content, truncated) = trimToBudget(text, limit: Self.aiContextNoteLimit)
            addContextItem(AIContextItem(kind: .selection,
                                         title: LF("选区 · %d 字", text.count),
                                         subtitle: currentSectionTitle,
                                         content: content,
                                         truncated: truncated))
        } else {
            addCurrentParagraphContext()
        }
    }

    func addCurrentParagraphContext() {
        guard activeEditor.textView != nil else {
            aiNotice = L("请先打开一节正文或一条资料。")
            return
        }
        let paragraph = activeEditor.currentParagraphText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !paragraph.isEmpty else {
            aiNotice = L("当前段落还没有文字。")
            return
        }
        let (content, truncated) = trimToBudget(paragraph, limit: Self.aiContextNoteLimit)
        addContextItem(AIContextItem(kind: .selection,
                                     title: LF("当前段落 · %d 字", paragraph.count),
                                     subtitle: currentSectionTitle,
                                     content: content,
                                     truncated: truncated))
    }

    func addCurrentSectionContext() {
        if isNoteWorkspace {
            guard let note = noteDraft else {
                aiNotice = L("请先打开一条资料。")
                return
            }
            addContextItem(AIContextItem(kind: .section,
                                         title: note.displayTitle,
                                         subtitle: L("当前资料"),
                                         referenceID: note.id))
            return
        }
        let sectionID = sectionIDAtCursor() ?? currentSessionIDs.first
        guard let sectionID, !sectionID.isEmpty else {
            aiNotice = L("请先打开一节正文。")
            return
        }
        let node = OutlineTree.node(in: outline, id: sectionID) ?? node(id: selectedNodeID ?? "")
        let title = node?.title ?? currentSectionTitle
        guard !title.isEmpty else {
            aiNotice = L("请先打开一节正文。")
            return
        }
        addContextItem(AIContextItem(kind: .section,
                                     title: title,
                                     subtitle: L("小节 · 实时引用"),
                                     referenceID: sectionID))
    }

    func addOutlineContext(nodeID: String) {
        guard let target = OutlineTree.node(in: outline, id: nodeID) ?? node(id: nodeID) else {
            aiNotice = L("找不到这条大纲。")
            return
        }
        let path = OutlineTree.path(in: outline, to: target.id)?.map { $0.title } ?? [target.title]
        let subtitle = path.count > 1 ? path.dropLast().joined(separator: " / ") : (target.kind == .folder ? L("大纲文件夹") : L("小节大纲"))
        addContextItem(AIContextItem(kind: .outlineNode,
                                     title: target.title,
                                     subtitle: subtitle,
                                     referenceID: target.id))
    }

    func addNoteContext(noteID: String) {
        guard let note = notes.first(where: { $0.id == noteID }) ?? researchStore.load(id: noteID) else {
            aiNotice = L("找不到这条资料。")
            return
        }
        let byline = note.referenceByline + (note.referencePage.isEmpty ? "" : LF(" · 第 %@ 页", note.referencePage))
        addContextItem(AIContextItem(kind: .note,
                                     title: note.displayTitle,
                                     subtitle: byline,
                                     noteID: note.id,
                                     referenceID: note.id))
    }

    func addMaterialContext(_ snippet: RetrievedSnippet) {
        let trimmed = snippet.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let page = snippet.page.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = snippet.displayAuthor + (page.isEmpty ? "" : " · p.\(page)")
        let (content, truncated) = trimToBudget(trimmed, limit: Self.aiContextNoteLimit)
        addContextItem(AIContextItem(kind: .material,
                                     title: snippet.displayBook,
                                     subtitle: subtitle,
                                     content: content,
                                     noteID: snippet.noteID,
                                     referenceID: snippet.noteID,
                                     truncated: truncated))
    }

    func addMessageContext(messageID: String) {
        guard let message = messages.first(where: { $0.id == messageID }) else { return }
        var text = message.text
        if let plan = message.plan {
            var lines: [String] = [LF("写作计划：%@", plan.title)]
            if !plan.intro.isEmpty { lines.append(plan.intro) }
            for step in plan.steps where !step.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("【\(step.title)】\n\(step.output)")
            }
            text = lines.joined(separator: "\n\n")
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            aiNotice = L("这条消息还没有可引用的内容。")
            return
        }
        let (content, truncated) = trimToBudget(cleaned, limit: Self.aiContextNoteLimit)
        let preview = cleaned.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? cleaned
        let title = L("AI 回复 · ") + (preview.count > 14 ? String(preview.prefix(14)) + "…" : preview)
        addContextItem(AIContextItem(kind: .message,
                                     title: title,
                                     subtitle: message.role == .user ? L("你的提问") : L("AI 回复"),
                                     content: content,
                                     referenceID: message.id,
                                     truncated: truncated))
    }

    func addClipboardContext() {
        let pb = NSPasteboard.general
        if let string = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty {
            let (content, truncated) = trimToBudget(string, limit: Self.aiContextNoteLimit)
            addContextItem(AIContextItem(kind: .clipboard,
                                         title: LF("剪贴板文本 · %d 字", string.count),
                                         subtitle: L("剪贴板"),
                                         content: content,
                                         truncated: truncated))
            return
        }
        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            addImageAttachment(data: data, name: L("剪贴板图片"))
            return
        }
        aiNotice = L("剪贴板里没有可添加的文本或图片。")
    }

    // MARK: - Files & images

    private func trimToBudget(_ text: String, limit: Int) -> (text: String, truncated: Bool) {
        guard limit > 0 else { return ("", !text.isEmpty) }
        if text.count <= limit { return (text, false) }
        return (String(text.prefix(limit)) + L("\n…（内容过长，已截断）"), true)
    }

    private func readTextFile(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "rtf" || ext == "rtfd" {
            if let attr = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                return attr.string
            }
        }
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            return doc.string
        }
        if let data = try? Data(contentsOf: url) {
            if let utf8 = String(data: data, encoding: .utf8) {
                if !utf8.contains("\0") { return utf8 }
            }
            if ext == "rtf" || ext == "rtfd" || ext == "pdf" { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        return nil
    }

    func addFileAttachment(url: URL) {
        let attrs = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = attrs?.fileSize, size > 20_000_000 {
            aiNotice = LF("「%@」超过 20 MB，暂不支持作为上下文。", url.lastPathComponent)
            return
        }
        guard let raw = readTextFile(url) else {
            aiNotice = LF("无法读取「%@」：支持 Markdown、TXT、RTF 与 PDF 文本文件。", url.lastPathComponent)
            return
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            aiNotice = LF("「%@」里没有可读取的文字。", url.lastPathComponent)
            return
        }
        let (content, truncated) = trimToBudget(cleaned, limit: Self.aiContextFileLimit)
        let subtitle = LF("%d 字", cleaned.count) + (truncated ? L(" · 已截断") : "")
        addContextItem(AIContextItem(kind: .file,
                                     title: url.lastPathComponent,
                                     subtitle: subtitle,
                                     content: content,
                                     fileURL: url,
                                     truncated: truncated))
    }

    private func resizeCGImage(_ cg: CGImage, maxEdge: Int) -> CGImage? {
        let width = cg.width
        let height = cg.height
        let longest = max(width, height)
        guard longest > 0 else { return nil }
        let scale = min(1.0, Double(maxEdge) / Double(longest))
        let newWidth = max(1, Int((Double(width) * scale).rounded()))
        let newHeight = max(1, Int((Double(height) * scale).rounded()))
        guard let ctx = CGContext(data: nil,
                                  width: newWidth,
                                  height: newHeight,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return ctx.makeImage()
    }

    private func encodeJPEG(_ cg: CGImage, quality: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    func addImageAttachment(data: Data, name: String) {
        guard let image = NSImage(data: data) else {
            aiNotice = L("无法解析这张图片。")
            return
        }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            aiNotice = L("无法解析这张图片。")
            return
        }
        let longest = max(cg.width, cg.height)
        let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
        let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF])
        var payload: Data?
        var mime = "image/jpeg"
        if (isPNG || isJPEG), longest <= 1600, data.count <= 4_000_000 {
            payload = data
            mime = isPNG ? "image/png" : "image/jpeg"
        } else {
            if let resized = resizeCGImage(cg, maxEdge: 1600) {
                payload = encodeJPEG(resized, quality: 0.82)
            }
            if let first = payload, first.count > 4_000_000, let smaller = resizeCGImage(cg, maxEdge: 1200) {
                payload = encodeJPEG(smaller, quality: 0.7) ?? first
            }
            mime = "image/jpeg"
        }
        guard let finalData = payload, finalData.count <= 8_000_000 else {
            aiNotice = L("图片过大，压缩后仍超过 8 MB，请换一张较小的图片。")
            return
        }
        var thumb: Data? = nil
        if let thumbImage = resizeCGImage(cg, maxEdge: 96) {
            thumb = encodeJPEG(thumbImage, quality: 0.72)
        }
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(finalData.count), countStyle: .file)
        let chatImage = ChatImage(mimeType: mime, data: finalData)
        addContextItem(AIContextItem(kind: .image,
                                     title: name.isEmpty ? L("图片") : name,
                                     subtitle: "\(longest) px · \(sizeText)",
                                     image: chatImage,
                                     thumbnailData: thumb))
        if !ModelCapabilities.supportsVision(kind: activeChatConfig.kind, model: activeChatConfig.model) {
            aiNotice = LF("当前模型「%@」可能不支持图片；发送前请在底部模型菜单切换视觉模型。", activeChatConfig.model)
        }
    }

    func addDroppedFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"]
        if imageExts.contains(ext) {
            if let data = try? Data(contentsOf: url) {
                addImageAttachment(data: data, name: url.lastPathComponent)
            } else {
                aiNotice = LF("无法读取图片「%@」。", url.lastPathComponent)
            }
        } else {
            addFileAttachment(url: url)
        }
    }

    func addDroppedFiles(_ urls: [URL]) {
        for url in urls { addDroppedFile(url) }
    }

    func importFilesFromComposer() {
        let panel = NSOpenPanel()
        panel.title = L("添加文件")
        panel.message = L("选择作为上下文发给 AI 的文本或图片（Markdown / TXT / RTF / PDF / 图片）")
        panel.prompt = L("添加")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        var types: [UTType] = [.plainText, .pdf, .rtf, .image]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let markdown = UTType(filenameExtension: "markdown") { types.append(markdown) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK else { return }
        addDroppedFiles(panel.urls)
    }

    // MARK: - Resolving context for a request

    private func sectionIDAtCursor() -> String? {
        if let merged = activeEditor.currentMerged(), !merged.paragraphs.isEmpty, activeEditor.textView != nil {
            let loc = activeEditor.selectedRange().location
            var offset = 0
            for item in merged.paragraphs {
                let length = item.paragraph.utf16ContentLength
                if loc <= offset + length { return item.sectionID }
                offset += length + 1
            }
            return merged.paragraphs.last?.sectionID
        }
        if let sel = selectedNodeID, let n = node(id: sel), n.kind == .section { return n.id }
        return currentSessionIDs.first
    }

    func sectionMarkdown(_ sectionID: String) -> String {
        if isNoteWorkspace {
            if let doc = noteDraft?.doc {
                return doc.markdown(includeParagraphTags: false)
            }
            return RichDoc.fromPlainText(noteDraft?.bodyText ?? "").markdown(includeParagraphTags: false)
        }
        if let merged = activeEditor.currentMerged() {
            let paragraphs = merged.paragraphs.filter { $0.sectionID == sectionID }.map { $0.paragraph }
            if !paragraphs.isEmpty {
                return RichDoc(paragraphs: paragraphs).markdown(includeParagraphTags: false)
            }
        }
        if let doc = sectionDocs[sectionID] {
            return doc.markdown(includeParagraphTags: false)
        }
        return ""
    }

    func resolveAttachments(_ items: [AIContextItem]) -> [AIContextAttachment] {
        var result: [AIContextAttachment] = []
        var remaining = Self.aiContextTotalBudget
        for item in items where item.kind != .image {
            var title = item.title
            var content = item.content
            var noteID = item.noteID
            var limit = Self.aiContextNoteLimit
            switch item.kind {
            case .section:
                limit = Self.aiContextSectionLimit
                let sid = item.referenceID ?? ""
                if let n = OutlineTree.node(in: outline, id: sid) {
                    title = n.title
                }
                var text = isNoteWorkspace ? sectionMarkdown("") : sectionMarkdown(sid)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let n = OutlineTree.node(in: outline, id: sid),
                   !n.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    text = L("（本节尚无正文，仅有简介）\n") + n.synopsis
                }
                content = text
            case .outlineNode:
                let nid = item.referenceID ?? ""
                if let n = OutlineTree.node(in: outline, id: nid) ?? node(id: nid) {
                    title = n.title
                    var lines: [String] = []
                    let synopsis = n.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !synopsis.isEmpty { lines.append(LF("简介：%@", synopsis)) }
                    let children = n.children.map { "- \($0.title)\($0.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "：\($0.synopsis)")" }
                    if !children.isEmpty {
                        lines.append(L("包含内容：\n") + children.joined(separator: "\n"))
                        if n.children.count <= 6 {
                            for child in n.children where child.kind == .section {
                                let body = sectionMarkdown(child.id).trimmingCharacters(in: .whitespacesAndNewlines)
                                if !body.isEmpty {
                                    lines.append("【\(child.title)】\n" + String(body.prefix(1200)))
                                }
                            }
                        }
                    } else if n.kind == .section {
                        let body = sectionMarkdown(n.id).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !body.isEmpty { lines.append(body) }
                    }
                    content = lines.joined(separator: "\n\n")
                }
            case .note:
                limit = Self.aiContextNoteLimit
                let id = item.referenceID ?? item.noteID ?? ""
                if let note = notes.first(where: { $0.id == id }) ?? researchStore.load(id: id) {
                    title = note.displayTitle
                    noteID = note.id
                    var parts: [String] = []
                    var meta: [String] = [note.referenceByline]
                    if !note.referencePage.isEmpty { meta.append("p.\(note.referencePage)") }
                    let metaText = meta.filter { !$0.isEmpty }.joined(separator: " · ")
                    parts.append("《\(note.displayTitle)》" + (metaText.isEmpty ? "" : "（\(metaText)）"))
                    if let doc = note.doc {
                        let text = doc.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { parts.append(text) }
                    }
                    if parts.count == 1 {
                        let body = note.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !body.isEmpty { parts.append(body) }
                    }
                    content = parts.joined(separator: "\n\n")
                }
            case .material:
                limit = Self.aiContextNoteLimit
                if noteID == nil { noteID = item.referenceID }
                if item.subtitle.isEmpty == false {
                    title = "\(item.title)（\(item.subtitle)）"
                }
            case .file:
                limit = Self.aiContextFileLimit
                let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty, let url = item.fileURL, let raw = readTextFile(url) {
                    content = raw
                }
            case .selection, .message, .clipboard:
                limit = Self.aiContextNoteLimit
            case .image:
                continue
            }
            var body = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let perItem = trimToBudget(body, limit: limit)
            body = perItem.text
            var truncated = perItem.truncated || item.truncated
            if body.count > remaining {
                let cut = trimToBudget(body, limit: max(0, remaining))
                body = cut.text
                truncated = true
            }
            remaining = max(0, remaining - body.count)
            result.append(AIContextAttachment(kind: item.kind.label,
                                              title: title,
                                              content: body,
                                              noteID: noteID,
                                              truncated: truncated))
        }
        return result
    }

    func resolveImages(_ items: [AIContextItem]) -> [ChatImage] {
        Array(items.compactMap { $0.image }.prefix(4))
    }

    func contextSummaries(for items: [AIContextItem]) -> [AIContextChipSummary] {
        items.map { item in
            var summary = item.summary
            if item.truncated { summary.truncated = true }
            return summary
        }
    }

    func sanitizeAIOutput(_ text: String, manifest: SentContextManifest? = nil) -> String {
        if let manifest {
            return SuggestionParser.sanitizeCitations(in: text, manifest: manifest)
        }
        let known = Set(notes.map { $0.id })
        return SuggestionParser.sanitizeCitations(in: text, knownNoteIDs: known)
    }

    // MARK: - Conversations

    private var aiConversationStoreDir: URL {
        layout.hiddenDir
            .appendingPathComponent("ai", isDirectory: true)
    }

    /// 当前会话的作用域：资料区打开某条资料时为 research + noteID，否则为写作区 + 当前选中节点。
    private var currentAIConversationScope: AIConversationScope {
        if case .note(let id) = workspace {
            return AIConversationScope(area: "research", nodeID: id)
        }
        return AIConversationScope(area: "writing", nodeID: selectedNodeID)
    }

    func loadAIConversations() {
        guard currentWork != nil else { return }
        let store = AIConversationStore(directory: aiConversationStoreDir)
        let loaded = store.load()
        let all = loaded.conversations
        if let cid = loaded.currentID, let current = all.first(where: { $0.id == cid }), !current.messages.isEmpty {
            currentConversationID = current.id
            aiConversationTitle = current.title
            messages = current.messages
            archivedConversations = all.filter { $0.id != current.id }
        } else {
            currentConversationID = IDGen.new("conv")
            aiConversationTitle = L("新对话")
            messages = []
            archivedConversations = all
        }
        composerText = ""
        composerContext = []
        activeSkillID = nil
        suppressAutoContextForNextSend = false
        aiNotice = nil
        isStreamingAI = false
    }

    func saveAIConversations() {
        guard currentWork != nil else { return }
        let store = AIConversationStore(directory: aiConversationStoreDir)
        let currentID: String? = messages.isEmpty ? nil : currentConversationID
        var ordered: [AIConversation] = []
        if !messages.isEmpty {
            ordered.append(AIConversation(id: currentConversationID, title: aiConversationTitle, updatedAt: Date(), messages: messages, scope: currentAIConversationScope))
        }
        let rest = archivedConversations
            .filter { $0.id != currentConversationID }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(40)
        ordered.append(contentsOf: rest)
        do {
            try store.save(conversations: ordered, currentID: currentID)
        } catch {
            // 会话保存失败不影响写作；下次变更时会自动重试。
        }
    }

    func persistAIConversationsNow() {
        aiPersistTask?.cancel()
        aiPersistTask = nil
        saveAIConversations()
    }

    func scheduleAIPersist() {
        guard currentWork != nil else { return }
        aiPersistTask?.cancel()
        aiPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.saveAIConversations()
        }
    }

    func resetAIStateForWorkChange() {
        aiTask?.cancel()
        aiTask = nil
        aiPersistTask?.cancel()
        aiPersistTask = nil
        isStreamingAI = false
        messages = []
        archivedConversations = []
        currentConversationID = IDGen.new("conv")
        aiConversationTitle = L("新对话")
        composerText = ""
        composerContext = []
        activeSkillID = nil
        suppressAutoContextForNextSend = false
        aiNotice = nil
        voiceInput.cancel()
        voiceBaseText = ""
    }

    func updateConversationTitleIfNeeded(for userText: String) {
        let current = aiConversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.isEmpty || current == L("新对话") else { return }
        let firstLine = userText.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? userText
        let cleaned = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        aiConversationTitle = cleaned.count > 18 ? String(cleaned.prefix(18)) + "…" : cleaned
    }

    var aiConversationHistory: [AIConversation] {
        archivedConversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    func newConversation() {
        if isStreamingAI { stopStreaming() }
        if !messages.isEmpty {
            let current = AIConversation(id: currentConversationID, title: aiConversationTitle, updatedAt: Date(), messages: messages, scope: currentAIConversationScope)
            archivedConversations.removeAll { $0.id == currentConversationID }
            archivedConversations.insert(current, at: 0)
        }
        currentConversationID = IDGen.new("conv")
        aiConversationTitle = L("新对话")
        messages = []
        composerContext = []
        activeSkillID = nil
        aiNotice = nil
        scheduleAIPersist()
    }

    func switchConversation(id: String) {
        if isStreamingAI { stopStreaming() }
        guard id != currentConversationID,
              let target = archivedConversations.first(where: { $0.id == id }) else { return }
        var archived = archivedConversations.filter { $0.id != id }
        if !messages.isEmpty {
            let current = AIConversation(id: currentConversationID, title: aiConversationTitle, updatedAt: Date(), messages: messages, scope: currentAIConversationScope)
            archived.removeAll { $0.id == currentConversationID }
            archived.insert(current, at: 0)
        }
        archivedConversations = archived
        currentConversationID = target.id
        aiConversationTitle = target.title
        messages = target.messages
        composerContext = []
        activeSkillID = nil
        aiNotice = nil
        scheduleAIPersist()
    }

    func deleteConversation(id: String) {
        if id == currentConversationID {
            currentConversationID = IDGen.new("conv")
            aiConversationTitle = L("新对话")
            messages = []
            aiNotice = nil
        }
        archivedConversations.removeAll { $0.id == id }
        scheduleAIPersist()
    }

    func renameConversation(id: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if id == currentConversationID {
            aiConversationTitle = trimmed
        } else if let idx = archivedConversations.firstIndex(where: { $0.id == id }) {
            archivedConversations[idx].title = trimmed
        }
        scheduleAIPersist()
    }

    // MARK: - Messages & output actions

    func deleteMessage(id: String) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        if messages[idx].isStreaming { stopStreaming() }
        guard let currentIdx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages.remove(at: currentIdx)
        scheduleAIPersist()
    }

    func copyAIText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusText = L("已复制")
    }

    /// 重新生成一条普通对话 / 计划消息（移除原问答后按原请求重新发送）。
    func retryChat(messageID: String) {
        guard !isStreamingAI,
              let idx = messages.firstIndex(where: { $0.id == messageID }),
              messages[idx].role == .assistant,
              messages[idx].action == .chat,
              let request = messages[idx].retryRequest,
              !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let mode = messages[idx].retryMode ?? .standard
        if idx > 0, messages[idx - 1].role == .user {
            messages.remove(at: idx)
            messages.remove(at: idx - 1)
        } else {
            messages.remove(at: idx)
        }
        aiNotice = nil
        startAIRequest(action: .chat,
                       userText: request,
                       explicitTargetRange: nil,
                       attachments: [],
                       mode: mode,
                       includeAutoContext: mode != .answerOnly)
    }

    /// 把文本插入当前编辑器光标处（生成内容作为独立段落插入，支持书写撤销）。
    func insertAIText(_ text: String) {
        guard canEditWritingDocument else {
            aiNotice = L("请先打开一节正文或一条资料，再插入内容。")
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sanitized = sanitizeAIOutput(trimmed)
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        if activeEditor.insertGeneratedText(sanitized, notesByID: notesByID) {
            statusText = L("已插入正文")
            aiNotice = nil
            DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
        } else {
            aiNotice = L("插入失败：当前位置不可编辑。")
        }
    }

    private struct ResolvedTarget {
        let range: NSRange
        let originalText: String
        let revision: Int
        let sectionIDs: [String]
    }

    private func resolveTarget(_ captured: AICapturedTarget?) -> ResolvedTarget? {
        guard activeEditor.textView != nil else {
            aiNotice = L("请先打开要修改的正文或资料。")
            return nil
        }
        if let captured {
            let range = NSRange(location: captured.location, length: captured.length)
            guard range.location != NSNotFound, range.location >= 0,
                  activeEditor.docRevision == captured.revision,
                  activeEditor.text(in: range) == captured.originalText else {
                aiNotice = L("发起对话时的选区已经变化，无法替换；请重新选中文字后再试。")
                return nil
            }
            return ResolvedTarget(range: range,
                                  originalText: captured.originalText,
                                  revision: captured.revision,
                                  sectionIDs: captured.sectionIDs)
        }
        let sel = activeEditor.selectedRange()
        guard sel.length > 0 else {
            aiNotice = L("请先在正文中选中要替换的文字。")
            return nil
        }
        let sectionIDs: [String] = isNoteWorkspace ? (noteDraft.map { [$0.id] } ?? []) : currentSessionIDs
        return ResolvedTarget(range: sel,
                              originalText: activeEditor.text(in: sel),
                              revision: activeEditor.docRevision,
                              sectionIDs: sectionIDs)
    }

    /// 生成「替换选区」建议对象（校验目标范围是否仍然有效）。
    func makeSuggestionFromText(_ text: String, captured: AICapturedTarget?, title: String = L("替换选区")) -> Suggestion? {
        guard let target = resolveTarget(captured) else { return nil }
        let replacement = sanitizeAIOutput(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !replacement.isEmpty else { return nil }
        let known = Set(notes.map { $0.id })
        let used = CitationMarkup.segments(in: replacement) { _ in "" }
            .filter { !$0.noteID.isEmpty && known.contains($0.noteID) }
            .map { $0.noteID }
        return Suggestion(action: .improve,
                          originalText: target.originalText,
                          replacement: replacement,
                          usedNoteIDs: Array(Set(used)),
                          explanation: "",
                          rangeLocation: target.range.location,
                          rangeLength: target.range.length,
                          revision: target.revision,
                          sectionIDs: target.sectionIDs,
                          titleOverride: title)
    }

    /// 把 AI 产出写回发起对话时捕获的选区；没有捕获选区时替换当前正文选区。
    func replaceWithAIText(_ text: String, captured: AICapturedTarget?) {
        guard canEditWritingDocument else {
            aiNotice = L("请先打开一节正文或一条资料，再替换选区。")
            return
        }
        aiNotice = nil
        guard let target = resolveTarget(captured) else { return }
        let trimmed = sanitizeAIOutput(text).trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else {
            aiNotice = L("内容为空，无法替换。")
            return
        }
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let ok = activeEditor.applySuggestion(replacement: trimmed,
                                              in: target.range,
                                              expectedRevision: target.revision,
                                              originalText: target.originalText,
                                              notesByID: notesByID)
        if ok {
            statusText = L("已替换选区")
            DispatchQueue.main.async { [weak self] in self?.activeEditor.makeFirstResponder() }
        } else {
            aiNotice = L("正文或选区已变化，替换未执行；请重新选中后再试。")
        }
    }

    // MARK: - Sidebar / drag-drop context entry points

    /// 展开 AI 栏（从侧栏右键「作为上下文发给 AI」时使用）。
    func revealAIPanel() {
        guard !aiPanelVisible else { return }
        withAnimation(.easeOut(duration: 0.2)) { aiPanelVisible = true }
        if ollamaState == .unknown {
            Task { await refreshOllama() }
        }
    }

    /// 把一条资料加入上下文，并打开 AI 栏、预填解读请求。
    func askAIAboutNote(noteID: String) {
        addNoteContext(noteID: noteID)
        revealAIPanel()
        if composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            composerText = L("请解读这份资料：概括要点与可引用的观点，并说明可以怎样用在我的写作中。")
        }
    }

    /// 把大纲中的一个节点（小节或卷）加入上下文，并预填梳理请求。
    func askAIAboutNode(nodeID: String) {
        addOutlineContext(nodeID: nodeID)
        revealAIPanel()
        if composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            composerText = L("请帮我梳理这一部分的思路：现有内容的要点、可以展开的论点，以及还需要补充的材料。")
        }
    }

    /// 把资料文件夹（含子文件夹）里的资料打包成一条上下文。
    func addResearchFolderContext(folder: String, projectID: String? = nil) {
        let pid = projectID ?? currentResearchID
        let prefix = folder + "/"
        let matched = notes.filter { note in
            guard note.project == pid else { return false }
            if folder.isEmpty { return true }
            return note.folder == folder || note.folder.hasPrefix(prefix)
        }
        guard !matched.isEmpty else {
            aiNotice = L("这个文件夹里还没有资料。")
            return
        }
        if matched.count == 1 {
            addNoteContext(noteID: matched[0].id)
            revealAIPanel()
            return
        }
        var parts: [String] = []
        for note in matched.prefix(24) {
            var body = ""
            if let doc = note.doc {
                body = doc.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if body.isEmpty {
                body = note.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let clipped = trimToBudget(body, limit: 800).text
            parts.append("《\(note.displayTitle)》（\(note.referenceByline)）\n\(clipped)")
        }
        let joined = parts.joined(separator: "\n\n")
        let (content, truncated) = trimToBudget(joined, limit: Self.aiContextFileLimit)
        let title = folder.isEmpty ? LF("资料库 · %@", currentResearchName) : LF("资料文件夹 · %@", folder)
        addContextItem(AIContextItem(kind: .material,
                                     title: title,
                                     subtitle: LF("%d 条资料", matched.count),
                                     content: content,
                                     truncated: truncated))
        revealAIPanel()
    }

    func addDroppedText(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else { return }
        let (content, truncated) = trimToBudget(cleaned, limit: Self.aiContextNoteLimit)
        addContextItem(AIContextItem(kind: .clipboard,
                                     title: LF("文本 · %d 字", cleaned.count),
                                     subtitle: L("拖入的内容"),
                                     content: content,
                                     truncated: truncated))
        revealAIPanel()
    }

    /// Composer 接收到拖入的字符串载荷：资料 / 文件夹 / 大纲节点 / 纯文本。
    func handleDroppedStrings(_ items: [String]) {
        for raw in items {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if text.hasPrefix("ai-note:") {
                addNoteContext(noteID: String(text.dropFirst("ai-note:".count)))
                revealAIPanel()
            } else if text.hasPrefix("ai-folder:") {
                addResearchFolderContext(folder: String(text.dropFirst("ai-folder:".count)))
            } else if let existingNote = notes.first(where: { $0.id == text }) {
                addNoteContext(noteID: existingNote.id)
                revealAIPanel()
            } else if OutlineTree.node(in: outline, id: text) != nil || node(id: text) != nil {
                addOutlineContext(nodeID: text)
                revealAIPanel()
            } else {
                addDroppedText(text)
            }
        }
    }

    /// 底部模型菜单里直接选择本机 Ollama 模型。
    func selectOllamaModel(_ name: String) {
        if let existing = settings.chatProfiles.first(where: { $0.kind == .ollama && $0.model == name }) {
            selectChatProfile(id: existing.id)
        } else if let active = settings.activeChatProfile, active.kind == .ollama {
            updateChatProfile(id: active.id,
                              name: active.name,
                              presetID: ChatPreset.ollamaID,
                              kind: .ollama,
                              baseURL: ChatProviderKind.ollama.defaultBaseURL,
                              model: name)
        } else {
            addChatProfile(presetID: ChatPreset.ollamaID, model: name)
        }
    }

    // MARK: - Interaction mode & voice

    func setAIMode(_ mode: AIInteractionMode) {
        guard settings.aiMode != mode else { return }
        var s = settings
        s.aiMode = mode
        applySettings(s)
    }

    func toggleVoiceInput() {
        if voiceInput.isBusy {
            voiceInput.stop()
        } else {
            voiceBaseText = composerText
            voiceInput.start()
        }
    }

    func setupVoiceCallbacks() {
        voiceInput.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor in
                guard let self else { return }
                self.composerText = self.voiceBaseText + text
            }
        }
    }

    func clearAINotice() {
        aiNotice = nil
    }

    // MARK: - Plan execution

    func planSummaryText(_ plan: AIPlan) -> String {
        var lines: [String] = [L("请基于下面的计划调整后再重新规划："), LF("标题：%@", plan.title)]
        if !plan.intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(LF("说明：%@", plan.intro))
        }
        for (index, step) in plan.steps.enumerated() {
            let detail = step.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("\(index + 1). [\(step.kind.title)] \(step.title)" + (detail.isEmpty ? "" : " — \(detail)"))
        }
        return lines.joined(separator: "\n")
    }

    func togglePlanStep(messageID: String, stepID: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }),
              var plan = messages[idx].plan,
              plan.state != .running,
              let stepIdx = plan.steps.firstIndex(where: { $0.id == stepID }),
              plan.steps[stepIdx].status != .done else { return }
        plan.steps[stepIdx].selected.toggle()
        plan.steps[stepIdx].status = plan.steps[stepIdx].selected ? .pending : .skipped
        plan.steps[stepIdx].errorText = nil
        if plan.state == .done || plan.state == .stopped { plan.state = .ready }
        messages[idx].plan = plan
        scheduleAIPersist()
    }

    /// 按计划逐步执行（流式），只运行已勾选且未完成的步骤；不会自动改稿。
    func executePlan(messageID: String) {
        guard !isStreamingAI,
              let msgIdx = messages.firstIndex(where: { $0.id == messageID }),
              var plan = messages[msgIdx].plan else { return }
        guard plan.state != .running else { return }
        aiNotice = nil
        var hasWork = false
        for i in plan.steps.indices {
            if !plan.steps[i].selected {
                if plan.steps[i].status == .pending || plan.steps[i].status == .failed {
                    plan.steps[i].status = .skipped
                    plan.steps[i].errorText = nil
                }
            } else if plan.steps[i].status == .skipped {
                plan.steps[i].status = .pending
                plan.steps[i].errorText = nil
                hasWork = true
            } else if plan.steps[i].status != .done {
                plan.steps[i].status = .pending
                plan.steps[i].errorText = nil
                hasWork = true
            }
        }
        guard hasWork else {
            if let idx = messages.firstIndex(where: { $0.id == messageID }), var current = messages[idx].plan {
                let runnable = current.steps.filter { $0.selected && $0.status != .skipped }
                if !runnable.isEmpty && runnable.allSatisfy({ $0.status == .done }) {
                    current.state = .done
                    messages[idx].plan = current
                    scheduleAIPersist()
                }
            }
            return
        }
        guard let provider = validateChatReady(appendToMessages: true) else { return }
        guard let safeIdx = messages.firstIndex(where: { $0.id == messageID }) else { return }
        plan.state = .running
        messages[safeIdx].plan = plan
        messages[safeIdx].errorText = nil
        isStreamingAI = true
        scheduleAIPersist()

        let existingContext = plan.contextMarkdown
        let targetRange = plan.target.map { NSRange(location: $0.location, length: $0.length) } ?? activeEditor.contextTargetRange()
        let userRequest = plan.userRequest
        let stepCount = plan.steps.count

        aiTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var contextMarkdown = existingContext
            if contextMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let built = await self.buildRequestContext(action: .chat,
                                                           userText: userRequest,
                                                           targetRange: targetRange,
                                                           attachments: [],
                                                           includeAutoContext: true)
                contextMarkdown = built.contextMarkdown
                if let idx = self.messages.firstIndex(where: { $0.id == messageID }),
                   self.messages[idx].plan != nil {
                    self.messages[idx].plan?.contextMarkdown = contextMarkdown
                }
            }
            if Task.isCancelled {
                self.finishPlanRun(messageID: messageID, aborted: true)
                return
            }
            for stepIdx in 0..<stepCount {
                if Task.isCancelled { break }
                guard let idx = self.messages.firstIndex(where: { $0.id == messageID }),
                      var currentPlan = self.messages[idx].plan,
                      stepIdx < currentPlan.steps.count else { break }
                let step = currentPlan.steps[stepIdx]
                guard step.selected, step.status == .pending || step.status == .failed else { continue }
                currentPlan.steps[stepIdx].status = .running
                currentPlan.steps[stepIdx].output = ""
                currentPlan.steps[stepIdx].errorText = nil
                self.messages[idx].plan = currentPlan
                self.scheduleAIPersist()

                let completed: [(title: String, output: String)] = currentPlan.steps.prefix(stepIdx).compactMap { s in
                    guard s.status == .done else { return nil }
                    let out = s.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    return out.isEmpty ? nil : (title: s.title, output: out)
                }
                let prompt = PromptTemplates.planStepUserPrompt(planTitle: currentPlan.title,
                                                                stepTitle: step.title,
                                                                stepDetail: step.detail,
                                                                kind: step.kind,
                                                                completed: completed,
                                                                contextMarkdown: contextMarkdown,
                                                                userRequest: currentPlan.userRequest)
                var accumulated = ""
                do {
                    for try await chunk in provider.stream(system: PromptTemplates.planStepSystemPrompt(),
                                                           messages: [ChatMessage(role: .user, content: prompt)]) {
                        if Task.isCancelled { break }
                        accumulated += chunk
                        if let runIdx = self.messages.firstIndex(where: { $0.id == messageID }),
                           var p = self.messages[runIdx].plan, stepIdx < p.steps.count {
                            p.steps[stepIdx].output = accumulated
                            self.messages[runIdx].plan = p
                        }
                    }
                    if Task.isCancelled { break }
                    if let runIdx = self.messages.firstIndex(where: { $0.id == messageID }),
                       var p = self.messages[runIdx].plan, stepIdx < p.steps.count {
                        let trimmed = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
                        p.steps[stepIdx].output = accumulated
                        if trimmed.isEmpty {
                            p.steps[stepIdx].status = .failed
                            p.steps[stepIdx].errorText = L("模型返回了空内容")
                        } else {
                            p.steps[stepIdx].status = .done
                        }
                        self.messages[runIdx].plan = p
                    }
                    self.scheduleAIPersist()
                } catch is CancellationError {
                    break
                } catch {
                    let message = self.friendlyError(error)
                    if let runIdx = self.messages.firstIndex(where: { $0.id == messageID }),
                       var p = self.messages[runIdx].plan, stepIdx < p.steps.count {
                        let trimmed = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
                        p.steps[stepIdx].output = accumulated
                        p.steps[stepIdx].status = trimmed.isEmpty ? .failed : .done
                        p.steps[stepIdx].errorText = message
                        p.state = .stopped
                        self.messages[runIdx].plan = p
                        self.messages[runIdx].errorText = LF("计划已停止：%@", message)
                    }
                    self.isStreamingAI = false
                    self.aiTask = nil
                    self.scheduleAIPersist()
                    return
                }
            }
            self.finishPlanRun(messageID: messageID, aborted: Task.isCancelled)
        }
    }

    private func finishPlanRun(messageID: String, aborted: Bool) {
        if let idx = messages.firstIndex(where: { $0.id == messageID }), var plan = messages[idx].plan {
            if aborted || plan.state == .stopped {
                for i in plan.steps.indices where plan.steps[i].status == .running {
                    plan.steps[i].status = plan.steps[i].output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .pending : .done
                }
                if plan.state == .running { plan.state = .stopped }
            } else {
                let runnable = plan.steps.filter { $0.selected && $0.status != .skipped }
                let allDone = !runnable.isEmpty && runnable.allSatisfy { $0.status == .done }
                plan.state = allDone ? .done : .stopped
            }
            messages[idx].plan = plan
        }
        isStreamingAI = false
        aiTask = nil
        scheduleAIPersist()
    }

    func stopPlan() {
        stopStreaming()
    }

    func retryPlanStep(messageID: String, stepID: String) {
        guard !isStreamingAI,
              let idx = messages.firstIndex(where: { $0.id == messageID }),
              var plan = messages[idx].plan,
              plan.state != .running,
              let stepIdx = plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        plan.steps[stepIdx].selected = true
        plan.steps[stepIdx].status = .pending
        plan.steps[stepIdx].errorText = nil
        plan.state = .ready
        messages[idx].plan = plan
        executePlan(messageID: messageID)
    }

    /// 重新生成整份计划（回到原请求重新规划）。
    func regeneratePlan(messageID: String) {
        retryChat(messageID: messageID)
    }

    /// 丢弃计划卡片与其对应的提问。
    func discardPlan(messageID: String) {
        guard !isStreamingAI,
              let idx = messages.firstIndex(where: { $0.id == messageID }),
              messages[idx].plan != nil else { return }
        if idx > 0, messages[idx - 1].role == .user,
           let request = messages[idx].retryRequest,
           messages[idx - 1].text == request {
            messages.remove(at: idx)
            messages.remove(at: idx - 1)
        } else {
            messages.remove(at: idx)
        }
        aiNotice = nil
        scheduleAIPersist()
    }

    /// 把计划的标题与步骤回填到输入框，供作者调整后重新规划。
    func adjustPlan(messageID: String) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }),
              let plan = messages[idx].plan else { return }
        composerText = planSummaryText(plan)
        aiNotice = nil
    }
}
