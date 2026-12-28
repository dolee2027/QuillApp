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

/// Markdown 投影设置。工程包的 `.qwdoc.json` 始终是唯一真源，投影只是单向只读镜像。
public struct ProjectionSettings: Codable, Equatable, Sendable {
    /// 是否自动维护 Markdown 投影（默认开启，投影放在工程包内隐藏目录，不干扰日常使用）。
    public var enabled: Bool
    /// 外部投影目录；为 nil 时投影到工程包 `.quietwrite/projection/`。
    /// 指向 Git 仓库或 iCloud Drive 即可做版本历史、外部阅读与多机同步。
    public var externalDirectory: String?
    /// 是否一并投影资料区。
    public var includeResearch: Bool
    /// 是否在每份 .md 开头加一级标题。
    public var includeTitle: Bool

    public init(enabled: Bool = true,
                externalDirectory: String? = nil,
                includeResearch: Bool = true,
                includeTitle: Bool = true) {
        self.enabled = enabled
        self.externalDirectory = externalDirectory
        self.includeResearch = includeResearch
        self.includeTitle = includeTitle
    }
}

/// 一个写作项目的投影输入。
public struct ProjectProjection: Sendable {
    public let name: String
    public let outline: [OutlineNode]
    public let docs: [String: RichDoc]

    public init(name: String, outline: [OutlineNode], docs: [String: RichDoc]) {
        self.name = name
        self.outline = outline
        self.docs = docs
    }
}

/// 一条资料的投影输入。
public struct ResearchProjection: Sendable {
    public let project: String
    public let folder: String
    public let title: String
    public let id: String
    public let doc: RichDoc

    public init(project: String, folder: String, title: String, id: String, doc: RichDoc) {
        self.project = project
        self.folder = folder
        self.title = title
        self.id = id
        self.doc = doc
    }
}

/// 把工程包内的富文本单向投影为普通 Markdown 文件。
///
/// 用途：
/// - 用 Git 对长篇做逐句 diff 与版本管理；
/// - 用 Obsidian / Typora / 任意 Markdown 工具阅读、检索、备份；
/// - 1.0 前工程包格式演进时的纯文本兜底。
///
/// 约定：
/// - 只从 `.qwdoc.json` → `.md`，绝不反向读取投影覆盖正文；
/// - 增量写入：内容未变化的 .md 不会重写（避免 Git 出现无意义提交）；
/// - 只清理本投影目录内不再对应条目的 .md；外部目录使用独立子目录，不碰用户自己的文件。
public enum MarkdownProjection {
    public struct Report: Equatable, Sendable {
        public let written: Int
        public let removed: Int
        public let total: Int
        public let root: URL

        public init(written: Int, removed: Int, total: Int, root: URL) {
            self.written = written
            self.removed = removed
            self.total = total
            self.root = root
        }
    }

