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

/// 「星空」主题的纸面与桌面：单一深靛夜色的细绒哑光肌理，无图形、无色块。
/// 专注模式下光从右上来、纸影落左下；纸面接近纯色，只留极淡的细颗粒。
enum StarryNightTexture {
    /// 细绒颗粒：围绕中性灰的均匀噪声，soft-light 混合。
    private static let grainTile: CGImage? = TextureKit.makeTile(size: 96) { ctx, size in
        var rng = TextureKit.SeededRandom(seed: 0x57A11)
        for y in 0..<size {
            for x in 0..<size {
                let v = CGFloat(0.5 + (rng.nextDouble() - 0.5) * 0.38)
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
        ctx.setAlpha(0.22)
        TextureKit.drawTile(tile, in: rect, ctx: ctx)
        ctx.restoreGState()
    }

    /// 专注模式桌面：中心一点冷蓝空气感、四周轻暗角与极细绒粒。
    static func drawDesk(in rect: NSRect, ctx: CGContext) {
        guard rect.width > 1, rect.height > 1 else { return }
        TextureKit.drawRadial(colors: [
            TextureKit.color(0x223052, 0.14),
            TextureKit.color(0x223052, 0)
        ], locations: [0, 1],
           center: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.42),
           radius: max(rect.width, rect.height) * 0.60, ctx: ctx)
        TextureKit.drawRadial(colors: [
            TextureKit.color(0x04070E, 0),
            TextureKit.color(0x04070E, 0),
            TextureKit.color(0x04070E, 0.44)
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

    /// 专注模式纸张：纯色纸面、柔和多层投影（落左下）与极淡纸边暖光。
    static func drawSheet(in sheet: NSRect, theme: AppTheme, ctx: CGContext) {
        shadowFill(sheet, theme: theme, offset: CGSize(width: 0, height: 1), blur: 1.5,
                   color: TextureKit.color(0x00050C, 0.44), ctx: ctx)
        shadowFill(sheet, theme: theme, offset: CGSize(width: -10, height: 18), blur: 24,
                   color: TextureKit.color(0x00050C, 0.30), ctx: ctx)
        shadowFill(sheet, theme: theme, offset: CGSize(width: -24, height: 46), blur: 60,
                   color: TextureKit.color(0x00050C, 0.32), ctx: ctx)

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

        // 纸边受光：上缘与右缘各一条极淡的暖色亮线（照片光从右上来）
        ctx.saveGState()
        ctx.setFillColor(TextureKit.color(0xFFEBBE, 0.16))
        ctx.fill(CGRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: 1))
        ctx.fill(CGRect(x: sheet.maxX - 1, y: sheet.minY, width: 1, height: sheet.height))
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
