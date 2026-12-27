import SwiftUI

/// The sets of an exercise, each with its own numbers to type. Swiping one away removes it.
struct SetList: View {
    struct Row: Identifiable {
        let id = UUID()
        var weight: String
        var reps: String
        /// When it was done, for one that was.
        var at: Double?

        init(_ set: LiftSet, at: Double? = nil) { (weight, reps, self.at) = (Format.number(set.weight), "\(set.reps)", at) }
        /// One more like it.
        init(after last: Row?) { (weight, reps) = (last?.weight ?? "", last?.reps ?? "") }

        var typed: LiftSet { LiftSet(weight: Format.typed(weight), reps: Format.count(typed: reps)) }
    }

    @Binding var rows: [Row]
    /// Of the weight, or nil without any.
    let unit: String?
    let isTimed: Bool
    /// How many there must be.
    var least = 0
    /// What goes on to the sets after it that had the same, so nothing is typed five times.
    var spreads: [WritableKeyPath<Row, String>] = [\.weight, \.reps]
    /// The number being typed, and the sets that follow it. They are found before the first digit: half a number may match others.
    @State private var typing: (set: UUID, field: WritableKeyPath<Row, String>, followers: Set<UUID>)?

    var body: some View {
        ForEach(rows) { row in
            LabeledContent("Set \((rows.firstIndex { $0.id == row.id } ?? 0) + 1)") {
                HStack(spacing: 16) {
                    if let unit { UnitField(text: text(row, \.weight), unit: unit, width: 56) }
                    UnitField(text: text(row, \.reps), unit: isTimed ? "s" : String(localized: "reps"), width: 56)
                }
            }
            .deleteDisabled(rows.count <= least)
        }
        .onDelete { rows.remove(atOffsets: $0) }
        Button("Add a set", systemImage: "plus") { withAnimation(.smooth) { rows.append(Row(after: rows.last)) } }
            .foregroundStyle(.tint)
    }

    private func text(_ row: Row, _ field: WritableKeyPath<Row, String>) -> Binding<String> {
        Binding(get: { row[keyPath: field] }, set: { type($0, row.id, field) })
    }

    private func type(_ new: String, _ id: UUID, _ field: WritableKeyPath<Row, String>) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i][keyPath: field] != new else { return }
        if typing?.set != id || typing?.field != field {
            let old = rows[i][keyPath: field]
            typing = (id, field, spreads.contains(field) ? Set(rows[(i + 1)...].prefix { $0[keyPath: field] == old }.map(\.id)) : [])
        }
        for j in rows.indices where j == i || typing!.followers.contains(rows[j].id) { rows[j][keyPath: field] = new }
    }
}
