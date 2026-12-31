import SwiftUI

/// Everything about one task: how to make it, what to buy, what is on the bar.
struct TaskSheet: View {
    let id: String
    /// As it was, for one from too long ago to be with the others. That one is only to look at.
    var past: CueTask?
    let start: (CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var topic: Topic?
    /// Where they are about to run, if not where the plan has it.
    @State private var onTreadmill: Bool?
    @AppStorage(Item.byWeightKey) private var byWeight = true

    var body: some View {
        page
            .answers()
            .asks($topic)
            // What they said can have put something else in its place.
            .onChange(of: store.tasks.contains { $0.id == id }) { _, isThere in if !isThere, past == nil { dismiss() } }
    }

    @ViewBuilder
    private var page: some View {
        if let task = store.tasks.first(where: { $0.id == id }) {
            switch task.detail {
            case .shop(let d): ShopView(task: task, detail: d)
            case .weigh(let last): WeighView(task: task, last: last)
            default: general(placed(task))
            }
        } else if let past {
            if case .shop(let d) = past.detail { ShopView(task: past, detail: d, isPast: true) } else { general(past, isOver: true) }
        }
    }

    /// A run with where they chose to do it, which is how it is started too.
    private func placed(_ task: CueTask) -> CueTask {
        guard case .run(var d) = task.detail, let onTreadmill else { return task }
        var task = task
        d.treadmill = onTreadmill
        task.detail = .run(d)
        return task
    }

    private func general(_ task: CueTask, isOver: Bool = false) -> some View {
        SheetPage {
            SheetTitle(task: task)
            switch task.detail {
            case .meal(let d):
                Figures(task.figures(imperial: store.isImperial)).padding(16).card()
                parts(d.out == true ? "What to order" : "Ingredients", items: d.items, steps: d.steps)
            case .prep(let d):
                parts(items: d.items, steps: d.steps)
                if !d.storage.isEmpty { SheetSection("Storing it") { Prose(d.storage).padding(.vertical, 14) } }
            case .run(let d) where task.status == .done: TaskRun(task: task, detail: d)
            case .lift, .run, .stretch:
                SessionParts(task: task).padding(.horizontal, 16).padding(.vertical, 11).card()
                if case .run(let d) = task.detail, task.status == .todo, !isOver {
                    Switcher(options: [(false, "Outside"), (true, "Treadmill")], value: Binding { d.treadmill == true } set: { onTreadmill = $0 })
                }
            case .simple(let steps):
                parts(items: [], steps: steps)
            default: EmptyView()
            }
        } footer: {
            if !isOver { footer(task) }
        }
    }

    @ViewBuilder
    private func parts(_ title: LocalizedStringResource = "Ingredients", items: [Item], steps: [String]) -> some View {
        if !items.isEmpty {
            SheetSection(title, turn: items.contains(where: \.hasBoth) ? (byWeight ? "Show cups" : "Show grams", { withAnimation(.smooth) { byWeight.toggle() } }) : nil) {
                ItemList(items: items.map { $0.shown(byWeight: byWeight) }, isRuled: true).padding(.vertical, 2)
            }
        }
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

    /// The buttons it has on the page of the day.
    private func footer(_ task: CueTask) -> some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                main(task)
                TellButton { topic = .about(task) }
            }
        }
        .atFoot()
    }

    private func main(_ task: CueTask) -> some View {
        Group {
            if task.status != .todo {
                Button(task.undoing) { withAnimation(.smooth) { store.undo(task) }; dismiss() }.buttonStyle(.primary(isSolid: false))
            } else if task.isSession {
                Button(store.action(task)) { start(task) }.buttonStyle(.primary)
            } else {
                Button(task.kind == "prep" ? "Done" : task.action) {
                    withAnimation(.smooth) { store.done(task) }
                    dismiss()
                }
                .buttonStyle(.primary)
                .sensoryFeedback(.success, trigger: task.status)
            }
        }
    }
}

/// Its name, large, under what kind of thing it is and when.
struct TaskTitle: View {
    let task: CueTask
    /// Nothing when it is now.
    let when: String?
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) { Image(systemName: task.symbol).accessibilityHidden(true); Text(task.label) }.fontWeight(.semibold).foregroundStyle(store.accent)
                Spacer()
                if let when {
                    if task.status == .done { Image(systemName: "checkmark.circle.fill").foregroundStyle(store.accent).accessibilityLabel("Done") }
                    Text(when).monospacedDigit().foregroundStyle(.quiet).lineLimit(1).minimumScaleFactor(0.7).rolls(when)
                }
            }
            .font(.footnote)
            Prose(task.title).display()
        }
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
        case .run where task.status != .done: task.aside
        default: task.note
        }
    }

    /// Nothing while it is what there is to do now.
    private var when: String? {
        if let focus = store.focus, focus.isDue, focus.task.id == task.id { return nil }
        let time = Format.clock(task.minute)
        return task.day == store.now.day ? time : "\(Format.day(task.day, today: store.now.day)), \(time)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TaskTitle(task: task, when: when)
            if !line.isEmpty { Prose(line).foregroundStyle(.quiet).underTitle() }
        }
    }
}
