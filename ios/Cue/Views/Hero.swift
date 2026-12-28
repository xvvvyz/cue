import SwiftUI

/// The card of the current task: what to do, when if that is not now, and as much of it as is worth a glance.
/// All of it opens the sheet, which has the rest.
struct Hero: View {
    let focus: Focus?
    let isLooking: Bool
    let open: (CueTask) -> Void
    @Environment(Store.self) private var store

    var body: some View {
        Group {
            if let focus {
                Button { open(focus.task) } label: { face { content(focus).id(focus.task.id).transition(.blurReplace) } }.buttonStyle(.plain)
            } else {
                face {
                    Text("Nothing left").display()
                    Prose(store.plans(.food) ? "Cue is planning what’s next." : "Nothing is planned for the days ahead.").underTitle()
                }
            }
        }
        .padding(.bottom, 26)
    }

    private func face(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .multilineTextAlignment(.leading)
            .animation(.smooth(duration: 0.3), value: focus?.task.id)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .card(30)
            .contentShape(.rect(cornerRadius: 30))
    }

    private func content(_ focus: Focus) -> some View {
        let task = focus.task
        let lines = task.isSession ? [] : task.kind == "sleep" && task.day == store.now.day ? store.recap : task.glance(imperial: store.isImperial)
        // One more line is shown rather than saying there is one more.
        let count = lines.count == 5 ? 5 : min(4, lines.count)
        return VStack(alignment: .leading, spacing: 0) {
            if let when = when(focus) {
                HStack(spacing: 7) {
                    if task.status == .done { Image(systemName: "checkmark.circle.fill").foregroundStyle(store.accent) }
                    Text(when).foregroundStyle(.quiet).contentTransition(.numericText())
                }
                .overTitle()
            }
            HStack(alignment: .firstLine, spacing: 10) {
                Prose(task.title).display().isFirstLine(34, .largeTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(Text(verbatim: "\(String(localized: task.label)), \(task.title)"))
                Chevron()
            }
            if !task.summary.isEmpty {
                Prose(task.summary).foregroundStyle(.quiet).underTitle()
            }
            // What is started from here is here in full.
            if task.isSession { SessionParts(task: task, isGlance: true).padding(.top, 20) } else if !lines.isEmpty { ItemList(items: Array(lines.prefix(count))).padding(.top, 20) }
            if lines.count > count { Text("\(lines.count - count) more").foregroundStyle(.quiet).padding(.top, 5) }
        }
    }

    /// Nothing once it is time: the clock says that.
    private func when(_ focus: Focus) -> String? {
        let now = store.now, task = focus.task
        let time = Format.clock(task.minute)
        if task.day != now.day { return "\(Format.day(task.day, today: now.day)), \(time)" }
        if isLooking { return time }
        if focus.isDue { return nil }
        let wait = task.minute - now.minute
        return wait <= 90 ? String(localized: "In \(Format.minutes(wait))") : String(localized: "At \(time)")
    }
}

private extension Store {
    /// What the day came to, for the end of it. Only what went well: the rest is in the list below.
    var recap: [Item] {
        let done = tasks.filter { $0.day == now.day && $0.status == .done }
        var lines = done.filter { ["lift", "run"].contains($0.kind) }.map { Item(name: $0.title, amount: String(localized: "Done")) }
        if let target = snapshot?.targets?.protein, target > 0, eaten.protein >= target * 0.9 { lines.append(Item(name: String(localized: "Protein"), amount: Format.grams(eaten.protein))) }
        if let streak = snapshot?.rewards?.streak, streak.week.last?.state == "kept" { lines.append(Item(name: String(localized: "On plan"), amount: Format.count(streak.days, "1 day", "\(streak.days) days in a row"))) }
        return lines
    }
}
