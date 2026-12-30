import Charts
import MapKit
import SwiftUI

/// The run a task ended with, in the sheet of the task.
struct TaskRun: View {
    let task: CueTask
    let detail: RunDetail
    @Environment(Store.self) private var store
    @State private var run: RunItem?
    @State private var isLoading = true

    var body: some View {
        Group {
            if let run { RunReport(run: run) } else if isLoading { ProgressView().frame(maxWidth: .infinity, minHeight: 200) } else {
                Prose("Ticked off without a recording.").padding(.horizontal, 8)
            }
        }
        .task {
            await store.flush()
            let found: RunItem? = await store.fetch("run?id=\(task.id)", quietly: true)
            withAnimation(.smooth) { run = found; isLoading = false }
        }
    }
}

/// Everything there is to know about a run: the route, the numbers, pace along the way,
/// splits and the best stretch at each distance.
struct RunReport: View {
    let run: RunItem
    /// The distances it holds the record of. For one already on the server, that says.
    var records: Set<String>?
    @Environment(Store.self) private var store
    @State private var pulse: Pulse?

    private var imperial: Bool { store.isImperial }
    private var unit: String { Format.unit(imperial) }

    var body: some View {
        let records = records ?? RunHonors(id: run.id, now: store.snapshot?.rewards).keys
        let points = run.points ?? []
        let stats = RunStats(points: points, splitMeters: Format.unitMeters(imperial))
        VStack(alignment: .leading, spacing: 28) {
            VStack(spacing: 16) {
                if points.count > 1 { route(points).transition(.opacity) } else if run.points == nil, run.mapped == true {
                    // Its place, so nothing moves when it arrives.
                    Color.clear.frame(height: 260).card()
                }
                numbers
            }
            if stats.samples.count > 4 { SheetSection("Pace") { PaceChart(samples: stats.samples, imperial: imperial, showsHills: stats.climb >= 10).padding(.vertical, 16) } }
            // When a treadmill run was is sometimes a guess, and then this would be of something else.
            if let pulse, !run.treadmill || pulse.isSteady(over: (run.endedAt - run.startedAt) / 1000) { SheetSection("Heart rate") { PulseChart(pulse: pulse, marks: marks(stats), stops: stats.stops).padding(.vertical, 16) } }
            if stats.splits.count > 1 { SheetSection("Splits") { splits(stats.splits) } }
            let efforts = run.efforts ?? stats.efforts
            if !efforts.isEmpty {
                SheetSection("Best stretches") {
                    let all = RunStats.distances.filter { efforts[$0.key] != nil }
                    ForEach(all, id: \.key) { d in
                        if d.key != all.first?.key { Divider() }
                        HStack(spacing: 8) {
                            Text(d.name)
                            if records.contains(d.key) { RecordMark() }
                            Spacer()
                            Text(Format.timer(efforts[d.key]!)).fontWeight(records.contains(d.key) ? .semibold : .regular).foregroundStyle(records.contains(d.key) ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet)).monospacedDigit()
                        }
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .finds($pulse, from: run.startedAt, to: run.endedAt)
    }

    /// The end of every whole mile or kilometre.
    private func marks(_ stats: RunStats) -> [Pulse.Mark] {
        guard stats.splits.count > 1 else { return [] }
        return stats.splits.enumerated().filter { $0.element.meters > Format.unitMeters(imperial) * 0.95 }.map { i, s in
            .init(seconds: s.at, name: String(localized: "after \(Format.length(Double(i + 1) * Format.unitMeters(imperial), imperial: imperial))"))
        }
    }

    private func route(_ points: [[Double]]) -> some View {
        let line = points.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) }
        return Map(interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: line).stroke(.tint, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
        .mapStyle(.plain)
        .frame(height: 260)
        .clipShape(.rect(cornerRadius: 26))
        .accessibilityLabel("Your route")
    }

    /// How far, large, and the rest small in a row under it.
    private var numbers: some View {
        let rest: [(String, LocalizedStringResource)] = [
            (Format.timer(run.seconds), "Time"),
            (Format.rate(run.pace, imperial: imperial), "Pace"),
        ] + [
            run.climb.flatMap { $0 >= 1 ? (Format.climb($0, imperial: imperial), "Climb") : nil },
            run.incline.flatMap { $0 > 0 ? ("\(Format.number($0))%", "Incline") : nil },
        ].compactMap(\.self)
        // Only what a watch or a treadmill measured.
        let body: [(String, LocalizedStringResource)] = [
            run.hr.map { (Format.bpm($0), "Heart rate") },
            run.kcal.map { ("\(Int($0.rounded()).formatted())", "Calories") },
        ].compactMap(\.self)
        return VStack(alignment: .leading, spacing: 0) {
            Amount(Format.distance(run.meters, imperial: imperial), imperial ? "miles" : "kilometers")
            Divider().padding(.vertical, 14)
            VStack(spacing: 16) {
                Figures(rest)
                if !body.isEmpty { Figures(body) }
            }
        }
        .padding(16)
        .card()
    }

    /// Longer is faster, so the shape of the run shows without reading.
    private func splits(_ splits: [RunStats.Split]) -> some View {
        let paces = splits.map { $0.seconds / max(1, $0.meters) }
        let whole = splits.indices.filter { splits[$0].meters > Format.unitMeters(imperial) * 0.95 }
        let fastest = paces.min() ?? 1, best = whole.count > 1 ? whole.min { paces[$0] < paces[$1] } : nil
        // Columns as wide as what is in them, whatever the text size.
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(splits.indices, id: \.self) { i in
                GridRow {
                    Text(splits[i].meters > Format.unitMeters(imperial) * 0.95 ? "\(i + 1)" : Format.distance(splits[i].meters, imperial: imperial, places: 1))
                        .foregroundStyle(.quiet).fixedSize()
                    Text(Format.pace(paces[i], imperial: imperial)).fontWeight(i == best ? .semibold : .regular).fixedSize()
                    GeometryReader { g in Capsule().fill(.tint.opacity(i == best ? 1 : 0.32)).frame(width: g.size.width * (0.2 + 0.8 * pow(fastest / paces[i], 2))) }.frame(height: 10)
                    if splits.contains(where: { $0.climb >= 3 }) {
                        Text(Format.climb(splits[i].climb, imperial: imperial)).foregroundStyle(.quiet).fixedSize().gridColumnAlignment(.trailing)
                    }
                }
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 16)
    }
}

/// Pace over distance, faster at the top, over the shape of the hills.
private struct PaceChart: View {
    let samples: [RunStats.Sample]
    let imperial: Bool
    let showsHills: Bool
    /// How far along a finger is.
    @State private var at: Double?

    var body: some View {
        let unit = Format.unitMeters(imperial)
        // A walk to tie a shoe would flatten the rest of the line.
        let sorted = samples.map(\.pace).sorted(), middle = sorted[sorted.count / 2]
        let slow = min(sorted.last!, middle * 1.6), fast = max(sorted.first!, middle * 0.55)
        let room = max((slow - fast) * 0.15, 6 / unit)
        func height(_ s: RunStats.Sample) -> Double { -min(max(s.pace, fast), slow) * unit }
        let top = (fast - room) * unit, bottom = (slow + room) * unit
        let low = samples.map(\.altitude).min() ?? 0, high = max(samples.map(\.altitude).max() ?? 1, low + 20)
        let picked = at.flatMap { samples.nearest($0 * unit, \.meters) }
        return VStack(alignment: .leading, spacing: 14) {
            reading(picked)
            Chart {
                ForEach(samples) { s in
                    if showsHills {
                        AreaMark(x: .value("Distance", s.meters / unit), yStart: .value("Ground", -bottom), yEnd: .value("Height", -bottom + (s.altitude - low) / (high - low) * (bottom - top) * 0.45))
                            .foregroundStyle(.primary.opacity(0.09)).interpolationMethod(.monotone)
                    }
                    ChartLine(x: .value("Distance", s.meters / unit), y: height(s))
                }
                if let picked { ChartPoint(x: .value("Distance", picked.meters / unit), y: height(picked)) }
            }
            .chartXSelection(value: $at)
            .sensoryFeedback(.selection, trigger: picked?.id) { _, new in new != nil }
            .chartYScale(domain: -bottom ... -top)
            .chartXScale(domain: 0...(samples.last!.meters / unit))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine()
                    AxisValueLabel { if let n = v.as(Double.self) { Text(Format.timer(-n)).font(.subheadline).monospacedDigit() } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { v in
                    AxisValueLabel { if let n = v.as(Double.self), n > 0 { Text(Format.number(n)).font(.subheadline).monospacedDigit() } }
                }
            }
            .frame(height: 170)
            .accessibilityLabel("Pace over the run")
        }
    }

    /// The pace under the finger, or the best of the run while there is none.
    private func reading(_ picked: RunStats.Sample?) -> some View {
        let sample = picked ?? samples.min { $0.pace < $1.pace }!
        let hill = picked != nil && showsHills ? " · " + String(localized: "\(Format.climb(sample.altitude, imperial: imperial)) high") : ""
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Format.rate(sample.pace, imperial: imperial)).figure()
            Text((picked == nil ? String(localized: "at its fastest") : String(localized: "at \(Format.length(sample.meters, imperial: imperial))")) + hill).font(.subheadline).monospacedDigit().foregroundStyle(.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

extension MapStyle {
    /// What a route is drawn on: streets and parks, held back, and nothing to visit.
    static var plain: MapStyle { .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll) }
}
