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

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import QuietWriteCore

/// 把富文本按页切分，供 PDF 导出与系统打印使用（无第三方依赖）。
final class QWPrintView: NSView {
    private let pageStrings: [NSAttributedString]
    let pageSize: NSSize
    let margin: CGFloat = 54

    init(attributed: NSAttributedString, pageSize: NSSize = NSSize(width: 595, height: 842)) {
        self.pageSize = pageSize
        let pages = Self.paginate(attributed, pageSize: pageSize, margin: 54)
        self.pageStrings = pages
        super.init(frame: NSRect(x: 0, y: 0, width: pageSize.width, height: pageSize.height * CGFloat(pages.count)))
    }

    override var isFlipped: Bool { true }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func paginate(_ attributed: NSAttributedString, pageSize: NSSize, margin: CGFloat) -> [NSAttributedString] {
        let contentWidth = max(100, pageSize.width - margin * 2)
        let contentHeight = max(100, pageSize.height - margin * 2)
        var remaining = attributed
        var pages: [NSAttributedString] = []
        var guardCount = 0
        while remaining.length > 0, guardCount < 5000 {
            guardCount += 1
            let storage = NSTextStorage(attributedString: remaining)
            let layout = NSLayoutManager()
            let container = NSTextContainer(size: NSSize(width: contentWidth, height: contentHeight))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: container)
            let glyphRange = layout.glyphRange(forBoundingRect: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight), in: container)
            var charRange = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            if charRange.length <= 0 { charRange = NSRange(location: 0, length: 1) }
            var end = charRange.upperBound
            let ns = remaining.string as NSString
            if end < remaining.length {
                let para = ns.paragraphRange(for: NSRange(location: max(0, end - 1), length: 0))
                if para.upperBound > charRange.location && para.upperBound <= end {
                    end = para.upperBound
                }
            }
            pages.append(remaining.attributedSubstring(from: NSRange(location: 0, length: end)))
            if end >= remaining.length { break }
            remaining = remaining.attributedSubstring(from: NSRange(location: end, length: remaining.length - end))
        }
        if pages.isEmpty { pages.append(NSAttributedString(string: "")) }
        return pages
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pageStrings.count)
        return true
    }
    override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(page - 1) * pageSize.height, width: pageSize.width, height: pageSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        for (index, page) in pageStrings.enumerated() {
            let pageRect = rectForPage(index + 1)
            guard dirtyRect.intersects(pageRect) else { continue }
            NSBezierPath(rect: pageRect).fill()
            let content = NSRect(x: pageRect.minX + margin,
                                 y: pageRect.minY + margin,
                                 width: pageSize.width - margin * 2,
                                 height: pageSize.height - margin * 2)
            page.draw(in: content)
        }
    }
}

struct ExportScopeOption {
    let title: String
    let defaultName: String
    let document: MergedDoc
}

