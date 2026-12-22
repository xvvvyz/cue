import SwiftUI

/// The lifting program: the weights as they are now, and when they get easier.
struct ProgramView: View {
    @Environment(Store.self) private var store
    @State private var topic: Topic?
    @State private var attached = Attachments()

    var body: some View {
        CardList(isHeaded: store.snapshot?.deload == nil) {
            if let p = store.snapshot?.program {
                if let deload = store.snapshot?.deload {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(isOn(deload) ? "Deload week" : "Next deload").font(.headline)
                            Prose(isOn(deload) ? "Lighter until \(Format.day(deload.to, today: store.now.day)), then back to where you were." : "From \(Format.day(deload.from, today: store.now.day)): 70% of the weight and fewer sets, for a week.")
                                .font(.subheadline).foregroundStyle(.quiet)
                        }
                        .padding(.vertical, 4)
                    }
                }
                ForEach(Array(p.workouts.enumerated()), id: \.offset) { i, w in
                    Section {
                        ForEach(Array(w.exercises.enumerated()), id: \.offset) { _, e in row(e, p) }
                    } header: { Heading(i == p.next ? "\(w.name), next" : w.name).inList() }
                }
                Section {
                    LabeledContent("Bar", value: "\(Format.number(p.bar)) \(p.unit)")
                    LabeledContent("Plates", value: p.gear?.plates.map(plates) ?? "All")
                    LabeledContent("Dumbbells", value: p.gear?.dumbbells.map(sizes) ?? "All")
                    Button("Tell Cue what you have", systemImage: "mic") { topic = .gear }.foregroundStyle(.tint)
                } header: { Heading("Equipment").inList() }
                Section {
                    Picker("Deload", selection: Binding(get: { p.deloadEvery ?? 6 }, set: { n in Task { await store.ask("program", ["deloadEvery": n]) } })) {
                        Text("Only when I ask").tag(0)
                        ForEach(Array(Set([4, 5, 6, 8, 10, 12]).union([p.deloadEvery ?? 6]).subtracting([0])).sorted(), id: \.self) { Text("Every \($0) weeks").tag($0) }
                    }
                    let isOn = store.snapshot?.deload.map(isOn) == true
                    Button(isOn ? "End the deload" : "Deload this week") { Task { await store.ask("program", ["deload": !isOn]) } }.foregroundStyle(.tint)
                } header: { Heading("Recovery").inList() }
            }
            Section {
                if store.snapshot?.program != nil { Button("Change something", systemImage: "mic") { topic = .program }.foregroundStyle(.tint) }
                AttachButton(attached: $attached, title: store.snapshot?.program == nil ? "Import a program" : "Import another program", isRow: true).foregroundStyle(.tint)
            }
        }
        .navigationTitle(store.snapshot?.program?.name ?? "Program")
        .asks($topic)
        .onChange(of: attached) {
            guard !attached.isEmpty else { return }
            let new = attached
            attached = Attachments()
            Task { try? await Task.sleep(for: .seconds(0.6)); topic = .importing(new) }
        }
    }

    /// "2×45, 4×10"
    private func plates(_ all: [Gear.Plates]) -> String {
        all.isEmpty ? "None" : all.map { "\($0.pairs * 2)×\(Format.number($0.weight))" }.joined(separator: ", ")
    }
    /// "10 to 50" when there are many.
    private func sizes(_ all: [Double]) -> String {
        all.count > 4 ? "\(Format.number(all.first!)) to \(Format.number(all.last!))" : all.map(Format.number).joined(separator: ", ")
    }
    private func isOn(_ week: Span) -> Bool { week.from <= store.now.day && store.now.day <= week.to }

    private func row(_ e: Exercise, _ p: Program) -> some View {
        let lift = p.rack.working(p.lifts[e.name]?.weight ?? 0, adding: p.lifts[e.name]?.increment ?? 0, e.equipment)
        return HStack(alignment: .firstTextBaseline) {
            Named(e.name, e.scheme + (lift.more > 0 && e.raises != false ? " · +\(Format.number(lift.more)) \(p.unit)" : ""))
            Spacer()
            Text(lift.weight > 0 ? "\(Format.number(lift.weight)) \(p.unit)" : "").monospacedDigit().foregroundStyle(.quiet)
        }
    }
}
