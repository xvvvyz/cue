import SwiftUI

// MARK: - The sky

/// The sky at this hour, set by when the sun is up rather than by the weather. Everything
/// takes its colours from it: the light, the surfaces, the accent.
/// Neighbouring hues only: blue by day, through lilac and pink, to indigo.
struct Sky: Equatable {
    /// Deep overhead, bright at the horizon, and pale below it, where the words are: by day just deep enough for a white card to show.
    let top, horizon, ground: Color.Resolved
    let tone: Tone
    /// Where on the page light comes from, from the left: above the sun or the moon, but never at the very edge.
    let light: Double

    /// What everything on the page takes from the sky. It changes in steps too small to see, so that the page is not
    /// drawn again for every minute the sun is dragged over.
    struct Tone: Equatable {
        /// The one colour things are pressed, ticked and measured in.
        let accent: Color.Resolved
        /// The same, with white on it.
        let fill: Color.Resolved
        let ground: Color.Resolved
        let isDark: Bool
    }

    var accent: Color.Resolved { tone.accent }
    var fill: Color.Resolved { tone.fill }
    var isDark: Bool { tone.isDark }

    /// `share` is how far the sun is on its way from waking to bed.
    init(minute: Int, daylight: Daylight, share: Double = 0.5) {
        light = min(0.84, max(0.16, 0.06 + 0.88 * share))
        // Minutes from sunrise, up to a day.
        let t = Double(daylight.since(minute))
        let dusk = Double(daylight.length)
        // On a short day the colours follow each other sooner, and in a short night likewise.
        let day = min(1, dusk / 460), night = min(1, (1440 - dusk) / 240)
        typealias Stop = (at: Double, colors: [UInt32])
        let stops: [Stop] = [
            (0, [0x7F9DEC, 0xFFD5CB, 0xFBECE6, 0x3560D4]),
            (30 * day, [0x8AABF2, 0xFFDFCF, 0xFBEEE8, 0x3560D4]),
            (110 * day, [0x559FEA, 0xCBE4F8, 0xE9F2FB, 0x0A66D6]),
            (270 * day, [0x3A8FE8, 0xB9DCF8, 0xE6F0FA, 0x0A66D6]),
            (dusk - 170 * day, [0x4B99E6, 0xCFE3F1, 0xEAF1F8, 0x0F67CC]),
            (dusk - 80 * day, [0x739FEE, 0xF6DFE4, 0xF6EBEE, 0x2F62D2]),
            (dusk - 1, [0xA598EE, 0xFFCAD4, 0xFBE8E9, 0x5A50C8]),
            (dusk, [0x262A6B, 0x65509A, 0x1C1B40, 0x8E83F4]),
            (dusk + 80 * night, [0x0C1238, 0x34326B, 0x10132B, 0x7C7BF0]),
            (dusk + 170 * night, [0x04060F, 0x131A3C, 0x080B18, 0x6C74EA]),
            (1440 - 50 * night, [0x04060F, 0x131A3C, 0x080B18, 0x6C74EA]),
            (1440, [0x262A6B, 0x65509A, 0x1C1B40, 0x8E83F4]),
        ]
        let i = max(0, (stops.firstIndex { $0.at > t } ?? stops.count - 1) - 1)
        let a = stops[i], b = stops[min(i + 1, stops.count - 1)]
        let f = b.at > a.at ? min(1, max(0, (t - a.at) / (b.at - a.at))) : 0
        top = Self.mix(a.colors[0], b.colors[0], f)
        horizon = Self.mix(a.colors[1], b.colors[1], f)
        ground = Self.mix(a.colors[2], b.colors[2], f)
        let isDark = !daylight.isUp(minute), step = (f * 6).rounded() / 6
        let color = Self.mix(a.colors[3], b.colors[3], step)
        // After dark words on a card have to be lighter than it is, and what has white on it darker.
        tone = Tone(accent: isDark ? color.mixed(with: 1, by: 0.42) : color, fill: isDark ? color.mixed(with: 0, by: 0.24) : color,
                    ground: Self.mix(a.colors[2], b.colors[2], step), isDark: isDark)
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ f: Double) -> Color.Resolved {
        func part(_ c: UInt32, _ shift: UInt32) -> Double { Double((c >> shift) & 0xFF) / 255 }
        func at(_ shift: UInt32) -> Double { part(a, shift) + (part(b, shift) - part(a, shift)) * f }
        return Color(.sRGB, red: at(16), green: at(8), blue: at(0)).resolve(in: EnvironmentValues())
    }
}

