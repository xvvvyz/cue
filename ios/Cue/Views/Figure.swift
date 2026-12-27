import simd
import SwiftUI

typealias Point3 = SIMD3<Double>

/// How an exercise goes: where the joints of a stick figure are, and what it stands on and holds. In meters, turned
/// to how it is best seen: across, away and up.
struct Move: Decodable {
    /// Twelve moments a second, over and over: all joints, in millimeters.
    private let joints: [[Double]]
    /// Where each thing that moves is at each of them, turned and shifted.
    private let held: [[[Double]]]
    /// What is drawn over what, far to near, and which of these goes with which moment.
    private let orders: [[Int]]
    private let order: [Int]
    /// How far down it is seen from, in degrees.
    let tilt: Double
    /// All that is ever used of the picture: left, right, bottom and top.
    let box: [Double]
    /// How high the floor is, and how far behind the wall.
    let floor, wall: Double
    /// The side that is closer: 0, 1, or neither.
    let near: Int
    let lit: [Lit]
    let solids: [Solid]

    /// A muscle at work: part of a line.
    struct Lit: Decodable { let piece: Int; let from, to: Double }

    /// A box by its middle and the way to three of its sides, or a tube by its middle, the way to its end and how thick it is.
    struct Solid: Decodable {
        enum Kind: String, Decodable { case frame, bar, weight, pad, mat }
        let kind: Kind
        let box, tube: [Double]?
        let r: Double?
        let on: Int?
    }

    enum Joint: Int { case head, ribs, lumbar, pelvis, shoulder, elbow, wrist, hand, hip, knee, heel, toe }

    /// What it all looks like at one time.
    struct Pose {
        let joints: [Point3]
        let held: [[Double]]
        let order: [Int]
        subscript(_ joint: Joint, _ side: Int = 0) -> Point3 { joints[joint.rawValue + side * 8] }
    }

    func pose(at seconds: Double) -> Pose {
        let count = joints.count, place = (seconds * 12).truncatingRemainder(dividingBy: Double(count)), i = Int(place), k = place - Double(i)
        // A smooth curve through the moments before and after.
        func between(_ at: (Int) -> [Double]) -> [Double] {
            let a = at((i + count - 1) % count), b = at(i), c = at((i + 1) % count), d = at((i + 2) % count)
            return b.indices.map { j in
                let bend = 2 * a[j] - 5 * b[j] + 4 * c[j] - d[j], turn = 3 * (b[j] - c[j]) + d[j] - a[j]
                return b[j] + k / 2 * (c[j] - a[j] + k * (bend + k * turn))
            }
        }
        let flat = between { joints[$0] }
        return Pose(
            joints: stride(from: 0, to: flat.count, by: 3).map { Point3(flat[$0], flat[$0 + 1], flat[$0 + 2]) / 1000 },
            held: (held.first ?? []).indices.map { thing in between { held[$0][thing] } }, order: orders[order[Int(place.rounded()) % count]]
        )
    }

    /// The last one is kept, for it is asked for again whenever the page behind it changes.
    @MainActor private static var last: (url: URL, move: Move)?
    @MainActor static func at(_ url: URL) -> Move? {
        if let last, last.url == url { return last.move }
        guard let move = try? JSONDecoder().decode(Move.self, from: Data(contentsOf: url)) else { return nil }
        last = (url, move)
        return move
    }
}

/// Where a point is on the sheet. It has only a little perspective.
struct Lens {
    let move: Move
    /// Points to a meter, in the middle.
    let scale: Double
    private let center: CGPoint, middle: (x: Double, y: Double), rise: Double, run: Double

    /// As large as the movement allows, and no larger than looks calm.
    init(_ move: Move, in size: CGSize) {
        self.move = move
        let (left, right, bottom, top) = (move.box[0], move.box[1], move.box[2], move.box[3])
        scale = max(1, min((size.width - 32) / (right - left), (size.height - 84) / (top - bottom), size.height / 1.7))
        // A little low, clear of the handle of the sheet.
        center = CGPoint(x: size.width / 2, y: size.height / 2 + 7)
        middle = ((left + right) / 2, (bottom + top) / 2)
        rise = sin(move.tilt * .pi / 180)
        run = cos(move.tilt * .pi / 180)
    }

