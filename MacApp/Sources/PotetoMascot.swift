import SwiftUI
import Combine
import AppKit

// MARK: - Mosaic potato IP: fixed body, only the eyes express emotion

enum PotatoExpression: String {
    case happy, neutral, surprised, confused, angry
}

enum PotatoTone: String, CaseIterable {
    case outline = "#A96A2E"
    case shadow  = "#D88E36"
    case body    = "#F2B94B"
    case light   = "#FAD475"
    case highlight = "#FFE9A8"
    case eye     = "#4A2C1B"
    case shine   = "#FFF8E6"

    var color: Color {
        switch self {
        case .outline:   return Color(red: 0.663, green: 0.416, blue: 0.180)
        case .shadow:    return Color(red: 0.847, green: 0.557, blue: 0.212)
        case .body:      return Color(red: 0.949, green: 0.725, blue: 0.294)
        case .light:     return Color(red: 0.980, green: 0.831, blue: 0.459)
        case .highlight: return Color(red: 1.000, green: 0.914, blue: 0.659)
        case .eye:       return Color(red: 0.290, green: 0.173, blue: 0.106)
        case .shine:     return Color(red: 1.000, green: 0.973, blue: 0.902)
        }
    }
}

struct PotatoPixel: Hashable {
    let x: Int
    let y: Int
    var tone: PotatoTone
    init(_ x: Int, _ y: Int, _ tone: PotatoTone = .body) {
        self.x = x; self.y = y; self.tone = tone
    }
}

private let cell: CGFloat = 3.0   // 20 x 16 grid, 3.0pt per cell -> 60 x 48 IP size

private func pixelPath(_ pixels: [PotatoPixel]) -> Path {
    var p = Path()
    for px in pixels {
        p.addRect(CGRect(x: CGFloat(px.x) * cell,
                         y: CGFloat(px.y) * cell,
                         width: cell, height: cell))
    }
    return p
}

