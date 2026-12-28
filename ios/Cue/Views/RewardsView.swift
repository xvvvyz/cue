import SwiftUI

/// What it all adds up to: the days in a row, the week, the medals and the records.
struct RewardsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var opened: Rewards.Medal?
    @State private var isExplaining = false
    /// The week a finger is on.
    @State private var picked: String?

    private var imperial: Bool { store.isImperial }
    private var unit: String { store.snapshot?.program?.unit ?? (imperial ? "lb" : "kg") }

    var body: some View {
        CardList {
            if let r = store.snapshot?.rewards {
                Section { streak(r.streak) }
                if r.weeks.contains(where: { $0.minutes > 0 }) { Section { week(r) } }
                let next = r.medals.filter { $0.day == nil }
                if !r.earned.isEmpty { Section { medals(r.earned) } header: { Heading("Medals").inList() } }
                if !next.isEmpty { Section { medals(next) } header: { Heading("Up next").inList() } }
                if !r.lifts.isEmpty || !r.records.isEmpty || r.longest != nil { Section { records(r) } header: { Heading("Records").inList() } }
            }
        }
        .navigationTitle("Rewards")
        .over($opened) { MedalSheet(medals: [$0], isNew: false) }
    }

    // MARK: Streak

    private func streak(_ s: Rewards.Streak) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if s.days > 0 { Amount("\(s.days)", s.days == 1 ? "day on plan" : "days on plan") } else { Text("Start a streak today").font(.strong) }
                Spacer(minLength: 8)
                Button { isExplaining = true } label: { Image(systemName: "info.circle").foregroundStyle(.quiet).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("How a day counts")
                    .popover(isPresented: $isExplaining) {
                        Prose("A day counts when you train, or do most of your plan. One miss a week is fine, and so are sick days and trips.")
                            .frame(width: 280, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                            .padding(20)
                            .presentationCompactAdaptation(.popover)
                    }
                    .padding(.vertical, -12)
            }
            HStack(spacing: 0) {
                ForEach(s.week) { DayDot(day: $0).frame(maxWidth: .infinity) }
            }
            if s.best > s.days {
                Divider()
                LabeledContent("Best", value: Format.days(s.best))
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Effort

    private func week(_ r: Rewards) -> some View {
        let now = r.weeks.last!, shown = r.weeks.first { $0.day == picked } ?? now
        return VStack(alignment: .leading, spacing: 0) {
            Amount(Format.duration(shown.minutes), shown.day == now.day ? "trained this week" : "trained, week of \(Format.date(shown.day))")
            WeekBars(weeks: r.weeks.map { Point(day: $0.day, value: $0.minutes / 60) }, isHours: true, picked: $picked)
            Divider().padding(.vertical, 14)
            Figures([
                (r.week.left > 0 ? String(localized: "\(r.week.workouts) of \(r.week.workouts + r.week.left)") : "\(r.week.workouts)", "Workouts"),
                r.week.lifted > 0 ? (Format.amount(Int(r.week.lifted).formatted(), unit), "Lifted") : nil,
                r.week.meters > 0 ? (Format.length(r.week.meters, imperial: imperial, places: 1), LocalizedStringResource("week.run", defaultValue: "Run")) : nil,
            ].compactMap(\.self))
        }
        .padding(.vertical, 8)
    }

    // MARK: Medals

    private func medals(_ all: [Rewards.Medal]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: type.isAccessibilitySize ? 2 : 3), spacing: 20) {
            ForEach(all) { medal in
                Button { opened = medal } label: {
                    VStack(spacing: 8) {
                        MedalView(medal: medal, size: 84)
                        Text(medal.label ?? medal.name).font(.subheadline.weight(.regular)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(medal.day == nil ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
                    }
                    .frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: Records

    @ViewBuilder
    private func records(_ r: Rewards) -> some View {
        ForEach(r.lifts) { l in RecordRow(name: l.name, value: l.line(unit), day: l.day) { LiftPreview(name: l.name, weight: l.weight) } }
        ForEach(r.records.named, id: \.name) { name, best in RecordRow(name: name, value: Format.timer(best.seconds), day: best.day) { RoutePreview(run: best.id) } }
        if let far = r.longest { RecordRow(name: String(localized: "Longest run"), value: Format.length(far.meters, imperial: imperial), day: far.day) { RoutePreview(run: far.id) } }
    }
}

/// One day of the last seven.
private struct DayDot: View {
    let day: Rewards.Day
    @Environment(Store.self) private var store

    private var state: LocalizedStringResource {
        switch day.state {
        case "kept": "On plan"
        case "open": "Not yet"
        case "missed": "Missed"
        default: "Day off"
        }
    }

    var body: some View {
        let date = Moment.date(day: day.day, minute: 720) ?? .now
        VStack(spacing: 8) {
            ZStack {
                switch day.state {
                case "kept":
                    Circle().fill(store.fill)
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                case "open": Circle().strokeBorder(.tint, lineWidth: 2.5)
                case "missed": Circle().fill(.primary.opacity(0.09))
                default: Capsule().fill(.primary.opacity(0.16)).frame(width: 12, height: 3)
                }
            }
            .frame(width: 32, height: 32)
            Text(date, format: .dateTime.weekday(.narrow)).font(.subheadline.weight(day.day == store.now.day ? .semibold : .regular)).foregroundStyle(day.day == store.now.day ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
        }
        .accessibilityElement()
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide)))
        .accessibilityValue(Text(state))
    }
}