    /// 投影根目录。外部目录下使用 `Quill投影/<工程名>-<短哈希>` 隔离，避免误删用户文件。
    public static func rootURL(for layout: LibraryLayout, workName: String, settings: ProjectionSettings) -> URL {
        if let external = settings.externalDirectory, !external.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let base = URL(fileURLWithPath: external, isDirectory: true)
            let folder = "\(sanitize(workName))-\(shortHash(layout.root.path))"
            return base.appendingPathComponent("Quill投影", isDirectory: true)
                       .appendingPathComponent(folder, isDirectory: true)
        }
        return layout.hiddenDir.appendingPathComponent("projection", isDirectory: true)
    }

    /// 增量同步一次。返回写入 / 清理 / 总文件数与实际投影根目录。
    @discardableResult
    public static func sync(layout: LibraryLayout,
                            workName: String,
                            settings: ProjectionSettings,
                            projects: [ProjectProjection],
                            research: [ResearchProjection],
                            citationLabels: [String: String] = [:]) throws -> Report {
        let root = rootURL(for: layout, workName: workName, settings: settings)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        var expected: [URL: String] = [:]

        for project in projects {
            var ordered: [(node: OutlineNode, folders: [String], order: Int)] = []
            var counter = 0
            collect(projects: project.outline, folders: [], counter: &counter, into: &ordered)
            for entry in ordered {
                guard let doc = project.docs[entry.node.id] else { continue }
                let merged = MergedDoc(paragraphs: doc.paragraphs.map {
                    MergedParagraph(sectionID: entry.node.id, paragraph: $0)
                })
                let markdown = DocumentExporter.markdown(
                    merged,
                    title: settings.includeTitle && !Self.hasLeadingTitle(doc, matching: entry.node.title) ? entry.node.title : nil,
                    citationLabels: citationLabels
                )
                let order = String(format: "%02d", entry.order)
                let name = "\(order)-\(sanitize(entry.node.title, maxLength: 60)).md"
                let dir = root.appendingPathComponent("写作", isDirectory: true)
                              .appendingPathComponent(sanitize(project.name), isDirectory: true)
                let sub = entry.folders.reduce(dir) { $0.appendingPathComponent($1, isDirectory: true) }
                expected[sub.appendingPathComponent(name).standardizedFileURL] = markdown
            }
        }

        if settings.includeResearch {
            for item in research {
                let merged = MergedDoc(paragraphs: item.doc.paragraphs.map {
                    MergedParagraph(sectionID: item.id, paragraph: $0)
                })
                let markdown = DocumentExporter.markdown(
                    merged,
                    title: settings.includeTitle && !Self.hasLeadingTitle(item.doc, matching: item.title) ? item.title : nil,
                    citationLabels: citationLabels
                )
                var dir = root.appendingPathComponent("资料", isDirectory: true)
                              .appendingPathComponent(sanitize(item.project), isDirectory: true)
                for segment in item.folder.split(separator: "/") where !segment.isEmpty {
                    dir = dir.appendingPathComponent(sanitize(String(segment)), isDirectory: true)
                }
                let suffix = String(item.id.suffix(6)).replacingOccurrences(of: "/", with: "_")
                let name = "\(sanitize(item.title, maxLength: 50))-\(suffix).md"
                expected[dir.appendingPathComponent(name).standardizedFileURL] = markdown
            }
        }

        var written = 0
        for (url, content) in expected {
            let existing = try? String(contentsOf: url, encoding: .utf8)
            if existing == content { continue }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFile.writeString(content, to: url)
            written += 1
        }

        // 只清理本投影目录内 .md 文件；不动其他类型的文件。
        var removed = 0
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "md" else { continue }
                if expected[url.standardizedFileURL] == nil {
                    try? fm.removeItem(at: url)
                    removed += 1
                }
            }
        }
        return Report(written: written, removed: removed, total: expected.count, root: root)
    }

    /// 文件名安全化：去掉路径分隔符、控制字符与开头句点，避免越界与隐藏文件。
    public static func sanitize(_ raw: String, maxLength: Int = 80) -> String {
        var result = ""
        for scalar in raw.unicodeScalars {
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "|" || scalar == "?" || scalar == "*"
                || scalar == "\"" || scalar == "<" || scalar == ">" || scalar.value < 0x20 {
                result.append("／")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix(".") { result.removeFirst() }
        if result.isEmpty { result = "未命名" }
        if result.count > maxLength {
            result = String(result.prefix(maxLength))
        }
        return result
    }

    private static func collect(projects nodes: [OutlineNode],
                                folders: [String],
                                counter: inout Int,
                                into result: inout [(node: OutlineNode, folders: [String], order: Int)]) {
        for node in nodes {
            if node.kind == .folder {
                collect(projects: node.children,
                        folders: folders + [sanitize(node.title, maxLength: 40)],
                        counter: &counter,
                        into: &result)
            } else {
                counter += 1
                result.append((node, folders, counter))
            }
        }
    }

    /// 正文首段若已是与小节同名的 H1 标题，就不再重复加一级标题。
    private static func hasLeadingTitle(_ doc: RichDoc, matching title: String) -> Bool {
        guard let first = doc.paragraphs.first, first.style == .h1 else { return false }
        return first.text.trimmingCharacters(in: .whitespacesAndNewlines) == title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 稳定短哈希，用于区分指向同一外部目录的不同工程包。
    private static func shortHash(_ text: String) -> String {
        var hash: UInt32 = 5381
        for byte in text.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt32(byte)
        }
        return String(format: "%06x", hash & 0xFFFFFF)
    }
}
