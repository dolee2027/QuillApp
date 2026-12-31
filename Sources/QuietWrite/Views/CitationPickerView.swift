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