enum ExportController {
    /// 弹出格式与范围选择，然后把正文 / 资料导出为 Markdown、Word 或 PDF。
    static func presentExportSheet(scopes: [ExportScopeOption],
                                   title: String?,
                                   citationLabels: [String: String],
                                   assetsDir: URL?,
                                   settings: AppSettings,
                                   theme: AppTheme,
                                   from window: NSWindow?,
                                   onExported: @escaping (URL) -> Void = { _ in }) {
        guard let first = scopes.first else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = L("导出")
        panel.isReleasedWhenClosed = false
        var pending: (String, ExportFormat, Int)? = nil
        let startSavePanel: (String, ExportFormat, Int) -> Void = { name, format, scopeIndex in
            let scope = scopes[min(max(0, scopeIndex), scopes.count - 1)]
            performExport(document: scope.document, name: name, format: format, title: title,
                          headerText: title ?? scope.defaultName,
                          citationLabels: citationLabels, assetsDir: assetsDir,
                          settings: settings, theme: theme, from: window, onExported: onExported)
        }
        let host = NSHostingController(rootView: ExportSheetView(
            scopes: scopes,
            defaultName: first.defaultName,
            onCancel: {
                if let window { window.endSheet(panel) } else { panel.close() }
            },
            onConfirm: { name, format, scopeIndex in
                pending = (name, format, scopeIndex)
                if let window {
                    // 必须先让当前 sheet 正常结束，再挂第二个 sheet，否则 NSSavePanel 不会出现。
                    window.endSheet(panel)
                } else {
                    panel.close()
                    DispatchQueue.main.async { startSavePanel(name, format, scopeIndex) }
                }
            }
        ))
        panel.contentView = host.view
        if let window {
            window.beginSheet(panel) { _ in
                withExtendedLifetime(host) {}
                guard let pending else { return }
                DispatchQueue.main.async { startSavePanel(pending.0, pending.1, pending.2) }
            }
        } else {
            panel.center(); panel.makeKeyAndOrderFront(nil)
        }
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.controlCharacters)
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? L("导出文档") : cleaned
    }

    private static func configureSavePanel(_ save: NSSavePanel, filename: String, settings: AppSettings) {
        save.nameFieldStringValue = sanitizeFilename(filename)
        save.title = L("导出文档")
        save.prompt = L("导出")
        save.nameFieldLabel = L("文件名：")
        save.canCreateDirectories = true
        if let dir = settings.lastExportDirectory, FileManager.default.fileExists(atPath: dir) {
            save.directoryURL = URL(fileURLWithPath: dir)
        } else {
            save.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
    }

    private static func presentSavePanel(_ save: NSSavePanel, from window: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        // 专注模式为无边框窗口，不能可靠挂 sheet；此时改用应用模态保存面板。
        if let window, window.styleMask.contains(.titled) {
            save.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(save.runModal())
        }
    }

    private static func performExport(document: MergedDoc,
                                      name: String,
                                      format: ExportFormat,
                                      title: String?,
                                      headerText: String?,
                                      citationLabels: [String: String],
                                      assetsDir: URL?,
                                      settings: AppSettings,
                                      theme: AppTheme,
                                      from window: NSWindow?,
                                      onExported: @escaping (URL) -> Void) {
        if format == .pdf {
            exportPDF(document: document, name: name, citationLabels: citationLabels, settings: settings, theme: theme, assetsDir: assetsDir, from: window, onExported: onExported)
            return
        }
        let save = NSSavePanel()
        configureSavePanel(save, filename: "\(name).\(format.fileExtension)", settings: settings)
        switch format {
        case .markdown: save.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        case .plainText: save.allowedContentTypes = [.plainText]
        case .docx: save.allowedContentTypes = [UTType(filenameExtension: "docx") ?? .data]
        case .pdf: save.allowedContentTypes = [.pdf]
        }
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = save.url else { return }
            do {
                switch format {
                case .markdown:
                    let text = DocumentExporter.markdown(document, title: title, citationLabels: citationLabels, assetsFolder: assetsDir == nil ? nil : "assets")
                    try text.write(to: url, atomically: true, encoding: .utf8)
                    if let assetsDir {
                        copyReferencedAssets(in: text, from: assetsDir, to: url.deletingLastPathComponent())
                    }
                case .plainText:
                    let text = DocumentExporter.plainText(document, title: title, citationLabels: citationLabels)
                    try text.write(to: url, atomically: true, encoding: .utf8)
                case .docx:
                    let data = try DocumentExporter.docx(document, title: title, headerText: headerText,
                                                         citationLabels: citationLabels, assetsDir: assetsDir)
                    try data.write(to: url)
                case .pdf:
                    break
                }
                onExported(url)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = L("导出失败")
                alert.runModal()
            }
        }
        presentSavePanel(save, from: window, completion: completion)
    }

    /// Markdown 导出使用相对路径 `assets/文件名`，把引用到的图片一并复制到导出目录。
    private static func copyReferencedAssets(in markdown: String, from assetsDir: URL, to outputDir: URL) {
        let pattern = #"!\[[^\]]*\]\(assets/([^)]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = markdown as NSString
        let names = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
            .compactMap { match -> String? in
                guard match.numberOfRanges > 1 else { return nil }
                return ns.substring(with: match.range(at: 1))
            }
        guard !names.isEmpty else { return }
        let destAssets = outputDir.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: destAssets, withIntermediateDirectories: true)
        for name in Set(names) {
            let src = assetsDir.appendingPathComponent(name)
            let dst = destAssets.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: src.path), src.standardizedFileURL != dst.standardizedFileURL {
                try? FileManager.default.removeItem(at: dst)
                try? FileManager.default.copyItem(at: src, to: dst)
            }
        }
    }

    static func exportPDF(document: MergedDoc,
                          name: String,
                          citationLabels: [String: String] = [:],
                          settings: AppSettings,
                          theme: AppTheme,
                          assetsDir: URL?,
                          from window: NSWindow?,
                          onExported: @escaping (URL) -> Void = { _ in }) {
        let save = NSSavePanel()
        configureSavePanel(save, filename: "\(name).pdf", settings: settings)
        save.allowedContentTypes = [.pdf]
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = save.url else { return }
            // PDF 固定使用浅色纸面，避免深色主题导出成白底浅字。
            let attributed = AttributedCodec.build(merged: document, settings: settings, theme: .snow, assetsDir: assetsDir, citationLabels: citationLabels)
            let printView = QWPrintView(attributed: attributed)
            let pdfData = NSMutableData()
            let op = NSPrintOperation.pdfOperation(with: printView, inside: printView.bounds, to: pdfData)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            guard op.run() else {
                let alert = NSAlert()
                alert.messageText = L("导出 PDF 失败")
                alert.informativeText = L("无法生成 PDF 文件")
                alert.runModal()
                return
            }
            do {
                try pdfData.write(to: url)
                onExported(url)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = L("导出 PDF 失败")
                alert.runModal()
            }
        }
        presentSavePanel(save, from: window, completion: completion)
    }

    static func printDocument(document: MergedDoc,
                              citationLabels: [String: String] = [:],
                              settings: AppSettings,
                              theme: AppTheme,
                              assetsDir: URL?,
                              from window: NSWindow?) {
        // 打印同样固定使用浅色纸面。
        let attributed = AttributedCodec.build(merged: document, settings: settings, theme: .snow, assetsDir: assetsDir, citationLabels: citationLabels)
        let printView = QWPrintView(attributed: attributed)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperSize = NSSize(width: 595, height: 842) // A4
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let op = NSPrintOperation(view: printView, printInfo: info)
        op.showsPrintPanel = true
        op.canSpawnSeparateThread = false
        if let window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            _ = op.run()
        }
    }
}

