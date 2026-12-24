import SwiftUI
import WidgetKit

/// The day as it stands at one moment.
struct DayEntry: TimelineEntry {
    let date: Date
    let board: Board?

    var now: Moment { Moment(date) }
    var focus: Focus? { board?.tasks.focus(at: now) }
    var daylight: Daylight? { board?.daylight(on: now.day) }
    var sky: Sky { Sky(minute: now.minute, daylight: daylight ?? Daylight(wake: board?.wake ?? 390, bed: board?.bed ?? 1335)) }
    var course: Course? { board.flatMap { b in daylight.map { Course($0, wake: b.wake, bed: b.bed) } } }
    var today: [CueTask] { (board?.tasks ?? []).filter { $0.day == now.day } }
    var eaten: Macros { today.eaten(on: now.day) }

    /// What follows the one thing.
    func next(_ count: Int) -> [CueTask] {
        let shown = focus?.task.id
        return Array((board?.tasks ?? []).filter { $0.status == .todo && $0.id != shown && ($0.day > now.day || $0.until > now.minute) }.prefix(count))
    }

    /// How much of the day has gone, from waking to bed.
    func share(_ minute: Int) -> Double {
        guard let board else { return 0.5 }
        return min(1, max(0, Double(minute - board.wake) / Double(max(1, board.bed - board.wake))))
    }

    /// "6:30 PM", or "Tomorrow, 6:30 AM".
    func when(_ task: CueTask, inSentence: Bool = false) -> String {
        let time = Format.clock(task.minute)
        return task.day == now.day ? time : "\(Format.day(task.day, today: now.day, inSentence: inSentence)), \(time)"
    }

    static let sample: DayEntry = {
        let day = "2026-06-10"
        func task(_ id: String, _ minute: Int, _ title: String, _ detail: Detail, _ kind: String, done: Bool = false) -> CueTask {
            CueTask(id: id, day: day, minute: minute, until: minute + 150, minutes: 30, kind: kind, title: title, note: "", detail: detail, status: done ? .done : .todo, doneAt: nil)
        }
        func meal(_ slot: String, _ kcal: Double, _ protein: Double) -> Detail {
            .meal(MealDetail(slot: slot, macros: Macros(kcal: kcal, protein: protein, carbs: 60, fat: 18), items: [], steps: []))
        }
        return DayEntry(date: Moment.date(day: day, minute: 745) ?? .now, board: Board(tasks: [
            task("a", 435, String(localized: "Yogurt with berries"), meal("breakfast", 520, 42), "meal", done: true),
            task("b", 740, String(localized: "Salmon rice bowl"), meal("lunch", 680, 48), "meal"),
            task("c", 1050, String(localized: "Workout A"), .lift(LiftDetail(workout: "A", unit: "lb", exercises: [])), "lift"),
            task("d", 1140, String(localized: "Chicken tacos"), meal("dinner", 740, 52), "meal"),
            task("e", 1290, String(localized: "Wind down"), .simple(steps: []), "sleep"),
        ], wake: 390, bed: 1335, targets: Macros(kcal: 2450, protein: 180, carbs: 240, fat: 75),
            streak: .init(days: 12, best: 31, week: (4...10).map { .init(day: String(format: "2026-06-%02d", $0), state: $0 == 7 ? "missed" : $0 == 10 ? "open" : "kept") })))
    }()
}

// MARK: - Pieces

// White on the colour of the hour. Each widget keeps to three sizes: 22 for the one thing, 15 and 13.

/// The sky at this hour, deep enough for white to be read on it. With the home screen tinted or clear the system takes it away.
private struct Backdrop: View {
    let sky: Sky

    var body: some View {
        let colors = sky.isDark ? [Color(sky.top), Color(sky.horizon).mix(with: Color(sky.accent), by: 0.3)] : [Color(sky.top).mix(with: .black, by: 0.24), Color(sky.accent)]
        Rectangle().fill(.linearGradient(Gradient(colors: colors).colorSpace(.perceptual), startPoint: .top, endPoint: .bottom))
    }
}

private extension View {
    func onSky(_ entry: DayEntry, link: CueTask?) -> some View {
        modifier(OnSky(sky: entry.sky)).widgetURL(URL(string: "cue://task?id=\(link?.id ?? "")"))
    }
}

private struct OnSky: ViewModifier {
    let sky: Sky
    @Environment(\.widgetRenderingMode) private var mode

