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

// Generates the Quill app icon (an ivory-and-gold feather quill on deep ink blue) as an .iconset directory.
// Usage: swift scripts/make_icon.swift <output-iconset-dir>

let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "build/AppIcon.iconset"
let outURL = URL(fileURLWithPath: outDir)

_ = NSApplication.shared

let fm = FileManager.default
try? fm.createDirectory(at: outURL, withIntermediateDirectories: true)

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

// MARK: - Geometry helpers

struct V {
    var x: CGFloat
    var y: CGFloat
    init(_ x: CGFloat, _ y: CGFloat) { self.x = x; self.y = y }
    static func + (a: V, b: V) -> V { V(a.x + b.x, a.y + b.y) }
    static func - (a: V, b: V) -> V { V(a.x - b.x, a.y - b.y) }
    static func * (a: V, s: CGFloat) -> V { V(a.x * s, a.y * s) }
    var length: CGFloat { sqrt(x * x + y * y) }
    var normalized: V {
        let l = length
        return l > 0.0001 ? V(x / l, y / l) : V(1, 0)
    }
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

func quad(_ p0: V, _ c: V, _ p2: V, _ t: CGFloat) -> V {
    let mt = 1 - t
    return p0 * (mt * mt) + c * (2 * mt * t) + p2 * (t * t)
}

func quadDeriv(_ p0: V, _ c: V, _ p2: V, _ t: CGFloat) -> V {
    let mt = 1 - t
    return (c - p0) * (2 * mt) + (p2 - c) * (2 * t)
}

func cubic(_ p0: V, _ c1: V, _ c2: V, _ p3: V, _ t: CGFloat) -> V {
    let mt = 1 - t
    return p0 * (mt * mt * mt) + c1 * (3 * mt * mt * t) + c2 * (3 * mt * t * t) + p3 * (t * t * t)
}

func cubicDeriv(_ p0: V, _ c1: V, _ c2: V, _ p3: V, _ t: CGFloat) -> V {
    let mt = 1 - t
    return (c1 - p0) * (3 * mt * mt) + (c2 - c1) * (6 * mt * t) + (p3 - c2) * (3 * t * t)
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func linearGradient(_ cg: CGContext, colors: [CGColor], locations: [CGFloat], from: V, to: V, options: CGGradientDrawingOptions = []) {
    guard let gradient = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: locations) else { return }
    cg.drawLinearGradient(gradient, start: from.cg, end: to.cg, options: options)
}

func radialGradient(_ cg: CGContext, colors: [CGColor], locations: [CGFloat], center: V, radius: CGFloat, options: CGGradientDrawingOptions = []) {
    guard let gradient = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: locations) else { return }
    cg.drawRadialGradient(gradient, startCenter: center.cg, startRadius: 0, endCenter: center.cg, endRadius: radius, options: options)
}

// Deterministic pseudo random for the grain texture.
struct Rand {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}

// MARK: - Icon palette (1024 space)

let canvas: CGFloat = 1024
let cardRect = CGRect(x: 84, y: 84, width: 856, height: 856)
let cardRadius: CGFloat = 192

let shaftBase = V(356, 330)
let shaftControl = V(516, 592)
let shaftTip = V(790, 856)

let inkNight = color(0x0A1422)
let inkDeep = color(0x172B3F)
let inkMid = color(0x29465E)
let goldLight = color(0xFFF3D2)
let goldMid = color(0xF0C680)
let goldDeep = color(0xC28B47)
let ivoryBright = color(0xFFFBF0)
let ivoryWarm = color(0xF8E9CA)
let ivoryShade = color(0xDDC08C)

// MARK: - Drawing

