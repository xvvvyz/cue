import SwiftUI
import WidgetKit

@main
struct CueWidgets: WidgetBundle {
    var body: some Widget {
        NowWidget()
        FoodWidget()
        StreakWidget()
        SessionWidget()
        TellControl()
    }
}

/// The one thing to do, on the home and lock screens.
struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "now", provider: Timeline()) { entry in
            Reader { NowViews(entry: entry, family: $0) }
        }
        .configurationDisplayName("Now")
        .description("The one thing to do now, and what comes next.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

/// For Control Center, the lock screen and the Action button.
struct TellControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "tell") {
            ControlWidgetButton(action: TellIntent()) { Label("Tell Cue", systemImage: "bubble.left") }
        }
        .displayName("Tell Cue")
        .description("Say what you ate, what ran out or how you feel.")
    }
}

/// What is left to eat today.
struct FoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "food", provider: Timeline()) { entry in
            Reader { FoodViews(entry: entry, family: $0) }
        }
        .configurationDisplayName("Food")
        .description("Calories and protein left today.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

/// Days on plan, one after the other.
struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "streak", provider: Timeline()) { entry in
            Reader { StreakViews(entry: entry, family: $0) }
        }
        .configurationDisplayName("Streak")
        .description("Your days on plan, and the last week.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct Reader<Content: View>: View {
    @ViewBuilder let content: (WidgetFamily) -> Content
    @Environment(\.widgetFamily) private var family
    var body: some View { content(family) }
}

/// Everything is known ahead, so the whole day is handed over at once: a new entry when
/// something comes due or runs out, when the sun comes up or goes down, and every half hour for the sky.
struct Timeline: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(Board.read().map { DayEntry(date: .now, board: $0) } ?? (context.isPreview ? .sample : DayEntry(date: .now, board: nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (WidgetKit.Timeline<DayEntry>) -> Void) {
        guard let board = Board.read() else { return completion(.init(entries: [DayEntry(date: .now, board: nil)], policy: .never)) }
        let now = Date.now, end = now.addingTimeInterval(24 * 3600)
        let changes = board.tasks.filter { $0.status == .todo }.flatMap { [$0.minute - 10, $0.minute, $0.until].map { [day = $0.day] m in Moment.date(day: day, minute: m) } }.compactMap(\.self)
        var suns: [Date] = []
        for day in Set([Moment(now).day, Moment(end).day]) {
            guard let light = board.daylight(on: day) else { continue }
            suns += [light.rise, light.set].compactMap { Moment.date(day: day, minute: $0) }
        }
        let half = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 1800).rounded(.up) * 1800)
        let halves = (0..<48).map { half.addingTimeInterval(Double($0) * 1800) }
        let dates = Set(changes + suns + halves).filter { $0 > now && $0 < end }.sorted()
        completion(.init(entries: ([now] + dates).map { DayEntry(date: $0, board: board) }, policy: .atEnd))
    }
}
