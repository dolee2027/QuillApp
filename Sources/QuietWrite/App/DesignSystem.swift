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

import SwiftUI
import AppKit
import QuietWriteCore

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

/// Semantic color tokens for the three built-in themes.
struct AppTheme: Equatable {
    let name: ThemeName
    let isDark: Bool
    let windowHex: UInt32
    let editorHex: UInt32
    let sidebarHex: UInt32
    let textHex: UInt32
    let secondaryHex: UInt32
    let accentHex: UInt32
    let hairlineHex: UInt32
    let selectionHex: UInt32
    let quoteRuleHex: UInt32
    let fieldHex: UInt32
    let userBubbleHex: UInt32
    let addedHex: UInt32
    let removedHex: UInt32
    let floatingHex: UInt32
    /// Backdrop around the paper sheet in focus mode.
    let deskHex: UInt32

    var windowBackground: Color { Color(hex: windowHex) }
    var editorBackground: Color { Color(hex: editorHex) }
    var sidebarBackground: Color { Color(hex: sidebarHex) }
    var text: Color { Color(hex: textHex) }
    var secondaryText: Color { Color(hex: secondaryHex) }
    var accent: Color { Color(hex: accentHex) }
    var hairline: Color { Color(hex: hairlineHex) }
    var selection: Color { Color(hex: selectionHex) }
    var quoteRule: Color { Color(hex: quoteRuleHex) }
    var fieldBackground: Color { Color(hex: fieldHex) }
    var userBubble: Color { Color(hex: userBubbleHex) }
    var addedTint: Color { Color(hex: addedHex) }
    var removedTint: Color { Color(hex: removedHex) }
    var floatingBackground: Color { Color(hex: floatingHex) }
    var deskBackground: Color { Color(hex: deskHex) }

    // MARK: AI 写作副驾驶语义色

    /// Composer 输入卡片底色：比侧栏略亮，形成一枚「纸片」。
    var composerFill: Color { Color(hex: editorHex) }
    var composerStroke: Color { Color(hex: hairlineHex) }
    /// 上下文 chip 底色与描边。
    var chipFill: Color { Color(hex: fieldHex) }
    var chipStroke: Color { Color(hex: hairlineHex) }
    /// 助手消息 / 建议卡片的极轻底色。
    var assistantSurface: Color { Color(hex: fieldHex).opacity(isDark ? 0.9 : 0.7) }
    /// 计划卡片底色。
    var planSurface: Color { Color(hex: editorHex).opacity(isDark ? 0.9 : 0.88) }
    /// 录音状态的呼吸点与强调色。
    var recordingHex: UInt32 { isDark ? 0xE08A7A : 0xB4543F }
    var recording: Color { Color(hex: recordingHex) }
    var nsRecording: NSColor { NSColor(hex: recordingHex) }
    /// 流式进度环的轨道色。
    var progressTrack: Color { Color(hex: hairlineHex).opacity(0.8) }
    var aiWarning: Color { Color(hex: isDark ? 0xE39A8B : 0xA65343) }
    var aiSuccess: Color { Color(hex: isDark ? 0x8FBF9A : 0x4C8A5C) }

    // MARK: 签条与键帽（原位协作浮层）

    /// 浮层签条底色：比正文纸面略深一档，像夹在稿纸边上的便签。
    var noteSurface: Color { Color(hex: floatingHex) }
    var noteStroke: Color { Color(hex: hairlineHex) }
    var noteShadow: Color { Color.black.opacity(isDark ? 0.38 : 0.12) }
    /// 键帽底色与描边。
    var keyCapFill: Color { Color(hex: fieldHex) }
    var keyCapStroke: Color { Color(hex: hairlineHex) }

    var nsEditorBackground: NSColor { NSColor(hex: editorHex) }
    var nsSidebarBackground: NSColor { NSColor(hex: sidebarHex) }
    var nsWindowBackground: NSColor { NSColor(hex: windowHex) }
    var nsDeskBackground: NSColor { NSColor(hex: deskHex) }
    var nsHairline: NSColor { NSColor(hex: hairlineHex) }
    var nsText: NSColor { NSColor(hex: textHex) }
    var nsSecondaryText: NSColor { NSColor(hex: secondaryHex) }
    var nsAccent: NSColor { NSColor(hex: accentHex) }
    var nsSelection: NSColor { NSColor(hex: selectionHex) }
    var nsQuoteRule: NSColor { NSColor(hex: quoteRuleHex) }
    var nsFieldBackground: NSColor { NSColor(hex: fieldHex) }

