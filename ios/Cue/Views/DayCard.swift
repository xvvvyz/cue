import SwiftUI

struct Day: Identifiable {
    var id: String
    var tasks: [CueTask]
}

extension [CueTask] {
    var byDay: [Day] { Dictionary(grouping: self, by: \.day).sorted { $0.key < $1.key }.map { Day(id: $0.key, tasks: $0.value) } }
}

/// A day and everything in it, to do early or late.
struct DayCard: View {
    let day: Day
    let open: (CueTask) -> Void
    /// Nil where it is too late to change anything.
    let act: ((String, CueTask) -> Void)?
    /// Not in a list, which would take the press for all of the card.
    var hasMenus = true
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.day(day.id, today: store.now.day)).font(.headline)
                Spacer()
                if day.id <= store.now.day {
                    let done = day.tasks.count { $0.status == .done }
                    Text("\(done) of \(day.tasks.count)")
                        .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(.quiet).contentTransition(.numericText())
                        .accessibilityLabel("\(done) of \(day.tasks.count) done")
                }
            }
            .padding(.horizontal, 8)
            VStack(spacing: 0) {
                ForEach(day.tasks) { task in
                    if task.id != day.tasks.first?.id { Divider().padding(.leading, 52).padding(.trailing, 16) }
                    TaskRow(task: task, open: { open(task) }, toggle: act.map { act in { if task.status == .todo { act("done", task) } else { store.undo(task) } } })
                        .contextMenu {
                            if let act, hasMenus {
                                if task.status == .todo {
                                    Button("Done", systemImage: "checkmark") { act("done", task) }
                                    Button("Skip", systemImage: "forward") { act("skip", task) }
                                } else {
                                    Button(task.undoing, systemImage: "arrow.uturn.backward") { store.undo(task) }
                                }
                            }
                        }
                }
            }
            .card()
        }
    }
}

private struct TaskRow: View {
    let task: CueTask
    let open: () -> Void
    let toggle: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstLine, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .firstLine, spacing: 14) {
                    Image(systemName: task.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(.quiet).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Prose(task.title)
                            .font(.body.weight(.medium))
                            .strikethrough(task.status == .skipped)
                            .foregroundStyle(task.status == .todo ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                            .multilineTextAlignment(.leading)
                            .isFirstLine()
                        Text(Format.clock(task.minute)).font(.subheadline).monospacedDigit().foregroundStyle(.quiet)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opacity(task.status == .todo ? 1 : 0.8)
                .padding(.vertical, 12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let toggle {
                Button(action: toggle) { tick }
                    .buttonStyle(.plain)
                    .accessibilityLabel(task.status == .todo ? "Mark \(task.title) done" : task.status == .skipped ? "Undo skip" : "Mark \(task.title) not done")
            } else {
                tick
            }
        }
        .padding(.leading, 14)
    }

    private var tick: some View {
        Tick(isOn: task.status != .todo, symbol: task.status == .skipped ? "forward.circle.fill" : "checkmark.circle.fill")
            .frame(width: 52, height: 44)
            .contentShape(.rect)
    }
}
