import Charts
import SwiftUI

/// How long they slept and from when to when. A finger on either chart picks a night, and all the numbers become that night's.
struct SleepView: View {
    @Environment(Store.self) private var store
    @State private var sleep: Sleep?
    @State private var days = 30
    @State private var picked: Date?

    var body: some View {
        let nights = sleep?.last(days, today: store.now.day) ?? []
        let night = picked.flatMap { nights.nearest($0.timeIntervalSince1970) { date($0.day).timeIntervalSince1970 } }
        CardList {
            if nights.isEmpty, sleep == nil {
                Section { Waiting("Getting your nights") }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        Switcher(options: [(7, "Week"), (30, "Month"), (90, "3 months")], value: $days).padding(.bottom, 18)
                        if nights.isEmpty { Prose("No sleep on record for these days.") } else {
                            Amount(Format.duration(night?.minutes ?? nights.average(\.minutes) ?? 0), night.map { Format.day($0.day, today: store.now.day) } ?? String(localized: "a night"))
                            lengths(nights, night).frame(height: 170).padding(.top, 16)
                            Divider().padding(.vertical, 14)
                            Figures(figures(night.map { [$0] } ?? nights))
                        }
                    }
                    .padding(.vertical, 8)
                }
                if nights.contains(where: { $0.bed() != nil }) {
                    Section {
                        times(nights, night).frame(height: 190).padding(.vertical, 14)
                    } header: { Heading("When you slept").inList() }
                }
            }
        }
        .navigationTitle("Sleep")
        .sensoryFeedback(.selection, trigger: night?.day) { _, new in new != nil }
        .onChange(of: days) { picked = nil }
        .animation(.smooth, value: days)
        .keeps($sleep, .sleep)
    }

    // MARK: The charts

    private func date(_ day: String) -> Date { Moment.date(day: day, minute: 720) ?? .now }

    /// All the days asked for, also those without a night.
    private var span: ClosedRange<Date> {
        let today = Calendar.current.startOfDay(for: date(store.now.day))
        return Calendar.current.date(byAdding: .day, value: 1 - days, to: today)!...Calendar.current.date(byAdding: .day, value: 1, to: today)!
    }

    private func shade(_ n: Night, _ night: Night?, usual: Double) -> Double { night == nil ? usual : n.day == night?.day ? 1 : 0.24 }

    /// Nights as long as they need are in full colour.
    private func lengths(_ nights: [Night], _ night: Night?) -> some View {
        let need = store.snapshot?.profile?.sleepNeed ?? 480
        return Chart {
            ForEach(nights) { n in
                BarMark(x: .value("Night", date(n.day), unit: .day), y: .value("Hours", n.minutes / 60), width: .ratio(0.66))
                    .cornerRadius(days > 30 ? 1.5 : 4)
                    .foregroundStyle(.tint.opacity(shade(n, night, usual: n.minutes >= Double(need) - 15 ? 1 : 0.42)))
            }
            RuleMark(y: .value("Needed", Double(need) / 60)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4])).foregroundStyle(.primary.opacity(0.4))
        }
        .chartXSelection(value: $picked)
        .chartXScale(domain: span)
        .chartXAxis { daysAxis }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let h = v.as(Double.self) { Text("\(Format.number(h))h").font(.subheadline).monospacedDigit() } } } }
        .accessibilityLabel("Sleep each night")
    }

    /// Down is later, as the night goes.
    private func times(_ nights: [Night], _ night: Night?) -> some View {
        let whole = nights.filter { $0.bed() != nil && $0.woke() != nil }
        let first = ((whole.compactMap { $0.bed() }.min() ?? -60) / 60).rounded(.down) * 60, last = ((whole.compactMap { $0.woke() }.max() ?? 420) / 60).rounded(.up) * 60
        let step = last - first > 720 ? 240.0 : 120.0
        return Chart(whole) { n in
            BarMark(x: .value("Night", date(n.day), unit: .day), yStart: .value("Asleep", -(n.bed() ?? 0)), yEnd: .value("Awake", -(n.woke() ?? 0)), width: .ratio(0.5))
                .cornerRadius(days > 30 ? 1.5 : 5)
                .foregroundStyle(.tint.opacity(shade(n, night, usual: 0.8)))
        }
        .chartXSelection(value: $picked)
        .chartXScale(domain: span)
        .chartYScale(domain: -last ... -first)
        .chartXAxis { daysAxis }
        .chartYAxis {
            AxisMarks(values: Array(stride(from: (first / step).rounded(.up) * step, through: last, by: step)).map { -$0 }) { v in
                AxisGridLine()
                AxisValueLabel { if let m = v.as(Double.self) { Text(clock(-m)).font(.subheadline).monospacedDigit() } }
            }
        }
        .accessibilityLabel("When you slept")
    }

    @AxisContentBuilder
    private var daysAxis: some AxisContent {
        if days == 7 {
            AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).font(.subheadline) }
        } else {
            // None so near the end that there is no room for it.
            AxisMarks(values: (0..<4).compactMap { Calendar.current.date(byAdding: .day, value: $0 * (days == 30 ? 7 : 21), to: span.lowerBound) }) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.subheadline) }
        }
    }

    // MARK: The numbers

    private func clock(_ minute: Double) -> String { Format.clock((Int(minute.rounded()) % 1440 + 1440) % 1440) }

    private func figures(_ nights: [Night]) -> [(String, LocalizedStringResource)] {
        [
            nights.average { $0.bed() }.map { (clock($0), "Asleep") },
            nights.average { $0.woke() }.map { (clock($0), "Awake") },
            nights.average(\.hrv).map { (Format.amount($0.rounded(), "ms"), "HRV") } ?? nights.average(\.restingHr).map { (Format.bpm($0), "Resting") },
        ].compactMap(\.self)
    }
}
