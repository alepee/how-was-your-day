import AppKit
import SwiftUI

/// Ink stamp for the opening exchange cited by the summary agent.
struct ConsentStamp: View {
    let symbol: String
    let time: String
    let progress: Double?
    private let color = Studio.copper
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height), unit = side / 200
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func ring(_ radius: CGFloat, _ width: CGFloat) {
                let rect = CGRect(x: center.x - radius * unit, y: center.y - radius * unit, width: 2 * radius * unit, height: 2 * radius * unit)
                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: width * unit)
            }
            ring(92, progress == nil ? 5.5 : 2)
            ring(82, 1.6); ring(54, 1.6)
            if let progress, progress > 0 {
                var arc = Path()
                arc.addArc(center: center, radius: 92 * unit, startAngle: .degrees(-90),
                           endAngle: .degrees(-90 + 360 * progress), clockwise: false)
                context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 7 * unit, lineCap: .round))
            }
            // Ring text, spread so it closes the circle whatever the language.
            let glyphs = Array(ConsentStamp.ringText).map { context.resolve(Text(String($0)).font(.system(size: 12.5 * unit, weight: .heavy)).foregroundStyle(color)) }
            let widths = glyphs.map { $0.measure(in: size).width }
            let radius = 68 * unit, circumference = 2 * .pi * radius
            let spacing = max(0, (circumference - widths.reduce(0, +)) / CGFloat(glyphs.count))
            var travelled: CGFloat = 0
            for (glyph, width) in zip(glyphs, widths) {
                let angle = (travelled + width / 2) / radius - .pi / 2
                var letter = context
                letter.translateBy(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                letter.rotate(by: .radians(Double(angle + .pi / 2)))
                letter.draw(glyph, at: .zero, anchor: .center)
                travelled += width + spacing
            }
            let icon = Image(systemName: symbol)
            context.draw(Text(icon).font(.system(size: 32 * unit, weight: .semibold)).foregroundStyle(color),
                         at: CGPoint(x: center.x, y: center.y - 12 * unit), anchor: .center)
            context.draw(Text(time).font(.system(size: 21 * unit, weight: .heavy, design: .monospaced)).foregroundStyle(color),
                         at: CGPoint(x: center.x, y: center.y + 21 * unit), anchor: .center)
        }
        .mask { Image(decorative: StampInk.texture, scale: 1).resizable().interpolation(.high) }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
    private static let ringText = String(localized: "CONSENTEMENT RECUEILLI ✦ ENREGISTREMENT ✦ ")
}

struct MiniConsentStamp: View {
    var body: some View {
        Canvas { context, size in
            let side = size.width
            let bounds = CGRect(origin: .zero, size: size)
            context.stroke(Path(ellipseIn: bounds.insetBy(dx: 1, dy: 1)), with: .color(Studio.copper),
                           lineWidth: 1.3)
            context.stroke(Path(ellipseIn: bounds.insetBy(dx: 3, dy: 3)), with: .color(Studio.copper.opacity(0.7)),
                           lineWidth: 0.65)
            var tick = Path()
            tick.move(to: CGPoint(x: side * 0.33, y: side * 0.50))
            tick.addLine(to: CGPoint(x: side * 0.46, y: side * 0.63))
            tick.addLine(to: CGPoint(x: side * 0.69, y: side * 0.36))
            context.stroke(tick, with: .color(Studio.copper), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityElement(children: .ignore)
    }
}

/// Ink coverage: large soft patches where the stamp pressed less, and a fine grain. Computed
/// once from a fixed seed so every stamp wears the same ink.
enum StampInk {
    static let texture: CGImage = make(side: 256)
    private static func make(side: Int) -> CGImage {
        var generator = SeededGenerator(seed: 0x5EA1)
        let grid = 9
        let coarse = (0..<(grid * grid)).map { _ in Double.random(in: 0...1, using: &generator) }
        func blot(_ x: Double, _ y: Double) -> Double {
            let gx = x * Double(grid - 1), gy = y * Double(grid - 1)
            let x0 = min(grid - 2, Int(gx)), y0 = min(grid - 2, Int(gy))
            let fx = gx - Double(x0), fy = gy - Double(y0)
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            func at(_ i: Int, _ j: Int) -> Double { coarse[j * grid + i] }
            let top = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * sx
            let bottom = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * sx
            return top + (bottom - top) * sy
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let patch = min(1, max(0, 2.1 - 2.6 * blot(Double(x) / Double(side - 1), Double(y) / Double(side - 1))))
                let grain = min(1, max(0, 1.75 - 1.6 * Double.random(in: 0...1, using: &generator)))
                // Premultiplied white: the coverage is the alpha the mask reads.
                let value = UInt8(255 * patch * grain)
                for channel in 0..<4 { pixels[(y * side + x) * 4 + channel] = value }
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true,
                       intent: .defaultIntent)!
    }
}

/// SplitMix64, so the ink is the same on every launch.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
