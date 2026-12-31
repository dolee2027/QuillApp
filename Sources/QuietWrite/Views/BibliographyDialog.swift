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

/// 生成参考文献对话框：范围、样式、预览、待补区、来源作品核对、去向二选一。
struct BibliographyDialog: View {
    @EnvironmentObject var model: AppModel
    let request: BibliographyRequest

    @State private var plan: BibliographyPlan? = nil
    @State private var style: CitationStyle = .gbt7714
    @State private var destination: BibliographyDestination = .appendToEnd
    @State private var targetID: String = "new:section"
    @State private var notice: String? = nil
    @State private var verifyingSourceID: String? = nil
    @State private var pendingOverwriteLabel: String? = nil
    @State private var didLoad = false

    private var sectionsCount: Int {
        guard let plan else { return 0 }
        return model.resolvedBibliographySections(plan.scope).count
    }

    private var scopeText: String {
        switch request.scope {
        case .wholeProject:
            return LF("整个项目（%d 节）", sectionsCount)
        case .sections:
            return LF("所选范围（%d 节）", sectionsCount)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(model.theme.hairline)
            if let plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        styleSection(plan)
                        previewSection(plan)
                        pendingSection(plan)
                        sourcesSection(plan)
                        destinationSection(plan)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider().overlay(model.theme.hairline)
            footer
        }
        .frame(width: 720, height: 680)
        .background(model.theme.sidebarBackground)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            plan = model.makeBibliographyPlan(for: request.scope)
            let targets = plan.map { model.bibliographyTargets(plan: $0) } ?? []
            targetID = targets.first(where: { $0.kind == .newSection })?.id ?? targets.first?.id ?? "new:section"
        }
        .alert(L("更新已有参考文献？"), isPresented: Binding(get: { pendingOverwriteLabel != nil }, set: { if !$0 { pendingOverwriteLabel = nil } })) {
            Button(L("覆盖"), role: .destructive) {
                pendingOverwriteLabel = nil
                performGenerate()
            }
            Button(L("取消"), role: .cancel) {
                pendingOverwriteLabel = nil
            }
        } message: {
            Text(LF("「%@」里已有内容。再次生成会覆盖那里原有的文字（包括手动改过的地方）。", pendingOverwriteLabel ?? ""))
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("生成参考文献"))
                    .font(.custom("STSongti-SC-Bold", size: 16))
                    .foregroundColor(model.theme.text)
                Text(LF("范围：%@。只使用这个范围里已经带编号的引用；书目信息先核对再采用，缺项保留〔待补：…〕。", scopeText))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button {
                model.bibliographyRequest = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(model.theme.fieldBackground.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .help(L("取消"))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: Style

    private func styleSection(_ plan: BibliographyPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("样式"), L("GB/T 7714 按引用顺序编号；其余样式按作者、题名排序且不编号。"))
            HStack(spacing: 2) {
                ForEach(CitationStyle.allCases) { item in
                    let selected = item == style
                    Button {
                        style = item
                    } label: {
                        Text(item.title)
                            .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                            .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? model.theme.editorBackground : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.65)))
        }
    }

    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(model.theme.text)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Preview

