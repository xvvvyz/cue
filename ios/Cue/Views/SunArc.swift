import SwiftUI

/// Today, with the sun where the day has got to and a dot for everything in it. Drag
/// the sun to look back or ahead; it settles on the nearest thing, or on the present.
struct SunArc: View {
    let tasks: [CueTask]
    /// What is shown below.
    let shown: String?
    /// Nothing when the sun is back where it is.
    let pick: (CueTask?) -> Void
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDragging = false
    /// How wide the time is.
    @State private var width: CGFloat = 60
    /// How wide the time until sunset is.
    @State private var lightWidth: CGFloat = 130

    /// Where the sun is, moved or not.
    private var minute: Int { store.glance ?? store.now.minute }
    private func f(_ minute: Int) -> Double { min(1, max(0, Double(minute - store.wake) / Double(max(1, store.bed - store.wake)))) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                horizon.position(x: size.width / 2, y: ground(size))
                Heavens(f: f(minute), isDark: store.sky.isDark, radius: isDragging ? 18 : 14, marks: tasks.map { f($0.minute) }, now: store.glance == nil ? nil : f(store.now.minute), course: store.course, moon: Moon(from: store.place))
                    .animation(isDragging || reduceMotion ? nil : .smooth(duration: 0.6), value: store.glance)
                    .animation(.snappy, value: isDragging)
            }
            // Over the arc and not beside it, so that large words do not move it off the horizon.
            .overlay(alignment: .top) { words(size) }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { drag in
                        isDragging = true
                        store.glance = store.wake + Int(Orbit.fraction(drag.location.x, in: size) * Double(store.bed - store.wake))
                        // Also when it is what is shown already: the sun has left the present, and there has to be a way back.
                        if let near = nearest(store.glance!) { pick(near) }
                    }
                    .onEnded { _ in
                        isDragging = false
                        settle(size)
                    }
            )
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                store.glance = store.wake + Int(Orbit.fraction(tap.location.x, in: size) * Double(store.bed - store.wake))
                if let near = nearest(store.glance!) { pick(near) }
                settle(size)
            })
        }
        .sensoryFeedback(.selection, trigger: shown) { _, _ in store.glance != nil }
        .accessibilityElement()
        .accessibilityLabel("Today")
        .accessibilityValue([tasks.first { $0.id == shown }.map { "\($0.title), \(Format.clock($0.minute))" }, untilSunset].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Swipe up or down to look at what is earlier or later")
        .accessibilityAdjustableAction { direction in
            guard let i = tasks.firstIndex(where: { $0.id == shown }) else { return }
            let j = direction == .increment ? i + 1 : i - 1
            if tasks.indices.contains(j) { store.glance = tasks[j].minute; pick(tasks[j]) }
        }
    }

    /// The times below the horizon, and as far above it how long the sun is still up.
    private func words(_ size: CGSize) -> some View {
        ZStack(alignment: .top) {
            times(size).padding(.top, ground(size) + 18)
            light(size)
        }
        .font(.system(.subheadline, design: .rounded, weight: .medium).monospacedDigit())
        // Any larger and they would be on the card below.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(isDragging || reduceMotion ? nil : .smooth(duration: 0.6), value: minute)
    }

    /// The time, under the sun and along with it, between waking and bed. Whichever of those it gets to makes way.
    private func times(_ size: CGSize) -> some View {
        let margin = CGFloat.margin, sun = Orbit.point(f(minute), in: size).x
        let middle: @Sendable (CGFloat) -> CGFloat = { width in min(size.width - margin - width / 2, max(margin + width / 2, sun)) }
        let x = middle(width)
        // An end is gone by the time the sun has brought the time up to it, however fast that was. It is about as wide, give or take a digit.
        func room(_ gap: CGFloat) -> Double { min(1, max(0, (gap - width / 2 - margin - width - 4) / 20)) }
        return ZStack(alignment: .leading) {
            HStack {
                Text(Format.clock(store.wake)).opacity(room(x))
                Spacer()
                Text(Format.clock(store.bed)).opacity(room(size.width - x))
            }
            .padding(.horizontal, margin)
            Text(Format.clock(minute))
                .contentTransition(.numericText(value: Double(minute)))
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                // By how wide it is now, and not as it was measured a moment ago.
                .alignmentGuide(.leading) { $0.width / 2 - middle($0.width) }
        }
    }

    private var untilSunset: String? { store.daylight?.left(minute).map { String(localized: "\(Format.duration(Double($0))) to sunset") } }

    /// Under the top of the arc, also when that is not the middle of what there is to see, as for someone who gets up long after the sun.
    @ViewBuilder
    private func light(_ size: CGSize) -> some View {
        if let untilSunset, let sun = store.course?.phase(f(minute)) {
            let middle = Orbit.point(f(minute) - sun.at * sun.length / 2, in: size).x
            // Clear of the sun on both sides.
            let half = sun.length * (size.width / 2 - Orbit.inset) - 32
            let from = max(.margin, middle - half), to = min(size.width - .margin, middle + half)
            // Someone who gets up shortly before sunset has no room there.
            if to - from > 90 {
                Text(untilSunset)
                    .contentTransition(.numericText(value: Double(-minute)))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lightWidth = $0 }
                    .frame(width: to - from)
                    .position(x: min(max(middle, from + lightWidth / 2), to - lightWidth / 2), y: ground(size) - 27)
                    .transition(.opacity)
            }
        }
    }

    /// The horizon, where the sun comes up and goes down.
    private func ground(_ size: CGSize) -> CGFloat { Orbit.point(0, in: size).y }

    /// Gives the ends of the arc something to stand on, and the times something to hang from.
    private var horizon: some View {
        let line = Color.white.opacity(0.55)
        return LinearGradient(stops: [.init(color: line.opacity(0), location: 0), .init(color: line, location: 0.12), .init(color: line, location: 0.88), .init(color: line.opacity(0), location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1.5)
    }

    private func nearest(_ minute: Int) -> CueTask? { tasks.nearest(Double(minute)) { Double($0.minute) } }
    private func settle(_ size: CGSize) {
        guard let g = store.glance else { return }
        func away(_ minute: Int) -> CGFloat { abs(Orbit.point(f(minute), in: size).x - Orbit.point(f(g), in: size).x) }
        let near = nearest(g), back = away(store.now.minute)
        withAnimation(.smooth(duration: 0.35)) {
            // Dropped on the present, or nearer to it than to anything else.
            if back < 16 || back < near.map({ away($0.minute) }) ?? .infinity { store.glance = nil; pick(nil) } else { store.glance = near?.minute }
        }
    }
}

/// The sun going round, for while there is nothing to show yet.
struct SunLoop: View {
    var seconds = 9.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let f = reduceMotion ? 0.5 : (context.date.timeIntervalSinceReferenceDate / seconds).truncatingRemainder(dividingBy: 1)
            Heavens(f: f, isDark: false, radius: 18).opacity(min(1, min(f, 1 - f) * 10))
        }
    }
}