// Static body: original 20x18 shape, proportions and palette, with mouth, blush, legs and feet removed; no animation or conditional changes
private struct StaticPotatoBody: View, Equatable {
    static let groups: [PotatoTone: [PotatoPixel]] = [
        .outline: [
            PotatoPixel(6, 1), PotatoPixel(7, 1), PotatoPixel(8, 1), PotatoPixel(9, 1), PotatoPixel(10, 1), PotatoPixel(11, 1), PotatoPixel(12, 1), PotatoPixel(13, 1),
            PotatoPixel(4, 2), PotatoPixel(5, 2), PotatoPixel(14, 2), PotatoPixel(15, 2), PotatoPixel(3, 3), PotatoPixel(16, 3), PotatoPixel(2, 4), PotatoPixel(17, 4),
            PotatoPixel(2, 5), PotatoPixel(17, 5), PotatoPixel(1, 6), PotatoPixel(18, 6), PotatoPixel(1, 7), PotatoPixel(18, 7), PotatoPixel(1, 8), PotatoPixel(18, 8),
            PotatoPixel(1, 9), PotatoPixel(18, 9), PotatoPixel(1, 10), PotatoPixel(18, 10), PotatoPixel(1, 11), PotatoPixel(18, 11), PotatoPixel(2, 12), PotatoPixel(17, 12),
            PotatoPixel(2, 13), PotatoPixel(17, 13), PotatoPixel(3, 14), PotatoPixel(16, 14), PotatoPixel(4, 15), PotatoPixel(5, 15), PotatoPixel(6, 15), PotatoPixel(7, 15),
            PotatoPixel(8, 15), PotatoPixel(9, 15), PotatoPixel(10, 15), PotatoPixel(11, 15), PotatoPixel(12, 15), PotatoPixel(13, 15), PotatoPixel(14, 15), PotatoPixel(15, 15),
        ],
        .highlight: [
            PotatoPixel(6, 2), PotatoPixel(8, 2), PotatoPixel(10, 2), PotatoPixel(5, 3), PotatoPixel(7, 3), PotatoPixel(12, 3), PotatoPixel(5, 4), PotatoPixel(3, 6),
        ],
        .light: [
            PotatoPixel(7, 2), PotatoPixel(9, 2), PotatoPixel(6, 3), PotatoPixel(8, 3), PotatoPixel(10, 3), PotatoPixel(14, 3), PotatoPixel(3, 4), PotatoPixel(4, 4),
            PotatoPixel(6, 4), PotatoPixel(9, 4), PotatoPixel(10, 4), PotatoPixel(3, 5), PotatoPixel(4, 5), PotatoPixel(5, 5), PotatoPixel(16, 5), PotatoPixel(12, 6),
            PotatoPixel(14, 6), PotatoPixel(17, 6), PotatoPixel(2, 7), PotatoPixel(3, 7), PotatoPixel(17, 7), PotatoPixel(3, 8), PotatoPixel(15, 8), PotatoPixel(3, 9),
            PotatoPixel(15, 9), PotatoPixel(3, 10), PotatoPixel(6, 12), PotatoPixel(12, 13),
        ],
        .body: [
            PotatoPixel(11, 2), PotatoPixel(12, 2), PotatoPixel(13, 2), PotatoPixel(4, 3), PotatoPixel(9, 3), PotatoPixel(11, 3), PotatoPixel(13, 3), PotatoPixel(15, 3),
            PotatoPixel(7, 4), PotatoPixel(8, 4), PotatoPixel(11, 4), PotatoPixel(12, 4), PotatoPixel(13, 4), PotatoPixel(15, 4), PotatoPixel(16, 4), PotatoPixel(6, 5),
            PotatoPixel(7, 5), PotatoPixel(8, 5), PotatoPixel(10, 5), PotatoPixel(11, 5), PotatoPixel(12, 5), PotatoPixel(13, 5), PotatoPixel(14, 5), PotatoPixel(15, 5),
            PotatoPixel(2, 6), PotatoPixel(4, 6), PotatoPixel(5, 6), PotatoPixel(6, 6), PotatoPixel(7, 6), PotatoPixel(8, 6), PotatoPixel(9, 6), PotatoPixel(10, 6),
            PotatoPixel(11, 6), PotatoPixel(13, 6), PotatoPixel(15, 6), PotatoPixel(16, 6), PotatoPixel(4, 7), PotatoPixel(5, 7), PotatoPixel(7, 7), PotatoPixel(8, 7),
            PotatoPixel(9, 7), PotatoPixel(10, 7), PotatoPixel(11, 7), PotatoPixel(12, 7), PotatoPixel(13, 7), PotatoPixel(14, 7), PotatoPixel(15, 7), PotatoPixel(16, 7),
            PotatoPixel(2, 8), PotatoPixel(4, 8), PotatoPixel(5, 8), PotatoPixel(6, 8), PotatoPixel(7, 8), PotatoPixel(8, 8), PotatoPixel(9, 8), PotatoPixel(10, 8),
            PotatoPixel(11, 8), PotatoPixel(12, 8), PotatoPixel(13, 8), PotatoPixel(14, 8), PotatoPixel(17, 8), PotatoPixel(2, 9), PotatoPixel(4, 9), PotatoPixel(5, 9),
            PotatoPixel(6, 9), PotatoPixel(7, 9), PotatoPixel(8, 9), PotatoPixel(9, 9), PotatoPixel(10, 9), PotatoPixel(11, 9), PotatoPixel(12, 9), PotatoPixel(13, 9),
            PotatoPixel(14, 9), PotatoPixel(17, 9), PotatoPixel(2, 10), PotatoPixel(5, 10), PotatoPixel(6, 10), PotatoPixel(7, 10), PotatoPixel(8, 10), PotatoPixel(9, 10),
            PotatoPixel(10, 10), PotatoPixel(11, 10), PotatoPixel(12, 10), PotatoPixel(13, 10), PotatoPixel(14, 10), PotatoPixel(15, 10), PotatoPixel(17, 10), PotatoPixel(2, 11),
            PotatoPixel(3, 11), PotatoPixel(4, 11), PotatoPixel(5, 11), PotatoPixel(6, 11), PotatoPixel(7, 11), PotatoPixel(8, 11), PotatoPixel(9, 11), PotatoPixel(10, 11),
            PotatoPixel(11, 11), PotatoPixel(12, 11), PotatoPixel(13, 11), PotatoPixel(14, 11), PotatoPixel(15, 11), PotatoPixel(3, 12), PotatoPixel(4, 12), PotatoPixel(5, 12),
            PotatoPixel(8, 12), PotatoPixel(9, 12), PotatoPixel(10, 12), PotatoPixel(11, 12), PotatoPixel(12, 12), PotatoPixel(3, 13), PotatoPixel(4, 13), PotatoPixel(5, 13),
            PotatoPixel(6, 13), PotatoPixel(7, 13), PotatoPixel(8, 13), PotatoPixel(9, 13), PotatoPixel(10, 13), PotatoPixel(4, 14), PotatoPixel(5, 14), PotatoPixel(6, 14),
            PotatoPixel(7, 14), PotatoPixel(8, 14), PotatoPixel(9, 14), PotatoPixel(10, 14), PotatoPixel(11, 14),
        ],
        .shadow: [
            PotatoPixel(14, 4), PotatoPixel(9, 5), PotatoPixel(6, 7), PotatoPixel(16, 8), PotatoPixel(16, 9), PotatoPixel(4, 10), PotatoPixel(16, 10), PotatoPixel(16, 11),
            PotatoPixel(17, 11), PotatoPixel(7, 12), PotatoPixel(13, 12), PotatoPixel(14, 12), PotatoPixel(15, 12), PotatoPixel(16, 12), PotatoPixel(11, 13), PotatoPixel(13, 13),
            PotatoPixel(14, 13), PotatoPixel(15, 13), PotatoPixel(16, 13), PotatoPixel(12, 14), PotatoPixel(13, 14), PotatoPixel(14, 14), PotatoPixel(15, 14),
        ],
    ]