    func zoom(_ p: Point3) -> Double { scale * 7 / max(0.5, 7 + p.y * run - p.z * rise) }

    func callAsFunction(_ p: Point3) -> CGPoint {
        let zoom = zoom(p)
        return CGPoint(x: center.x + (p.x - middle.x) * zoom, y: center.y - (p.y * rise + p.z * run - middle.y) * zoom)
    }

    /// Whether a flat side at a point is turned this way.
    func sees(_ side: Point3, at p: Point3) -> Bool { dot(side, Point3(middle.x, -7 * run, 7 * rise) - p) > 0 }
    /// How flat a circle on the floor looks.
    var flatness: Double { max(0.2, rise) }
}

/// The colors of the figure and of what it uses, from the sky.
struct Paints {
    /// From resting to at work, on the near side and on the far one.
    let near, far: [Color]
    let shade: Color
    let strength: Double
    private let gear, lit, dim, mat: Color.Resolved
    private let depth: Double

    init(_ sky: Sky) {
        typealias Tone = Color.Resolved
        let white = Tone(red: 1, green: 1, blue: 1), black = Tone(red: 0, green: 0, blue: 0), hot = Tone(red: 0.96, green: 0.4, blue: 0.19)
        let ink = sky.isDark ? white.mixed(sky.accent, 0.04) : sky.accent.mixed(black, 0.62)
        let air = sky.top.mixed(sky.horizon, 0.6)
        let away = sky.isDark ? ink.mixed(sky.accent, 0.5).mixed(sky.horizon, 0.12) : ink.mixed(air, 0.45)
        let awayHot = sky.isDark ? hot.mixed(sky.horizon, 0.22) : hot.mixed(white, 0.35)
        near = (0...12).map { Color(ink.mixed(hot, Double($0) / 12)) }
        far = (0...12).map { Color(away.mixed(awayHot, Double($0) / 12)) }
        gear = sky.isDark ? sky.accent.mixed(sky.horizon, 0.42) : ink.mixed(air, 0.85)
        lit = sky.isDark ? sky.accent.mixed(white, 0.4) : white
        dim = sky.isDark ? sky.horizon : ink
        depth = sky.isDark ? 1 : 0.5
        mat = sky.isDark ? sky.horizon.mixed(sky.accent, 0.34) : gear.mixed(white, 0.45)
        shade = Color(sky.isDark ? black : ink)
        strength = sky.isDark ? 0.5 : 0.2
    }

    /// Lighter above none, and darker below.
    func tone(_ kind: Move.Solid.Kind, _ light: Double) -> Color {
        let own = switch kind { case .frame: 0.14; case .bar: -0.12; case .weight: -0.3; case .pad, .mat: 0.0 }
        let light = own + light, base = kind == .mat ? mat : gear
        return Color(light > 0 ? base.mixed(lit, light) : base.mixed(dim, -light * depth))
    }
}

private extension Color.Resolved {
    func mixed(_ other: Self, _ part: Double) -> Self {
        let part = Float(part)
        return Self(red: red + (other.red - red) * part, green: green + (other.green - green) * part, blue: blue + (other.blue - blue) * part)
    }
}

/// A stick figure at one moment of an exercise, with what it uses.
struct Figure {
    private let lens: Lens, paints: Paints, pose: Move.Pose
    private let head: Point3
    /// By piece: the torso, the head, and for each side the upper arm, forearm, thigh, shin and foot.
    private let lines: [Line]
    private let solids: [Solid]

    private static let headSize = 0.11, neck = 0.205, gap = 0.016
    private static let pieces = 12, headPiece = 1

    /// Part of the body, as points close together. Along it goes from 0 to 1, and what leads there from the middle of the body is below.
    private struct Line {
        var points: [Point3] = [], along: [Double] = []
        /// Half as thick as it is, at its start and at its end.
        var ends = (0.0, 0.0)
        func thickness(_ i: Int) -> Double { ends.0 + (ends.1 - ends.0) * min(1, max(0, along[i])) }
        func placed(_ change: (Double) -> Double) -> Line { var line = self; line.along = along.map(change); return line }
        static func + (a: Line, b: Line) -> Line { Line(points: a.points + b.points, along: a.along + b.along) }
        func thick(_ start: Double, _ end: Double) -> Line { var line = self; line.ends = (start, end); return line }
    }

