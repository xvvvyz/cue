import Charts
import SwiftUI

/// The heart rate over a workout, to run a finger along.
struct PulseChart: View {
    let pulse: Pulse
    /// The sets of a workout or the splits of a run.
    var marks: [Pulse.Mark] = []
    /// When a run stood still, in seconds.
    var stops: [ClosedRange<Double>] = []
    /// How far in a finger is, in minutes.
    @State private var at: Double?

    var body: some View {
        let picked = at.flatMap { pulse.beats.nearest($0 * 60, \.seconds) }
        let low = pulse.beats.map(\.bpm).min() ?? 0, high = pulse.beats.map(\.bpm).max() ?? 1
        let room = max((high - low) * 0.15, 4), floor = low - room, length = max(1, (pulse.beats.last?.seconds ?? 60) / 60)
        // Only what is on the line.
        let marks = marks.filter { $0.seconds >= 0 && $0.seconds / 60 <= length }, peaks = pulse.peaks(marks)
        let during = picked.flatMap { Pulse.mark(near: $0.seconds, in: marks, within: max(25, length * 1.2)) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.bpm(picked?.bpm ?? pulse.average)).figure()
                Text(picked.map { p in during?.name ?? (stops.contains { $0.contains(p.seconds) } ? String(localized: "standing still") : String(localized: "at \(Format.timer(p.seconds))")) } ?? String(localized: "on average, \(Int(pulse.highest.rounded())) at its highest")).font(.subheadline).monospacedDigit().foregroundStyle(.quiet).lineLimit(1).minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            Chart {
                ForEach(stops, id: \.lowerBound) { RectangleMark(xStart: .value("Stopped", $0.lowerBound / 60), xEnd: .value("Started", min(length, $0.upperBound / 60))).foregroundStyle(.primary.opacity(0.08)) }
                ForEach(pulse.beats) { ChartLine(x: .value("Minute", $0.seconds / 60), y: $0.bpm, floor: floor) }
                ForEach(marks) { m in
                    // White with a rim, to stand off the line at any hour.
                    PointMark(x: .value("Minute", m.seconds / 60), y: .value("To", pulse.bpm(at: m.seconds)))
                        .symbol { Circle().fill(m.isMinor ? AnyShapeStyle(.tint) : AnyShapeStyle(.white)).stroke(.tint, lineWidth: 2.5).frame(width: m.isMinor ? 4 : 8, height: m.isMinor ? 4 : 8) }
                }
                if let picked { ChartPoint(x: .value("Minute", picked.seconds / 60), y: picked.bpm) }
            }
            .chartXSelection(value: $at)
            .sensoryFeedback(.selection, trigger: picked?.id) { _, new in new != nil }
            .chartYScale(domain: floor...(high + room))
            .chartXScale(domain: 0...length)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Double.self) { Text(Format.number(n)).font(.subheadline).monospacedDigit() } } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisValueLabel { if let n = v.as(Double.self), n > 0, n < length * 0.83 { Text(Format.amount(n, "min")).font(.subheadline).monospacedDigit() } } } }
            .frame(height: 170)
            .accessibilityLabel("Heart rate over the workout")
            if peaks.count > 1 {
                VStack(spacing: 10) {
                    ForEach(peaks, id: \.name) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(p.name).lineLimit(1)
                            Spacer()
                            Text("up to \(Int(p.bpm.rounded()))").monospacedDigit().foregroundStyle(.quiet).layoutPriority(1)
                        }
                        .fontWeight(during?.group == p.name ? .semibold : .regular)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

extension View {
    /// Looks up the heart rate between two moments, in epoch milliseconds.
    func finds(_ pulse: Binding<Pulse?>, from: Double, to: Double) -> some View {
        task(id: [from, to]) {
            let found = await AppleHealth.shared.pulse(from: from, to: to)
            withAnimation(.smooth) { pulse.wrappedValue = found }
        }
    }
}
