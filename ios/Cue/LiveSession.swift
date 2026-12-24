import ActivityKit
import AVFoundation
import Foundation

/// Keeps a lifting session where it is needed with the phone locked: on disk, on the lock
/// screen, and in the alerts for when a rest or a held set is over.
@MainActor
enum Lifting {
    static let file = "lift.json"
    private static let live = LiveSession(kind: "lift")
    /// The page, while it is open, to show what was done on the lock screen.
    static var changed: ((LiftSession) -> Void)?

    @discardableResult
    static func show(_ s: LiftSession, after old: LiftSession) -> Task<Void, Never>? {
        Files.write(s, file)
        Store.shared.underWay = s.isStarted ? s.task : nil
        if old.restEnds != s.restEnds || old.hold != s.hold { alert(s, leaving: s.hold == nil && old.hold.map { $0.ends <= .now } == true ? "hold" : nil) }
        return live.update(state(s))
    }

    /// Once a countdown is over.
    static func refresh(_ s: LiftSession) { live.update(state(s), force: true) }

    /// Pressed on the lock screen or on an alert. Every change is on disk, so the page need not be open.
    static func act(_ move: SessionIntent.Move) async {
        guard let old = Files.read(LiftSession.self, file) else { return }
        var s = old
        s.settle()
        switch move {
        case .log: s.log()
        case .more: s.restEnds = max(.now, s.restEnds ?? .now).addingTimeInterval(30)
        case .pause, .resume: return
        }
        let shown = show(s, after: old)
        changed?(s)
        await shown?.value
    }

    static func end() {
        Files.delete(file)
        Store.shared.underWay = nil
        Notifications.sessionAlerts([])
        live.end()
    }

    private static func alert(_ s: LiftSession, leaving due: String?) {
        var alerts: [Notifications.Alert] = []
        var after = s
        if let hold = s.hold {
            // What will be true once it is over, since the app may be asleep by then.
            after.settle(now: hold.ends)
            alerts.append(.init(id: "hold", at: hold.ends, title: String(localized: "Time"), body: after.isDone ? String(localized: "That was the last set") : after.restEnds.map { String(localized: "Rest for \(Format.timer($0.timeIntervalSince(hold.ends)))") } ?? String(localized: "Next is \(after.entries[after.current].plan.name)"), canLog: false))
        }
        if let ends = after.restEnds {
            let e = after.entries[after.current]
            alerts.append(.init(id: "rest", at: ends, title: String(localized: "Rest is over"), body: "\(e.plan.name), \(line(after))", canLog: !e.plan.timed))
        }
        Notifications.sessionAlerts(alerts, leaving: due)
    }

    /// "Set 2 of 5, 165 lb".
    private static func line(_ s: LiftSession) -> String {
        let e = s.entries[s.current]
        let set = e.isWarming ? String(localized: "Warm-up \(e.warmed + 1) of \(e.warmups.count)") : e.next.map { String(localized: "Set \($0 + 1) of \(e.sets.count)") } ?? String(localized: "Done")
        return e.weight > 0 ? "\(set), \(Format.number(e.loaded)) \(s.unit)" : set
    }

    private static func state(_ s: LiftSession) -> SessionActivity.ContentState {
        let e = s.entries[s.current]
        var after = s
        if let hold = s.hold { after.settle(now: hold.ends) }
        let isTimed = e.plan.timed && !e.isWarming
        return .init(
            title: s.isDone ? String(localized: "All sets done") : e.plan.name, line: s.isDone ? String(localized: "Open Cue to finish") : line(s), distance: nil,
            holdEnds: s.hold?.ends, restEnds: after.restEnds, runningSince: nil, frozen: s.isDone ? "" : String(localized: "Go"),
            progress: s.entries.map(\.share).reduce(0, +) / Double(max(1, s.entries.count)),
            button: s.isDone || (e.isDone && s.hold == nil) ? nil : isTimed ? String(localized: "Start \(e.goal) s") : e.isWarming ? String(localized: "Warm-up done") : String(localized: "Set done, \(e.goal) reps")
        )
    }
}

/// A workout on the lock screen and in the Dynamic Island, there until it is finished.
@MainActor
final class LiveSession {
    private let kind: String
    private var activity: Activity<SessionActivity>?
    private var last: SessionActivity.ContentState?

    init(kind: String) { self.kind = kind }

    @discardableResult
    func update(_ state: SessionActivity.ContentState, force: Bool = false) -> Task<Void, Never>? {
        // Swiped away, or the system's eight hours are up: it comes back with the next set.
        if let activity, activity.activityState == .dismissed || activity.activityState == .ended { self.activity = nil; last = nil }
        guard force || state != last, ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
        last = state
        let content = ActivityContent(state: state, staleDate: state.changes, relevanceScore: 100)
        // One from before the app was closed goes on.
        if activity == nil { activity = Activity<SessionActivity>.activities.first { $0.attributes.kind == kind && ($0.activityState == .active || $0.activityState == .stale) } }
        guard let activity else {
            Self.endAll()
            activity = try? Activity.request(attributes: SessionActivity(kind: kind), content: content)
            return nil
        }
        return Task { [id = activity.id] in await Self.send(content, to: id) }
    }

    func end() {
        activity = nil
        last = nil
        Self.endAll()
    }

    /// There is one workout at a time.
    static func endAll() {
        for id in Activity<SessionActivity>.activities.map(\.id) { Task { await finish(id) } }
    }

    // By name, since the activity itself stays on the main thread.
    private nonisolated static func send(_ content: ActivityContent<SessionActivity.ContentState>, to id: String) async {
        await Activity<SessionActivity>.activities.first { $0.id == id }?.update(content)
    }
    private nonisolated static func finish(_ id: String) async {
        await Activity<SessionActivity>.activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
    }
}

/// Two soft notes, over whatever is playing. The same as the alerts have.
@MainActor
enum Chime {
    private static let player = Bundle.main.url(forResource: "chime", withExtension: "wav").flatMap { try? AVAudioPlayer(contentsOf: $0) }

    static func play() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        player?.currentTime = 0
        player?.play()
    }
}