private extension Color.Resolved {
    /// Toward white, which is 1, or black.
    func mixed(with end: Float, by f: Float) -> Self { mixed(with: .init(colorSpace: .sRGB, red: end, green: end, blue: end), by: f) }

    /// As the numbers of a colour are written, not as light adds up.
    func mixed(with other: Self, by f: Float) -> Self {
        .init(colorSpace: .sRGB, red: red + (other.red - red) * f, green: green + (other.green - green) * f, blue: blue + (other.blue - blue) * f)
    }
}

/// Light comes from where the sun is. Around it the sky is paler and the horizon hangs lower, and away
/// from it both turn to the next hue, as they do outside.
struct SkyView: View {
    let sky: Sky

    var body: some View {
        MeshGradient(width: 3, height: 5, points: points, colors: colors, colorSpace: .perceptual)
            .overlay { Grain() }
            .overlay { Stars().opacity(sky.isDark ? 1 : 0) }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    /// How far down each row is, and how much further under the sun.
    private static let rows: [(y: Float, sag: Float)] = [(0, 0), (0.24, 0.03), (0.47, 0.06), (0.74, 0.03), (1, 0)]

    private var points: [SIMD2<Float>] {
        Self.rows.flatMap { [SIMD2(0, $0.y), SIMD2(Float(sky.light), $0.y + $0.sag), SIMD2(1, $0.y)] }
    }

    private var colors: [Color] {
        let next = sky.isDark ? Color.Resolved(colorSpace: .sRGB, red: 0.29, green: 0.23, blue: 0.55) : Color.Resolved(colorSpace: .sRGB, red: 0.73, green: 0.71, blue: 0.98)
        let glow = sky.isDark ? Color.Resolved(colorSpace: .sRGB, red: 0.35, green: 0.42, blue: 0.82) : Color.Resolved(colorSpace: .sRGB, red: 1, green: 1, blue: 1)
        let middle = sky.top.mixed(with: sky.horizon, by: 0.5)
        let columns = [0, sky.light, 1].map { x -> [Color.Resolved] in
            let near = Float(exp(-pow((x - sky.light) / 0.42, 2))), far = 1 - near
            return [
                sky.top.mixed(with: next, by: 0.24 * far).mixed(with: sky.horizon, by: 0.08 * near),
                middle.mixed(with: next, by: 0.34 * far).mixed(with: glow, by: (sky.isDark ? 0.16 : 0.32) * near),
                sky.horizon.mixed(with: next, by: 0.26 * far).mixed(with: glow, by: (sky.isDark ? 0.06 : 0.18) * near),
                sky.ground.mixed(with: sky.horizon, by: 0.3),
                sky.ground,
            ]
        }
        return Self.rows.indices.flatMap { i in columns.map { Color($0[i]) } }
    }
}

/// Barely there, like that of film. It keeps wide, slow changes of colour from showing as bands.
struct Grain: View {
    var body: some View {
        if let tile = Self.tile { Image(decorative: tile, scale: 2).resizable(resizingMode: .tile).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
    }

    /// Specks of black and white that let nearly everything through, always the same ones.
    private static let tile: CGImage? = {
        let side = 256
        var random = Drawn(seed: 11), bytes: [UInt8] = []
        bytes.reserveCapacity(side * side * 4)
        for _ in 0..<(side * side) {
            // Mostly near nothing, seldom much.
            let n = random.next() + random.next() - 1, alpha = UInt8(abs(n) * 13)
            let shade = n > 0 ? alpha : 0
            bytes += [shade, shade, shade, alpha]
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

/// Numbers from 0 to 1 that look like chance and are the same every time.
private struct Drawn {
    var seed: UInt64
    mutating func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) }
}

/// Always the same few, brighter toward the top.
private struct Stars: View {
    var body: some View {
        Canvas { context, size in
            var random = Drawn(seed: 7)
            for _ in 0..<70 {
                let x = random.next() * size.width, y = pow(random.next(), 1.4) * size.height * 0.42, r = 0.4 + random.next() * 0.7
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)), with: .color(.white.opacity((0.15 + random.next() * 0.5) * (1 - y / size.height * 2))))
            }
        }
    }
}

