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
    /// Begins with what is left: what is done, and what is on the card over it, show when asked for.
    var folds = false
    /// What is on that card.
    var above: String?
    @Environment(Store.self) private var store
    @State private var isOpen = false
    /// Ticked here a moment ago. They stay until no more are, so that nothing moves under the finger.
    @State private var lingering: Set<String> = []

    private func shows(_ task: CueTask) -> Bool { !folds || isOpen || task.status == .todo && task.id != above || lingering.contains(task.id) }

    var body: some View {
        let first = day.tasks.first(where: shows)?.id
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.day(day.id, today: store.now.day)).font(.strong)
                Spacer()
                if day.id <= store.now.day { count }
            }
            .padding(.horizontal, 8)
            VStack(spacing: 0) {
                ForEach(day.tasks) { task in
                    TaskRow(task: task, isFirst: task.id == first, open: { open(task) }, toggle: done.map { done in { if folds { lingering.insert(task.id) }; done(task) } })
                        .folded(!shows(task))
                }
            }
            .clipShape(.rect(cornerRadius: .cardRadius))
            .card()
        }
        .geometryGroup()
        .task(id: lingering) {
            guard !lingering.isEmpty, (try? await Task.sleep(for: .seconds(2.5))) != nil else { return }
            withAnimation(.smooth) { lingering = [] }
        }
    }

    @ViewBuilder
    private var count: some View {
        let done = day.tasks.count { $0.status == .done }
        Group {
            if folds {
                Button { withAnimation(.smooth) { isOpen.toggle() } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(done) done").rolls(done)
                        Image(systemName: "chevron.down").font(.footnote.weight(.medium)).rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .padding(12).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(-12)
                .accessibilityHint(isOpen ? "Shows only what is left" : "Shows all of the day")
            } else { Text("\(done) of \(day.tasks.count)").rolls(done) }
        }
        .monospacedDigit().foregroundStyle(.quiet)
        .accessibilityLabel("\(done) of \(day.tasks.count) done")
    }
}

private extension View {
    /// Closes up to nothing where it is, for those under it to follow. Taken out, it would fade behind them as they pass.
    func folded(_ isFolded: Bool) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(height: isFolded ? 0 : nil, alignment: .top)
            .clipped()
            .opacity(isFolded ? 0 : 1)
            .geometryGroup()
            .allowsHitTesting(!isFolded)
            .accessibilityHidden(isFolded)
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
