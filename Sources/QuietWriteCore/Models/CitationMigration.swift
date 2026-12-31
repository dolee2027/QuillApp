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

/// 旧数据迁移到库级引用仓：
/// 1. 写作项目的 `support.json` 里的候选 → 原子（按资料 + 摘录哈希去重）。
/// 2. 正文里旧式引用（只有资料 id 与摘录，没有 `refID`）→ 原子 + 引用，并在标记上补 `refID`；
///    每个项目只升级一次，旧文件保留不删，迁移失败的字段保持原样。
public enum CitationMigration {
    public enum LegacyCitationOutcome: Equatable {
        case unchanged
        case upgraded(refID: String)
        case skippedPending
        case skippedWholeNote
    }

    /// 升级一份文档里的旧式引用；返回被升级的引用 id 列表（空表示没有变化）。
    public static func upgradeLegacyCitations(in doc: inout RichDoc,
                                              sectionID: String?,
                                              workspace: inout CitationWorkspace) -> [String] {
        var upgraded: [String] = []
        for pIndex in doc.paragraphs.indices {
            var runs = doc.paragraphs[pIndex].runs
            var changed = false
            for rIndex in runs.indices {
                guard let original = runs[rIndex].attrs?.citation else { continue }
                guard let updated = upgrade(original, sectionID: sectionID, workspace: &workspace) else { continue }
                var attrs = runs[rIndex].attrs ?? InlineAttrs()
                attrs.citation = updated
                runs[rIndex].attrs = attrs
                changed = true
                if let refID = updated.refID {
                    upgraded.append(refID)
                }
            }
            if changed {
                doc.paragraphs[pIndex].runs = runs
            }
        }
        return upgraded
    }

    private static func upgrade(_ citation: CitationRef,
                                sectionID: String?,
                                workspace: inout CitationWorkspace) -> CitationRef? {
        guard !citation.isPending, !citation.isNumbered, !citation.noteID.isEmpty else { return nil }
        let normalized = CitationExcerpt.normalize(citation.excerpt ?? "")
        // 旧式整条资料级引用（没有摘录）没有可指向的原子，保持原样。
        guard !normalized.isEmpty else { return nil }
        let hash = citation.excerptHash ?? CitationExcerpt.hash(normalized)
        let atom: CitationAtom
        if let existing = workspace.atom(forNoteID: citation.noteID, excerpt: normalized) {
            atom = existing
        } else {
            let created = CitationAtom(noteID: citation.noteID,
                                       excerpt: normalized,
                                       excerptHash: hash,
                                       locator: citation.locator,
                                       sectionID: sectionID)
            workspace.atoms.append(created)
            atom = created
        }
        let reference: CitationReference
        if let existing = workspace.reference(forAtomID: atom.id) {
            reference = existing
        } else {
            let created = CitationReference(atomID: atom.id)
            workspace.references.append(created)
            reference = created
        }
        var updated = citation
        updated.refID = reference.id
        return updated
    }

    /// 把旧写作支撑里的候选迁成原子（只补不改，重复运行安全）。
    public static func migrateCandidates(support: WritingSupportFile,
                                         into workspace: inout CitationWorkspace) -> Int {
        var added = 0
        for candidate in support.candidates {
            let normalized = CitationExcerpt.normalize(candidate.excerpt)
            guard !normalized.isEmpty else { continue }
            if workspace.atom(forNoteID: candidate.noteID, excerpt: normalized, sectionID: candidate.sectionID) != nil {
                continue
            }
            workspace.atoms.append(CitationAtom(noteID: candidate.noteID,
                                                excerpt: normalized,
                                                excerptHash: candidate.excerptHash,
                                                locator: candidate.locator,
                                                sectionID: candidate.sectionID.isEmpty ? nil : candidate.sectionID,
                                                createdAt: candidate.createdAt))
            added += 1
        }
        return added
    }

    /// 打开项目时执行一次性迁移。返回需要回写磁盘的小节 id。
    public static func migrateProject(support: WritingSupportFile,
                                      docs: inout [String: RichDoc],
                                      sectionIDs: [String],
                                      projectID: String,
                                      workspace: inout CitationWorkspace) -> [String] {
        _ = migrateCandidates(support: support, into: &workspace)
        guard !workspace.upgradedProjectIDs.contains(projectID) else { return [] }
        var changedSections: [String] = []
        for sid in sectionIDs {
            guard var doc = docs[sid] else { continue }
            let upgraded = upgradeLegacyCitations(in: &doc, sectionID: sid, workspace: &workspace)
            if !upgraded.isEmpty {
                docs[sid] = doc
                changedSections.append(sid)
            }
        }
        workspace.upgradedProjectIDs.append(projectID)
        return changedSections
    }
}