    var colorScheme: ColorScheme { isDark ? .dark : .light }

    static let paper = AppTheme(
        name: .paper, isDark: false,
        windowHex: 0xF3EDE1, editorHex: 0xFAF6EE, sidebarHex: 0xEFE8DA,
        textHex: 0x2B2722, secondaryHex: 0x8A8175, accentHex: 0x8C5A3C,
        hairlineHex: 0xE3DBCB, selectionHex: 0xE4D7C1, quoteRuleHex: 0xC9B79C,
        fieldHex: 0xF5EFE4, userBubbleHex: 0xECE3D4, addedHex: 0xE3EADD,
        removedHex: 0xF0DDD8, floatingHex: 0xEFE8DA, deskHex: 0xE6DCC9
    )

    static let snow = AppTheme(
        name: .snow, isDark: false,
        windowHex: 0xFFFFFF, editorHex: 0xFFFFFF, sidebarHex: 0xF7F7F5,
        textHex: 0x1E1E1E, secondaryHex: 0x86868B, accentHex: 0x4E6B73,
        hairlineHex: 0xECECEA, selectionHex: 0xDCE6EA, quoteRuleHex: 0xBFCBD0,
        fieldHex: 0xF5F5F3, userBubbleHex: 0xF1EFEA, addedHex: 0xE4EFE6,
        removedHex: 0xF4DFDC, floatingHex: 0xF7F7F5, deskHex: 0xEDEDEA
    )

    static let ink = AppTheme(
        name: .ink, isDark: true,
        windowHex: 0x1A1917, editorHex: 0x201E1B, sidebarHex: 0x171614,
        textHex: 0xE8E1D5, secondaryHex: 0x9A9184, accentHex: 0xC99A6B,
        hairlineHex: 0x2E2B26, selectionHex: 0x3A342B, quoteRuleHex: 0x6B5A44,
        fieldHex: 0x26231F, userBubbleHex: 0x2A2722, addedHex: 0x26332A,
        removedHex: 0x382624, floatingHex: 0x26231F, deskHex: 0x121110
    )

    static let celadon = AppTheme(
        name: .celadon, isDark: false,
        windowHex: 0xEAF0EB, editorHex: 0xF6FAF6, sidebarHex: 0xE3EBE5,
        textHex: 0x24332E, secondaryHex: 0x71847C, accentHex: 0x3E7C6B,
        hairlineHex: 0xD3E0D8, selectionHex: 0xD3E6DA, quoteRuleHex: 0x9FBFB1,
        fieldHex: 0xEDF3EE, userBubbleHex: 0xE1ECE5, addedHex: 0xDBEBE0,
        removedHex: 0xF0DCD5, floatingHex: 0xE6EFE9, deskHex: 0xD4E2D8
    )

    /// 子夜：靛蓝夜色纸面配低饱和旧金，沉静而不失温度。
    static let ziye = AppTheme(
        name: .ziye, isDark: true,
        windowHex: 0x131720, editorHex: 0x1A202B, sidebarHex: 0x10131B,
        textHex: 0xE5E2D9, secondaryHex: 0x8891A2, accentHex: 0xC4A771,
        hairlineHex: 0x242C3A, selectionHex: 0x293446, quoteRuleHex: 0x586680,
        fieldHex: 0x1E2531, userBubbleHex: 0x232B3A, addedHex: 0x1E2D2A,
        removedHex: 0x32242B, floatingHex: 0x1D2430, deskHex: 0x0C0F15
    )

    /// 绢本：宋画绢本，暖象牙纸面、石青强调与深青灰专注桌面，专注模式另有纸面与桌面肌理。
    static let juanben = AppTheme(
        name: .juanben, isDark: false,
        windowHex: 0xE3DBC8, editorHex: 0xF6F1E2, sidebarHex: 0xDBD2BC,
        textHex: 0x2A2621, secondaryHex: 0x756A56, accentHex: 0x3E5E70,
        hairlineHex: 0xDDD3BD, selectionHex: 0xD5DEDC, quoteRuleHex: 0xA2B4B3,
        fieldHex: 0xEFE8D5, userBubbleHex: 0xE4DDC8, addedHex: 0xE0E4D0,
        removedHex: 0xEEDFD3, floatingHex: 0xEDE5D1, deskHex: 0x3A4A50
    )

