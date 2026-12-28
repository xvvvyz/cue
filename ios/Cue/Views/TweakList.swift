import SwiftUI

/// What a workout, a run or a stretch is made of. Until it is started, tapping an exercise or a hold changes it for the day.
struct SessionParts: View {
    let task: CueTask
    /// Only to look at, on a card that opens.
    var isGlance = false
    @Environment(Store.self) private var store

    var body: some View {
        switch task.detail {
        case .lift(let d):
            let rack = store.snapshot?.program?.rack ?? .standard(d.unit)
            TweakList(task: task, isGlance: isGlance, isChanged: d.isTweaked, parts: d.exercises, name: \.name) { e in
                ItemRow(item: Item(name: e.name, amount: d.amount(e)), line: e.note)
            } form: { e, save in
                SetsForm(entry: e, unit: d.unit, rack: rack, isLast: d.exercises.count == 1, save: save)
            }
        case .stretch(let d):
            TweakList(task: task, isGlance: isGlance, isChanged: d.isTweaked, parts: d.holds, name: \.name) { hold in
                ItemRow(item: Item(name: hold.name, amount: hold.sides ? String(localized: "\(hold.seconds)s each side") : "\(hold.seconds)s"))
            } form: { hold, save in
                HoldForm(hold: hold, isLast: d.holds.count == 1, save: save)
            }
        default: ItemList(items: task.glance(imperial: store.isImperial))
        }
    }
}

private struct TweakList<Part, Row: View, Form: View>: View {
    let task: CueTask
    let isGlance: Bool
    let isChanged: Bool
    let parts: [Part]
    let name: KeyPath<Part, String>
    @ViewBuilder let row: (Part) -> Row
    @ViewBuilder let form: (Part, @escaping (Tweak) -> Void) -> Form
    @Environment(Store.self) private var store
    @State private var editing: Editing?

    private struct Editing: Identifiable { var id: String; var part: Part }

    /// Once it is started, it is changed where it is done.
    private var isOpen: Bool { !isGlance && task.status == .todo && task.day >= store.now.day && store.underWay != task.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(parts.indices, id: \.self) { i in
                if isOpen {
                    Button { editing = Editing(id: parts[i][keyPath: name], part: parts[i]) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { row(parts[i]); Chevron() }.padding(.vertical, 8).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Changes it for this time")
                } else {
                    row(parts[i]).padding(.vertical, 5)
                }
            }
            if isOpen, isChanged {
                Button { tweak(nil, nil) } label: { Text("Undo changes").font(.subheadline.weight(.medium)).foregroundStyle(.tint).padding(.vertical, 8).contentShape(.rect) }
                    .buttonStyle(.plain)
            }
        }
        .over($editing) { which in form(which.part) { tweak(which.id, $0) } }
    }

    private func tweak(_ name: String?, _ to: Tweak?) {
        withAnimation(.smooth) { store.perform(Action(op: "tweak", task: task.id, key: name, tweak: to)) }
    }
}

/// The sets of one exercise.
private struct SetsForm: View {
    let entry: LiftDetail.Entry
    let unit: String
    let rack: Rack
    let isLast: Bool
    let save: (Tweak) -> Void
    @State private var sets: [SetList.Row]

    init(entry: LiftDetail.Entry, unit: String, rack: Rack, isLast: Bool, save: @escaping (Tweak) -> Void) {
        (self.entry, self.unit, self.rack, self.isLast, self.save) = (entry, unit, rack, isLast, save)
        _sets = State(initialValue: entry.each(rack).map { .init($0) })
    }

    var body: some View {
        TweakForm(name: entry.name, isLast: isLast, tweak: entry.change(to: sets.map(\.typed), rack: rack), save: save) {
            SetList(rows: $sets, unit: entry.hasWeight ? unit : nil, isTimed: entry.timed, least: 1)
        }
    }
}

/// How long one hold is.
private struct HoldForm: View {
    let hold: StretchDetail.Hold
    let isLast: Bool
    let save: (Tweak) -> Void
    @State private var time: String

    init(hold: StretchDetail.Hold, isLast: Bool, save: @escaping (Tweak) -> Void) {
        (self.hold, self.isLast, self.save) = (hold, isLast, save)
        _time = State(initialValue: "\(hold.seconds)")
    }

    var body: some View {
        TweakForm(name: hold.name, isLast: isLast, tweak: hold.change(to: Format.count(typed: time)), save: save) {
            NumberField(hold.sides ? "Time on each side" : "Time", $time, "s")
        }
    }
}

private struct TweakForm<Fields: View>: View {
    let name: String
    /// Without it nothing would be left.
    let isLast: Bool
    /// What was typed, once it is a change.
    let tweak: Tweak?
    let save: (Tweak) -> Void
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetForm(title: name, canSave: tweak != nil, save: { if let tweak { finish(tweak) } }) {
            Section { fields } footer: { Footnote("Only for this time. Your plan stays as it is.") }
            if !isLast { Section { Button("Leave it out this time", role: .destructive) { finish(Tweak(gone: true)) }.foregroundStyle(.red) } }
        }
        .presentationDetents([.medium, .large])
    }

    private func finish(_ tweak: Tweak) {
        save(tweak)
        dismiss()
    }
}