    var body: some View {
        ZStack {
            ForEach(PotatoTone.allCases, id: \.self) { tone in
                if let pixels = Self.groups[tone], !pixels.isEmpty {
                    pixelPath(pixels).fill(tone.color)
                }
            }
        }
    }
}

// Eye pixel definitions (all expressions use pure pixel blocks on the same grid)
private struct EyePixels {
    var left: [PotatoPixel] = []
    var right: [PotatoPixel] = []
    var leftPupil: [PotatoPixel] = []
    var rightPupil: [PotatoPixel] = []
    var leftGlint: [PotatoPixel] = []
    var rightGlint: [PotatoPixel] = []
    var pulse: CGFloat = 1
    var leftBlink: CGFloat = 1
    var rightBlink: CGFloat = 1
    var leftEyeShift: CGSize = .zero
    var rightEyeShift: CGSize = .zero
    var pupilShift: CGSize = .zero
    var glintShift: CGSize = .zero
    var leftGlintShift: CGSize = .zero

    static func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ tone: PotatoTone) -> [PotatoPixel] {
        (0..<h).flatMap { dy in (0..<w).map { dx in PotatoPixel(x + dx, y + dy, tone) } }
    }
}

private func blink(phase: Double, period: Double, start: Double, width: Double, minScale: CGFloat) -> CGFloat {
    let r = (phase.truncatingRemainder(dividingBy: period)) / period
    if r >= start && r <= start + width {
        let t = (r - start) / width
        return 1 - (1 - minScale) * CGFloat(sin(t * Double.pi))
    }
    return 1
}

