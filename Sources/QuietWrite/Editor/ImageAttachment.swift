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
import QuietWriteCore

/// 文档里的图片附件：携带 `ImageRef`（文件名、缩放比例、原始尺寸），
/// 用自定义单元格按显示尺寸绘制，缩放只改附件单元格大小而不改原图。
final class QWImageAttachment: NSTextAttachment {
    let ref: ImageRef

    init(ref: ImageRef, image: NSImage?, displaySize: NSSize? = nil) {
        self.ref = ref
        super.init(data: nil, ofType: nil)
        let size = displaySize ?? NSSize(width: ref.displayWidth, height: ref.displayHeight)
        let cell = QWImageAttachmentCell(image: image, displaySize: size, ref: ref)
        self.attachmentCell = cell
        // 不能设置 self.image：NSTextAttachment.image 的 setter 会清空 attachmentCell，
        // 让系统改用 NSImageCell 的原始尺寸绘制，导致所有缩放都失效。
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var image: NSImage? {
        get { (attachmentCell as? QWImageAttachmentCell)?.nsImage }
        set {
            guard let cell = attachmentCell as? QWImageAttachmentCell else { return }
            cell.nsImage = newValue
        }
    }
}

final class QWImageAttachmentCell: NSTextAttachmentCell {
    var nsImage: NSImage?
    let displaySize: NSSize
    let ref: ImageRef

    init(image: NSImage?, displaySize: NSSize, ref: ImageRef) {
        self.nsImage = image
        self.displaySize = displaySize
        self.ref = ref
        super.init(imageCell: image)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func cellSize() -> NSSize {
        displaySize
    }

    override func cellBaselineOffset() -> NSPoint {
        .zero
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        drawContent(in: cellFrame)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        drawContent(in: cellFrame)
    }

    private func drawContent(in frame: NSRect) {
        if let nsImage {
            let size = nsImage.size
            guard size.width > 0, size.height > 0 else { return }
            nsImage.draw(in: frame, from: NSRect(origin: .zero, size: size), operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else {
            let rect = frame.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            NSColor.secondaryLabelColor.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
            let text = L("图片无法加载") as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let textSize = text.size(withAttributes: attrs)
            let origin = NSPoint(x: frame.midX - textSize.width / 2, y: frame.midY - textSize.height / 2)
            text.draw(at: origin, withAttributes: attrs)
        }
    }
}

enum ImageScaleCommand: Equatable {
    case fitWidth
    case actualSize
    case percent(Double)
    case exact(Double)
    case enlarge
    case shrink
}
