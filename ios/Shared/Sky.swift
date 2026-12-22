import SwiftUI

// MARK: - The sky

/// The sky at this hour, set by when the person wakes and sleeps rather than by the
/// weather. Everything takes its colours from it: the light, the surfaces, the accent.
/// Neighbouring hues only: blue by day, through lilac and pink, to indigo.
struct Sky: Equatable {
    /// Deep overhead, bright at the horizon, and paper below it, where the words are.
    let top, horizon, ground: Color.Resolved
    /// The one colour things are pressed, ticked and measured in.
    let accent: Color.Resolved
    let isDark: Bool

    init(minute: Int, wake: Int, bed: Int) {
        // Minutes from waking, up to a day.
        let t = Double((minute - wake + 2880) % 1440)
        let night = Double(max(600, bed - wake))
        let dusk = night - 170
        typealias Stop = (at: Double, colors: [UInt32])
        let stops: [Stop] = [
            (0, [0x8AABF2, 0xFFDFCF, 0xFFF9F5, 0x3560D4]),
            (80, [0x559FEA, 0xCBE4F8, 0xF7FAFD, 0x0A66D6]),
            (240, [0x3A8FE8, 0xB9DCF8, 0xF5F9FD, 0x0A66D6]),
            (night - 340, [0x4B99E6, 0xCFE3F1, 0xF8FAFC, 0x0F67CC]),
            (night - 250, [0x739FEE, 0xF6DFE4, 0xFDF9F9, 0x2F62D2]),
            (dusk - 1, [0xA598EE, 0xFFCAD4, 0xFFF5F4, 0x5A50C8]),
            (dusk, [0x262A6B, 0x65509A, 0x1C1B40, 0x8E83F4]),
            (night - 90, [0x0C1238, 0x34326B, 0x10132B, 0x7C7BF0]),
            (night, [0x04060F, 0x131A3C, 0x080B18, 0x6C74EA]),
            (1360, [0x04060F, 0x131A3C, 0x080B18, 0x6C74EA]),
            (1409, [0x262A6B, 0x65509A, 0x1C1B40, 0x8E83F4]),
            (1410, [0x7F9DEC, 0xFFD5CB, 0xFFF7F3, 0x3560D4]),
            (1440, [0x8AABF2, 0xFFDFCF, 0xFFF9F5, 0x3560D4]),
        ]
        let i = max(0, (stops.firstIndex { $0.at > t } ?? stops.count - 1) - 1)
        let a = stops[i], b = stops[min(i + 1, stops.count - 1)]
        let f = b.at > a.at ? min(1, max(0, (t - a.at) / (b.at - a.at))) : 0
        top = Self.mix(a.colors[0], b.colors[0], f)
        horizon = Self.mix(a.colors[1], b.colors[1], f)
        ground = Self.mix(a.colors[2], b.colors[2], f)
        accent = Self.mix(a.colors[3], b.colors[3], f)
        isDark = t >= dusk && t < 1410
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ f: Double) -> Color.Resolved {
        func part(_ c: UInt32, _ shift: UInt32) -> Double { Double((c >> shift) & 0xFF) / 255 }
        func at(_ shift: UInt32) -> Double { part(a, shift) + (part(b, shift) - part(a, shift)) * f }
        return Color(.sRGB, red: at(16), green: at(8), blue: at(0)).resolve(in: EnvironmentValues())
    }
}

struct SkyView: View {
    let sky: Sky

    var body: some View {
        // Mixed the way the eye does it, so that no two colours meet in grey.
        Rectangle().fill(.linearGradient(Gradient(stops: [
            .init(color: Color(sky.top), location: 0), .init(color: Color(sky.horizon), location: 0.42), .init(color: Color(sky.ground), location: 0.7),
        ]).colorSpace(.perceptual), startPoint: .top, endPoint: .bottom))
        .overlay { Stars().opacity(sky.isDark ? 1 : 0) }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Always the same few, brighter toward the top.
private struct Stars: View {
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 7
            func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
            for _ in 0..<70 {
                let x = next() * size.width, y = pow(next(), 1.4) * size.height * 0.42, r = 0.4 + next() * 0.7
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)), with: .color(.white.opacity((0.15 + next() * 0.5) * (1 - y / size.height * 2))))
            }
        }
    }
}