    /// The flat sides of something, or only the two ends of a thin rod.
    private struct Solid {
        struct Side { let out, middle: Point3; let corners: [Point3] }
        let kind: Move.Solid.Kind
        var sides: [Side] = []
        var rod: (Point3, Point3)?
        var r = 0.0
        var isRound = false
    }

    private var move: Move { lens.move }

    init(at seconds: Double, lens: Lens, paints: Paints) {
        self.lens = lens
        self.paints = paints
        let pose = lens.move.pose(at: seconds)
        self.pose = pose
        let top = (pose[.shoulder, 0] + pose[.shoulder, 1]) / 2
        head = top + normalize(pose[.head] - top) * Self.neck
        var lines = [Self.torso(from: top, pose), Line()]
        for side in 0...1 {
            let arm = Self.limb([top, pose[.shoulder, side], pose[.elbow, side], pose[.wrist, side], pose[.hand, side]], bends: [0, 0.06, 0.055, 0.03])
            let leg = Self.limb([pose[.pelvis], pose[.hip, side], pose[.knee, side], pose[.heel, side], pose[.toe, side]], bends: [0, 0.06, 0.065, 0.035])
            lines += [
                (arm[0].placed { ($0 - 1) * 0.5 } + arm[1]).thick(0.045, 0.041),
                (arm[2].placed { $0 * 0.8 } + arm[3].placed { 0.8 + $0 * 0.2 }).thick(0.041, 0.036),
                (leg[0].placed { ($0 - 1) * 0.3 } + leg[1]).thick(0.05, 0.043),
                leg[2].thick(0.043, 0.037), leg[3].thick(0.037, 0.037),
            ]
        }
        self.lines = lines
        solids = lens.move.solids.map { Self.solid($0, pose) }
    }

    private static func torso(from top: Point3, _ pose: Move.Pose) -> Line {
        let parts = limb([top, pose[.ribs], pose[.lumbar], pose[.pelvis]], bends: [0, 0.12, 0.09])
        return (parts[0].placed { $0 / 3 } + parts[1].placed { ($0 + 1) / 3 } + parts[2].placed { ($0 + 2) / 3 }).thick(0.05, 0.046)
    }

    /// A line through joints with round corners, in the parts between them.
    private static func limb(_ joints: [Point3], bends: [Double]) -> [Line] {
        func way(_ a: Point3, _ b: Point3) -> Point3 { let d = b - a, l = length(d); return l > 0 ? d / l : d }
        func cut(_ j: Int) -> Double {
            j == 0 || j == joints.count - 1 ? 0 : min(bends[j], distance(joints[j], joints[j - 1]) * 0.45, distance(joints[j + 1], joints[j]) * 0.45)
        }
        func corner(_ j: Int, _ u: Double) -> Point3 {
            let a = joints[j] + way(joints[j], joints[j - 1]) * cut(j), b = joints[j] + way(joints[j], joints[j + 1]) * cut(j)
            return a * (1 - u) * (1 - u) + joints[j] * 2 * u * (1 - u) + b * u * u
        }
        return (0..<joints.count - 1).map { j in
            let a = joints[j], b = joints[j + 1], long = max(1e-6, distance(a, b)), from = cut(j), to = cut(j + 1), steps = max(2, Int((long / 0.02).rounded(.up)))
            var line = Line()
            func add(_ point: Point3, _ along: Double) { line.points.append(point); line.along.append(along) }
            if from > 0 { for u in [0.5, 0.62, 0.75, 0.87] { add(corner(j, u), from / long * (u - 0.5) * 1.8) } }
            for i in 0...steps { let d = from + (long - from - to) * Double(i) / Double(steps); add(a + way(a, b) * d, d / long) }
            if to > 0 { for u in [0.13, 0.25, 0.38, 0.5] { add(corner(j + 1, u), 1 - to / long * (1 - u * 2) * 0.9) } }
            return line
        }
    }

