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
import ImageIO

/// 给高分辨率图片生成用于排版显示的降采样缩略图并缓存。
/// 原图仍完整保存在项目 `assets/` 中，缩放时只改 `ImageRef.scale`，不改动原图。
final class ImageThumbnailCache {
    static let shared = ImageThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 32
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    /// 仅供测试：临时调整 NSCache 限额，避免并行测试的内存压力导致缓存提前淘汰。
    func setLimitsForTesting(countLimit: Int, totalCostLimit: Int) {
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
    }

    func image(at url: URL, maxPixel: Int = 1600) -> NSImage? {
        let key = "\(url.path)#\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 64),
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }

        let pixelW = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? cg.width
        let pixelH = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? cg.height
        let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let dpiH = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 72
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotated = (5...8).contains(orientation)
        let pointW = max(1, Double(rotated ? pixelH : pixelW) * 72.0 / max(1, dpiW))
        let pointH = max(1, Double(rotated ? pixelW : pixelH) * 72.0 / max(1, dpiH))
        let size = NSSize(width: pointW, height: pointH)

        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        cache.setObject(image, forKey: key, cost: cg.width * cg.height * 4)
        return image
    }

    /// 读取原图的像素尺寸与 DPI，供「编辑图像」面板展示。
    static func pixelInfo(at url: URL) -> (width: Int, height: Int, dpi: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = props[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue ?? 72
        return (w.intValue, h.intValue, dpi)
    }

    func clear() { cache.removeAllObjects() }
}
