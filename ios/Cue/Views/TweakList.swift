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
            if isGlance { rule }
            TweakList(task: task, isGlance: isGlance, isChanged: d.isTweaked, parts: d.exercises, name: \.name) { e in
                ItemRow(item: Item(name: e.name, amount: d.amount(e)), line: e.note)
            } form: { e, save in
                SetsForm(entry: e, unit: d.unit, rack: rack, isLast: d.exercises.count == 1, save: save)
            }
        case .stretch(let d):
            if isGlance { rule }
            TweakList(task: task, isGlance: isGlance, isChanged: d.isTweaked, parts: d.holds, name: \.name) { hold in
                ItemRow(item: Item(name: hold.name, amount: (hold.sides ? String(localized: "each side") + "  " : "") + "\(hold.seconds)s"))
            } form: { hold, save in
                HoldForm(hold: hold, isLast: d.holds.count == 1, save: save)
            }
        case .run(let d):
            let imperial = store.isImperial, figures = task.figures(imperial: imperial), isWhole = d.parts.count == 1 && !figures.isEmpty
            VStack(alignment: .leading, spacing: 0) {
                if isGlance, !figures.isEmpty { rule }
                if !isWhole, !figures.isEmpty { Figures(figures).padding(.top, 5).padding(.bottom, isGlance ? 0 : 5) }
                if !isWhole, isGlance || !figures.isEmpty { rule }
                // A race is as long as it is.
                TweakList(task: task, isGlance: isGlance || d.run == "race", isChanged: d.isTweaked, parts: d.parts, name: \.kind) { part in
                    // All in one go, its numbers are those of the whole.
                    if isWhole { Figures(figures) } else { ItemRow(item: Item(name: part.name, amount: d.amount(part, imperial: imperial))) }
                } form: { part, save in
                    PartForm(part: part, isOnBelt: d.isOnBelt, imperial: imperial, save: save)
                }
                if !d.cue.isEmpty { Prose(d.cue).foregroundStyle(.quiet).padding(.top, 10).padding(.bottom, 5) }
            }
        default: EmptyView()
        }
    }

    /// Between what it comes to and what it is made of.
    private var rule: some View { Divider().padding(.top, isGlance ? 16 : 8).padding(.bottom, 6) }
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
                Button { tweak(nil, nil) } label: { Text("Undo changes").font(.strong).foregroundStyle(.tint).padding(.vertical, 8).contentShape(.rect) }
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

/// How long one part of a run is, and what to set a treadmill to for it.
private struct PartForm: View {
    let part: RunDetail.Part
    let isOnBelt: Bool
    let imperial: Bool
    let save: (Tweak) -> Void
    @State private var seconds: Double?
    @State private var distance: String
    @State private var speed: String
    @State private var incline: String
    /// As it says to begin with. What is left alone keeps what is behind it to the last digit.
    private let was: (distance: String, speed: String, incline: String)

    init(part: RunDetail.Part, isOnBelt: Bool, imperial: Bool, save: @escaping (Tweak) -> Void) {
        (self.part, self.isOnBelt, self.imperial, self.save) = (part, isOnBelt, imperial, save)
        let step = part.step
        was = (Format.number((step.meters ?? 0) / Format.unitMeters(imperial)), Format.belt(step.belt?.speed ?? 0, imperial: imperial), Format.number(step.belt?.incline ?? 0))
        _seconds = State(initialValue: step.seconds)
        _distance = State(initialValue: was.distance)
        _speed = State(initialValue: was.speed)
        _incline = State(initialValue: was.incline)
    }

    /// What later runs go on from. The rest of it follows from that.
    private var carried: LocalizedStringResource? {
        switch part.step.belt?.of {
        case "easy", "hard", "walk": "Distance and time change only this run. The speed you run carries over to the next."
        case "hill": "Distance and time change only this run. The incline you run carries over to the next."
        default: nil
        }
    }

    private var tweak: Tweak? {
        let unit = Format.unitMeters(imperial)
        return part.change(
            seconds: seconds ?? 0, meters: distance == was.distance ? nil : Format.typed(distance) * unit,
            speed: speed == was.speed ? nil : Format.typed(speed) * unit / 1000, incline: incline == was.incline ? nil : Format.typed(incline)
        )
    }

    var body: some View {
        TweakForm(name: part.name, isLast: true, tweak: tweak, note: isOnBelt ? carried : nil, save: save) {
            if part.step.seconds != nil {
                LabeledContent { ClockField(prompt: "0:00", seconds: $seconds) } label: { Text(part.count > 1 ? "Time for each" : "Time") }
            } else {
                NumberField("Distance", $distance, Format.unit(imperial))
            }
            if isOnBelt {
                NumberField("Speed", $speed, Format.beltUnit(imperial))
                NumberField("Incline", $incline, "%")
            }
        }
    }
}

private struct TweakForm<Fields: View>: View {
    let name: String
    /// Without it nothing would be left.
    let isLast: Bool
    /// What was typed, once it is a change.
    let tweak: Tweak?
    /// How far the change reaches, if not for this one alone.
    var note: LocalizedStringResource?
    let save: (Tweak) -> Void
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetForm(title: name, canSave: tweak != nil, save: { if let tweak { finish(tweak) } }) {
            Section { fields } footer: { Footnote(note ?? "Only for this time. Your plan stays as it is.") }
            if !isLast { Section { Button("Leave it out this time", role: .destructive) { finish(Tweak(gone: true)) }.foregroundStyle(.red) } }
        }
    }

    private func finish(_ tweak: Tweak) {
        save(tweak)
        dismiss()
    }
}
