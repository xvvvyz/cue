import AppIntents
import Foundation

/// What the widgets show, left for them by the app in the folder they share.
struct Board: Codable, Equatable {
    var tasks: [CueTask]
    var wake: Int
    var bed: Int
    var targets: Macros?
    var streak: Rewards.Streak?
    /// For when the sun is up.
    var place: Place?

    private static let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.co.xvyz.cue")
    private static let file = folder?.appending(path: "board.json")
    private static let inbox = folder?.appending(path: "inbox")

    /// With whatever was ticked off on a widget and has not reached the app yet.
    static func read() -> Board? {
        guard let file, let data = try? Data(contentsOf: file), var board = try? JSONDecoder().decode(Board.self, from: data) else { return nil }
        board.tasks = board.tasks.applying(waiting().map(\.action))
        return board
    }

    func write() {
        guard let file = Self.file else { return }
        try? JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func clear() { if let file { try? FileManager.default.removeItem(at: file) } }

    func daylight(on day: String) -> Daylight? { place.flatMap { Daylight(day: day, at: $0) } }

    // MARK: From the widget to the app

    static func leave(_ action: Action) {
        guard let inbox else { return }
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try? JSONEncoder().encode(action).write(to: inbox.appending(path: action.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func waiting() -> [(url: URL, action: Action)] {
        guard let inbox, let urls = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return [] }
        return urls.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Action.self, from: $0) }.map { (url, $0) }
        }.sorted { $0.action.at < $1.action.at }
    }
}

/// The tick on a widget. As a live activity's intent it runs in the app, which tells the
/// server at once. Should it run in the widget instead, the app picks it up when it next can.
struct DoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark as done"
    static let isDiscoverable = false
    /// Set by the app: collects what the widgets left.
    @MainActor static var collect: (() async -> Void)?

    @Parameter(title: "Task") var task: String

    init() {}
    init(_ task: String) { self.task = task }

    @MainActor
    func perform() async throws -> some IntentResult {
        Board.leave(Action(op: "done", task: task))
        await Self.collect?()
        return .result()
    }
}