    private func previewSection(_ plan: BibliographyPlan) -> some View {
        let lines = model.formattedBibliography(plan: plan, style: style)
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("预览"), L("生成后就是普通可编辑正文，可继续手动修改；同一来源被多条引用指向时编号合并显示（如 [1,3]）。"))
            if lines.isEmpty {
                Text(L("这个范围里还没有带编号的引用。先在正文里添加出处，再来生成。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.35)))
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.custom("STSongti-SC-Regular", size: 12.5))
                            .foregroundColor(model.theme.text)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.editorBackground))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline, lineWidth: 1))
            }
        }
    }

    // MARK: Pending

    private func missingSummary(_ source: SourceWork) -> String {
        BibliographyFormatter.missingFields(of: source)
            .map { BibliographyFormatter.fieldTitle($0, kind: source.kind) }
            .joined(separator: "、")
    }

    @ViewBuilder
    private func pendingSection(_ plan: BibliographyPlan) -> some View {
        let pending = plan.sources.filter { !BibliographyFormatter.missingFields(of: $0).isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("待补区"), L("缺项可以手动补全，或用「用模型查证」「联网核对」把候选填进字段；只有点「确认采用」才会保存。未补的项保留〔待补：…〕，绝不自动编造。"))
            if pending.isEmpty {
                Text(plan.sources.isEmpty ? L("还没有来源作品。") : L("没有缺项。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(pending) { source in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 10.5))
                                .foregroundColor(model.theme.aiWarning)
                                .padding(.top, 1)
                            Text(source.title.isEmpty ? L("（无题名）") : source.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(model.theme.text)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(LF("缺：%@", missingSummary(source)))
                                .font(.system(size: 10.5))
                                .foregroundColor(model.theme.aiWarning)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.theme.aiWarning.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(model.theme.aiWarning.opacity(0.25), lineWidth: 1))
            }
        }
    }

    // MARK: Sources

    private func sourceBinding(_ id: String) -> Binding<SourceWork> {
        Binding(get: {
            plan?.sources.first(where: { $0.id == id }) ?? SourceWork(id: id)
        }, set: { newValue in
            guard var p = plan, let index = p.sources.firstIndex(where: { $0.id == id }) else { return }
            p.sources[index] = newValue
            plan = p
        })
    }

    private func sourcesSection(_ plan: BibliographyPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("来源作品"), L("从已选用引用归并；同一资料或同一来源作品只出现一次。核对后确认，之后再生成会直接复用。"))
            if plan.sources.isEmpty {
                Text(L("没有来源作品可核对。"))
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.secondaryText)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.sources) { source in
                        SourceWorkEditorCard(source: sourceBinding(source.id),
                                             verifying: verifyingSourceID == source.id,
                                             onConfirm: { confirmSource(id: source.id) },
                                             onVerifyModel: { verify(sourceID: source.id, online: false) },
                                             onVerifyOnline: { verify(sourceID: source.id, online: true) })
                    }
                }
            }
        }
    }

    private func confirmSource(id: String) {
        guard var p = plan, let index = p.sources.firstIndex(where: { $0.id == id }) else { return }
        let saved = model.confirmSource(p.sources[index])
        p.sources[index] = saved
        plan = p
        notice = L("已确认并保存来源作品，下一次生成会直接复用。")
    }

    private func verify(sourceID: String, online: Bool) {
        guard let currentPlan = plan, let current = currentPlan.sources.first(where: { $0.id == sourceID }) else { return }
        verifyingSourceID = sourceID
        notice = online ? L("正在联网核对…") : L("正在用模型查证…")
        Task { @MainActor in
            let result = online
                ? await model.verifySourceOnline(current)
                : await model.verifySourceWithModel(current)
            verifyingSourceID = nil
            notice = result.message
            guard var p = self.plan, let index = p.sources.firstIndex(where: { $0.id == sourceID }), var draft = result.draft else { return }
            // 只把候选填进字段，不保存、不覆盖已确认状态；作者仍需点「确认采用」。
            draft.id = p.sources[index].id
            draft.noteIDs = p.sources[index].noteIDs
            draft.clues = p.sources[index].clues
            draft.confirmed = p.sources[index].confirmed
            p.sources[index] = draft
            self.plan = p
        }
    }

    // MARK: Destination

    private func destinationSection(_ plan: BibliographyPlan) -> some View {
        let targets = model.bibliographyTargets(plan: plan)
        let singleSection = sectionsCount == 1
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L("去向"), L("插入到文末：单小节写在节末；多小节或整个项目写入末尾的「参考文献」小节（自动新建或更新）。写入指定文档：选已有正文小节或资料笔记，或新建「参考文献」文档。"))
            HStack(spacing: 2) {
                ForEach(BibliographyDestination.allCases) { item in
                    let selected = item == destination
                    Button {
                        destination = item
                    } label: {
                        Text(item.title)
                            .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                            .foregroundColor(selected ? model.theme.text : model.theme.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? model.theme.editorBackground : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.65)))
            if destination == .appendToEnd {
                Text(singleSection
                     ? L("将写入当前小节末尾；如果末尾已有生成的参考文献，会原位更新，不会重复追加。")
                     : L("将写入项目末尾的「参考文献」小节；如果它已有内容，会先询问是否覆盖。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
            } else {
                Picker("", selection: $targetID) {
                    ForEach(targets) { target in
                        Text("\(target.title)（\(target.detail)）").tag(target.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 420, alignment: .leading)
                Text(L("写入小节会替换该小节原有内容；写入资料笔记会替换笔记原文；新建则不会动已有文字。"))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(L("取消")) {
                    model.bibliographyRequest = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(model.theme.secondaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                Button {
                    generateTapped()
                } label: {
                    Text(L("生成"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(canGenerate ? Color.white : model.theme.secondaryText.opacity(0.6))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(canGenerate ? model.theme.accent : model.theme.fieldBackground.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .disabled(!canGenerate)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var canGenerate: Bool {
        guard let plan else { return false }
        return !plan.sources.isEmpty && !model.formattedBibliography(plan: plan, style: style).isEmpty
    }

    private func generateTapped() {
        guard let plan else { return }
        let targets = model.bibliographyTargets(plan: plan)
        if destination == .appendToEnd {
            if sectionsCount != 1, let existing = model.existingBibliographySection() {
                let doc = model.sectionDocs[existing]
                let hasContent = !(doc?.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if hasContent {
                    pendingOverwriteLabel = model.node(id: existing)?.title ?? L("参考文献")
                    return
                }
            }
        } else if let target = targets.first(where: { $0.id == targetID }),
                  model.bibliographyTargetHasContent(target) {
            pendingOverwriteLabel = target.title
            return
        }
        performGenerate()
    }

    private func performGenerate() {
        guard let plan else { return }
        let targets = model.bibliographyTargets(plan: plan)
        let target = targets.first(where: { $0.id == targetID })
            ?? targets.first(where: { $0.kind == .newSection })
            ?? BibliographyTarget(id: "new:section", title: L("新建「参考文献」小节"), detail: "", kind: .newSection)
        let writtenSection = model.applyBibliography(plan: plan, style: style, destination: destination, target: target)
        model.bibliographyRequest = nil
        if let writtenSection, destination == .appendToEnd, sectionsCount != 1 {
            model.selectSection(writtenSection)
        } else if let writtenSection, destination == .writeToDocument, case .section = target.kind {
            // 已由 applyBibliography 重新挂载；保持不变。
            _ = writtenSection
        }
    }
}

/// 单个来源作品的核对与编辑卡片。
private struct SourceWorkEditorCard: View {
    @EnvironmentObject var model: AppModel
    @Binding var source: SourceWork
    let verifying: Bool
    let onConfirm: () -> Void
    let onVerifyModel: () -> Void
    let onVerifyOnline: () -> Void

    private var missing: [BibliographyField] {
        BibliographyFormatter.missingFields(of: source)
    }

    private var authorsText: Binding<String> {
        Binding(get: { source.authors.joined(separator: "，") },
                set: { source.authors = $0.split(whereSeparator: { ",，;；".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) } })
    }

    private var translatorsText: Binding<String> {
        Binding(get: { source.translators.joined(separator: "，") },
                set: { source.translators = $0.split(whereSeparator: { ",，;；".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(source.title.isEmpty ? L("（未命名来源）") : source.title)
                    .font(.custom("STSongti-SC-Bold", size: 12.5))
                    .foregroundColor(model.theme.text)
                    .lineLimit(1)
                statusChip
                Spacer(minLength: 6)
                Button {
                    onVerifyModel()
                } label: {
                    HStack(spacing: 4) {
                        if verifying { ProgressView().controlSize(.mini) }
                        Text(verifying ? L("查证中…") : L("用模型查证"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(model.theme.accent.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .disabled(verifying)
                Button {
                    onVerifyOnline()
                } label: {
                    Text(L("联网核对"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(model.theme.accent.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .disabled(verifying)
            }

            HStack(alignment: .top, spacing: 10) {
                fieldColumn
                fieldColumnRight
            }

            HStack(spacing: 8) {
                Text(LF("用于 %d 条引用", source.noteIDs.count))
                    .font(.system(size: 10))
                    .foregroundColor(model.theme.secondaryText.opacity(0.8))
                Spacer(minLength: 6)
                Button(action: onConfirm) {
                    Text(source.confirmed ? L("已确认 · 再保存") : L("确认采用"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(L("确认后写入来源作品，下次生成直接复用；未确认时只是草稿。"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline.opacity(0.75), lineWidth: 1))
    }

    private var statusChip: some View {
        Group {
            if source.confirmed && missing.isEmpty {
                Text(L("已确认"))
                    .foregroundColor(model.theme.aiSuccess)
                    .background(Capsule().fill(model.theme.aiSuccess.opacity(0.12)))
            } else if !missing.isEmpty {
                Text(LF("待补 %d 项", missing.count))
                    .foregroundColor(model.theme.aiWarning)
                    .background(Capsule().fill(model.theme.aiWarning.opacity(0.12)))
            } else {
                Text(source.confirmed ? L("已确认") : L("待确认"))
                    .foregroundColor(model.theme.secondaryText)
                    .background(Capsule().fill(model.theme.fieldBackground.opacity(0.8)))
            }
        }
        .font(.system(size: 9.5, weight: .medium))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    private var kindBinding: Binding<SourceWork.Kind> {
        Binding(get: { source.kind }, set: { source.kind = $0 })
    }

    private var fieldColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("类型"))
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 46, alignment: .leading)
                Picker("", selection: kindBinding) {
                    Text(L("图书")).tag(SourceWork.Kind.book)
                    Text(L("期刊/论文")).tag(SourceWork.Kind.journal)
                    Text(L("网络资料")).tag(SourceWork.Kind.web)
                    Text(L("其他")).tag(SourceWork.Kind.other)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 150, alignment: .leading)
            }
            fieldRow(L("题名"), text: $source.title)
            fieldRow(L("作者"), text: authorsText)
            if source.kind == .web {
                fieldRow(L("站点"), text: $source.site)
                fieldRow(L("网址"), text: $source.url)
                fieldRow(L("访问日期"), text: $source.accessDate)
            } else {
                fieldRow(source.kind == .journal ? L("期刊") : L("出版社"), text: $source.publisher)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fieldColumnRight: some View {
        VStack(alignment: .leading, spacing: 6) {
            if source.kind != .web {
                fieldRow(L("年份"), text: $source.year)
                fieldRow(L("版次"), text: $source.edition)
            }
            fieldRow(L("译者"), text: translatorsText)
            fieldRow("DOI", text: $source.doi)
            fieldRow("ISBN", text: $source.isbn)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldRow(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
                .frame(width: 46, alignment: .leading)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.text)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(model.theme.editorBackground))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(model.theme.hairline.opacity(0.7), lineWidth: 1))
        }
    }
}