func drawBackground(_ cg: CGContext) {
    // Deep ink-blue base with a diagonal light falloff.
    linearGradient(cg,
                   colors: [color(0x24435D), color(0x142A3F), inkNight],
                   locations: [0, 0.52, 1],
                   from: V(170, 960), to: V(900, 90),
                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Warm glow behind the feather.
    radialGradient(cg,
                   colors: [color(0xF4CC8A, 0.38), color(0xE3AE64, 0.13), color(0xE3AE64, 0)],
                   locations: [0, 0.50, 1],
                   center: V(420, 640), radius: 540)

    // Cool rim light at lower right.
    radialGradient(cg,
                   colors: [color(0x5E93B4, 0.16), color(0x5E93B4, 0)],
                   locations: [0, 1],
                   center: V(890, 180), radius: 420)

    // Fine grain + faint diagonal brush texture for a tactile, paper-ink feel.
    var rng = Rand(state: 0x51A7D3B9)
    cg.saveGState()
    cg.setLineCap(.round)
    for _ in 0..<26 {
        let start = V(rng.range(90, 940), rng.range(90, 940))
        let len = rng.range(50, 170)
        let angle = -38.0 * .pi / 180.0
        let end = start + V(cos(angle), sin(angle)) * len
        let white = rng.next() > 0.5
        let col = white ? color(0xFFFFFF, rng.range(0.008, 0.022)) : color(0x000000, rng.range(0.012, 0.03))
        cg.setStrokeColor(col)
        cg.setLineWidth(rng.range(1, 2.6))
        cg.move(to: start.cg)
        cg.addLine(to: end.cg)
        cg.strokePath()
    }
    for _ in 0..<1500 {
        let p = V(rng.range(84, 940), rng.range(84, 940))
        let r = rng.range(0.5, 2.0)
        let white = rng.next() > 0.45
        cg.setFillColor(white ? color(0xFFFFFF, rng.range(0.01, 0.032)) : color(0x000000, rng.range(0.015, 0.04)))
        cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }
    cg.restoreGState()

    // Vignette.
    radialGradient(cg,
                   colors: [color(0x000000, 0), color(0x000000, 0), color(0x000000, 0.42)],
                   locations: [0, 0.55, 1],
                   center: V(512, 512), radius: 640)
}

func vaneProfile(_ u: CGFloat) -> CGFloat {
    // Widest a little past the middle; tapers smoothly to both ends.
    let s = sin(.pi * u)
    return pow(max(0, s), 0.66) * (0.80 + 0.32 * u)
}

/// Build one side of the vane envelope and barbs.
func drawVane(_ cg: CGContext) {
    let t0: CGFloat = 0.135
    let t1: CGFloat = 0.975
    let leftMax: CGFloat = 214
    let rightMax: CGFloat = 160
    let leftSweep: CGFloat = 25.0 * .pi / 180.0
    let rightSweep: CGFloat = 21.0 * .pi / 180.0

    func barbGeometry(t: CGFloat, side: CGFloat) -> (start: V, dir: V, len: CGFloat, normal: V, tangent: V) {
        let s = quad(shaftBase, shaftControl, shaftTip, t)
        let d = quadDeriv(shaftBase, shaftControl, shaftTip, t).normalized
        let normal = V(-d.y, d.x) * side
        let sweep = side > 0 ? leftSweep : rightSweep
        let dir = (normal * cos(sweep) - d * sin(sweep)).normalized
        let u = (t - t0) / (t1 - t0)
        let base = side > 0 ? leftMax : rightMax
        let len = base * vaneProfile(u)
        return (s, dir, len, normal, d)
    }

    // Soft cream silhouette underlay (keeps the vane luminous and casts a depth shadow).
    let outline = CGMutablePath()
    let samples = 48
    var first = true
    for i in 0...samples {
        let t = t0 + (t1 - t0) * CGFloat(i) / CGFloat(samples)
        let g = barbGeometry(t: t, side: 1)
        let p = g.start + g.dir * g.len * 0.97
        if first { outline.move(to: p.cg); first = false } else { outline.addLine(to: p.cg) }
    }
    for i in stride(from: samples, through: 0, by: -1) {
        let t = t0 + (t1 - t0) * CGFloat(i) / CGFloat(samples)
        let g = barbGeometry(t: t, side: -1)
        let p = g.start + g.dir * g.len * 0.97
        outline.addLine(to: p.cg)
    }
    outline.closeSubpath()

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 18, height: -20), blur: 38, color: color(0x000000, 0.40))
    cg.addPath(outline)
    cg.clip()
    linearGradient(cg,
                   colors: [color(0xF3E2C2), color(0xEBD5AE), color(0xCFB07C)],
                   locations: [0, 0.55, 1],
                   from: V(320, 800), to: V(720, 430),
                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    cg.restoreGState()

    // Individual barbs: overlapping tapered blades with a warm inner-to-outer gradient.
    let barbs = 40
    for i in 0..<barbs {
        let t = t0 + (t1 - t0) * (CGFloat(i) + 0.5) / CGFloat(barbs)
        let u = (t - t0) / (t1 - t0)
        for side in [CGFloat(1), CGFloat(-1)] {
            let g = barbGeometry(t: t, side: side)
            // Natural splits and organic length variation in the vane.
            var len = g.len
            let jitterSeed = sin(CGFloat(i) * 4.13 + (side > 0 ? 0.7 : 2.4)) * 43758.5453
            len *= 0.95 + 0.10 * abs(jitterSeed - jitterSeed.rounded())
            if side > 0, i == 29 { len *= 0.55 }
            if side < 0, i == 18 { len *= 0.60 }
            guard len > 3 else { continue }

            let tdir = g.tangent
            let start = g.start
            let end = start + g.dir * len
            // Slight curl towards the feather tip.
            let control = start + g.dir * (len * 0.58) + tdir * (len * 0.075)
            let width = max(2.6, 9.6 * pow(vaneProfile(u), 0.42) + 0.8)
            let perp = V(-g.dir.y, g.dir.x).normalized
            let p1 = start - perp * width
            let p2 = start + perp * width

            let blade = CGMutablePath()
            blade.move(to: p1.cg)
            blade.addQuadCurve(to: end.cg, control: (control + perp * width * 0.5).cg)
            blade.addQuadCurve(to: p2.cg, control: (control - perp * width * 0.5).cg)
            blade.closeSubpath()

            let shade = 0.94 + 0.06 * sin(CGFloat(i) * 1.7 + (side > 0 ? 0 : 2.1))
            let inner = side > 0 ? color(0xFFFEFA, 0.99) : color(0xFCF4E3, 0.98)
            let outer = side > 0 ? color(0xF0E0BE, 0.95) : color(0xDBBF8E, 0.93)

            cg.saveGState()
            cg.addPath(blade)
            cg.clip()
            linearGradient(cg,
                           colors: [inner, color(0xF8ECD2, 0.98), outer],
                           locations: [0, 0.55, 1],
                           from: start, to: end,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            if shade < 0.985 {
                cg.setFillColor(color(0x6B4E28, (0.985 - shade) * 1.5))
                cg.fill(cardRect)
            }
            cg.restoreGState()

            // Fine highlight along the leading edge and a faint shadow on the trailing edge.
            cg.saveGState()
            cg.setStrokeColor(color(0xFFFFFF, 0.24))
            cg.setLineWidth(max(1.0, width * 0.20))
            cg.move(to: (start + g.dir * (len * 0.10) + perp * (width * 0.34)).cg)
            cg.addQuadCurve(to: (start + g.dir * (len * 0.90)).cg,
                            control: (control + perp * width * 0.16).cg)
            cg.strokePath()
            cg.setStrokeColor(color(0x9C7A47, 0.16))
            cg.setLineWidth(max(1.0, width * 0.16))
            cg.move(to: (start + g.dir * (len * 0.12) - perp * (width * 0.52)).cg)
            cg.addQuadCurve(to: (start + g.dir * (len * 0.92) - perp * (width * 0.12)).cg,
                            control: (control - perp * width * 0.34).cg)
            cg.strokePath()
            cg.restoreGState()
        }
    }

}

func drawShaft(_ cg: CGContext) {
    let steps = 48
    let left: [V]
    var right: [V] = []
    var leftPts: [V] = []
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let s = quad(shaftBase, shaftControl, shaftTip, t)
        let d = quadDeriv(shaftBase, shaftControl, shaftTip, t).normalized
        let n = V(-d.y, d.x)
        let w = 15.0 * pow(1 - t, 0.62) + 2.4
        leftPts.append(s + n * w)
        right.append(s - n * w)
    }
    left = leftPts
    let path = CGMutablePath()
    path.move(to: left[0].cg)
    for p in left.dropFirst() { path.addLine(to: p.cg) }
    for p in right.reversed() { path.addLine(to: p.cg) }
    path.closeSubpath()

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 4, height: -5), blur: 8, color: color(0x000000, 0.35))
    cg.addPath(path)
    cg.clip()
    linearGradient(cg,
                   colors: [color(0xE8CE98), color(0xFFFAEC), color(0xEFD39D), color(0xBE9153)],
                   locations: [0, 0.32, 0.68, 1],
                   from: shaftBase, to: shaftTip,
                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    cg.restoreGState()

    // Highlight line along the shaft.
    cg.saveGState()
    cg.setLineCap(.round)
    cg.setStrokeColor(color(0xFFFFFF, 0.55))
    cg.setLineWidth(2.6)
    let hl = CGMutablePath()
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let s = quad(shaftBase, shaftControl, shaftTip, t)
        let d = quadDeriv(shaftBase, shaftControl, shaftTip, t).normalized
        let n = V(-d.y, d.x)
        let w = (15.0 * pow(1 - t, 0.62) + 2.4) * 0.42
        let p = s + n * w
        if i == 0 { hl.move(to: p.cg) } else { hl.addLine(to: p.cg) }
    }
    cg.addPath(hl)
    cg.strokePath()
    cg.restoreGState()
}

