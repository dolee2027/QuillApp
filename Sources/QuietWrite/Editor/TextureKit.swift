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
import CoreGraphics

/// 主题纸面/桌面肌理共用的绘制工具：固定种子随机、纹理图块生成与显式平铺、径向渐变。
enum TextureKit {
    static func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    /// 按 1:1 像素显式平铺纹理，避免 `byTiling`／`draw(in:)` 在 Retina 上下文里被拉伸。
    static func drawTile(_ image: CGImage, in rect: NSRect, ctx: CGContext) {
        let scale = max(abs(ctx.ctm.a), 0.5)
        let tileW = CGFloat(image.width) / scale
        let tileH = CGFloat(image.height) / scale
        guard tileW > 0, tileH > 0 else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        var y = rect.minY
        while y < rect.maxY {
            var x = rect.minX
            while x < rect.maxX {
                ctx.draw(image, in: CGRect(x: x, y: y, width: tileW, height: tileH))
                x += tileW
            }
            y += tileH
        }
        ctx.restoreGState()
    }

    static func makeTile(size: Int, draw: (CGContext, Int) -> Void) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShouldAntialias(false)
        draw(ctx, size)
        return ctx.makeImage()
    }

    static func drawRadial(colors: [CGColor], locations: [CGFloat],
                           center: CGPoint, radius: CGFloat, ctx: CGContext) {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard radius > 0,
              let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) else { return }
        ctx.saveGState()
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// 固定种子的随机数，保证每次启动生成的纹理一致。
    struct SeededRandom {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        }

        mutating func nextDouble() -> Double {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let value = state &* 2685821657736338717
            return Double(value >> 11) / Double(UInt64(1) << 53)
        }
    }
}
