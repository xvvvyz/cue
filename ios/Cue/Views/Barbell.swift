import SwiftUI

/// The size and colour plates come in.
private struct Plate {
    let weight: Double
    let unit: String

    /// How tall it is next to the heaviest.
    var share: CGFloat { 0.36 + 0.64 * sqrt(min(1, weight / (unit == "lb" ? 45 : 25))) }

    var color: Color {
        // As in a competition: blue, yellow, green, white, and red again for the first of the small ones.
        let order: [Double] = unit == "lb" ? [45, 35, 25, 10, 5] : [20, 15, 10, 5, 2.5]
        return switch weight {
        case 25 where unit == "kg", order[4]: Color(red: 0.80, green: 0.27, blue: 0.29)
        case order[0]: Color(red: 0.17, green: 0.38, blue: 0.74)
        case order[1]: Color(red: 0.93, green: 0.74, blue: 0.29)
        case order[2]: Color(red: 0.18, green: 0.54, blue: 0.40)
        case order[3]: Color(white: 0.96)
        default: Color(white: 0.36)
        }
    }

    var isWhite: Bool { weight == (unit == "lb" ? 10 : 5) }
    /// White or grey.
    var isPlain: Bool { isWhite || weight < (unit == "lb" ? 5 : 2.5) }
    /// What can be read on it.
    var ink: Color { isWhite || weight == (unit == "lb" ? 35 : 15) ? Color(white: 0.12) : .white }
}

/// One end of the bar, loaded: what goes on, in order, with its weight on it. The plates have the
/// colours they have in a gym, with an edge of light to stand clear of any sky, and the bar is plain steel.
struct Barbell: View {
    let plates: [Double]
    let unit: String
    @Environment(Store.self) private var store
    @ScaledMetric(relativeTo: .body) private var plateWidth: CGFloat = 38

    private let height: CGFloat = 104

    var body: some View {
        GeometryReader { geo in
            // Narrower when there are many. The bar shows on both sides of them.
            let width = min(plateWidth, 52, (geo.size.width - 92) / CGFloat(max(1, plates.count)) - 3)
            ZStack {
                // Nothing to draw with nothing on it. It keeps its room, for the weight over it to stay where it is.
                if plates.isEmpty { Text("Empty bar").foregroundStyle(.quiet).frame(maxHeight: .infinity, alignment: .top).transition(.opacity) } else {
                    ZStack {
                        bar
                        HStack(spacing: 3) {
                            // The collar the first plate rests against.
                            Capsule().fill(steel).frame(width: 8, height: 32)
                            ForEach(Array(plates.enumerated()), id: \.offset) { _, p in
                                plate(Plate(weight: p, unit: unit), width).transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: height)
        .animation(.snappy, value: plates)
        .accessibilityElement()
        .accessibilityLabel(plates.isEmpty ? "Empty bar" : "\(plates.map(Format.number).joined(separator: ", ")) on each side")
    }

    /// Thin where the hands go, out past the edge of the screen, and thick where the plates go.
    private var bar: some View {
        HStack(spacing: 0) {
            Rectangle().frame(height: 6).padding(.leading, -20)
            UnevenRoundedRectangle(bottomTrailingRadius: 7, topTrailingRadius: 7).frame(height: 14).padding(.trailing, 20)
        }
        .foregroundStyle(steel)
    }

    private var steel: Color { Color(white: store.tone.isDark ? 0.5 : 0.58) }

    private func plate(_ p: Plate, _ width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return shape.fill(p.color)
            // Less bright at night, as everything is.
            .overlay { if store.tone.isDark { shape.fill(.black.opacity(0.14)) } }
            .overlay { shape.strokeBorder(p.isWhite && !store.tone.isDark ? .black.opacity(0.12) : .white.opacity(0.28), lineWidth: 1) }
            .overlay { Text(Format.number(p.weight)).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(p.ink).padding(.horizontal, 3) }
            .frame(width: width, height: height * p.share)
    }
}

// MARK: - Beside a record

/// The same place for each of them, so the words beside them line up.
let previewSize = CGSize(width: 46, height: 32)

/// One end of the bar as it was loaded, small. Other lifts have a symbol.
struct LiftPreview: View {
    let name: String
    let weight: Double
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let program = store.snapshot?.program
        let equipment = program?.exercise(name)?.equipment
        Group {
            if let program, equipment == "barbell" {
                let steel = Color(white: scheme == .dark ? 0.6 : 0.7)
                ZStack(alignment: .leading) {
                    // Thin where the hands go, thick where the plates go.
                    steel.frame(height: 2)
                    UnevenRoundedRectangle(bottomTrailingRadius: 1.5, topTrailingRadius: 1.5).fill(steel).frame(height: 4).padding(.leading, 9)
                    HStack(spacing: 1) {
                        RoundedRectangle(cornerRadius: 1).fill(steel).frame(width: 2, height: 9)
                        ForEach(Array(program.rack.plates(for: weight).prefix(6).enumerated()), id: \.offset) { plate($1, program.unit) }
                    }
                    .padding(.leading, 8)
                }
            } else {
                Image(systemName: equipment == "bodyweight" ? "figure.core.training" : "dumbbell.fill").font(.system(size: 20)).foregroundStyle(.tint).opacity(0.6)
            }
        }
        .frame(width: previewSize.width, height: previewSize.height)
        .accessibilityHidden(true)
    }

    private func plate(_ weight: Double, _ unit: String) -> some View {
        let plate = Plate(weight: weight, unit: unit), shape = RoundedRectangle(cornerRadius: 1.4)
        return shape.fill(plate.color)
            // White ones need an edge on a white card, and grey ones on a dark one.
            .overlay { shape.strokeBorder(.primary.opacity(plate.isPlain ? 0.32 : 0), lineWidth: 0.75) }
            .frame(width: 4.5, height: 30 * plate.share)
    }
}

/// Where a run went, as a line. One without a route has a symbol.
struct RoutePreview: View {
    let run: String
    /// As wide as a bar, in a list that has both.
    var width = previewSize.width
    @Environment(Store.self) private var store

    var body: some View {
        Group {
            if let route = store.snapshot?.rewards?.routes?[run], route.count > 1 {
                Route(points: route).stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 28, height: 28)
            } else {
                Image(systemName: "figure.run").font(.system(size: 20))
            }
        }
        .foregroundStyle(.tint)
        .opacity(0.6)
        .frame(width: width, height: previewSize.height)
        .accessibilityHidden(true)
    }

    private struct Route: Shape {
        let points: [[Double]]

        func path(in rect: CGRect) -> Path {
            Path { p in
                p.addLines(points.filter { $0.count == 2 }.map { CGPoint(x: rect.minX + $0[0] / 100 * rect.width, y: rect.minY + $0[1] / 100 * rect.height) })
            }
        }
    }
}
