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
        return Array((board?.tasks ?? []).open.filter { $0.id != shown && ($0.day > now.day || $0.until > now.minute) }.prefix(count))
    }

    /// How much of the day has gone, from waking to bed.
    func share(_ minute: Int) -> Double {
        guard let board else { return 0.5 }
        return min(1, max(0, Double(minute - board.wake) / Double(max(1, board.bed - board.wake))))
    }

    /// "6:30 PM", or "Tomorrow, 6:30 AM".
    func when(_ task: CueTask) -> String {
        let time = Format.clock(task.minute)
        return task.day == now.day ? time : "\(Format.day(task.day, today: now.day)), \(time)"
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

// A small piece of the app's page: its sky, its ink and its rounded numbers. Straight on the sky there is no grey: size and weight tell lines apart. What it is in 15, the number that matters
// in 34 close under it, and when it is and what else there is to know in 13 at the foot.

/// What a widget is about, on its first line.
private struct Head: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 15, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true).widgetAccentable().contentTransition(.opacity) }
}

/// "18:30", "6:30 PM", "1h 10m" or "12 days": the numbers large, and what they count small.
private struct Big: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        let parts = text.matches(of: #/([\p{N}.,:]+)\s*([^\p{N}]*)/#).map { (number: String($0.1), unit: $0.2.trimmingCharacters(in: .whitespaces)) }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(parts.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: Format.gap(to: parts[i].unit)) {
                    Text(parts[i].number).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    if !parts[i].unit.isEmpty { Text(parts[i].unit).font(.system(size: 15, weight: .medium)) }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        // Up to the line above it, past the room a font leaves over its digits.
        .padding(.vertical, -2)
        .accessibilityElement(children: .combine)
    }
}

/// What there is to know about a task on one line, in as many words as fit, after what has to be there.
private struct Brief: View {
    let start: String
    let rest: [String]

    init(_ start: String, _ rest: [String]) {
        self.start = start
        self.rest = rest.isEmpty ? [""] : rest
    }

    var body: some View {
        ViewThatFits(in: .horizontal) { ForEach(rest, id: \.self) { Text([start, $0].filter { !$0.isEmpty }.joined(separator: ", ")) } }
            .monospacedDigit().lineLimit(1)
    }
}

/// A symbol, and a line or two about it. What there is to know may take both, if it is alone.
private struct Foot: View {
    let symbol: String
    var lines: [String] = []
    var rest: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol).font(.system(size: 14, weight: .regular)).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines, id: \.self) { Text($0).monospacedDigit().lineLimit(1) }
                let rest = rest.map { $0.prefix(1).uppercased() + $0.dropFirst() }
                if let all = rest.first { if lines.isEmpty { Text(Format.glued(all)).monospacedDigit().lineLimit(2) } else { Brief("", rest) } }
            }
        }
        .font(.system(size: 13, weight: .regular))
    }
}

/// By day the pale part of the sky, near the horizon, where dark words and the colour of the hour are both clear.
/// Blue overhead only where the sun is. At night the upper part, which is dark all over.
private struct Backdrop: View {
    let sky: Sky
    let hasSun: Bool

    private var stops: [Gradient.Stop] {
        let top = Color(sky.top), horizon = Color(sky.horizon), ground = Color(sky.ground)
        if sky.isDark { return [.init(color: top, location: 0), .init(color: top.mix(with: horizon, by: 0.55), location: 1)] }
        return (hasSun ? [.init(color: top, location: 0)] : [])
            + [.init(color: horizon.mix(with: ground, by: 0.2), location: hasSun ? 0.46 : 0), .init(color: horizon.mix(with: ground, by: 0.65), location: 1)]
    }

    var body: some View {
        Rectangle().fill(.linearGradient(Gradient(stops: stops).colorSpace(.perceptual), startPoint: .top, endPoint: .bottom))
    }
}

private extension View {
    func onSky(_ entry: DayEntry, link: CueTask?, hasSun: Bool = false) -> some View {
        modifier(OnSky(sky: entry.sky, hasSun: hasSun)).widgetURL(URL(string: "cue://task?id=\(link?.id ?? "")"))
    }
}