private func eyePixels(for expression: PotatoExpression, phase: Double) -> EyePixels {
    var e = EyePixels()
    switch expression {
    case .happy:
        // Upward smiling eyes ^ ^, 3.4s quick double blink, gentle left-right glance
        e.left  = [PotatoPixel(6,9,.eye), PotatoPixel(7,8,.eye), PotatoPixel(8,8,.eye), PotatoPixel(9,9,.eye)]
        e.right = [PotatoPixel(11,9,.eye), PotatoPixel(12,8,.eye), PotatoPixel(13,8,.eye), PotatoPixel(14,9,.eye)]
        let b1 = blink(phase: phase, period: 3.4, start: 0.70, width: 0.03, minScale: 0.22)
        let b2 = blink(phase: phase, period: 3.4, start: 0.76, width: 0.03, minScale: 0.22)
        e.leftBlink = min(b1, b2)
        e.rightBlink = e.leftBlink
        let g = (phase.truncatingRemainder(dividingBy: 4.8)) / 4.8
        if g >= 0.68 && g <= 0.84 { e.leftEyeShift = CGSize(width: cell, height: 0); e.rightEyeShift = e.leftEyeShift }

    case .neutral:
        // Original 2x2 eyes plus glint, 4.8s gentle single blink, glint shifts by cell
        e.left  = EyePixels.rect(7, 8, 2, 2, .eye)
        e.right = EyePixels.rect(12, 8, 2, 2, .eye)
        e.leftGlint  = [PotatoPixel(7, 8, .shine)]
        e.rightGlint = [PotatoPixel(12, 8, .shine)]
        e.leftBlink = blink(phase: phase, period: 4.8, start: 0.93, width: 0.025, minScale: 0.08)
        e.rightBlink = e.leftBlink
        let g = (phase.truncatingRemainder(dividingBy: 7.2)) / 7.2
        if g >= 0.35 && g < 0.59 { e.glintShift = CGSize(width: cell, height: 0) }
        else if g >= 0.59 && g < 0.79 { e.glintShift = CGSize(width: 0, height: cell) }

    case .surprised:
        // 3x3 sclera plus 2x2 pupils, 5.2s scale pulse, 6.8s slow blink, drifting glint
        e.left  = EyePixels.rect(6, 7, 3, 3, .shine) + EyePixels.rect(7, 8, 2, 2, .eye)
        e.right = EyePixels.rect(11, 7, 3, 3, .shine) + EyePixels.rect(12, 8, 2, 2, .eye)
        e.leftGlint  = [PotatoPixel(8, 8, .shine)]
        e.rightGlint = [PotatoPixel(13, 8, .shine)]
        let p = (phase.truncatingRemainder(dividingBy: 5.2)) / 5.2
        if p >= 0.62 && p <= 0.80 {
            let t = (p - 0.62) / 0.18
            e.pulse = 1 + 0.12 * CGFloat(sin(t * Double.pi))
        }
        e.leftBlink = blink(phase: phase, period: 6.8, start: 0.96, width: 0.02, minScale: 0.10)
        e.rightBlink = e.leftBlink
        let g = (phase.truncatingRemainder(dividingBy: 4.2)) / 4.2
        if g >= 0.38 && g < 0.64 { e.glintShift = CGSize(width: -cell, height: 0) }
        else if g >= 0.64 && g < 0.80 { e.glintShift = CGSize(width: 0, height: cell) }

    case .confused:
        // Asymmetric squint and open eye, asynchronous blinks, pupils scanning up and down
        e.left  = EyePixels.rect(6, 9, 3, 1, .eye)
        e.leftGlint = [PotatoPixel(8, 9, .shine)]
        e.right = EyePixels.rect(11, 7, 3, 3, .shine)
        e.rightPupil = EyePixels.rect(12, 7, 2, 2, .eye)
        e.rightGlint = [PotatoPixel(12, 7, .shine)]
        e.leftBlink  = blink(phase: phase, period: 3.1, start: 0.90, width: 0.03, minScale: 0.12)
        e.rightBlink = blink(phase: phase, period: 5.7, start: 0.93, width: 0.025, minScale: 0.08)
        let g = (phase.truncatingRemainder(dividingBy: 4.6)) / 4.6
        if g >= 0.40 && g < 0.75 { e.pupilShift = CGSize(width: 0, height: cell) }
        else if g >= 0.75 { e.pupilShift = CGSize(width: -cell, height: 0) }
        if g >= 0.46 { e.leftGlintShift = CGSize(width: -cell, height: 0) }

    case .angry:
        // Inward-slanted eyes \ /, 2.4s rapid blink, gaze converging inward
        e.left  = [PotatoPixel(6,8,.eye), PotatoPixel(7,8,.eye), PotatoPixel(7,9,.eye), PotatoPixel(8,9,.eye)]
        e.right = [PotatoPixel(12,8,.eye), PotatoPixel(13,8,.eye), PotatoPixel(11,9,.eye), PotatoPixel(12,9,.eye)]
        let b = blink(phase: phase, period: 2.4, start: 0.88, width: 0.04, minScale: 0.06)
        e.leftBlink = b
        e.rightBlink = b
        let g = (phase.truncatingRemainder(dividingBy: 3.6)) / 3.6
        if g >= 0.72 && g <= 0.84 {
            e.leftEyeShift  = CGSize(width: cell, height: 0)
            e.rightEyeShift = CGSize(width: -cell, height: 0)
        }
    }
    return e
}

