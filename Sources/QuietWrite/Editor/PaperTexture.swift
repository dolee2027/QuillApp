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

/// 「绢本」主题的纸面与桌面肌理。
/// 专注模式下把纸张画成平放在哑光桌面上的实体：桌面有云斑、细颗粒、顶部柔光与四周暗角；
/// 纸张有暖色光晕、接触影 / 方向影 / 环境影三层投影、斜向受光、织纹颗粒与纸边高光。
/// 纹理图块只生成一次，绘制时平铺或拉伸，避免每次重绘都重新计算噪声。
enum PaperTexture {
    // MARK: - Cached tiles

    /// 纸面纹理：细颗粒 + 横 3pt / 纵 6pt 织纹，白底供 multiply 混合。
    private static let paperTile: CGImage? = TextureKit.makeTile(size: 96) { ctx, size in
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        var rng = TextureKit.SeededRandom(seed: 0xA11CE)
        for _ in 0..<(size * size / 4) {
            let x = CGFloat(Int(rng.nextDouble() * Double(size)))
            let y = CGFloat(Int(rng.nextDouble() * Double(size)))
            let alpha = CGFloat(0.008 + rng.nextDouble() * 0.04)
            ctx.setFillColor(CGColor(srgbRed: 0.28, green: 0.23, blue: 0.16, alpha: alpha))
            ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        var y: CGFloat = 0
        while y < CGFloat(size) {
            ctx.setFillColor(CGColor(srgbRed: 0.30, green: 0.25, blue: 0.17, alpha: 0.026))
            ctx.fill(CGRect(x: 0, y: y, width: CGFloat(size), height: 1))
            y += 3
        }
        var x: CGFloat = 0
        while x < CGFloat(size) {
            ctx.setFillColor(CGColor(srgbRed: 0.30, green: 0.25, blue: 0.17, alpha: 0.016))
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: CGFloat(size)))
            x += 6
        }
    }

    /// 桌面大尺度云斑：小尺寸随机灰度拉伸后 soft-light 混合，得到平缓的明暗起伏。
    private static let mottleTile: CGImage? = TextureKit.makeTile(size: 24) { ctx, size in
        var rng = TextureKit.SeededRandom(seed: 0x5EED)
        for y in 0..<size {
            for x in 0..<size {
                let v = 0.34 + rng.nextDouble() * 0.32
                ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }

    /// 桌面细颗粒：围绕中性灰 0.5 的噪声，soft-light 混合。
    private static let deskGrainTile: CGImage? = TextureKit.makeTile(size: 96) { ctx, size in
        var rng = TextureKit.SeededRandom(seed: 0xD35C)
        for y in 0..<size {
            for x in 0..<size {
                let v = 0.5 + (rng.nextDouble() - 0.5) * 0.55
                ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }

    // MARK: - Public drawing

    /// 窗格视图：在已铺好的纸面色上叠一层很淡的织纹与颗粒。
    static func drawPaperGrain(in rect: NSRect, ctx: CGContext) {
        guard let tile = paperTile, rect.width > 1, rect.height > 1 else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setBlendMode(.multiply)
        ctx.setAlpha(0.42)
        TextureKit.drawTile(tile, in: rect, ctx: ctx)
        ctx.restoreGState()
    }

    /// 专注模式桌面：在已铺好的桌面底色上叠云斑、细颗粒、顶部柔光与四周暗角。
    static func drawDesk(in rect: NSRect, ctx: CGContext) {
        guard rect.width > 1, rect.height > 1 else { return }
        if let mottle = mottleTile {
            ctx.saveGState()
            ctx.setBlendMode(.softLight)
            ctx.setAlpha(0.38)
            ctx.interpolationQuality = .high
            ctx.draw(mottle, in: rect)
            ctx.restoreGState()
        }
        if let grain = deskGrainTile {
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.setBlendMode(.softLight)
            ctx.setAlpha(0.5)
            TextureKit.drawTile(grain, in: rect, ctx: ctx)
            ctx.restoreGState()
        }
        // 顶部柔光：像顶灯落在桌面上
        TextureKit.drawRadial(colors: [
            CGColor(srgbRed: 1, green: 0.97, blue: 0.89, alpha: 0.16),
            CGColor(srgbRed: 1, green: 0.97, blue: 0.89, alpha: 0.05),
            CGColor(srgbRed: 1, green: 0.97, blue: 0.89, alpha: 0)
        ], locations: [0, 0.48, 1],
           center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.34),
           radius: max(rect.width, rect.height) * 0.62, ctx: ctx)
        // 四周暗角：视线收向中央的纸张
        TextureKit.drawRadial(colors: [
            CGColor(srgbRed: 0.03, green: 0.05, blue: 0.06, alpha: 0),
            CGColor(srgbRed: 0.03, green: 0.05, blue: 0.06, alpha: 0),
            CGColor(srgbRed: 0.03, green: 0.05, blue: 0.06, alpha: 0.34)
        ], locations: [0, 0.52, 1],
           center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.42),
           radius: max(rect.width, rect.height) * 0.80, ctx: ctx)
    }

    /// 专注模式纸张：光晕、三层投影、斜向受光、织纹颗粒与纸边高光。
    static func drawSheet(in sheet: NSRect, theme: AppTheme, ctx: CGContext) {
        // 1. 纸张在桌面上的一圈暖色光晕
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 44,
                      color: CGColor(srgbRed: 1, green: 0.96, blue: 0.86, alpha: 0.16))
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        ctx.restoreGState()

        // 2. 接触影：纸边紧贴桌面
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 2,
                      color: CGColor(srgbRed: 0.03, green: 0.05, blue: 0.05, alpha: 0.40))
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        ctx.restoreGState()

        // 3. 近处方向影：光从左上来，影子落向右下
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 9, height: 16), blur: 20,
                      color: CGColor(srgbRed: 0.02, green: 0.04, blue: 0.05, alpha: 0.32))
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        ctx.restoreGState()

        // 4. 远处环境影
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 20, height: 36), blur: 56,
                      color: CGColor(srgbRed: 0.02, green: 0.04, blue: 0.05, alpha: 0.30))
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        ctx.restoreGState()

        // 5. 纸面：底色 + 斜向受光 + 织纹颗粒
        ctx.saveGState()
        ctx.clip(to: sheet)
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let sheen = CGGradient(colorsSpace: space, colors: [
               CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20),
               CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
               CGColor(srgbRed: 0.36, green: 0.29, blue: 0.18, alpha: 0.055)
           ] as CFArray, locations: [0, 0.46, 1]) {
            ctx.drawLinearGradient(sheen,
                                   start: CGPoint(x: sheet.minX, y: sheet.minY),
                                   end: CGPoint(x: sheet.maxX, y: sheet.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        if let tile = paperTile {
            ctx.setBlendMode(.multiply)
            ctx.setAlpha(0.5)
            TextureKit.drawTile(tile, in: sheet, ctx: ctx)
        }
        ctx.restoreGState()

        // 6. 纸边受光：上缘一条亮线，左缘一条更淡的亮线
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSRect(x: sheet.minX + 1, y: sheet.minY + 1, width: sheet.width - 2, height: 1).fill()
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSRect(x: sheet.minX + 1, y: sheet.minY + 1, width: 1, height: sheet.height - 2).fill()
    }
}
