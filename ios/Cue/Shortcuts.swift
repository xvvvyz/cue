import AppIntents

/// Says the one thing to do now, or what comes next.
struct NextIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s next"
    static let description = IntentDescription("The one thing to do now.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await Store.shared.refresh()
        return .result(dialog: "\(Store.shared.next)")
    }
}

/// Ticks off what is due, as the button on the page does.
struct DoneNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark it done"
    static let description = IntentDescription("Ticks off the thing to do now.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        await store.refresh()
        guard let focus = store.focus, focus.isDue else { return .result(dialog: "Nothing is due. \(store.next)") }
        // A workout or a shop is more than a tick, so those are for the app.
        guard !["lift", "run", "shop", "weigh"].contains(focus.task.kind) else { return .result(dialog: "Open Cue to finish \(focus.task.title).") }
        store.done(focus.task)
        await store.flush()
        await Notifications.settled()
        return .result(dialog: "Done. \(store.next)")
    }
}

/// Opens today's workout.
struct WorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Open my workout"
    static let description = IntentDescription("Today’s lift or run, ready to start.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard let task = store.tasks.first(where: { $0.day == store.now.day && $0.status == .todo && ["lift", "run"].contains($0.kind) }) else { return .result(dialog: "There is no workout left today.") }
        store.opening = task.id
        return .result(dialog: "\(task.title)")
    }
}

struct CueShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NextIntent(), phrases: ["What’s next in \(.applicationName)", "What should I do now in \(.applicationName)"], shortTitle: "What’s next", systemImageName: "sun.max")
        AppShortcut(intent: DoneNowIntent(), phrases: ["Mark it done in \(.applicationName)", "Done in \(.applicationName)"], shortTitle: "Mark it done", systemImageName: "checkmark.circle")
        AppShortcut(intent: WorkoutIntent(), phrases: ["Open my workout in \(.applicationName)", "Start my workout in \(.applicationName)"], shortTitle: "My workout", systemImageName: "figure.run")
        AppShortcut(intent: TellIntent(), phrases: ["Tell \(.applicationName) something"], shortTitle: "Tell Cue", systemImageName: "square.and.pencil")
    }
}

extension Store {
    /// "Next, at 6:30 PM: Salmon, rice and broccoli."
    fileprivate var next: String {
        guard let focus else { return String(localized: "Nothing left for now.") }
        return focus.isDue ? String(localized: "Now: \(focus.task.title).") : String(localized: "Next, at \(Format.clock(focus.task.minute)): \(focus.task.title).")
    }
}