extension Font {
    /// What stands out among words to read: headings, buttons, the first line of a row. Lighter than the system's headline.
    static let strong = Font.body.weight(.medium)
}

// MARK: - The sun on its way

/// The path the sun takes from waking to bed: part of a circle, so that it is calm all
/// the way over. Left to right is time, evenly. With a course the sun is on the horizon when
/// the one outside is, and the moon goes the same way after it, lower.
struct Orbit {
    /// The margin of the page, and half a dot, so that the first one lines up with the words.
    static let inset: CGFloat = 24
    private static let above: CGFloat = 24, below: CGFloat = 36

    static func point(_ f: Double, in size: CGSize, course: Course? = nil) -> CGPoint {
        let half = max(1, size.width / 2 - inset)
        let rise = max(1, min(size.height - above - below, half * 0.62))
        let radius = (half * half + rise * rise) / (2 * rise)
        let phase = course?.phase(f) ?? (at: f * 2 - 1, isUp: true, length: 1)
        let across = phase.at * half
        var height = (sqrt(radius * radius - across * across) - radius + rise) * (phase.isUp ? 1 : 0.6)
        if course != nil {
            // The nearer the horizon the flatter, so that it swings through there and does not bounce off.
            let away = (1 - abs(phase.at)) * phase.length * half, bend = half * 0.09
            height *= away / hypot(away, bend)
        }
        return CGPoint(x: size.width / 2 + (f * 2 - 1) * half, y: size.height - below - height)
    }

    static func fraction(_ x: CGFloat, in size: CGSize) -> Double {
        min(1, max(0, (x - inset) / max(1, size.width - inset * 2)))
    }
}

private struct ArcLine: Shape {
    var course: Course?

