import SwiftUI

/// Today, with the sun where the day has got to and a dot for everything in it. Drag
/// the sun to look back or ahead; it settles on the nearest thing.
struct SunArc: View {
    let tasks: [CueTask]
    /// What is shown below.
    let shown: String?
    let pick: (CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDragging = false

    private func f(_ minute: Int) -> Double { min(1, max(0, Double(minute - store.wake) / Double(max(1, store.bed - store.wake)))) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                horizon.position(x: size.width / 2, y: ground(size))
                Heavens(f: f(store.glance ?? store.now.minute), isDark: store.sky.isDark, radius: isDragging ? 18 : 14, marks: tasks.map { f($0.minute) }, now: store.glance == nil ? nil : f(store.now.minute))
                    .animation(isDragging || reduceMotion ? nil : .smooth(duration: 0.6), value: store.glance)
                    .animation(.snappy, value: isDragging)
            }
            // Over the arc and not beside it, so that large words do not move it off the horizon.
            .overlay(alignment: .top) {
                HStack(alignment: .firstTextBaseline) {
                    Text(clock(store.wake))
                    Spacer()
                    Text(clock(store.bed))
                }
                .font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                // Any larger and they would be on the card below.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, 20)
                // Clear of the sun when it is down there.
                .padding(.top, ground(size) + 17)
                .accessibilityHidden(true)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { drag in
                        isDragging = true
                        store.glance = store.wake + Int(Orbit.fraction(drag.location.x, in: size) * Double(store.bed - store.wake))
                        if let near = nearest(store.glance!) , near.id != shown { pick(near) }
                    }
                    .onEnded { _ in
                        isDragging = false
                        settle()
                    }
            )
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                store.glance = store.wake + Int(Orbit.fraction(tap.location.x, in: size) * Double(store.bed - store.wake))
                if let near = nearest(store.glance!) { pick(near) }
                settle()
            })
        }
        .sensoryFeedback(.selection, trigger: shown) { _, _ in store.glance != nil }
        .accessibilityElement()
        .accessibilityLabel("Today")
        .accessibilityValue(tasks.first { $0.id == shown }.map { "\($0.title), \(Format.clock($0.minute))" } ?? "")
        .accessibilityHint("Swipe up or down to look at what is earlier or later")
        .accessibilityAdjustableAction { direction in
            guard let i = tasks.firstIndex(where: { $0.id == shown }) else { return }
            let j = direction == .increment ? i + 1 : i - 1
            if tasks.indices.contains(j) { store.glance = tasks[j].minute; pick(tasks[j]) }
        }
    }

    /// Where the sun comes up and goes down.
    private func ground(_ size: CGSize) -> CGFloat { Orbit.point(0, in: size).y }

    /// Gives the ends of the arc something to stand on, and the times something to hang from.
    private var horizon: some View {
        let line = Color.white.opacity(0.55)
        return LinearGradient(stops: [.init(color: line.opacity(0), location: 0), .init(color: line, location: 0.12), .init(color: line, location: 0.88), .init(color: line.opacity(0), location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1.5)
            .accessibilityHidden(true)
    }

    /// "6:30 AM" with the AM small, wherever the phone's language puts it.
    private func clock(_ minute: Int) -> AttributedString {
        guard let date = Moment.date(day: "2001-01-01", minute: minute % 1440) else { return "" }
        var text = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).attributedStyle)
        for run in text.runs where run.dateField == .amPM { text[run.range].font = .system(.footnote, design: .rounded, weight: .semibold) }
        return text
    }

    private func nearest(_ minute: Int) -> CueTask? { tasks.min { abs($0.minute - minute) < abs($1.minute - minute) } }
    private func settle() { if let g = store.glance, let near = nearest(g) { withAnimation(.smooth(duration: 0.35)) { store.glance = near.minute } } }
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