    func body(content: Content) -> some View {
        content
            .foregroundStyle(mode == .fullColor ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .containerBackground(for: .widget) { Backdrop(sky: sky) }
    }
}

/// Ticks the task off without opening anything.
private struct DoneButton: View {
    let task: CueTask
    let sky: Sky
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Button(intent: DoneIntent(task.id)) {
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                Text("Done").font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(mode == .fullColor ? AnyShapeStyle(sky.isDark ? Color(sky.top) : Color(sky.accent)) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(mode == .fullColor ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(0.2)), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mark \(task.title) done")
    }
}

// MARK: - Now

struct NowViews: View {
    let entry: DayEntry
    let family: WidgetFamily

    var body: some View {
        let focus = entry.focus
        switch family {
        case .accessoryInline:
            if let task = focus?.task { Label("\(Format.clock(task.minute)) \(task.title)", systemImage: task.symbol) } else { Text("All done") }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if let task = focus?.task {
                    VStack(spacing: 1) {
                        Image(systemName: task.symbol).font(.system(size: 18, weight: .semibold)).widgetAccentable()
                        Text(Format.clock(task.minute).replacing(#/\s*\p{L}.*$/#, with: "")).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                } else { Image(systemName: "checkmark").font(.title2.weight(.semibold)) }
            }
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "cue://task?id=\(focus?.task.id ?? "")"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let task = focus?.task {
                    HStack(spacing: 4) { Image(systemName: task.symbol).imageScale(.small); Text(entry.when(task)) }.font(.headline).widgetAccentable()
                    Text(task.title).font(.headline).fontWeight(.regular).lineLimit(2)
                } else {
                    Text(entry.board == nil ? "Open Cue to start" : "All done").font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "cue://task?id=\(focus?.task.id ?? "")"))
        case .systemMedium: medium(focus).onSky(entry, link: focus?.task)
        case .systemLarge: large(focus).onSky(entry, link: focus?.task)
        default: small(focus).onSky(entry, link: focus?.task)
        }
    }

    /// The time, what to do and what it amounts to. At the foot, the button, or what comes after.
    private func small(_ focus: Focus?, showsNext: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let task = focus?.task, task.isQuick, focus?.isDue == true {
                words(focus)
                Spacer(minLength: 6)
                DoneButton(task: task, sky: entry.sky)
            } else if !showsNext {
                words(focus, fills: true)
            } else {
                words(focus)
                Spacer(minLength: 6)
                if let next = entry.next(1).first {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Then, \(entry.when(next, inSentence: true))").monospacedDigit()
                        Text(next.title).fontWeight(.semibold)
                    }
                    .font(.system(size: 13)).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// With nothing below it, `fills` stands the title at the foot, under the time at the top.
    private func words(_ focus: Focus?, fills: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let task = focus?.task {
                HStack(spacing: 5) {
                    Image(systemName: task.symbol)
                    Text(entry.when(task)).monospacedDigit()
                }
                .font(.system(size: 13, weight: .semibold)).lineLimit(1).widgetAccentable()
                // The numbers go when the title needs the room.
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 3) { title(task.title); if !task.brief.isEmpty { Text(task.brief).font(.system(size: 13)).lineLimit(1) } }
                    title(task.title)
                    title(task.title).lineLimit(2)
                }
                .frame(maxHeight: fills ? .infinity : nil, alignment: .bottomLeading)
            } else {
                title(entry.board == nil ? String(localized: "Open Cue to start") : String(localized: "All done"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .bold)).tracking(-0.3).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
    }

    private func medium(_ focus: Focus?) -> some View {
        let next = entry.next(3)
        return HStack(alignment: .top, spacing: 16) {
            small(focus, showsNext: false)
            // Three reach from top to foot; fewer stay together at the top.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(next) { task in
                    if task.id != next.first?.id { Spacer(minLength: 4).frame(maxHeight: next.count == 3 ? .infinity : 10) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(entry.when(task)).font(.system(size: 13)).monospacedDigit()
                        Text(task.title).font(.system(size: 15, weight: .semibold))
                    }
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func large(_ focus: Focus?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                Heavens(f: entry.share(entry.now.minute), isDark: entry.sky.isDark, radius: 11, course: entry.course, moon: Moon(at: entry.date, from: entry.board?.place))
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(maxHeight: 170).padding(.horizontal, -24).padding(.top, -10)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 16) {
                words(focus)
                if let task = focus?.task, task.isQuick, focus?.isDue == true { DoneButton(task: task, sky: entry.sky).frame(width: 92) }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                ForEach(entry.next(4)) { task in
                    Rectangle().fill(.white.opacity(0.22)).frame(height: 0.5)
                    HStack(spacing: 12) {
                        Text(task.title).font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 0)
                        Text(entry.when(task)).font(.system(size: 15)).monospacedDigit().layoutPriority(1)
                    }
                    .lineLimit(1)
                }
            }
            .padding(.top, 14)
        }
    }
}

// MARK: - Streak

struct StreakViews: View {
    let entry: DayEntry
    let family: WidgetFamily

    private var days: Int { entry.board?.streak?.days ?? 0 }

    var body: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "flame.fill").font(.system(size: 15, weight: .semibold)).widgetAccentable()
                    Text("\(days)").font(.system(size: 20, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                }
            }
            .containerBackground(.clear, for: .widget)
            .accessibilityElement().accessibilityLabel(Format.count(days, "1 day on plan", "\(days) days on plan"))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) { Image(systemName: "flame.fill"); Text("On plan") }.font(.system(size: 13, weight: .semibold)).widgetAccentable()
                Text(Format.days(days)).font(.system(size: 22, weight: .bold)).tracking(-0.3).contentTransition(.numericText()).padding(.top, 2)
                Spacer(minLength: 6)
                HStack(spacing: 0) {
                    ForEach(entry.board?.streak?.week ?? []) { day in
                        VStack(spacing: 5) {
                            dot(day.state).frame(width: 13, height: 13)
                            Text(Moment.date(day: day.day, minute: 720) ?? .now, format: .dateTime.weekday(.narrow)).font(.system(size: 13, weight: day.day == entry.now.day ? .bold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, -3)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onSky(entry, link: nil)
        }
    }

    @ViewBuilder
    private func dot(_ state: String) -> some View {
        switch state {
        case "kept": Circle().fill(.white)
        case "open": Circle().strokeBorder(.white, lineWidth: 2)
        case "missed": Circle().fill(.white.opacity(0.25))
        default: Capsule().fill(.white.opacity(0.45)).frame(width: 8, height: 2.5)
        }
    }
}

// MARK: - Food

struct FoodViews: View {
    let entry: DayEntry
    let family: WidgetFamily

    private var target: Macros { entry.board?.targets ?? Macros(kcal: 0, protein: 0, carbs: 0, fat: 0) }
    /// There is a day, but no food planned in it.
    private var isOff: Bool { entry.board.map { $0.targets == nil } ?? false }
    private var share: Double { target.kcal > 0 ? min(1, entry.eaten.kcal / target.kcal) : 0 }
    private var left: String { isOff ? "–" : Int(max(0, target.kcal - entry.eaten.kcal).rounded()).formatted() }
    private var protein: Int { Int(max(0, target.protein - entry.eaten.protein).rounded()) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: share) { Text("kcal") } currentValueLabel: { Text(left).font(.system(size: 14, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6) }
                .gaugeStyle(.accessoryCircularCapacity).widgetAccentable()
                .containerBackground(.clear, for: .widget)
                .accessibilityLabel("\(left) calories left")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                Text("\(left) kcal left").font(.headline).monospacedDigit().widgetAccentable()
                Text("\(protein) g protein left").font(.subheadline).monospacedDigit()
                Gauge(value: share) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
        default: small.onSky(entry, link: nil)
        }
    }

    @ViewBuilder
    private var small: some View {
        if isOff {
            Text("Cue isn’t planning your food").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else { amounts }
    }

    private var amounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Left today").font(.system(size: 13, weight: .semibold)).widgetAccentable()
            Spacer(minLength: 4)
            amount(left, "kcal", share)
            Spacer(minLength: 4)
            amount(protein.formatted(), "g protein", target.protein > 0 ? min(1, entry.eaten.protein / target.protein) : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func amount(_ value: String, _ unit: LocalizedStringResource, _ share: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text(unit).font(.system(size: 13, weight: .semibold))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Capsule().fill(.white.opacity(0.28)).frame(height: 6)
                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: max(6, g.size.width * share)).widgetAccentable() } }
        }
        .accessibilityElement(children: .combine)
    }
}