private struct ExportSheetView: View {
    let scopes: [ExportScopeOption]
    let defaultName: String
    let onCancel: () -> Void
    let onConfirm: (String, ExportFormat, Int) -> Void
    @State private var name: String
    @State private var format: ExportFormat = .docx
    @State private var scopeIndex: Int = 0

    init(scopes: [ExportScopeOption],
         defaultName: String,
         onCancel: @escaping () -> Void,
         onConfirm: @escaping (String, ExportFormat, Int) -> Void) {
        self.scopes = scopes
        self.defaultName = defaultName
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _name = State(initialValue: defaultName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("导出文档")).font(.system(size: 14, weight: .medium))
            VStack(alignment: .leading, spacing: 4) {
                Text(L("范围")).font(.system(size: 11)).foregroundColor(.secondary)
                Picker("", selection: $scopeIndex) {
                    ForEach(scopes.indices, id: \.self) { index in
                        Text(scopes[index].title).tag(index)
                    }
                }
                .labelsHidden()
                .pickerStyle(.radioGroup)
                .onChange(of: scopeIndex) { _, newValue in
                    guard scopes.indices.contains(newValue) else { return }
                    name = scopes[newValue].defaultName
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("文件名")).font(.system(size: 11)).foregroundColor(.secondary)
                TextField(L("名称"), text: $name).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("格式")).font(.system(size: 11)).foregroundColor(.secondary)
                Picker("", selection: $format) {
                    ForEach(ExportFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            Text(format.summary)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            HStack {
                Spacer()
                Button(L("取消")) { onCancel() }.keyboardShortcut(.cancelAction)
                Button(L("导出…")) {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let scopedName = scopes.indices.contains(scopeIndex) ? scopes[scopeIndex].defaultName : defaultName
                    onConfirm(trimmed.isEmpty ? scopedName : trimmed, format, scopeIndex)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 460)
    }
}
