import SwiftUI

/// Everything about one task: how to make it, what to buy, what is on the bar.
struct TaskSheet: View {
    let id: String
    /// As it was, for one from too long ago to be with the others. That one is only to look at.
    var past: CueTask?
    /// Starts it, on a treadmill or not.
    let start: (CueTask, Bool) -> Void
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
        } else if let past {
            if case .shop(let d) = past.detail { ShopView(task: past, detail: d, isPast: true) } else { general(past, isOver: true) }
        }
    }

    private func general(_ task: CueTask, isOver: Bool = false) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                SheetTitle(task: task)
                switch task.detail {
                case .meal(let d):
                    let grams = [(d.macros.protein, "Protein"), (d.macros.carbs, "Carbs"), (d.macros.fat, "Fat")] as [(Double, LocalizedStringResource)]
                    Figures([("\(Int(d.macros.kcal.rounded()))", "Calories")] + grams.map { ("\(Int($0.rounded()))\u{A0}g", $1) }).padding(16).card()
                    parts(d.out == true ? "What to order" : "Ingredients", items: d.items, steps: d.steps)
                case .prep(let d):
                    parts(items: d.items, steps: d.steps)
                    if !d.storage.isEmpty { SheetSection("Storing it") { Prose(d.storage).padding(.vertical, 14) } }
                case .lift(let d): LiftPlan(task: task, detail: d)
                case .run(let d) where task.status == .done: TaskRun(task: task, detail: d)
                case .run(let d):
                    RunPlan(task: task, detail: d)
                    if task.status == .todo, task.day <= store.now.day, !isOver { Button("Already ran on a treadmill?") { isOnTreadmill = true }.quietAction() }
                case .stretch(let d): StretchPlan(task: task, detail: d)
                case .simple(let steps):
                    parts(items: [], steps: steps)
                default: EmptyView()
                }
            }
            .sheetMargins(bottom: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .runsOut()
        .safeAreaBar(edge: .bottom) { if !isOver { footer(task) } }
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
                        Button(store.action(task)) { start(task, false) }.buttonStyle(.primary)
                        if case .run = task.detail { Button("Start on a treadmill") { start(task, true) }.buttonStyle(.primary(isSolid: false)) }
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
        case .run where task.status != .done: task.remarks(races: store.snapshot?.races)
        default: task.note
        }
    }

    private var isNow: Bool { store.focus.map { $0.isDue && $0.task.id == task.id } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isNow {
                Text((task.day == store.now.day ? "" : Format.day(task.day, today: store.now.day) + ", ") + Format.clock(task.minute))
                    .overTitle()
            }
            Prose(task.title).display().accessibilityLabel(Text(verbatim: "\(String(localized: task.label)), \(task.title)"))
            if !line.isEmpty { Prose(line).underTitle() }
        }
    }
}