// MARK: - The sun on its way

/// The path the sun takes from waking to bed: part of a circle, so that it is calm all
/// the way over. Left to right is time, evenly.
struct Orbit {
    /// The margin of the page, and half a dot, so that the first one lines up with the words.
    static let inset: CGFloat = 24
    private static let above: CGFloat = 24, below: CGFloat = 36

    static func point(_ f: Double, in size: CGSize) -> CGPoint {
        let half = max(1, size.width / 2 - inset)
        let rise = max(1, min(size.height - above - below, half * 0.62))
        let radius = (half * half + rise * rise) / (2 * rise)
        let x = (f * 2 - 1) * half
        return CGPoint(x: size.width / 2 + x, y: size.height - below - (sqrt(radius * radius - x * x) - radius + rise))
    }

    static func fraction(_ x: CGFloat, in size: CGSize) -> Double {
        min(1, max(0, (x - inset) / max(1, size.width - inset * 2)))
    }
}

private struct ArcLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            for i in 0...80 {
                let at = Orbit.point(Double(i) / 80, in: rect.size)
                if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
            }
        }
    }
}

/// The part of the page the sun has passed.
private struct Passed: Shape {
    var f: Double
    var animatableData: Double { get { f } set { f = newValue } }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: 0, y: -40, width: Orbit.point(f, in: rect.size).x, height: rect.height + 80))
    }
}

/// The sun, or after dusk the moon. A shape, so that it travels along the arc and not across it.
private struct Orb: Shape {
    var f: Double
    var radius: CGFloat
    var isMoon = false
    var animatableData: AnimatablePair<Double, CGFloat> {
        get { .init(f, radius) }
        set { f = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = Orbit.point(f, in: rect.size)
        let disc = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
        guard isMoon else { return disc }
        let bite = radius * 0.86
        return disc.subtracting(Path(ellipseIn: CGRect(x: c.x - bite + radius * 0.52, y: c.y - bite - radius * 0.34, width: bite * 2, height: bite * 2)))
    }
}

/// A dot on the line, gone by the time the sun gets to it.
private struct Dot: Shape {
    let at: Double
    let radius: CGFloat
    var sun: Double
    let clearance: CGFloat
    var animatableData: Double { get { sun } set { sun = newValue } }

    func path(in rect: CGRect) -> Path {
        let c = Orbit.point(at, in: rect.size), s = Orbit.point(sun, in: rect.size)
        let r = radius * min(1, max(0, (hypot(c.x - s.x, c.y - s.y) - clearance) / 6))
        return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }
}

/// The line and the light on it, with nothing to touch.
struct Heavens: View {
    /// How far through the day, from 0 to 1.
    let f: Double
    let isDark: Bool
    var radius: CGFloat = 16
    /// Where on the line there is something.
    var marks: [Double] = []
    /// Where the day is, when the sun has been moved from there.
    var now: Double?

    var body: some View {
        ZStack {
            // White, or it would turn the evening sky grey.
            Orb(f: f, radius: radius * 3.2).fill(isDark ? Color(red: 0.6, green: 0.68, blue: 1).opacity(0.3) : .white.opacity(0.55)).blur(radius: radius * 1.8)
            ZStack {
                ArcLine().stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ArcLine().stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).mask { Passed(f: f) }
                // So that the line is not seen through the moon.
                Orb(f: f, radius: radius).blendMode(.destinationOut)
            }
            .compositingGroup()
            ForEach(marks.indices, id: \.self) { Dot(at: marks[$0], radius: 3.75, sun: f, clearance: radius + 3).fill(.white) }
            if let now { Dot(at: now, radius: 6.5, sun: f, clearance: radius + 3).fill(.white) }
            Orb(f: f, radius: radius, isMoon: isDark).fill(.white)
        }
        .accessibilityHidden(true)
    }
}