    private static func solid(_ solid: Move.Solid, _ pose: Move.Pose) -> Solid {
        let flat = solid.box ?? solid.tube ?? []
        var p = stride(from: 0, to: flat.count, by: 3).map { Point3(flat[$0], flat[$0 + 1], flat[$0 + 2]) }
        if let on = solid.on {
            let m = pose.held[on]
            func turned(_ v: Point3) -> Point3 { Point3(dot(Point3(m[0], m[1], m[2]), v), dot(Point3(m[4], m[5], m[6]), v), dot(Point3(m[8], m[9], m[10]), v)) }
            p = p.map(turned)
            p[0] += Point3(m[3], m[7], m[11])
        }
        let middle = p[0], r = solid.r ?? 0
        if solid.box != nil {
            return Solid(kind: solid.kind, sides: (1...3).flatMap { i in
                let a = p[i % 3 + 1], b = p[(i + 1) % 3 + 1]
                return [p[i], -p[i]].map { out in Solid.Side(out: normalize(out), middle: middle + out, corners: [middle + out + a + b, middle + out + a - b, middle + out - a - b, middle + out - a + b]) }
            }, r: 0.006)
        }
        if r < 0.03 { return Solid(kind: solid.kind, rod: (middle - p[1], middle + p[1]), r: r) }
        let along = normalize(p[1]), a = normalize(cross(along, abs(along.z) < 0.9 ? Point3(0, 0, 1) : Point3(1, 0, 0))), b = cross(along, a)
        let rim = (0..<40).map { i in let turn = Double(i) * .pi / 20; return (a * cos(turn) + b * sin(turn)) * r }
        return Solid(kind: solid.kind, sides: [p[1], -p[1]].map { out in Solid.Side(out: normalize(out), middle: middle + out, corners: rim.map { middle + out + $0 }) }, r: 0.002, isRound: true)
    }

    // MARK: - Drawing

    func draw(in context: GraphicsContext) {
        for solid in solids where solid.kind == .mat { draw(solid, in: context) }
        // A soft shade under everything, and a darker one where something nearly touches the floor.
        shade(in: context, below: .infinity, blur: 0.05, strength: 0.8)
        shade(in: context, below: 0.13, blur: 0.014, strength: 1)
        context.drawLayer { layer in
            var drawn: [Int] = []
            for piece in pose.order {
                if piece >= Self.pieces {
                    if solids[piece - Self.pieces].kind != .mat { draw(solids[piece - Self.pieces], in: layer) }
                    continue
                }
                // What is in front leaves a thin gap around it.
                var gap = layer
                gap.blendMode = .destinationOut
                if piece == Self.headPiece {
                    let r = Self.headSize * lens.zoom(head)
                    gap.fill(circle(head, r + Self.gap * lens.scale), with: .color(.black))
                    layer.fill(circle(head, r), with: .color(paints.near[0]))
                    continue
                }
                let part = (piece - 2) % 5, side = piece < 2 ? nil : (piece - 2) / 5
                gap.drawLayer { hole in
                    // Not where it comes out of the body, and not in the rest of its own arm or leg.
                    trace(piece, in: hole, wider: Self.gap, from: side == nil ? -1 : part == 0 ? 0.3 : part == 2 ? 0.22 : -1)
                    var own = hole
                    own.blendMode = .destinationOut
                    for other in drawn where side != nil && (other - 2) / 5 == side && ((other - 2) % 5 < 2) == (part < 2) { trace(other, in: own, wider: 0.001) }
                }
                if side != nil { drawn.append(piece) }
                trace(piece, in: layer, heat: move.lit.filter { $0.piece == piece }, colors: side == nil || move.near < 0 || side == move.near ? paints.near : paints.far)
            }
        }
    }

