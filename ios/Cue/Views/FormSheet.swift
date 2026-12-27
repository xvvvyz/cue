import SwiftUI

/// How a lift or a stretch is done. It stays out of the way until it is asked for.
@MainActor
struct Shown: Identifiable {
    let move: URL
    /// They show one side only.
    let isMirrored: Bool
    nonisolated var id: URL { move }
    /// Asked for whenever a page is drawn, which is ten times a second for a stretch.
    private static var known: [[String]: URL?] = [:]

    /// None for a name there is no animation of.
    init?(_ name: String, equipment: String = "", isMirrored: Bool = false) {
        let key = [name, equipment]
        if Self.known[key] == nil { Self.known[key] = .some(Moves.id(for: name, equipment: equipment).flatMap { Bundle.main.url(forResource: "move-\($0)", withExtension: "json") }) }
        guard let move = Self.known[key] ?? nil else { return nil }
        self.move = move
        self.isMirrored = isMirrored
    }
}

/// The name of what is being done, with a way to see how beside it.
struct MoveTitle: View {
    let name: String
    let symbol: String
    let shown: Shown?
    let show: (Shown) -> Void

    var body: some View {
        HStack(alignment: .firstLine, spacing: 14) {
            Prose(name).display().isFirstLine(34, .largeTitle).frame(maxWidth: .infinity, alignment: .leading)
            if let shown { RoundButton(symbol: symbol, label: "Check form", size: 44, symbolSize: 20) { show(shown) }.padding(.vertical, -8) }
        }
    }
}

/// A stick figure doing it over and over, on a plain floor in the colours of the sky.
struct FormSheet: View {
    let shown: Shown
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var start = Date.now

    var body: some View {
        GeometryReader { page in
            if let move = Move.at(shown.move) {
                let lens = Lens(move, in: page.size), paints = Paints(store.sky)
                Squares(lens: lens, sky: store.sky)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: phase != .active)) { time in
                    Canvas { context, _ in Figure(at: time.date.timeIntervalSince(start), lens: lens, paints: paints).draw(in: context) }
                }
            }
        }
        .clipped()
        .scaleEffect(x: shown.isMirrored ? -1 : 1)
        .ignoresSafeArea()
        .accessibilityHidden(true)
        // The name and what to watch for stay in sight above it.
        .presentationDetents([.fraction(0.55)])
    }
}

/// A floor and a wall in squares of half a meter.
private struct Squares: View {
    let lens: Lens
    let sky: Sky

    var body: some View {
        let horizon = Color(sky.horizon), earth = Color(sky.ground), accent = Color(sky.accent)
        let wall = sky.isDark ? [horizon.mix(with: accent, by: 0.12), horizon] : [horizon.mix(with: Color(sky.top), by: 0.3), horizon]
        let floor = sky.isDark ? [horizon.mix(with: earth, by: 0.5), earth] : [horizon.mix(with: earth, by: 0.45), horizon.mix(with: earth, by: 0.75)]
        Canvas { context, size in
            func fill(_ colors: [Color]) -> GraphicsContext.Shading { .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)) }
            func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { lens(Point3(x, y, z)) }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: fill(wall))
            let far = lens.move.wall, near = -4.5, side = 9.0, low = lens.move.floor, high = low + 6
            let ground = Path { $0.addLines([at(-side, far, low), at(side, far, low), at(side, near, low), at(-side, near, low)]); $0.closeSubpath() }
            context.fill(ground, with: fill(floor))
            // Light falls where the figure is, and everything fades away from there.
            func fading(_ color: Color, from center: CGPoint, by reach: Double) -> GraphicsContext.Shading { .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: center, startRadius: 0, endRadius: size.width * reach) }
            context.fill(ground, with: fading(sky.isDark ? accent.opacity(0.45) : .white.opacity(0.6), from: at(0, 0, low), by: 0.7))
            func grid(_ draw: (_ line: (CGPoint, CGPoint) -> Void) -> Void) -> Path { Path { path in draw { path.move(to: $0); path.addLine(to: $1) } } }
            let across = Array(stride(from: -side, through: side, by: 0.5))
            let onWall = grid { line in
                for x in across { line(at(x, far, low), at(x, far, high)) }
                for z in stride(from: low + 0.5, through: high, by: 0.5) { line(at(-side, far, z), at(side, far, z)) }
            }
            let onFloor = grid { line in
                for x in across { line(at(x, far, low), at(x, near, low)) }
                for y in stride(from: far, through: near, by: -0.5) { line(at(-side, y, low), at(side, y, low)) }
            }
            // By day the floor is nearly white, so its lines are drawn in color.
            context.stroke(onWall, with: fading(sky.isDark ? accent.opacity(0.5) : .white.opacity(0.9), from: at(0, far, low), by: 0.95), lineWidth: 1)
            context.stroke(onFloor, with: fading(accent.opacity(sky.isDark ? 0.6 : 0.4), from: at(0, 0, low), by: 0.95), lineWidth: 1)
        }
    }
}
