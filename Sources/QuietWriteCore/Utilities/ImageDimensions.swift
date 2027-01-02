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
import ImageIO

/// 读取图片文件的像素尺寸与 DPI（Core 层自备，供导入等无 App 依赖的场景使用）。
/// 与 App 层 `ImageThumbnailCache.pixelInfo(at:)` 行为一致。
enum ImageDimensions {
    struct Info: Equatable, Sendable {
        let pixelWidth: Int
        let pixelHeight: Int
        let dpi: Int
    }

    static func pixelInfo(at url: URL) -> Info? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = props[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue ?? 72
        return Info(pixelWidth: w.intValue, pixelHeight: h.intValue, dpi: dpi > 0 ? dpi : 72)
    }
}