private struct OnSky: ViewModifier {
    let sky: Sky
    let hasSun: Bool
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            // The room in the first and last line counts as margin, so that the words themselves are as far from the edge as at the side.
            .padding(.top, -4.5).padding(.bottom, -2)
            .foregroundStyle(.primary)
            .tint(mode == .fullColor ? Color(sky.accent) : .primary)
            // With the home screen tinted or clear the system takes the sky away, and chooses the ink itself.
            .containerBackground(for: .widget) { Backdrop(sky: sky, hasSun: hasSun) }
            .environment(\.colorScheme, mode != .fullColor ? scheme : sky.isDark ? .dark : .light)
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
                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                Text("Done").font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(mode == .fullColor ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(mode == .fullColor ? AnyShapeStyle(Color(sky.fill)) : AnyShapeStyle(.primary.opacity(0.2)), in: .capsule)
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
                        Image(systemName: task.symbol).font(.system(size: 18, weight: .medium)).widgetAccentable()
                        Text(Format.clock(task.minute).replacing(#/\s*\p{L}.*$/#, with: "")).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                    }
                } else { Image(systemName: "checkmark").font(.title2.weight(.medium)) }
            }
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "cue://task?id=\(focus?.task.id ?? "")"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let task = focus?.task {
                    let gist = task.gist
                    HStack(spacing: 4) { Image(systemName: task.symbol).imageScale(.small); Text(task.title) }.font(.strong).lineLimit(1).widgetAccentable()
                    Brief(gist.number ?? "", gist.rest)
                    Text(entry.when(task)).monospacedDigit()
                } else {
                    Text(entry.board == nil ? "Open Cue to start" : "All done").font(.strong)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "cue://task?id=\(focus?.task.id ?? "")"))
        case .systemMedium: medium(focus).onSky(entry, link: focus?.task)
        case .systemLarge: large(focus).onSky(entry, link: focus?.task, hasSun: true)
        default: small(focus).onSky(entry, link: focus?.task)
        }
    }

    /// What to do. At the foot the button, or when it is and what else there is to know.
    private func small(_ focus: Focus?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            words(focus)
            Spacer(minLength: 0)
            if let task = focus?.task, task.isQuick, focus?.isDue == true {
                DoneButton(task: task, sky: entry.sky).padding(.bottom, 2)
            } else if let task = focus?.task {
                Foot(symbol: task.symbol, lines: [when(task)].filter { !$0.isEmpty }, rest: task.gist.rest)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Without the hour where that is the number.
    private func when(_ task: CueTask) -> String {
        task.gist.number != nil ? entry.when(task) : task.day == entry.now.day ? "" : Format.day(task.day, today: entry.now.day)
    }

    private func words(_ focus: Focus?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let task = focus?.task {
                Head(task.title)
                Big(task.gist.number ?? Format.clock(task.minute))
            } else {
                Head(entry.board == nil ? String(localized: "Open Cue to start") : String(localized: "All done"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func medium(_ focus: Focus?) -> some View {
        let next = entry.next(3)
        return HStack(alignment: .top, spacing: 16) {
            small(focus)
            // Three reach from top to foot; fewer stay together at the top.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(next) { task in
                    if task.id != next.first?.id { Spacer(minLength: 4).frame(maxHeight: next.count == 3 ? .infinity : 10) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(entry.when(task)).font(.system(size: 13, weight: .regular)).monospacedDigit()
                        Text(task.title).font(.system(size: 15, weight: .medium))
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
                VStack(alignment: .leading, spacing: 4) {
                    words(focus)
                    if let task = focus?.task { Brief(when(task), task.gist.rest).font(.system(size: 13, weight: .regular)) }
                }
                if let task = focus?.task, task.isQuick, focus?.isDue == true { DoneButton(task: task, sky: entry.sky).frame(width: 92) }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                ForEach(entry.next(4)) { task in
                    Rectangle().fill(.primary.opacity(0.14)).frame(height: 0.5)
                    HStack(spacing: 12) {
                        Text(task.title).font(.system(size: 15, weight: .medium))
                        Spacer(minLength: 0)
                        Text(entry.when(task)).font(.system(size: 15, weight: .regular)).monospacedDigit().layoutPriority(1)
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
                    Image(systemName: "flame.fill").font(.system(size: 15, weight: .medium)).widgetAccentable()
                    Text("\(days)").font(.system(size: 20, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6)
                }
            }
            .containerBackground(.clear, for: .widget)
            .accessibilityElement().accessibilityLabel(Format.count(days, "1 day on plan", "\(days) days on plan"))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Head(String(localized: "On plan"))
                Big(Format.days(days))
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(entry.board?.streak?.week ?? []) { day in
                        VStack(spacing: 5) {
                            dot(day.state).frame(width: 13, height: 13)
                            Text(Moment.date(day: day.day, minute: 720) ?? .now, format: .dateTime.weekday(.narrow)).font(.system(size: 13, weight: day.day == entry.now.day ? .semibold : .regular))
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
        case "kept": Circle().fill(.tint)
        case "open": Circle().strokeBorder(.tint, lineWidth: 2)
        case "missed": Circle().fill(.tint.opacity(0.2))
        default: Capsule().fill(.primary.opacity(0.3)).frame(width: 8, height: 2.5)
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
    private var protein: String { Format.grams(max(0, target.protein - entry.eaten.protein)) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: share) { Text("kcal") } currentValueLabel: { Text(left).font(.system(size: 14, weight: .medium, design: .rounded)).minimumScaleFactor(0.6) }
                .gaugeStyle(.accessoryCircularCapacity).widgetAccentable()
                .containerBackground(.clear, for: .widget)
                .accessibilityLabel("\(left) calories left")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Format.amount(left, "kcal")) left").font(.strong).monospacedDigit().widgetAccentable()
                Text("\(protein) protein left").font(.subheadline).monospacedDigit()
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
            Head(String(localized: "Cue isn’t planning your food")).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else { amounts }
    }

    private var amounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Head(String(localized: "Left today"))
            Big(Format.amount(left, "kcal"))
            bar(share)
            Spacer(minLength: 0)
            Text("\(protein) protein").font(.system(size: 13, weight: .regular)).monospacedDigit().lineLimit(1)
            bar(target.protein > 0 ? entry.eaten.protein / target.protein : 0).padding(.bottom, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bar(_ share: Double) -> some View {
        let color = Color(entry.sky.accent)
        return SessionBar(progress: share, color: color, track: color.opacity(0.2)).padding(.top, 4)
    }
}
