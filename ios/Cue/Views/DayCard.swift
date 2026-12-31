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
    /// Or takes that back. Nil where it is too late to change anything.
    let done: ((CueTask) -> Void)?
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.day(day.id, today: store.now.day)).font(.strong)
                Spacer()
                if day.id <= store.now.day {
                    let done = day.tasks.count { $0.status == .done }
                    Text("\(done) of \(day.tasks.count)")
                        .monospacedDigit().foregroundStyle(.quiet).rolls(done)
                        .accessibilityLabel("\(done) of \(day.tasks.count) done")
                }
            }
            .padding(.horizontal, 8)
            VStack(spacing: 0) {
                ForEach(day.tasks) { task in
                    TaskRow(task: task, isFirst: task.id == day.tasks.first?.id, open: { open(task) }, toggle: done.map { done in { done(task) } })
                }
            }
            .card()
        }
        .geometryGroup()
    }
}

private struct TaskRow: View {
    let task: CueTask
    let isFirst: Bool
    let open: () -> Void
    let toggle: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(alignment: .firstLine, spacing: 0) {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    if !type.isAccessibilitySize { time(task.minute) }
                    VStack(alignment: .leading, spacing: 1) {
                        Prose(task.title)
                            .strikethrough(task.status == .skipped)
                            .foregroundStyle(task.status == .todo ? .primary : .secondary)
                            .multilineTextAlignment(.leading)
                        if type.isAccessibilitySize { Text(Format.clock(task.minute)).font(.footnote).foregroundStyle(.quiet) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .isFirstLine()
                .padding(.vertical, 14)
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
        .padding(.leading, 20)
        .overlay(alignment: .top) {
            // From where the names begin.
            if !isFirst { HStack(spacing: 14) { if !type.isAccessibilitySize { time(0).hidden() }; VStack { Divider() } }.frame(height: 1).padding(.horizontal, 20) }
        }
    }

    /// As wide as the widest one, for the names to begin in one line.
    private func time(_ minute: Int) -> some View {
        ZStack(alignment: .leading) {
            Text(Format.clock(22 * 60 + 50)).hidden()
            Text(Format.clock(minute)).foregroundStyle(.quiet)
        }
        .monospacedDigit().fixedSize()
    }

    private var tick: some View {
        Tick(isOn: task.status != .todo, symbol: task.status == .skipped ? "forward.circle.fill" : "checkmark.circle.fill")
            .frame(width: 64, height: 44)
            .contentShape(.rect)
    }
}