func drawNib(_ cg: CGContext) {
    // Nib axis runs from the shaft base down-left to the point.
    let axisDown = (shaftControl - shaftBase).normalized
    let axis = V(-axisDown.x, -axisDown.y)
    let nibLength: CGFloat = 188
    let across = V(-axis.y, axis.x)

    func halfWidth(_ s: CGFloat) -> CGFloat {
        let keys: [(CGFloat, CGFloat)] = [(0.0, 12.0), (0.09, 16.0), (0.19, 24.0), (0.33, 22.0), (0.55, 15.2), (0.76, 8.4), (0.92, 2.8), (1.0, 0.4)]
        for i in 0..<(keys.count - 1) {
            if s >= keys[i].0 && s <= keys[i + 1].0 {
                let f = (s - keys[i].0) / (keys[i + 1].0 - keys[i].0)
                let sf = f * f * (3 - 2 * f)
                return keys[i].1 + (keys[i + 1].1 - keys[i].1) * sf
            }
        }
        return 0.5
    }

    let samples = 60
    let path = CGMutablePath()
    var leftPts: [V] = []
    var rightPts: [V] = []
    for i in 0...samples {
        let s = CGFloat(i) / CGFloat(samples)
        let c = shaftBase + axis * (nibLength * s)
        let w = halfWidth(s)
        leftPts.append(c + across * w)
        rightPts.append(c - across * w)
    }
    path.move(to: leftPts[0].cg)
    for p in leftPts.dropFirst() { path.addLine(to: p.cg) }
    for p in rightPts.reversed() { path.addLine(to: p.cg) }
    path.closeSubpath()

    // Metallic gold body, shaded across the nib.
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 8, height: -10), blur: 18, color: color(0x000000, 0.40))
    cg.addPath(path)
    cg.clip()
    let mid = shaftBase + axis * (nibLength * 0.36)
    linearGradient(cg,
                   colors: [color(0x7A4B1B), color(0xC8934C), color(0xFFF0CC), color(0xE8B96D), color(0x8A5A24)],
                   locations: [0, 0.24, 0.48, 0.72, 1],
                   from: mid + across * 30, to: mid - across * 30,
                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Darken the nib toward the point for depth.
    radialGradient(cg,
                   colors: [color(0x5A3812, 0.0), color(0x5A3812, 0.0), color(0x3A230C, 0.42)],
                   locations: [0, 0.55, 1],
                   center: shaftBase, radius: nibLength * 1.05)
    cg.restoreGState()

    // Edge definition.
    cg.saveGState()
    cg.addPath(path)
    cg.setStrokeColor(color(0x2C1B0A, 0.55))
    cg.setLineWidth(2.4)
    cg.strokePath()
    cg.restoreGState()

    // Small ferrule band where the nib meets the shaft.
    cg.saveGState()
    let bandCenter = shaftBase + axis * 6
    let band = CGPath(roundedRect: CGRect(x: -17, y: -7, width: 34, height: 14),
                      cornerWidth: 6, cornerHeight: 6, transform: nil)
    var transform = CGAffineTransform(translationX: bandCenter.x, y: bandCenter.y)
    transform = transform.rotated(by: atan2(axis.y, axis.x) + .pi / 2)
    if let rotated = band.copy(using: &transform) {
        cg.addPath(rotated)
        cg.clip()
        linearGradient(cg,
                       colors: [color(0x7A4B1B), color(0xF3D29A), color(0xFFF4D8), color(0x8A5A24)],
                       locations: [0, 0.35, 0.6, 1],
                       from: bandCenter + across * 18, to: bandCenter - across * 18,
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    cg.restoreGState()

    // Breather hole and slit.
    let holeCenter = shaftBase + axis * (nibLength * 0.30)
    cg.saveGState()
    cg.setFillColor(color(0x2B1B0C, 0.92))
    cg.fillEllipse(in: CGRect(x: holeCenter.x - 7.0, y: holeCenter.y - 7.0, width: 14, height: 14))
    cg.setStrokeColor(color(0x3A2410, 0.90))
    cg.setLineWidth(2.8)
    cg.setLineCap(.round)
    cg.move(to: (holeCenter + axis * 6).cg)
    cg.addLine(to: (shaftBase + axis * (nibLength * 0.985)).cg)
    cg.strokePath()
    cg.restoreGState()

    // Specular sheen along the upper facet.
    cg.saveGState()
    cg.setStrokeColor(color(0xFFF6DD, 0.62))
    cg.setLineWidth(3.4)
    cg.setLineCap(.round)
    let shine = CGMutablePath()
    for i in 0...10 {
        let s = 0.10 + 0.50 * CGFloat(i) / 10
        let c = shaftBase + axis * (nibLength * s) + across * (halfWidth(s) * 0.46)
        if i == 0 { shine.move(to: c.cg) } else { shine.addLine(to: c.cg) }
    }
    cg.addPath(shine)
    cg.strokePath()
    cg.restoreGState()
}

func drawFlourish(_ cg: CGContext) {
    // Calligraphic ink stroke flowing out of the nib: thin start, swell, then a long taper.
    let down = V(-(shaftControl.x - shaftBase.x), -(shaftControl.y - shaftBase.y)).normalized
    let tip = shaftBase + down * 180
    let p0 = tip + down * 5
    let c1 = tip + down * 64
    let c2 = V(262, 102)
    let p1 = V(452, 118)
    let c3 = V(602, 136)
    let c4 = V(702, 160)
    let p3 = V(822, 208)

    func point(_ t: CGFloat) -> V {
        let split: CGFloat = 0.44
        if t <= split {
            return cubic(p0, c1, c2, p1, t / split)
        }
        return cubic(p1, c3, c4, p3, (t - split) / (1 - split))
    }
    func width(_ t: CGFloat) -> CGFloat {
        // Pointed start at the nib, swelling mid-stroke, tapering to a hairline.
        return 4.2 + 23.0 * pow(max(0, sin(.pi * t)), 0.82) * pow(max(0, t), 0.20) * pow(max(0, 1 - t), 0.34)
    }
    func normal(_ t: CGFloat) -> V {
        let e: CGFloat = 0.001
        let a = point(max(0, t - e))
        let b = point(min(1, t + e))
        let d = (b - a).normalized
        return V(-d.y, d.x)
    }

    let steps = 110
    let path = CGMutablePath()
    let first = point(0) + normal(0) * (width(0) / 2)
    path.move(to: first.cg)
    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let p = point(t) + normal(t) * (width(t) / 2)
        path.addLine(to: p.cg)
    }
    for i in stride(from: steps, through: 0, by: -1) {
        let t = CGFloat(i) / CGFloat(steps)
        let p = point(t) - normal(t) * (width(t) / 2)
        path.addLine(to: p.cg)
    }
    path.closeSubpath()

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 4, height: -6), blur: 12, color: color(0x000000, 0.30))
    cg.addPath(path)
    cg.clip()
    linearGradient(cg,
                   colors: [color(0xFADBA0, 0.95), color(0xEEC380, 0.82), color(0xCB975B, 0.42), color(0xCB975B, 0.12)],
                   locations: [0, 0.32, 0.76, 1],
                   from: p0, to: p3,
                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    cg.restoreGState()
}

