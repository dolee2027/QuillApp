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
import QuietWriteCore

/// Markdown 投影调度：把工程包内的写作小节与资料单向同步为普通 .md 文件。
/// 真源始终是 `.qwdoc.json`；投影只写不改，内容未变时不重写文件，便于 Git 与多机同步。
extension AppModel {
    /// 合并短时间内的多次保存，避免打字时频繁写投影。
    func scheduleProjectionSync() {
        guard settings.projection.enabled, currentWork != nil else { return }
        projectionTask?.cancel()
        projectionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            self?.syncProjectionNow()
        }
    }

    /// 立即增量同步当前工程。设置页「立即同步」会显示结果反馈。
    @discardableResult
    func syncProjectionNow(showFeedback: Bool = false) -> MarkdownProjection.Report? {
        guard settings.projection.enabled else {
            if showFeedback { statusText = L("Markdown 投影已关闭") }
            return nil
        }
        guard let work = currentWork else { return nil }

        var projects: [ProjectProjection] = []
        for info in ProjectStore.listProjects(in: layout) {
            let store = ProjectStore(layout: layout, projectID: info.id)
            let outline = (try? store.loadOutline()) ?? []
            var docs: [String: RichDoc] = [:]
            for sid in OutlineTree.sectionIDs(in: outline) {
                docs[sid] = store.loadDoc(sectionID: sid)
            }
            projects.append(ProjectProjection(name: info.name, outline: outline, docs: docs))
        }

        var researchItems: [ResearchProjection] = []
        if settings.projection.includeResearch {
            let loaded = (try? researchStore.loadAll(includeRichDocs: true)) ?? []
            for note in loaded {
                let doc = note.doc ?? RichDoc(paragraphs: [Paragraph(style: .body, text: note.bodyText)])
                researchItems.append(ResearchProjection(project: researchProjectName(note.project),
                                                        folder: note.folder,
                                                        title: note.displayTitle,
                                                        id: note.id,
                                                        doc: doc))
            }
        }

        do {
            let report = try MarkdownProjection.sync(
                layout: layout,
                workName: work.displayName,
                settings: settings.projection,
                projects: projects,
                research: researchItems,
                citationLabels: citationLabelMap
            )
            if showFeedback {
                statusText = LF("投影完成：%d 份 Markdown（写入 %d，清理 %d）",
                                report.total, report.written, report.removed)
            }
            return report
        } catch {
            if showFeedback {
                statusText = LF("投影失败：%@", error.localizedDescription)
            }
            return nil
        }
    }

    func updateProjectionSettings(_ projection: ProjectionSettings) {
        settings.projection = projection
        try? settingsStore.save(settings)
        scheduleProjectionSync()
    }

    func projectionRootPath() -> String {
        MarkdownProjection.rootURL(for: layout,
                                   workName: currentWork?.displayName ?? "Quill",
                                   settings: settings.projection).path
    }
}
