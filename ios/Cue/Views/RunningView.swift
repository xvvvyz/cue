import SwiftUI

/// All the running: this week, the weeks before, records, and every run.
struct RunningView: View {
    @Environment(Store.self) private var store
    @State private var running = Files.read(Running.self, "running.json")
    @State private var isAdding = false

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
                    ForEach(r.runs) { run in NavigationLink(value: run) { row(run) } }
                } header: { Heading("Runs").inList() }
            } else if running == nil {
                Section { Waiting("Getting your runs") }
            } else {
                Section {
                    Text("No runs yet").font(.headline).padding(.vertical, 6)
                    Button("Log a treadmill run", systemImage: "camera") { isAdding = true }.foregroundStyle(.tint)
                }
            }
        }
        .navigationTitle("Running")
        .navigationDestination(for: RunItem.self) { RunPage(run: $0) { await load() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAdding = true } label: { BarSymbol("plus") }.accessibilityLabel("Log a treadmill run")
            }
        }
        .over($isAdding) { TreadmillView() }
        .onChange(of: isAdding) { if !isAdding { Task { await load() } } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        await store.flush()
        guard let new: Running = await store.fetch("runs", quietly: running != nil) else { return }
        withAnimation(.smooth) { running = new }
        Files.write(new, "running.json")
    }

    private func week(_ r: Running) -> some View {
        let w = r.weeks.last!
        return VStack(alignment: .leading, spacing: 0) {
            Amount(Format.distance(w.meters, imperial: imperial, places: 1), r.togo > 0 ? "of \(Format.length(w.meters + r.togo, imperial: imperial, places: 1)) this week" : "\(unit) this week")
            WeekBars(weeks: r.weeks.map { Point(day: $0.day, value: $0.meters / Format.unitMeters(imperial)) })
                .frame(height: 120)
                .padding(.top, 16)
                .accessibilityHidden(true)
            HStack {
                Text(Moment.date(day: r.weeks[0].day, minute: 720)?.formatted(.dateTime.month(.abbreviated).day()) ?? "")
                Spacer()
                Text(summary(w))
            }
            .font(.subheadline).foregroundStyle(.quiet).padding(.top, 8)
        }
        .padding(.vertical, 8)
    }

    private func summary(_ w: Running.Week) -> String {
        ([Format.count(w.runs, "run"), Format.duration(w.seconds / 60)] + (w.climb >= 10 ? ["\(Format.climb(w.climb, imperial: imperial)) up"] : [])).joined(separator: " · ")
    }

    private func total(_ s: Running.Sum) -> String {
        "\(Int((s.meters / Format.unitMeters(imperial)).rounded()).formatted()) \(unit) · \(Format.count(s.runs, "run"))"
    }

    @ViewBuilder
    private func records(_ r: Running) -> some View {
        ForEach(r.records.named, id: \.name) { name, best in record(name, Format.timer(best.seconds), best.day, best.id, r) }
        if let far = r.longest { record("Longest", Format.length(far.meters, imperial: imperial), far.day, far.id, r) }
    }

    @ViewBuilder
    private func record(_ name: String, _ value: String, _ day: String, _ id: String, _ r: Running) -> some View {
        if let run = r.runs.first(where: { $0.id == id }) {
            NavigationLink(value: run) {
                // Level with the chevron the list puts beside it.
                RecordRow(name: name, value: value, day: day) { RoutePreview(run: id, width: 32) }
            }
        }
    }

    private func row(_ run: RunItem) -> some View {
        HStack {
            Named(run.name, "\(Format.day(run.day, today: store.now.day)) · \(Format.rate(run.pace, imperial: imperial))")
            Spacer()
            Text(Format.length(run.meters, imperial: imperial)).figure()
        }
    }
}

// MARK: - One run

/// A run from the list, with its route once that has arrived.
private struct RunPage: View {
    @State var run: RunItem
    let changed: () async -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isDeleting = false
    @State private var isLoaded = false

    var body: some View {
        ScrollView {
            RunReport(run: run).padding(.horizontal, 16).padding(.top, 8)
            // Last, once there is no more to come above it.
            if isLoaded {
                Button("Delete run", role: .destructive) { isDeleting = true }
                    .font(.headline).foregroundStyle(.red).buttonStyle(.plain).frame(minHeight: 44).padding(.vertical, 20)
            }
        }
        .containerBackground(.clear, for: .navigation)
        .navigationTitle(run.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let whole: RunItem? = run.points == nil ? await store.fetch("run?id=\(run.id)") : nil
            withAnimation(.smooth) { if let whole { run = whole }; isLoaded = true }
        }
        .confirmationDialog("Delete this run?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete run", role: .destructive) {
                store.perform(Action(op: "drop", task: run.task, key: run.id))
                Task { await changed(); dismiss() }
            }
        } message: { Text("If it was in your plan, it’s on your list again.") }
    }
}
