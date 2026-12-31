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
import QuietWriteCore

/// 「添加出处」选择器：默认先给相关查询匹配的片段，其次候选，再次最近使用。
/// 选中后编号 `[1]` 落在所选文字末尾并建立与资料句的双向连接。
struct CitationPickerView: View {
    @EnvironmentObject var model: AppModel
    let request: CitationPickerRequest
    @State private var searchText = ""

    private var needle: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func matches(_ text: String) -> Bool {
        needle.isEmpty || text.lowercased().contains(needle)
    }

    private var normalizedHitKeys: Set<String> {
        Set(request.hits.map { hitKey(noteID: $0.noteID, excerpt: $0.hitSentence.isEmpty ? $0.text : $0.hitSentence) })
    }

    private func hitKey(noteID: String, excerpt: String) -> String {
        noteID + "|" + CitationExcerpt.normalize(excerpt)
    }

    private var filteredHits: [RetrievedSnippet] {
        request.hits.filter { matches(($0.hitSentence.isEmpty ? $0.text : $0.hitSentence) + " " + $0.displayBook + " " + $0.displayAuthor) }
    }

    private var filteredCandidates: [CitationAtom] {
        let hitKeys = normalizedHitKeys
        return model.candidateAtoms.filter { atom in
            guard !hitKeys.contains(hitKey(noteID: atom.noteID, excerpt: atom.excerpt)) else { return false }
            return matches(atom.excerpt + " " + model.citationTitle(for: atom.noteID))
        }
    }

    private var filteredRecents: [CitationAtom] {
        let shown = normalizedHitKeys.union(Set(model.candidateAtoms.map { hitKey(noteID: $0.noteID, excerpt: $0.excerpt) }))
        return model.recentUsedAtoms.filter { atom in
            guard !shown.contains(hitKey(noteID: atom.noteID, excerpt: atom.excerpt)) else { return false }
            return matches(atom.excerpt + " " + model.citationTitle(for: atom.noteID))
        }
    }

