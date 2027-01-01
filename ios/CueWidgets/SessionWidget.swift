import ActivityKit
import SwiftUI
import WidgetKit

/// A workout on the lock screen and in the Dynamic Island.
struct SessionWidget: Widget {
    /// The gold of the sun, which holds up on black.
    static let light = Color(red: 1, green: 0.8, blue: 0.42)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivity.self) { context in
            SessionView(state: context.state, symbol: context.attributes.symbol, isRun: context.attributes.isRun)
                .activityBackgroundTint(Color(red: 0.07, green: 0.08, blue: 0.2).opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.attributes.symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Self.light).padding(.leading, 6).frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(context.state.distance ?? context.state.title).font(.strong).monospacedDigit().lineLimit(1)
                        Text(context.state.line).font(.footnote).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SessionClock(state: context.state).font(.system(size: 28, weight: .semibold)).minimumScaleFactor(0.6).foregroundStyle(Self.light).frame(maxWidth: 96, alignment: .trailing).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        if let progress = context.state.progress { SessionBar(progress: progress) }
                        SessionButtons(state: context.state, isRun: context.attributes.isRun)
                    }
                    .padding(.horizontal, 6).padding(.top, 6)
                }
            } compactLeading: {
                Image(systemName: context.attributes.symbol).foregroundStyle(Self.light)
            } compactTrailing: {
                if let distance = context.state.distance {
                    Text(distance).monospacedDigit()
                } else {
                    SessionClock(state: context.state).frame(maxWidth: 48)
                }
            } minimal: {
                Image(systemName: context.attributes.symbol).foregroundStyle(Self.light)
            }
            .keylineTint(Self.light)
        }
        // Made for a watch and the screen of a car, which otherwise make do with the two ends of the island.
        .supplementalActivityFamilies([.small])
    }
}

private struct SessionView: View {
    let state: SessionActivity.ContentState
    let symbol: String
    let isRun: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small { SessionGlance(state: state) } else { SessionCard(state: state, symbol: symbol, isRun: isRun) }
    }
}

/// On a wrist or a dashboard: what it is, the clock, and one thing beside it. There is nothing to press.
struct SessionGlance: View {
    let state: SessionActivity.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.distance ?? state.title).font(.strong).monospacedDigit().minimumScaleFactor(0.7)
            HStack(spacing: 8) {
                // A clock that runs takes all the width there is, and this one starts at the left.
                SessionClock(state: state).font(.title.weight(.semibold)).foregroundStyle(SessionWidget.light).multilineTextAlignment(.leading).fixedSize()
                Spacer(minLength: 0)
                // "Set 3 of 5, 165lb" breaks where it says something else.
                Text(state.line.replacing(", ", with: "\n")).font(.footnote).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.trailing)
            }
        }
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
    }
}

struct SessionCard: View {
    let state: SessionActivity.ContentState
    let symbol: String
    let isRun: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(SessionWidget.light)
                    .frame(width: 44, height: 44).background(.white.opacity(0.12), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.distance ?? state.title).font(.strong).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    Text(state.distance == nil ? state.line : "\(state.title), \(state.line)").font(.footnote).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SessionClock(state: state).font(.title.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 116, alignment: .trailing)
            }
            if let progress = state.progress { SessionBar(progress: progress) }
            SessionButtons(state: state, isRun: isRun)
        }
        .padding(16)
        .foregroundStyle(.white)
        // The system cuts off what is higher than this leaves room for.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// What can be done without unlocking: the next set, also before the rest is over, or a longer rest.
struct SessionButtons: View {
    let state: SessionActivity.ContentState
    let isRun: Bool

    var body: some View {
        if state.isHolding {
            button(String(localized: "Stop early"), .log)
        } else if state.isResting {
            // Two of them have room for "Set done", and one by itself for how many reps too.
            HStack(spacing: 10) { button(String(localized: "+30s"), .more); if let title = state.button { button(String(title.prefix { $0 != "," }), .log) } }
        } else if let title = state.button {
            if isRun { button(title, state.isPaused ? .resume : .pause, isMain: state.isPaused) } else { button(title, .log, isMain: true) }
        }
    }

    private func button(_ title: String, _ move: SessionIntent.Move, isMain: Bool = false) -> some View {
        Button(intent: SessionIntent(move)) {
            Text(title).font(.strong).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(isMain ? Color(red: 0.07, green: 0.08, blue: 0.2) : .white)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(isMain ? SessionWidget.light : .white.opacity(0.16), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

/// How far along something is.
struct SessionBar: View {
    let progress: Double
    var color = SessionWidget.light
    var track = Color.white.opacity(0.18)

    var body: some View {
        Capsule().fill(track).frame(height: 5)
            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(color).frame(width: max(5, g.size.width * min(1, progress))).widgetAccentable() } }
    }
}

struct SessionClock: View {
    let state: SessionActivity.ContentState

    var body: some View {
        Group {
            if let ends = [state.holdEnds, state.restEnds].compactMap(\.self).first(where: { $0 > .now }) {
                Text(timerInterval: Date.now...ends, countsDown: true)
            } else if let since = state.runningSince {
                Text(timerInterval: since...since.addingTimeInterval(86_400), countsDown: false)
            } else {
                Text(state.frozen ?? String(localized: "Go"))
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
    }
}
