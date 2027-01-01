import SwiftUI

/// All the running: this week, the weeks before, records, and every run.
struct RunningView: View {
    @Environment(Store.self) private var store
    @State private var running: Running?
    /// The week a finger is on.
    @State private var picked: String?

    private var imperial: Bool { store.isImperial }
    private var unit: String { Format.unit(imperial) }

    var body: some View {
        CardList {
            if let r = running, !r.runs.isEmpty {
                Section { week(r) }
                if !r.records.isEmpty || r.longest != nil {
                    Section { records(r) } header: { Heading("Records").inList() }
                }
                Section {
                    LabeledContent("This year", value: total(r.year))
                    LabeledContent("All time", value: total(r.total))
                } header: { Heading("Totals").inList() }
                Section {
                    ForEach(r.runs) { run in NavigationLink { RunPage(run: run, changed: load) } label: { row(run) } }
                } header: { Heading("Runs").inList() }
            } else if running == nil {
                Section { Waiting("Getting your runs") }
            } else {
                Section { Text("No runs yet").font(.strong).padding(.vertical, 6) }
            }
        }
        .navigationTitle("Running")
        .keeps($running, .runs)
    }

    private func load() async { await store.renew($running, .runs) }

    private func week(_ r: Running) -> some View {
        let w = r.weeks.first { $0.day == picked } ?? r.weeks.last!, isNow = w.day == r.weeks.last?.day
        return VStack(alignment: .leading, spacing: 0) {
            Amount(Format.distance(w.meters, imperial: imperial, places: 1), !isNow ? "\(unit), week of \(Format.date(w.day))" : r.togo > 0 ? "of \(Format.length(w.meters + r.togo, imperial: imperial, places: 1)) this week" : "\(unit) this week")
            WeekBars(weeks: r.weeks.map { Point(day: $0.day, value: $0.meters / Format.unitMeters(imperial)) }, picked: $picked, note: summary(w))
        }
        .padding(.vertical, 8)
    }

    private func summary(_ w: Running.Week) -> String {
        ([Format.count(w.runs, "1 run", "\(w.runs) runs"), Format.duration(w.seconds / 60)] + (w.climb >= 10 ? [String(localized: "\(Format.climb(w.climb, imperial: imperial)) up")] : [])).joined(separator: " · ")
    }

    private func total(_ s: Running.Sum) -> String {
        "\(Format.amount(Int((s.meters / Format.unitMeters(imperial)).rounded()).formatted(), unit)) · \(Format.count(s.runs, "1 run", "\(s.runs) runs"))"
    }

    @ViewBuilder
    private func records(_ r: Running) -> some View {
        ForEach(r.records.named, id: \.name) { name, best in record(name, Format.timer(best.seconds), best.day, best.id, r) }
        if let far = r.longest { record(String(localized: "Longest"), Format.length(far.meters, imperial: imperial), far.day, far.id, r) }
    }

    @ViewBuilder
    private func record(_ name: String, _ value: String, _ day: String, _ id: String, _ r: Running) -> some View {
        if let run = r.runs.first(where: { $0.id == id }) {
            NavigationLink { RunPage(run: run, changed: load) } label: {
                // Level with the chevron the list puts beside it.
                RecordRow(name: name, value: value, day: day) { RoutePreview(run: id, width: 32) }
            }
        }
    }

    private func row(_ run: RunItem) -> some View {
        HStack {
            Named(run.name, "\(Format.day(run.day, today: store.now.day)) · \(Format.rate(run.pace, imperial: imperial))")
            Spacer()
            Text(measured: Format.length(run.meters, imperial: imperial)).figure()
        }
    }
}

// MARK: - One run

/// A run from the list, with its route once that has arrived.
struct RunPage: View {
    @State var run: RunItem
    let changed: () async -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isDeleting = false
    @State private var isLoaded = false

    var body: some View {
        ScrollView {
            RunReport(run: run).padding(.horizontal, .margin).padding(.top, 8)
            // Last, once there is no more to come above it.
            if isLoaded {
                Button(role: .destructive) { isDeleting = true } label: {
                    Text("Delete run").font(.strong).foregroundStyle(.red).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 20)
            }
        }
        .containerBackground(.clear, for: .navigation)
        .navigationTitle(run.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let whole: RunItem? = run.points == nil ? await store.fetch("run?id=\(run.id)") : nil
            withAnimation(.smooth) { if let whole { run = whole }; isLoaded = true }
        }
        .asking("Delete this run?", "If it was in your plan, it’s on your list again.", isPresented: $isDeleting, Choice("Delete run", .destructive) {
            store.perform(Action(op: "drop", task: run.task, key: run.id))
            dismiss()
            Task { await changed() }
        }, .cancel)
    }
}