    /// 星空：梵高星月夜的深靛夜色与暖金星光；单一深蓝细绒桌面，纸面干净安静。
    static let xingkong = AppTheme(
        name: .xingkong, isDark: true,
        windowHex: 0x131927, editorHex: 0x1C2334, sidebarHex: 0x111621,
        textHex: 0xE3E0D6, secondaryHex: 0x9099AE, accentHex: 0xD2AB62,
        hairlineHex: 0x2F3648, selectionHex: 0x30345A, quoteRuleHex: 0x5F7F8A,
        fieldHex: 0x20273A, userBubbleHex: 0x242C42, addedHex: 0x1E3238,
        removedHex: 0x362A38, floatingHex: 0x1B2234, deskHex: 0x0A0F1A
    )

    /// 青鸟：洛朗桑《三只青鸟》的雾绿、长春花蓝与灰粉；干净珍珠纸配细绒雾绿桌面。
    static let qingniao = AppTheme(
        name: .qingniao, isDark: false,
        windowHex: 0xD7DFD6, editorHex: 0xF4F2EB, sidebarHex: 0xCCD7CD,
        textHex: 0x2C3832, secondaryHex: 0x5B6960, accentHex: 0x54609A,
        hairlineHex: 0xD2D9D0, selectionHex: 0xD8D4E9, quoteRuleHex: 0xABACCB,
        fieldHex: 0xE9EAE0, userBubbleHex: 0xE8DAD4, addedHex: 0xDCE5D7,
        removedHex: 0xEEDAD5, floatingHex: 0xEEE3DD, deskHex: 0x4C6155
    )

    /// 纸面与桌面的完成度：决定专注模式纸张质感与桌面肌理。
    var finish: ThemeFinish {
        switch name {
        case .juanben: return .silk
        case .xingkong: return .starryNight
        case .qingniao: return .blueBird
        default: return .plain
        }
    }

    static func named(_ name: ThemeName) -> AppTheme {
        switch name {
        case .paper: return .paper
        case .snow: return .snow
        case .ink: return .ink
        case .celadon: return .celadon
        case .ziye: return .ziye
        case .juanben: return .juanben
        case .xingkong: return .xingkong
        case .qingniao: return .qingniao
        }
    }
}

/// 主题的纸面/桌面完成度：纯平、绢本织纹、星空夜绒、青鸟粉纸。
enum ThemeFinish {
    case plain
    case silk
    case starryNight
    case blueBird
}

enum FontLibrary {
    static let choices: [(id: String, title: String)] = [
        ("Songti SC", L("宋体")),
        ("PingFang SC", L("苹方")),
    ]

    static func font(name: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let psName: String
        switch name {
        case "Songti SC":
            psName = bold ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
        case "PingFang SC":
            psName = bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        default:
            psName = name
        }
        var font = NSFont(name: psName, size: size)
            ?? NSFont(name: name, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        if italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }
}

struct EditorTypography {
    let settings: AppSettings

    func fontSize(for style: ParagraphStyle) -> CGFloat {
        let base = CGFloat(settings.fontSize)
        switch style {
        case .h1: return (base * 1.42).rounded()
        case .h2: return (base * 1.2).rounded()
        case .h3: return (base * 1.06).rounded()
        case .quote: return max(12, base - 1)
        default: return base
        }
    }

    /// 为列表段落创建原生 NSTextList（自动计算 1. / A. / i. 等编号）。
    func textList(for style: ParagraphStyle) -> NSTextList? {
        guard style.isList else { return nil }
        let format: NSTextList.MarkerFormat
        switch style {
        case .bullet: format = NSTextList.MarkerFormat(rawValue: "{bullet}")
        case .bulletCircle: format = NSTextList.MarkerFormat(rawValue: "{circle}")
        case .bulletSquare: format = NSTextList.MarkerFormat(rawValue: "{square}")
        case .bulletDash: format = NSTextList.MarkerFormat(rawValue: "–")
        case .check: format = NSTextList.MarkerFormat(rawValue: "{checkbox}")
        case .ordered: format = NSTextList.MarkerFormat(rawValue: "{decimal}.")
        case .orderedParen: format = NSTextList.MarkerFormat(rawValue: "{decimal})")
        case .alphaUpper: format = NSTextList.MarkerFormat(rawValue: "{uppercaseAlpha}.")
        case .alphaLower: format = NSTextList.MarkerFormat(rawValue: "{lowercaseAlpha}.")
        case .romanUpper: format = NSTextList.MarkerFormat(rawValue: "{uppercaseRoman}.")
        case .romanLower: format = NSTextList.MarkerFormat(rawValue: "{lowercaseRoman}.")
        default: return nil
        }
        return NSTextList(markerFormat: format, options: [], startingItemNumber: 1)
    }

