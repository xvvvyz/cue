import SwiftUI

/// A run still to come: what it is, and what it is part of.
struct RunPlan: View {
    let task: CueTask
    let detail: RunDetail
    @Environment(Store.self) private var store

    private var imperial: Bool { store.isImperial }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                Figures(numbers).padding(.vertical, 16)
                // What to keep in mind, when it is all the same.
                if detail.steps.count == 1, let cue = detail.steps.first?.cue, !cue.isEmpty {
                    Divider()
                    Prose(cue).padding(.vertical, 14)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            if detail.steps.count > 1 { SheetSection("The run") { ItemList(items: detail.lines(imperial: imperial), isRuled: true).padding(.vertical, 2) } }
            if let race = task.leadsTo(store.snapshot?.races) {
                SheetSection(race.name) { RaceWeeks(race: race, imperial: imperial, today: store.now.day, run: task.day).padding(.vertical, 16) }
            }
            let week = store.tasks.runs(inWeekOf: task)
            if week.count > 1 {
                SheetSection(Moment.week(of: store.now.day) == Moment.week(of: task.day) ? "This week" : "That week") {
                    ForEach(week) { run in
                        if run.id != week.first?.id { Divider() }
                        row(run)
                    }
                }
            }
        }
    }

    private var numbers: [(String, LocalizedStringResource)] {
        let isRace = detail.run == "race"
        var all: [(String, LocalizedStringResource)] = [(detail.length(imperial: imperial), "Distance")]
        if isRace, let race = store.snapshot?.races?.first(where: { $0.day == task.day }) {
            all.append((Format.clock(race.start), LocalizedStringResource("race.start", defaultValue: "Start")))
            if let target = race.target { all.append((Format.timer(target), "Goal")) }
        } else if !isRace {
            all.append((Format.duration(Double(task.minutes)), "Time"))
            all.append((detail.run == "quality" ? String(localized: "Hard") : String(localized: "Easy"), "Effort"))
        }
        return all
    }

    private func row(_ run: CueTask) -> some View {
        let isThis = run.id == task.id, isDone = run.status == .done
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Prose(run.title).fontWeight(isThis ? .semibold : .regular)
                Text(Format.day(run.day, today: store.now.day)).font(.subheadline).foregroundStyle(.quiet)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isDone { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(.tint).accessibilityLabel("Done") }
            if case .run(let d) = run.detail {
                Text(d.length(imperial: imperial)).fontWeight(isThis ? .semibold : .regular).monospacedDigit().foregroundStyle(isThis ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