    private var hasAnyResult: Bool {
        !filteredHits.isEmpty || !filteredCandidates.isEmpty || !filteredRecents.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(model.theme.hairline)
            searchBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !filteredHits.isEmpty {
                        section(title: L("相关查询匹配"), symbol: "magnifyingglass") {
                            ForEach(filteredHits) { hit in
                                hitRow(hit)
                            }
                        }
                    }
                    if !filteredCandidates.isEmpty {
                        section(title: L("候选"), symbol: "bookmark") {
                            ForEach(filteredCandidates) { atom in
                                atomRow(atom)
                            }
                        }
                    }
                    if !filteredRecents.isEmpty {
                        section(title: L("最近使用"), symbol: "clock.arrow.circlepath") {
                            ForEach(filteredRecents) { atom in
                                atomRow(atom)
                            }
                        }
                    }
                    if !hasAnyResult {
                        emptyState
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            Divider().overlay(model.theme.hairline)
            footer
        }
        .frame(width: 560, height: 540)
        .background(model.theme.sidebarBackground)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("添加出处"))
                    .font(.custom("STSongti-SC-Bold", size: 15))
                    .foregroundColor(model.theme.text)
                if request.selectionText.isEmpty {
                    Text(L("没有选中文字：编号会落在当前光标处。"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                } else {
                    Text(LF("为所选文字添加编号，落在句末：「%@」", String(request.selectionText.prefix(42)) + (request.selectionText.count > 42 ? "…" : "")))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button {
                model.dismissCitationPicker()
                model.openExternalCitationSheet()
            } label: {
                Text(L("引用手边文献…"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.accent.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .qwTooltip(L("不用先写进资料，直接录入书名与页码引用"))
            Button {
                model.dismissCitationPicker()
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
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundColor(model.theme.secondaryText)
            TextField(L("筛选片段或来源…"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(model.theme.text)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(model.theme.fieldBackground.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(model.theme.hairline.opacity(0.8), lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        Text(L("同一段原文再次引用会沿用同一个编号；生成参考文献时会用到这些出处。"))
            .font(.system(size: 10.5))
            .foregroundColor(model.theme.secondaryText)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(needle.isEmpty ? L("还没有可选的出处。") : L("没有匹配的片段或来源。"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(model.theme.text)
            Text(needle.isEmpty
                 ? L("先在正文里做一次「相关查询」，把需要的句子「留作候选」；之后再添加出处时，它们会出现在这里。")
                 : L("换个关键词试试，或清除筛选查看全部候选。"))
                .font(.system(size: 11.5))
                .foregroundColor(model.theme.secondaryText)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.fieldBackground.opacity(0.45)))
    }

    private func section<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(model.theme.accent)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.text)
            }
            content()
        }
    }

    private func hitRow(_ hit: RetrievedSnippet) -> some View {
        let sentence = hit.hitSentence.isEmpty ? hit.text : hit.hitSentence
        let referenced = model.citations.atom(forNoteID: hit.noteID, excerpt: CitationExcerpt.normalize(sentence))
            .map { model.isAtomReferenced($0.id) } ?? false
        return citationRow(source: hit.displayBook,
                           detail: hit.displayAuthor + (hit.page.isEmpty ? "" : " · p.\(hit.page)"),
                           excerpt: sentence,
                           referenced: referenced,
                           action: { model.pickCitation(hit: hit, request: request) })
    }

    private func atomRow(_ atom: CitationAtom) -> some View {
        citationRow(source: model.citationTitle(for: atom.noteID),
                    detail: atom.sectionID.flatMap { sid in sid.isEmpty ? nil : model.supportSectionTitle(for: sid) } ?? L("候选片段"),
                    excerpt: atom.excerpt,
                    referenced: model.isAtomReferenced(atom.id),
                    action: { model.pickCitation(atom: atom, request: request) })
    }

    private func citationRow(source: String, detail: String, excerpt: String, referenced: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(source)
                        .font(.custom("STSongti-SC-Bold", size: 12.5))
                        .foregroundColor(model.theme.text)
                        .lineLimit(1)
                    if referenced {
                        Text(L("已引用"))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(model.theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(model.theme.accent.opacity(0.12)))
                    }
                }
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .lineLimit(1)
                Text(excerpt)
                    .font(.custom("STSongti-SC-Regular", size: 12.5))
                    .foregroundColor(model.theme.text.opacity(0.92))
                    .lineSpacing(2.5)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(action: action) {
                Text(L("引用"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(model.theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(model.theme.accent.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.theme.editorBackground))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(model.theme.hairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// 「引用手边文献」：不先写资料，直接录出处与页码；出处进工程引用仓，编号随正文移动。
struct ExternalCitationSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var excerpt = ""
    @State private var page = ""
    @State private var title = ""
    @State private var authors = ""
    @State private var publisher = ""
    @State private var year = ""
    @State private var isbn = ""
    @State private var doi = ""
    @State private var kind: SourceWork.Kind = .book
    @State private var alsoSaveAsNote = false
    @State private var pasteLine = ""
    @State private var recognizing = false
    @State private var notice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(model.theme.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel(L("原句或摘录（选填）"))
                    TextEditor(text: $excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .foregroundColor(model.theme.text)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: 76)
                        .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))
                    Text(L("可留空：只引书目（如「参见[3]」）时不需要原句。"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)

                    HStack(spacing: 10) {
                        labeledField(L("页码 / 章节（选填）"), text: $page, placeholder: L("如 42"))
                        VStack(alignment: .leading, spacing: 4) {
                            fieldLabel(L("类型"))
                            Picker("", selection: $kind) {
                                ForEach(SourceWork.Kind.allCases, id: \.self) { k in Text(k.title).tag(k) }
                            }
                            .pickerStyle(.menu)
                            .frame(width: 116)
                            .labelsHidden()
                        }
                    }

                    Divider().overlay(model.theme.hairline)
                    pasteParser
                    Divider().overlay(model.theme.hairline)

                    fieldLabel(L("书目信息"))
                    labeledField(L("书名 / 题名 *"), text: $title, placeholder: L("如 娱乐至死"))
                    HStack(spacing: 10) {
                        labeledField(L("作者（逗号分隔）"), text: $authors, placeholder: L("如 尼尔·波兹曼"))
                        labeledField(L("出版社"), text: $publisher, placeholder: L("如 中信出版社"))
                    }
                    HStack(spacing: 10) {
                        labeledField(L("年份"), text: $year, placeholder: L("如 2015"))
                        labeledField(L("ISBN"), text: $isbn, placeholder: "")
                        labeledField(L("DOI"), text: $doi, placeholder: "")
                    }

                    Toggle(isOn: $alsoSaveAsNote) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("同时存为资料笔记（可选）"))
                                .font(.system(size: 11.5))
                                .foregroundColor(model.theme.text)
                            Text(L("方便以后做相关查询、喂给 AI；不勾选也不会影响引用与参考文献。"))
                                .font(.system(size: 10))
                                .foregroundColor(model.theme.secondaryText)
                        }
                    }
                    .toggleStyle(.checkbox)

                    Text(L("出处保存在工程引用仓，正文里的编号随文字一起移动、复制、粘贴，不需要先建资料也不会丢。"))
                        .font(.system(size: 10.5))
                        .foregroundColor(model.theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            Divider().overlay(model.theme.hairline)
            footer
        }
        .frame(width: 560, height: 620)
        .background(model.theme.sidebarBackground)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("引用手边文献"))
                    .font(.custom("STSongti-SC-Bold", size: 15))
                    .foregroundColor(model.theme.text)
                Text(L("手边有书、网页或纸质材料时，直接录出处并插入编号，不用先写进资料。"))
                    .font(.system(size: 11))
                    .foregroundColor(model.theme.secondaryText)
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(model.theme.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(model.theme.fieldBackground.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .help(L("取消"))
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var pasteParser: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(model.theme.accent)
                Text(L("粘贴一行参考文献，自动识别字段"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.theme.text)
            }
            HStack(spacing: 6) {
                TextField(L("如 尼尔·波兹曼. 娱乐至死[M]. 中信出版社, 2015."), text: $pasteLine)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(model.theme.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))
                Button {
                    recognizing = true
                    notice = ""
                    let line = pasteLine
                    Task { @MainActor in
                        let result = await model.parseReferenceLineWithModel(line)
                        recognizing = false
                        if let draft = result.draft {
                            title = draft.title
                            authors = draft.authors.joined(separator: "，")
                            publisher = draft.publisher
                            year = draft.year
                            isbn = draft.isbn
                            doi = draft.doi
                            kind = draft.kind
                        }
                        notice = result.message
                    }
                } label: {
                    Text(recognizing ? L("识别中…") : L("AI 识别"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(recognizing || pasteLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !notice.isEmpty {
                Text(notice)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            Button(L("取消")) { dismiss() }
                .buttonStyle(.bordered)
            Button(L("确认引用")) {
                let list = authors.split(whereSeparator: { ",，;；".contains($0) })
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                _ = model.confirmExternalCitation(
                    excerpt: excerpt,
                    page: page,
                    title: title,
                    authors: list,
                    publisher: publisher,
                    year: year,
                    isbn: isbn,
                    doi: doi,
                    kind: kind,
                    alsoSaveAsNote: alsoSaveAsNote
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(model.theme.secondaryText)
    }

    private func labeledField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldLabel(label)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(model.theme.text)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(model.theme.fieldBackground))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(model.theme.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 点击手边文献 `[n]` 后显示的出处卡片。
struct ExternalCitationDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let detail: AppModel.ExternalCitationDetail
    @State private var editing = false
    @State private var editTitle = ""
    @State private var editAuthors = ""
    @State private var editPublisher = ""
    @State private var editYear = ""

    private var source: SourceWork? {
        model.citations.sources.first { $0.id == detail.sourceID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("手边文献出处"))
                    .font(.custom("STSongti-SC-Bold", size: 15))
                    .foregroundColor(model.theme.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(model.theme.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(L("关闭"))
            }
            if let source {
                if editing {
                    VStack(alignment: .leading, spacing: 8) {
                        detailField(L("书名 / 题名"), text: $editTitle)
                        detailField(L("作者（逗号分隔）"), text: $editAuthors)
                        HStack(spacing: 8) {
                            detailField(L("出版社"), text: $editPublisher)
                            detailField(L("年份"), text: $editYear)
                        }
                        HStack {
                            Spacer()
                            Button(L("取消")) { editing = false }
                                .buttonStyle(.bordered)
                            Button(L("保存")) {
                                let list = editAuthors.split(whereSeparator: { ",，;；".contains($0) })
                                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                                    .filter { !$0.isEmpty }
                                model.updateExternalCitationSource(
                                    id: source.id,
                                    title: editTitle,
                                    authors: list,
                                    publisher: editPublisher,
                                    year: editYear,
                                    isbn: source.isbn,
                                    doi: source.doi
                                )
                                editing = false
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(editTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("《\(source.title)》")
                        .font(.custom("STSongti-SC-Bold", size: 13.5))
                        .foregroundColor(model.theme.text)
                    let byline = [
                        source.authors.isEmpty ? nil : source.authors.joined(separator: "，"),
                        source.publisher.isEmpty ? nil : source.publisher,
                        source.year.isEmpty ? nil : source.year,
                        detail.page.isEmpty ? nil : LF("第 %@ 页", detail.page)
                    ].compactMap { $0 }.joined(separator: " · ")
                    if !byline.isEmpty {
                        Text(byline)
                            .font(.system(size: 11.5))
                            .foregroundColor(model.theme.secondaryText)
                    }
                    Divider().overlay(model.theme.hairline)
                    Text(L("引用摘录"))
                        .font(.system(size: 11))
                        .foregroundColor(model.theme.secondaryText)
                    Text(detail.excerpt.isEmpty ? L("（书目级引用，未录入原句）") : detail.excerpt)
                        .font(.custom("STSongti-SC-Regular", size: 12.5))
                        .foregroundColor(model.theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(model.theme.fieldBackground))
                }
            } else {
                Text(L("找不到这条来源作品，正文编号仍保留。"))
                    .font(.system(size: 12))
                    .foregroundColor(model.theme.secondaryText)
            }
            HStack {
                Spacer()
                if let source, !editing {
                    Button(L("编辑书目")) {
                        editTitle = source.title
                        editAuthors = source.authors.joined(separator: "，")
                        editPublisher = source.publisher
                        editYear = source.year
                        editing = true
                    }
                    .buttonStyle(.bordered)
                }
                if !detail.excerpt.isEmpty, let source, !editing {
                    Button(L("存为资料笔记")) {
                        _ = model.saveExternalCitationAsNote(sourceID: source.id, excerpt: detail.excerpt)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
                Button(L("关闭")) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(model.theme.sidebarBackground)
    }

    private func detailField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(model.theme.secondaryText)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(model.theme.text)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(model.theme.fieldBackground))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.theme.hairline, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
