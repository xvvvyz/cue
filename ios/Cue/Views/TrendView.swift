import Charts
import SwiftUI

/// One thing over time, whole. The number at the top is the latest, or that of the day a finger is on.
struct TrendView: View {
    let name: String
    /// The oldest first.
    let points: [Point]
    let format: (Double) -> String
    @Environment(Store.self) private var store
    @State private var picked: Date?

    private func date(_ p: Point) -> Date { Moment.date(day: p.day, minute: 720) ?? .now }

    var body: some View {
        let at = picked.flatMap { points.nearest($0.timeIntervalSince1970) { date($0).timeIntervalSince1970 } }
        let values = points.map(\.value), low = values.min() ?? 0, high = values.max() ?? 1
        CardList {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    if let shown = at ?? points.last { Amount(format(shown.value), Format.day(shown.day, today: store.now.day)) }
                    chart(at, low, high).frame(height: 220).padding(.top, 16)
                    Divider().padding(.vertical, 14)
                    Figures([(change, "Since \(Format.date(points.first?.day ?? ""))"), (format(low), "Lowest"), (format(high), "Highest")])
                }
                .padding(.vertical, 8)
            }
            Section {
                ForEach(points.reversed()) { p in
                    LabeledContent { Text(measured: format(p.value)).figure().foregroundStyle(.primary) } label: { Text(Format.day(p.day, today: store.now.day)) }
                }
            }
        }
        .navigationTitle(name)
        .sensoryFeedback(.selection, trigger: at?.day) { _, new in new != nil }
    }

    private var change: String {
        guard let first = points.first?.value, let last = points.last?.value else { return "" }
        return (last > first ? "+" : last < first ? "−" : "") + format(abs(last - first))
    }

    /// Where a day is written under the chart: none so near the end that there is no room for it.
    private var quarters: [Date] {
        guard let first = points.first.map(date), let last = points.last.map(date) else { return [] }
        let all = (0..<4).map { first.addingTimeInterval(last.timeIntervalSince(first) * Double($0) / 4) }
        return last.timeIntervalSince(first) < 4 * 86400 ? [first] : all
    }

    private func chart(_ at: Point?, _ low: Double, _ high: Double) -> some View {
        let room = max((high - low) * 0.15, 0.5), floor = low - room
        return Chart {
            ForEach(points) { ChartLine(x: .value("Day", date($0)), y: $0.value, floor: floor) }
            if let p = at ?? points.last { ChartPoint(x: .value("Day", date(p)), y: p.value, isPicked: at != nil) }
        }
        .chartXSelection(value: $picked)
        .chartYScale(domain: floor...(high + room))
        .chartXAxis { AxisMarks(values: quarters) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.footnote) } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Double.self) { Text(Format.number(n)).font(.footnote).monospacedDigit() } } } }
        .accessibilityLabel("\(name) over time")
    }
}
