import Foundation
import UserNotifications

/// Reminders for what is coming, set on the phone from the plan it already has, so
/// they arrive with no connection. Each can be answered without opening the app.
@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifications()
    private static let center = UNUserNotificationCenter.current()
    private static var scheduled: [String]?
    private static var scheduling: Task<Void, Never>?

    func setUp() {
        Self.center.delegate = self
        let done = UNNotificationAction(identifier: "done", title: String(localized: "Done"))
        let later = UNNotificationAction(identifier: "later", title: String(localized: "In 30 minutes"))
        Self.center.setNotificationCategories([
            UNNotificationCategory(identifier: "quick", actions: [done, later], intentIdentifiers: []),
            UNNotificationCategory(identifier: "set", actions: [UNNotificationAction(identifier: "log", title: String(localized: "Set done"))], intentIdentifiers: []),
            UNNotificationCategory(identifier: "open", actions: [later], intentIdentifiers: []),
        ])
    }

    static func ask() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        schedule(Store.shared.tasks)
    }

    static func schedule(_ tasks: [CueTask]) {
        let coming = tasks.filter { $0.status == .todo }.compactMap { t in
            Moment.date(day: t.day, minute: t.minute).map { (t, $0) }
        }.filter { $0.1 > .now }.prefix(48)
        let key = coming.map { "\($0.0.id)\($0.0.minute)\($0.0.title)\($0.0.note)" }
        guard key != scheduled else { return }
        scheduled = key
        // Only the plan's own: a rest timer that is running stays.
        scheduling?.cancel()
        scheduling = Task {
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("task:") })
            for (task, date) in coming where !Task.isCancelled {
                let content = UNMutableNotificationContent()
                content.title = task.title
                content.body = if case .lift(let d) = task.detail { d.exercises.map(\.name).joined(separator: ", ") } else { Format.glued(task.note) }
                content.sound = task.kind == "wake" ? nil : .default
                content.categoryIdentifier = ["lift", "run", "shop", "weigh", "stretch"].contains(task.kind) ? "open" : "quick"
                content.userInfo = ["task": task.id]
                content.threadIdentifier = "cue"
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                try? await center.add(UNNotificationRequest(identifier: "task:\(task.id)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
        // What is done no longer needs its reminder on the lock screen.
        let settled = tasks.filter { $0.status != .todo }.map { "task:\($0.id)" }
        center.removeDeliveredNotifications(withIdentifiers: settled)
    }

    /// Waits until the reminders are in place, before the system puts the app back to sleep.
    static func settled() async { await scheduling?.value }

    /// What to be told during a workout, and when.
    struct Alert { var id: String; var at: Date; var title: String; var body: String; var canLog: Bool }

    /// A run has one for each part of it, by number. The phone keeps no more than 64 of all kinds.
    nonisolated static func runAlert(_ n: Int) -> String { "run:\(n)" }
    private static let mostRunAlerts = 64

    /// In place of the ones before. They come through a Focus, and a set can be ticked off on them.
    /// One that is going off right now is left to.
    static func sessionAlerts(_ alerts: [Alert], leaving due: String? = nil) {
        let old: [String] = (["rest", "hold"] + (0..<mostRunAlerts).map(runAlert)).filter { $0 != due }
        center.removePendingNotificationRequests(withIdentifiers: old)
        center.removeDeliveredNotifications(withIdentifiers: old)
        for alert in alerts.prefix(mostRunAlerts) where alert.at > .now {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = UNNotificationSound(named: UNNotificationSoundName("chime.wav"))
            content.interruptionLevel = .timeSensitive
            content.relevanceScore = 1
            content.threadIdentifier = "workout"
            if alert.canLog { content.categoryIdentifier = "set" }
            center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.at.timeIntervalSinceNow), repeats: false)))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler finish: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["task"] as? String
        let action = response.actionIdentifier
        // Called once, on the main thread, where the system wants it.
        nonisolated(unsafe) let finish = finish
        Task { @MainActor in
            if action == "log" { await Lifting.act(.log) }
            let store = Store.shared
            if let task = store.tasks.first(where: { $0.id == id }), task.status == .todo {
                if action == "done" { store.done(task) }
                if action == "later" { store.move(task, to: Moment(.now).minute + 30) }
            }
            await store.flush()
            await Self.settled()
            finish()
        }
    }

    /// On screen the app already shows it. A rest or a held set that is over still sounds.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler finish: @escaping (UNNotificationPresentationOptions) -> Void) {
        finish(["rest", "hold"].contains(notification.request.identifier) ? [.sound] : [])
    }
}
