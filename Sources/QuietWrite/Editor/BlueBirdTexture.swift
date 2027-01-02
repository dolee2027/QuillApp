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

/// 「青鸟」主题的纸面与桌面：干净珍珠纸与细绒雾绿哑光底，无图形、无色块。
/// 专注模式为漫射柔光、灰紫调柔影，纸面接近纯色，只留极淡的细粉颗粒。
enum BlueBirdTexture {
    /// 细粉颗粒：围绕中性灰的均匀噪声，soft-light 混合。
    private static let grainTile: CGImage? = TextureKit.makeTile(size: 96) { ctx, size in
        var rng = TextureKit.SeededRandom(seed: 0xB1AD1)
        for y in 0..<size {
            for x in 0..<size {
                let v = CGFloat(0.5 + (rng.nextDouble() - 0.5) * 0.44)
                ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }

    /// 窗格视图：纸面接近纯色，只叠一层几乎看不见的细颗粒。
    static func drawPaperGrain(in rect: NSRect, ctx: CGContext) {
        guard let tile = grainTile, rect.width > 1, rect.height > 1 else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setBlendMode(.softLight)
        ctx.setAlpha(0.20)
        TextureKit.drawTile(tile, in: rect, ctx: ctx)
        ctx.restoreGState()
    }

    /// 专注模式桌面：漫射柔光、轻暗角与极细绒粒。
    static func drawDesk(in rect: NSRect, ctx: CGContext) {
        guard rect.width > 1, rect.height > 1 else { return }
        TextureKit.drawRadial(colors: [
            TextureKit.color(0xE8E6DA, 0.055),
            TextureKit.color(0xE8E6DA, 0)
        ], locations: [0, 1],
           center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.38),
           radius: max(rect.width, rect.height) * 0.62, ctx: ctx)
        TextureKit.drawRadial(colors: [
            TextureKit.color(0x101A14, 0),
            TextureKit.color(0x101A14, 0),
            TextureKit.color(0x101A14, 0.24)
        ], locations: [0, 0.5, 1],
           center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.44),
           radius: max(rect.width, rect.height) * 0.78, ctx: ctx)
        if let tile = grainTile {
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.setBlendMode(.softLight)
            ctx.setAlpha(0.5)
            TextureKit.drawTile(tile, in: rect, ctx: ctx)
            ctx.restoreGState()
        }
    }

    /// 专注模式纸张：纯色纸面、灰紫调漫射柔影与极淡纸边高光。
    static func drawSheet(in sheet: NSRect, theme: AppTheme, ctx: CGContext) {
        shadowFill(sheet, theme: theme, offset: CGSize(width: 0, height: 1.5), blur: 2,
                   color: TextureKit.color(0x28263A, 0.20), ctx: ctx)
        shadowFill(sheet, theme: theme, offset: CGSize(width: 5, height: 14), blur: 18,
                   color: TextureKit.color(0x28263A, 0.15), ctx: ctx)
        shadowFill(sheet, theme: theme, offset: CGSize(width: 16, height: 36), blur: 58,
                   color: TextureKit.color(0x242834, 0.20), ctx: ctx)

        ctx.saveGState()
        ctx.clip(to: sheet)
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        if let tile = grainTile {
            ctx.setBlendMode(.softLight)
            ctx.setAlpha(0.20)
            TextureKit.drawTile(tile, in: sheet, ctx: ctx)
        }
        ctx.restoreGState()

        // 纸边受光：上缘与左缘极淡的鸽白亮线
        ctx.saveGState()
        ctx.setFillColor(TextureKit.color(0xFFFFFF, 0.28))
        ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: 1))
        ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: 1, height: sheet.height))
        ctx.restoreGState()
    }

    private static func shadowFill(_ sheet: NSRect, theme: AppTheme, offset: CGSize, blur: CGFloat,
                                   color: CGColor, ctx: CGContext) {
        ctx.saveGState()
        ctx.setShadow(offset: offset, blur: blur, color: color)
        ctx.setFillColor(theme.nsEditorBackground.cgColor)
        ctx.fill(sheet)
        ctx.restoreGState()
    }
}
