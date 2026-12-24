import SwiftUI

/// The plates there are, or as many as it takes.
struct PlatesView: View {
    let unit: String
    @State private var isAll: Bool
    @State private var pairs: [Double: Int]
    @Environment(Store.self) private var store

    init(program: Program) {
        unit = program.unit
        let own = program.gear?.plates
        _isAll = State(initialValue: own == nil)
        let usual: [Double] = program.unit == "kg" ? [20, 10, 5, 2.5] : [45, 25, 10, 5, 2.5]
        _pairs = State(initialValue: Dictionary((own ?? usual.map { Gear.Plates(weight: $0, pairs: 4) }).map { ($0.weight, $0.pairs) }, uniquingKeysWith: +))
    }

    private var sizes: [Double] {
        Array(Set(unit == "kg" ? [25, 20, 15, 10, 5, 2.5, 1.25] : [45, 35, 25, 10, 5, 2.5, 1.25]).union(pairs.keys)).sorted(by: >)
    }
    private var own: [Gear.Plates]? {
        isAll ? nil : sizes.compactMap { size in pairs[size].flatMap { $0 > 0 ? Gear.Plates(weight: size, pairs: $0) : nil } }
    }

    var body: some View {
        CardList {
            Section { Toggle(isOn: $isAll.animation(.smooth)) { Named("As many as it takes", unit == "kg" ? LocalizedStringResource("Of 20, 10, 5 and 2.5 kg, as in a gym") : LocalizedStringResource("Of every size, as in a gym")) } }
            if !isAll {
                Section {
                    ForEach(sizes, id: \.self) { size in
                        // One goes on each side, so they come in twos.
                        Stepper(value: Binding(get: { pairs[size] ?? 0 }, set: { pairs[size] = $0 }), in: 0...10) {
                            LabeledContent("\(Format.number(size)) \(unit)") { Text((pairs[size] ?? 0) == 0 ? "None" : "\(pairs[size]! * 2)").monospacedDigit().padding(.trailing, 8) }
                        }
                    }
                } header: { Heading("What you have").inList() }
            }
        }
        .navigationTitle("Plates")
        .saves(Gear(plates: own, dumbbells: store.snapshot?.program?.gear?.dumbbells))
    }
}

/// The dumbbells there are, or every size.
struct DumbbellsView: View {
    let unit: String
    @State private var isAll: Bool
    @State private var have: Set<Double>
    @Environment(Store.self) private var store

    init(program: Program) {
        unit = program.unit
        let own = program.gear?.dumbbells
        _isAll = State(initialValue: own == nil)
        _have = State(initialValue: Set(own ?? []))
    }

    private var sizes: [Double] {
        let usual: [Double] = unit == "kg" ? [1, 2, 2.5, 3, 4, 5, 6, 7, 7.5, 8, 9, 10, 12, 12.5, 14, 15, 16, 17.5, 18, 20, 22, 22.5, 24, 25, 26, 27.5, 28, 30, 32, 34, 36, 38, 40]
            : [2.5, 3, 5, 7.5, 8, 10, 12, 12.5, 15, 17.5] + stride(from: 20, through: 100, by: 5)
        return Array(Set(usual).union(have)).sorted()
    }

    var body: some View {
        CardList {
            Section { Toggle(isOn: $isAll.animation(.smooth)) { Named("Every size", "As in a gym") } }
            if !isAll {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) { ForEach(sizes, id: \.self) { size($0) } }.padding(.vertical, 8)
                } header: { Heading("Tap the ones you have, in \(unit)").inList() }
            }
        }
        .navigationTitle("Dumbbells")
        .sensoryFeedback(.selection, trigger: have)
        // Nothing tapped yet is not the same as having none.
        .saves(Gear(plates: store.snapshot?.program?.gear?.plates, dumbbells: isAll || have.isEmpty ? nil : have.sorted()))
    }

    private func size(_ size: Double) -> some View {
        let isOn = have.contains(size)
        return Button { have.formSymmetricDifference([size]) } label: {
            Text(Format.number(size)).monospacedDigit().fontWeight(isOn ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private extension View {
    /// Sends what there is a moment after the last change, or when the page is left.
    func saves(_ gear: Gear) -> some View { modifier(Saving(gear: gear)) }
}

private struct Saving: ViewModifier {
    let gear: Gear
    @State private var saved: Gear?
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content
            .onAppear { if saved == nil { saved = gear } }
            .task(id: gear) { if (try? await Task.sleep(for: .seconds(0.8))) != nil { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        guard let old = saved, old != gear else { return }
        saved = gear
        Task { if await !store.ask("program", ["gear": gear]) { saved = old } }
    }
}