private struct PotatoEyes: View {
    let expression: PotatoExpression
    let phase: Double

    var body: some View {
        let e = eyePixels(for: expression, phase: phase)
        ZStack {
            // Left eye
            pixelPath(e.left).fill(PotatoTone.eye.color)
                .scaleEffect(y: e.leftBlink, anchor: .center)
                .offset(e.leftEyeShift)
            if !e.leftPupil.isEmpty {
                pixelPath(e.leftPupil).fill(PotatoTone.eye.color)
                    .scaleEffect(y: e.leftBlink, anchor: .center)
                    .offset(x: e.leftEyeShift.width + e.pupilShift.width,
                            y: e.leftEyeShift.height + e.pupilShift.height)
            }
            if !e.leftGlint.isEmpty {
                pixelPath(e.leftGlint).fill(PotatoTone.shine.color)
                    .scaleEffect(y: e.leftBlink, anchor: .center)
                    .offset(x: e.leftEyeShift.width + e.glintShift.width + e.leftGlintShift.width,
                            y: e.leftEyeShift.height + e.glintShift.height + e.leftGlintShift.height)
            }
            // Right eye
            pixelPath(e.right).fill(PotatoTone.eye.color)
                .scaleEffect(y: e.rightBlink, anchor: .center)
                .offset(e.rightEyeShift)
            if !e.rightPupil.isEmpty {
                pixelPath(e.rightPupil).fill(PotatoTone.eye.color)
                    .scaleEffect(y: e.rightBlink, anchor: .center)
                    .offset(x: e.rightEyeShift.width + e.pupilShift.width,
                            y: e.rightEyeShift.height + e.pupilShift.height)
            }
            if !e.rightGlint.isEmpty {
                pixelPath(e.rightGlint).fill(PotatoTone.shine.color)
                    .scaleEffect(y: e.rightBlink, anchor: .center)
                    .offset(x: e.rightEyeShift.width + e.glintShift.width,
                            y: e.rightEyeShift.height + e.glintShift.height)
            }
        }
        .scaleEffect(e.pulse, anchor: .center)
    }
}

struct MosaicPotatoView: View {
    let expression: PotatoExpression
    @State private var phase: Double = 0
    @State private var start = Date()

    var body: some View {
        ZStack {
            StaticPotatoBody()          // Equatable, never participates in animation or redraw
            PotatoEyes(expression: expression, phase: phase)
        }
        .frame(width: 60, height: 48)
        .onReceive(Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()) { _ in
            phase = Date().timeIntervalSince(start)
        }
    }
}

// MARK: - White monochrome menu-bar potato IP (template image adapting to light and dark menu bars)

enum MenuBarPotatoIcon {
    static let gridW = 20
    static let gridH = 16

    /// Matches the eyes in eyePixels(for: .neutral, phase: 0), punched out as transparent holes
    static let neutralEyePixels: Set<String> = Set([
        (7, 8), (8, 8), (7, 9), (8, 9),
        (12, 8), (13, 8), (12, 9), (13, 9)
    ].map { "\($0.0),\($0.1)" })

    static var bodyPixels: Set<String> {
        var s: Set<String> = []
        for (_, pixels) in StaticPotatoBody.groups {
            for p in pixels { s.insert("\(p.x),\(p.y)") }
        }
        return s
    }

    static var drawnPixels: Set<String> {
        bodyPixels.subtracting(neutralEyePixels)
    }

    static func image(size: CGFloat = 20) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: NSSize(width: size, height: size)).fill()
        let scale = min(size / CGFloat(gridW), size / CGFloat(gridH))
        let ox = (size - CGFloat(gridW) * scale) / 2
        let oy = (size - CGFloat(gridH) * scale) / 2
        NSColor.white.setFill()
        for key in drawnPixels {
            let parts = key.split(separator: ",")
            guard parts.count == 2, let x = Int(parts[0]), let y = Int(parts[1]) else { continue }
            let r = NSRect(x: ox + CGFloat(x) * scale,
                           y: oy + CGFloat(y) * scale,
                           width: scale, height: scale)
            r.fill()
        }
        img.unlockFocus()
        img.isTemplate = true
        return img
    }
}