func drawIcon(_ cg: CGContext) {
    let card = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)

    cg.saveGState()
    cg.addPath(card)
    cg.clip()

    drawBackground(cg)
    drawFlourish(cg)
    drawVane(cg)
    drawShaft(cg)
    drawNib(cg)

    // Soft diagonal sheen across the whole card.
    linearGradient(cg,
                   colors: [color(0xFFFFFF, 0.09), color(0xFFFFFF, 0.0)],
                   locations: [0, 1],
                   from: V(120, 980), to: V(520, 470))

    cg.restoreGState()

    // Inner hairline border.
    cg.saveGState()
    cg.setStrokeColor(color(0xFFFFFF, 0.10))
    cg.setLineWidth(4)
    cg.addPath(CGPath(roundedRect: cardRect.insetBy(dx: 2, dy: 2), cornerWidth: cardRadius - 2, cornerHeight: cardRadius - 2, transform: nil))
    cg.strokePath()
    cg.restoreGState()
}

// MARK: - Render

func renderIcon(pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: pixels,
                                     pixelsHigh: pixels,
                                     bitsPerSample: 8,
                                     samplesPerPixel: 4,
                                     hasAlpha: true,
                                     isPlanar: false,
                                     colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0,
                                     bitsPerPixel: 0) else {
        throw NSError(domain: "icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "bitmap failed"])
    }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "context failed"])
    }
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let scale = CGFloat(pixels) / canvas
    cg.scaleBy(x: scale, y: scale)
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    drawIcon(cg)

    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "png failed"])
    }
    try data.write(to: url)
}

for entry in entries {
    try renderIcon(pixels: entry.pixels, to: outURL.appendingPathComponent(entry.name))
}
print("Icon written to \(outURL.path)")
