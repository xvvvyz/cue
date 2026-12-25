import SwiftUI

/// Everything about one task: how to make it, what to buy, what is on the bar.
struct TaskSheet: View {
    let id: String
    let start: (CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isOnTreadmill = false

    var body: some View {
        if let task = store.tasks.first(where: { $0.id == id }) {
            Group {
                switch task.detail {
                case .shop(let d): ShopView(task: task, detail: d)
                case .weigh(let last): WeighView(task: task, last: last)
                default: general(task)
                }
            }
            .over($isOnTreadmill) { TreadmillView(task: task) { dismiss() } }
        }
    }

    private func general(_ task: CueTask) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                SheetTitle(task: task)
                switch task.detail {
                case .meal(let d):
                    MacroLine(macros: d.macros)
                    parts(d.out == true ? "What to order" : "Ingredients", items: d.items, steps: d.steps)
                case .prep(let d):
                    parts(items: d.items, steps: d.steps)
                    if !d.storage.isEmpty { SheetSection("Storing it") { Prose(d.storage).padding(.vertical, 14) } }
                case .lift(let d):
                    let rack = store.snapshot?.program?.rack ?? Rack(bar: 0, unit: d.unit)
                    SheetSection("Exercises") {
                        ForEach(Array(d.exercises.enumerated()), id: \.offset) { i, e in
                            if i > 0 { Divider() }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(e.name).font(.headline)
                                    Spacer()
                                    Text(d.amount(e, rack)).foregroundStyle(.quiet).monospacedDigit()
                                }
                                if !e.warmups.isEmpty {
                                    Prose("Warm up with \(e.warmups.map { "\(Format.number($0.weight))×\($0.reps)" }.joined(separator: ", "))").font(.subheadline).foregroundStyle(.quiet)
                                }
                                if let loads = e.loads(at: e.weight, rack), let work = e.work {
                                    Prose("Sets of \(zip(loads, work).map { "\(Format.number($0))×\($1.reps)\($1.plus == true ? "+" : "")" }.joined(separator: ", "))").font(.subheadline).foregroundStyle(.quiet)
                                }
                                if !e.note.isEmpty { Prose(e.note).font(.subheadline).foregroundStyle(.quiet) }
                            }
                            .padding(.vertical, 13)
                        }
                    }
                case .run(let d) where task.status == .done: TaskRun(task: task, detail: d)
                case .run(let d):
                    // One that is all the same is told by the line under its name.
                    if d.steps.count > 1 { SheetSection("The run") { ItemList(items: d.lines(imperial: store.isImperial), isRuled: true).padding(.vertical, 2) } }
                    if let cue = d.steps.first?.cue, d.steps.count == 1 { Prose(cue).padding(.horizontal, 8) }
                case .stretch(let d):
                    SheetSection("Holds") {
                        ItemList(items: d.holds.map { Item(name: $0.name, amount: $0.sides ? String(localized: "\($0.seconds) s each side") : "\($0.seconds) s") }, isRuled: true).padding(.vertical, 2)
                    }
                case .simple(let steps):
                    parts(items: [], steps: steps)
                default: EmptyView()
                }
            }
            .sheetMargins(bottom: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .runsOut()
        .safeAreaBar(edge: .bottom) { footer(task) }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func parts(_ title: LocalizedStringResource = "Ingredients", items: [Item], steps: [String]) -> some View {
        if !items.isEmpty { SheetSection(title) { ItemList(items: items, isRuled: true).padding(.vertical, 2) } }
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !items.isEmpty { Heading("Steps") }
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstLine, spacing: 14) {
                            if steps.count > 1 { StepNumber(i + 1) }
                            Prose(step).isFirstLine()
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
    }

    @ViewBuilder
    private func footer(_ task: CueTask) -> some View {
        Group {
            if task.status != .todo {
                Button(task.undoing) { store.undo(task); dismiss() }.buttonStyle(.primary(isSolid: false))
            } else {
                switch task.detail {
                case .lift, .run, .stretch:
                    VStack(spacing: 12) {
                        Button(store.action(task)) { start(task) }.buttonStyle(.primary)
                        if case .run = task.detail { Button("I ran on a treadmill") { isOnTreadmill = true }.buttonStyle(.primary(isSolid: false)) }
                    }
                default:
                    Button(task.kind == "prep" ? "Done" : task.action) {
                        withAnimation(.smooth(duration: 0.5)) { store.done(task) }
                        dismiss()
                    }
                    .buttonStyle(.primary)
                    .sensoryFeedback(.success, trigger: task.status)
                }
            }
        }
        .atFoot()
    }
}

struct SheetTitle: View {
    let task: CueTask
    @Environment(Store.self) private var store

    /// What the sheet does not go on to say itself.
    private var line: String {
        switch task.detail {
        case .meal: ""
        case .shop: task.note.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        default: task.note
        }
    }

    private var isNow: Bool { store.focus.map { $0.isDue && $0.task.id == task.id } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isNow {
                Text((task.day == store.now.day ? "" : Format.day(task.day, today: store.now.day) + ", ") + Format.clock(task.minute))
                    .font(.subheadline.weight(.semibold)).padding(.bottom, 6)
            }
            Prose(task.title).display().accessibilityLabel(Text(verbatim: "\(String(localized: task.label)), \(task.title)"))
            if !line.isEmpty { Prose(line).underTitle() }
        }
        .padding(.horizontal, 8)
    }
}

struct MacroLine: View {
    let macros: Macros

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            part(macros.kcal, "Calories")
            part(macros.protein, "Protein", "g")
            part(macros.carbs, "Carbs", "g")
            part(macros.fat, "Fat", "g")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 16)
        .card()
    }

    private func part(_ value: Double, _ name: LocalizedStringResource, _ unit: String = "") -> some View {
        VStack(spacing: 2) {
            Text(verbatim: "\(Int(value.rounded()))\(unit.isEmpty ? "" : "\u{A0}\(unit)")").figure()
            Text(name).font(.subheadline).foregroundStyle(.quiet)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