    private static let measuringLayoutManager = NSLayoutManager()

    func nsAlignment(_ alignment: ParagraphAlignment) -> NSTextAlignment {
        switch alignment {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }

    func paragraphStyle(for style: ParagraphStyle, font: NSFont, alignment: ParagraphAlignment? = nil, list: NSTextList? = nil) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        let base = CGFloat(settings.fontSize)
        // 与 Word 的「多倍行距」一致：lineHeightMultiple 直接是字体单倍行高的倍数。
        let bodyFactor = max(1.0, CGFloat(settings.lineHeight))
        let factor: CGFloat = style.isHeading ? max(1.0, bodyFactor * 0.85) : bodyFactor
        p.lineHeightMultiple = factor
        switch style {
        case .body:
            p.alignment = .natural
            if settings.firstLineIndent {
                p.firstLineHeadIndent = base * 2
                p.headIndent = 0
            } else {
                p.firstLineHeadIndent = 0
                p.headIndent = 0
            }
            p.paragraphSpacing = base * CGFloat(max(0, settings.paragraphSpacing))
        case .h1:
            p.paragraphSpacingBefore = base * 1.6
            p.paragraphSpacing = base * 0.7
        case .h2:
            p.paragraphSpacingBefore = base * 1.25
            p.paragraphSpacing = base * 0.5
        case .h3:
            p.paragraphSpacingBefore = base * 1.0
            p.paragraphSpacing = base * 0.4
        case .quote:
            p.firstLineHeadIndent = base * 1.4
            p.headIndent = base * 1.4
            p.paragraphSpacingBefore = base * 0.45
            p.paragraphSpacing = base * 0.55
        default:
            if style.isList {
                // 列表文字统一从悬挂缩进处开始：首行正文与后续折行的首字左对齐；
                // 列表符号 / 编号绘制在左侧留白中（CompositionTextView.drawListMarkers）。
                let indent = (base * 2.2).rounded()
                p.firstLineHeadIndent = indent
                p.headIndent = indent
                p.paragraphSpacingBefore = base * 0.12
                p.paragraphSpacing = base * 0.25
                p.tabStops = [NSTextTab(textAlignment: .left, location: indent, options: [:])]
                if let list { p.textLists = [list] }
            }
        }
        if let alignment {
            p.alignment = nsAlignment(alignment)
        }
        p.lineBreakMode = .byWordWrapping
        return p
    }

    /// 图片段落：无首行缩进，上下留出呼吸空间。
    func imageParagraphStyle(for style: ParagraphStyle, font: NSFont, alignment: ParagraphAlignment) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        let base = CGFloat(settings.fontSize)
        p.firstLineHeadIndent = 0
        p.headIndent = 0
        p.paragraphSpacingBefore = base * 0.55
        p.paragraphSpacing = base * 0.8
        p.lineHeightMultiple = 1.0
        p.alignment = nsAlignment(alignment)
        p.lineBreakMode = .byWordWrapping
        return p
    }

    /// 表格单元格段落：紧凑排版。
    func tableCellParagraphStyle(font: NSFont, alignment: ParagraphAlignment?) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = 0
        p.headIndent = 0
        p.paragraphSpacingBefore = 2
        p.paragraphSpacing = 2
        let natural = Self.measuringLayoutManager.defaultLineHeight(for: font)
        if natural > 0 {
            p.lineHeightMultiple = (font.pointSize * 1.32) / natural
        }
        p.alignment = nsAlignment(alignment ?? .left)
        p.lineBreakMode = .byWordWrapping
        return p
    }
}

enum UIAssets {
    static let sidebarWidth: CGFloat = 248
    static let aiPanelWidth: CGFloat = 356
    static let topBarHeight: CGFloat = 44
    static let focusTransition: Double = 0.25
}

/// 原位协作条等浮层的度量与动效。
enum OverlayMetrics {
    static let maxWidth: CGFloat = 420
    static let minWidth: CGFloat = 300
    static let cornerRadius: CGFloat = 10
    static let padding: CGFloat = 12
    static let gap: CGFloat = 10
    /// 轻微上浮 + 淡入，无弹跳。
    static let appearDuration: Double = 0.14
}
