import Charts
import SwiftUI

/// A weight to lift one day on a card: how near it is, and how long it still takes.
struct LiftGoalCard: View {
    let goal: LiftGoal

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Prose(goal.name).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Chevron()
            }
            Amount(Format.number(goal.weight), "\(goal.unit) for \(Format.reps(goal.reps))").padding(.top, 4)
            if let points = goal.points, points.count > 1 {
                let low = points.map(\.value).min() ?? 0
                Chart {
                    RuleMark(y: .value("Goal", goal.weight)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4])).foregroundStyle(.quiet)
                    ForEach(points) { p in
                        LineMark(x: .value("Day", Moment.date(day: p.day) ?? .now), y: .value(goal.name, p.value))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .foregroundStyle(.tint)
                    }
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                // Room for the line at the very top and bottom.
                .chartYScale(domain: low - goal.weight * 0.02...max(goal.weight, goal.now ?? 0) * 1.02)
                .frame(height: 84)
                .padding(.top, 14)
                .accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(goal.standing)
                Spacer()
                if let time = goal.time { Text(time) }
            }
            .font(.subheadline).foregroundStyle(.quiet).padding(.top, 6)
            if goal.isPlanned == false { Prose("It’s not in your lifting program. Ask Cue to add it.").padding(.top, 14) }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The weight for one exercise. Which one is only chosen for a new goal.
struct LiftGoalForm: View {
    @State var goal: LiftGoal
    /// What there is to choose from, or nothing when it is there already.
    let names: [String]
    /// The goal as it should be, or none to take it out.
    let done: (LiftGoal?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var weight = ""
    @State private var reps = ""

    private var typed: LiftGoal {
        var new = goal
        (new.weight, new.reps) = (Format.typed(weight), Format.count(typed: reps))
        return new
    }

    var body: some View {
        SheetForm(title: names.isEmpty ? goal.name : String(localized: "New lifting goal"), canSave: typed.isPossible, save: { done(typed); dismiss() }) {
            Section {
                if !names.isEmpty { Picker("Exercise", selection: $goal.name) { ForEach(names, id: \.self) { Text($0).tag($0) } } }
                NumberField("Weight", $weight, goal.unit)
                NumberField("Reps", $reps)
            }
            if names.isEmpty { Section { Button("Delete goal", role: .destructive) { done(nil); dismiss() }.foregroundStyle(.red) } }
        }
        .onAppear { (weight, reps) = (goal.weight > 0 ? Format.number(goal.weight) : "", "\(goal.reps)") }
    }
}