    func path(in rect: CGRect) -> Path {
        // Down to the horizon exactly, where it gets there.
        let steps = ((0...240).map { Double($0) / 240 } + (course?.crossings ?? [])).sorted()
        return Path { $0.addLines(steps.map { Orbit.point($0, in: rect.size, course: course) }) }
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
    enum Part { case whole, lit(Moon), seas }

    var f: Double
    var radius: CGFloat
    var part = Part.whole
    var course: Course?
    var animatableData: AnimatablePair<Double, CGFloat> {
        get { .init(f, radius) }
        set { f = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let c = Orbit.point(f, in: rect.size, course: course)
        func disc(_ x: CGFloat = 0, _ y: CGFloat = 0, _ r: CGFloat = 1) -> Path {
            Path(ellipseIn: CGRect(x: c.x + (x - r) * radius, y: c.y + (y - r) * radius, width: r * 2 * radius, height: r * 2 * radius))
        }
        switch part {
        case .whole: return disc()
        case .seas: return [disc(-0.3, -0.36, 0.3), disc(0.26, -0.28, 0.2), disc(-0.4, 0.2, 0.22), disc(0.3, 0.38, 0.13)].reduce(Path()) { $0.union($1) }
        case .lit(let moon):
            // The edge between light and dark is half an ellipse. A new moon keeps a sliver, to be there at all.
            let edge = min(0.8, 1 - 2 * moon.share), side: CGFloat = moon.isLitRight ? 1 : -1
            // Lit from below, where the sun has gone.
            let turn = side * .pi / 7
            let points = (0...48).map { i -> CGPoint in
                let a = CGFloat(i) / 24 * .pi - .pi / 2, isLimb = i <= 24
                let x = side * cos(a) * (isLimb ? 1 : -edge), y = sin(a)
                return CGPoint(x: c.x + (x * cos(turn) - y * sin(turn)) * radius, y: c.y + (x * sin(turn) + y * cos(turn)) * radius)
            }
            return Path { $0.addLines(points); $0.closeSubpath() }
        }
    }
}

/// A dot on the line, gone by the time the sun gets to it.
private struct Dot: Shape {
    let at: Double
    let radius: CGFloat
    var sun: Double
    let clearance: CGFloat
    var course: Course?
    var animatableData: Double { get { sun } set { sun = newValue } }

    func path(in rect: CGRect) -> Path {
        let c = Orbit.point(at, in: rect.size, course: course), s = Orbit.point(sun, in: rect.size, course: course)
        let r = radius * min(1, max(0, (hypot(c.x - s.x, c.y - s.y) - clearance) / 6))
        return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }
}

/// The light around it. As soft as if it were blurred, but only moved along, which costs next to nothing.
private struct Glow: View, Animatable {
    var f: Double
    var radius: CGFloat
    let color: Color
    let course: Course?
    var animatableData: AnimatablePair<Double, CGFloat> {
        get { .init(f, radius) }
        set { f = newValue.first; radius = newValue.second }
    }

    var body: some View {
        let reach = radius * 7.6, fade = [0.8, 0.75, 0.62, 0.45, 0.27, 0.135, 0.055, 0.015, 0]
        GeometryReader { geo in
            RadialGradient(stops: fade.enumerated().map { i, share in .init(color: color.opacity(share), location: Double(i) / 8) }, center: .center, startRadius: 0, endRadius: reach)
                .frame(width: reach * 2, height: reach * 2)
                .position(Orbit.point(f, in: geo.size, course: course))
        }
    }
}

private extension View {
    /// Fades in or out, whatever moves it at the time.
    func shown(_ isShown: Bool) -> some View { animation(.smooth(duration: 0.45)) { $0.opacity(isShown ? 1 : 0) } }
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
    /// When the sun is up. Without it, all the way.
    var course: Course?
    var moon = Moon()

    private var gap: CGFloat { radius * 0.36 }
    /// Where dots are gone.
    private var clearance: CGFloat { radius + 3 + (isDark ? gap : 0) }

    var body: some View {
        ZStack {
            // White, or it would turn the evening sky grey.
            Glow(f: f, radius: radius, color: isDark ? Color(red: 0.6, green: 0.68, blue: 1).opacity(0.3) : .white.opacity(0.55), course: course)
            ZStack {
                ArcLine(course: course).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ArcLine(course: course).stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).mask { Passed(f: f) }
                // The line stops short of the moon, or it would run into the side that is lit.
                Orb(f: f, radius: radius + (isDark ? gap : 0), course: course).blendMode(.destinationOut)
            }
            .compositingGroup()
            ForEach(marks.indices, id: \.self) { Dot(at: marks[$0], radius: 3.75, sun: f, clearance: clearance, course: course).fill(.white) }
            if let now { Dot(at: now, radius: 6.5, sun: f, clearance: clearance, course: course).fill(.white) }
            // Both are there and one is seen, so that they change places while they move.
            Orb(f: f, radius: radius, course: course).fill(.white).shown(!isDark)
            ZStack {
                // The rest of it is there too, barely.
                Orb(f: f, radius: radius, course: course).fill(.white.opacity(0.16))
                Orb(f: f, radius: radius, part: .lit(moon), course: course).fill(.white)
                Orb(f: f, radius: radius, part: .seas, course: course).fill(Color(red: 0.45, green: 0.5, blue: 0.72).opacity(0.22)).mask { Orb(f: f, radius: radius, part: .lit(moon), course: course) }
            }
            .shown(isDark)
        }
        .accessibilityHidden(true)
    }
}