    private func circle(_ p: Point3, _ r: Double, flatness: Double = 1) -> Path {
        let center = lens(p)
        return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r * flatness, width: r * 2, height: r * 2 * flatness))
    }

    private func trace(_ piece: Int, in context: GraphicsContext, wider: Double = 0, from: Double = -1, heat: [Move.Lit] = [], colors: [Color] = [.black]) {
        let line = lines[piece]
        func warmth(_ u: Double) -> Int {
            func ease(_ a: Double, _ b: Double) -> Double { let t = min(1, max(0, (u - a) / (b - a))); return t * t * (3 - 2 * t) }
            return Int((heat.map { ease($0.from - 0.12, $0.from + 0.12) * (1 - ease($0.to - 0.12, $0.to + 0.12)) }.max() ?? 0) * Double(colors.count - 1) + 0.5)
        }
        // As few strokes as it takes for its thickness and color to change without steps.
        var path = Path(), current: (width: Double, warmth: Int)?
        func finish() {
            guard let current else { return }
            context.stroke(path, with: .color(colors[current.warmth]), style: StrokeStyle(lineWidth: current.width, lineCap: .round, lineJoin: .round))
        }
        for i in line.points.indices.dropFirst() where line.along[i - 1] >= from {
            let width = 2 * (line.thickness(i) + wider) * lens.zoom(line.points[i]), warmth = heat.isEmpty ? 0 : warmth((line.along[i] + line.along[i - 1]) / 2)
            if current.map({ $0.warmth != warmth || abs($0.width - width) > 0.4 }) ?? true {
                finish()
                path = Path()
                path.move(to: lens(line.points[i - 1]))
                current = (width, warmth)
            }
            path.addLine(to: lens(line.points[i]))
        }
        finish()
    }

    private func draw(_ solid: Solid, in context: GraphicsContext) {
        if let rod = solid.rod {
            let path = Path { $0.move(to: lens(rod.0)); $0.addLine(to: lens(rod.1)) }
            context.stroke(path, with: .color(paints.tone(solid.kind, 0)), style: StrokeStyle(lineWidth: max(1, lens.zoom(rod.0) * 2 * solid.r), lineCap: .round))
            return
        }
        func fill(_ points: [CGPoint], _ light: Double, _ round: Double) {
            let path = Path { $0.addLines(points); $0.closeSubpath() }, color = GraphicsContext.Shading.color(paints.tone(solid.kind, light))
            context.fill(path, with: color)
            context.stroke(path, with: color, style: StrokeStyle(lineWidth: 2 * round * lens.scale, lineJoin: .round))
        }
        fill(Self.outline(solid.sides.flatMap(\.corners).map { lens($0) }), -0.28, solid.r)
        // Lit from above.
        for side in solid.sides where lens.sees(side.out, at: side.middle) {
            let light = if solid.isRound { 0.2 } else if side.out.z > 0.5 { solid.kind == .mat ? 0 : 0.26 } else { -0.28 * (solid.kind == .mat ? 1 : abs(side.out.x)) }
            fill(side.corners.map { lens($0) }, light, solid.r * 0.6)
        }
    }

    private func shade(in context: GraphicsContext, below reach: Double, blur: Double, strength: Double) {
        let floor = solids.contains { $0.kind == .mat } ? 0 : move.floor, color = GraphicsContext.Shading.color(paints.shade)
        func down(_ p: Point3) -> CGPoint { lens(Point3(p.x, p.y, floor)) }
        var context = context
        context.opacity = strength * paints.strength
        context.addFilter(.blur(radius: blur * lens.scale))
        context.drawLayer { layer in
            for line in lines {
                var path = Path()
                for i in line.points.indices.dropFirst() where max(line.points[i].z, line.points[i - 1].z) - floor < reach {
                    path.move(to: down(line.points[i - 1]))
                    path.addLine(to: down(line.points[i]))
                }
                layer.stroke(path, with: color, style: StrokeStyle(lineWidth: 2 * line.ends.1 * lens.scale, lineCap: .round))
            }
            if head.z - floor < reach { layer.fill(circle(Point3(head.x, head.y, floor), Self.headSize * 0.9 * lens.scale, flatness: lens.flatness), with: color) }
            for solid in solids where solid.kind != .mat {
                if let rod = solid.rod {
                    guard min(rod.0.z, rod.1.z) - solid.r - floor < reach else { continue }
                    layer.stroke(Path { $0.move(to: down(rod.0)); $0.addLine(to: down(rod.1)) }, with: color, style: StrokeStyle(lineWidth: 2 * solid.r * lens.scale, lineCap: .round))
                } else {
                    let low = solid.sides.flatMap(\.corners).filter { $0.z - floor < reach }
                    if low.count > 1 { layer.fill(Path { $0.addLines(Self.outline(low.map(down))); $0.closeSubpath() }, with: color) }
                }
            }
        }
    }

    /// The line around some points.
    private static func outline(_ points: [CGPoint]) -> [CGPoint] {
        func half(_ points: [CGPoint]) -> [CGPoint] {
            var line: [CGPoint] = []
            for p in points {
                while line.count > 1, let b = line.last, case let a = line[line.count - 2], (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) <= 0 { line.removeLast() }
                line.append(p)
            }
            return line.dropLast()
        }
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        return half(sorted) + half(sorted.reversed())
    }
}
