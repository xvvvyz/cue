import SwiftUI

/// Something from training, as one plain shape with a lighter one like it inside: a plate for a lift,
/// a kettlebell for all that was lifted, a pin for miles, a track for a first distance, a flame for
/// days in a row, a star for a race. One still ahead is pale, and fills up as it comes closer.
struct MedalView: View {
    let medal: Rewards.Medal
    let size: CGFloat

    var body: some View {
        let look = Look(medal), form = look.form
        ZStack {
            if medal.day != nil {
                form.body.fill(LinearGradient(colors: [look.light, look.deep], startPoint: .topLeading, endPoint: .bottomTrailing))
                form.core.fill(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                number(form).foregroundStyle(look.ink)
            } else {
                form.body.fill(look.deep.opacity(0.13))
                form.body.fill(look.deep.opacity(0.24)).mask(alignment: .bottom) { Rectangle().frame(height: size * medal.share) }
                number(form).foregroundStyle(.primary.opacity(0.7))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(medal.name)
        .accessibilityValue(medal.day != nil ? "Earned" : "\(Int(medal.share * 100)) percent there")
    }

    private func number(_ form: Form) -> some View {
        Text(medal.value)
            .font(.system(size: size * form.type, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.4)
            .frame(width: size * form.room)
            .position(x: size * 0.5, y: size * form.middle)
    }
}

private struct Look {
    let form: Form
    let light: Color, deep: Color
    var ink = Color.white

    init(_ medal: Rewards.Medal) {
        func colors(_ a: UInt32, _ b: UInt32) -> (Color, Color) { (Color(hex: a), Color(hex: b)) }
        switch medal.kind {
        case "plates":
            form = .plate
            // Heavier plates, in the order they are coloured on a platform.
            switch [[135, 60], [225, 100], [315, 140], [405, 180]].firstIndex(where: { $0.contains(Int(medal.value) ?? 0) }) {
            case 0: (light, deep) = colors(0x43D08A, 0x0E9A6B)
            case 1: (light, deep) = colors(0xFFDB57, 0xFFB01F); ink = Color(hex: 0x5C3B00)
            case 2: (light, deep) = colors(0x55A6FF, 0x1C5FE0)
            case 3: (light, deep) = colors(0xFF7A6B, 0xE0264A)
            default: (light, deep) = colors(0x98A2B8, 0x596379)
            }
        // Never earned for good, so in a colour none of the plates has.
        case "record": form = .plate; (light, deep) = colors(0xAE94FF, 0x6646E0)
        case "moved": form = .bell; (light, deep) = colors(0xFF8FB4, 0xD93A82)
        case "distance": form = .pin; (light, deep) = colors(0x62B4FF, 0x2A62E8)
        case "far": form = .track; (light, deep) = colors(0x3FD6C2, 0x0A93A0)
        case "streak": form = .flame; (light, deep) = colors(0xFF9A48, 0xF73558)
        case "race": form = .star; (light, deep) = colors(0xFFB84A, 0xF26A2E)
        default: form = .flower; (light, deep) = colors(0xAE94FF, 0x6646E0)
        }
    }
}

private extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// A shape, the one inside it, and where the number goes: how large it is, how wide it may be and
/// how far down its middle is, as shares of the whole.
private struct Form {
    let body: Scaled, core: Scaled
    let type: CGFloat, room: CGFloat, middle: CGFloat

    init(_ body: Path, core: Path, type: CGFloat = 0.27, room: CGFloat = 0.5, middle: CGFloat = 0.5) {
        (self.body, self.core) = (Scaled(unit: body), Scaled(unit: core))
        (self.type, self.room, self.middle) = (type, room, middle)
    }

    struct Scaled: Shape {
        let unit: Path
        func path(in rect: CGRect) -> Path { unit.applying(.init(scaleX: rect.width / Form.unit, y: rect.height / Form.unit)) }
    }

    /// Outlines are worked out this much larger, as they are only so precise.
    private static let unit: CGFloat = 1000
    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
    private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        // Not an ellipse in a box: iOS draws those, and rounded boxes, in the wrong place once they are scaled.
        Path { $0.addArc(center: p(x, y), radius: r * unit, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false); $0.closeSubpath() }
    }
    /// The same shape, larger by `r` all round, with its corners rounded off.
    private static func soft(_ path: Path, _ r: CGFloat) -> Path { path.union(path.strokedPath(StrokeStyle(lineWidth: r * 2 * unit, lineCap: .round, lineJoin: .round))) }
    private static func stadium(_ r: CGFloat) -> Path {
        Path {
            $0.addArc(center: p(0.62, 0.5), radius: r * unit, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            $0.addArc(center: p(0.38, 0.5), radius: r * unit, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            $0.closeSubpath()
        }
    }
    private static func petals(_ r: CGFloat) -> Path {
        (0..<8).reduce(circle(0.5, 0.5, r * 0.74)) { path, i in
            let a = Double(i) / 8 * 2 * .pi
            return path.union(circle(0.5 + r * 0.72 * sin(a), 0.5 - r * 0.72 * cos(a), r * 0.28))
        }
    }
    private static let fire = Path { h in
        h.move(to: p(0.46, 0.04))
        h.addCurve(to: p(0.68, 0.4), control1: p(0.64, 0.12), control2: p(0.71, 0.25))
        h.addCurve(to: p(0.775, 0.27), control1: p(0.73, 0.38), control2: p(0.765, 0.335))
        h.addCurve(to: p(0.89, 0.6), control1: p(0.85, 0.37), control2: p(0.89, 0.48))
        h.addCurve(to: p(0.5, 0.96), control1: p(0.89, 0.82), control2: p(0.72, 0.96))
        h.addCurve(to: p(0.11, 0.61), control1: p(0.28, 0.96), control2: p(0.11, 0.82))
        h.addCurve(to: p(0.29, 0.33), control1: p(0.11, 0.5), control2: p(0.19, 0.42))
        h.addCurve(to: p(0.46, 0.04), control1: p(0.4, 0.23), control2: p(0.47, 0.16))
        h.closeSubpath()
    }

    static let plate = Form(circle(0.5, 0.5, 0.46), core: circle(0.5, 0.5, 0.31))
    static let flower = Form(petals(0.47), core: petals(0.33))
    static let track = Form(stadium(0.34), core: stadium(0.2), type: 0.25)
    static let flame = Form(soft(fire, 0.02), core: circle(0.5, 0.63, 0.235), type: 0.25, room: 0.4, middle: 0.63)
    static let pin = Form(soft(Path { h in
        h.addArc(center: p(0.5, 0.42), radius: 0.36 * unit, startAngle: .degrees(145), endAngle: .degrees(35), clockwise: false)
        h.addQuadCurve(to: p(0.5, 0.93), control: p(0.69, 0.79))
        h.addQuadCurve(to: p(0.5 - 0.36 * cos(35 * .pi / 180), 0.42 + 0.36 * sin(35 * .pi / 180)), control: p(0.31, 0.79))
        h.closeSubpath()
    }, 0.03), core: circle(0.5, 0.42, 0.265), type: 0.24, room: 0.45, middle: 0.42)
    static let star = Form(soft(Path { h in
        h.addLines((0..<10).map { i in
            let a = Double(i) / 10 * 2 * .pi, d = i.isMultiple(of: 2) ? 0.41 : 0.265
            return p(0.5 + d * sin(a), 0.53 - d * cos(a))
        })
        h.closeSubpath()
    }, 0.085), core: circle(0.5, 0.53, 0.235), type: 0.23, room: 0.4, middle: 0.53)
    static let bell = {
        let ball = soft(circle(0.5, 0.625, 0.33).intersection(Path(CGRect(x: 0, y: 0, width: unit, height: 0.925 * unit))), 0.03)
        let grip = Path { h in
            h.move(to: p(0.27, 0.45))
            h.addCurve(to: p(0.36, 0.115), control1: p(0.2, 0.26), control2: p(0.22, 0.115))
            h.addLine(to: p(0.64, 0.115))
            h.addCurve(to: p(0.73, 0.45), control1: p(0.78, 0.115), control2: p(0.8, 0.26))
        }
        return Form(ball.union(grip.strokedPath(StrokeStyle(lineWidth: 0.14 * unit, lineCap: .round, lineJoin: .round))), core: circle(0.5, 0.63, 0.25), type: 0.23, room: 0.43, middle: 0.63)
    }()
}
