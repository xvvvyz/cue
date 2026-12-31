import Foundation
import Observation
import SwiftUI
import WidgetKit

/// The app's one source of truth: the last snapshot from the server, with what the
/// person has done since laid over it. It all works offline and catches up later.
@MainActor @Observable
final class Store {
    static let shared = Store()

    private(set) var snapshot: Snapshot? { didSet { relight() } }
    private(set) var tasks: [CueTask] = []
    private(set) var now = Moment(Date()) { didSet { relight() } }
    private(set) var isOffline = false
    /// The last thing done, for a few seconds, so it can be taken back.
    private(set) var justDid: CueTask?
    private(set) var isPaired: Bool
    /// The server a link led here for.
    private(set) var offered: Offer?
    /// Medals nobody has seen yet, to be handed over once nothing is in front.
    private(set) var newMedals: [Rewards.Medal] = []
    /// A failure the person should see, from something they just asked for.
    var problem: String?
    /// The minute being looked at with the sun, instead of now.
    var glance: Int? { didSet { relight() } }
    /// The hour being looked at, which is now unless the sun has been moved. Kept, as much of the page asks for it.
    private(set) var sky = Sky(minute: 720, daylight: Daylight(wake: 390, bed: 1335))
    /// By itself, as it stays the same for longer than the rest of the sky.
    private(set) var tone = Sky(minute: 720, daylight: Daylight(wake: 390, bed: 1335)).tone
    /// Roughly where the phone is, for the sun.
    var place: Place? = Files.read(Place.self, "place.json") {
        didSet {
            guard place != oldValue else { return }
            relight()
            Files.write(place, "place.json")
            showOnWidgets()
        }
    }
    /// The workout that was started and not finished, whether or not its page is open.
    var underWay: String?
    /// A sheet or a session is over the page.
    var isCovered = false
    /// The box to say something in is over a sheet.
    var isAsking = false
    /// A task to open, from a widget, or "say" for the box to say something in.
    var opening: String?
    /// What was being said to Cue and not sent, by what it is about. The words also outlive the app.
    var drafts = (Files.read([String: String].self, draftsFile) ?? [:]).mapValues { Draft(text: $0) } {
        didSet { Files.write(drafts.mapValues(\.text), Self.draftsFile) }
    }
    private static let draftsFile = "drafts.json"
    /// The kitchen, as photographed during setup. Kept here so a failed try does not lose them.
    var kitchen = Attachments()
    /// Their lifting program, as photos or files, likewise.
    var program = Attachments()

    /// Looking around with made-up data, without a server.
    private var demo: Demo?
    private var outbox: [Action] = []
    @ObservationIgnored private var board: Board?
    @ObservationIgnored private var flushing: Task<Void, Never>?
    @ObservationIgnored private var justDidTimer: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lingering: (Task<Void, Never>, UIBackgroundTaskIdentifier)?
    /// Requests on their way that the person is waiting for.
    @ObservationIgnored private var asking = 0

    private init() {
        let demo = Files.read(Demo.self, Self.demoFile)
        isPaired = demo != nil || (Keychain.token != nil && UserDefaults.standard.string(forKey: "server") != nil)
        self.demo = demo
        if !isPaired { Self.forget() }
        snapshot = Files.read(Snapshot.self, "snapshot.json")
        answer = snapshot?.news.map { Answer(news: $0) }
        outbox = Files.read([Action].self, "outbox.json") ?? []
        rebuild()
        lookForMedals()
    }

    /// What to do now. A workout in the middle of it stays that, whatever else has come due.
    var focus: Focus? {
        if let task = tasks.first(where: { $0.id == underWay }), task.status == .todo { return Focus(task: task, isDue: true) }
        return tasks.focus(at: now)
    }
    /// What the button of a task says.
    func action(_ task: CueTask) -> LocalizedStringResource { task.id == underWay ? "Continue" : task.action }
    func plans(_ part: Part) -> Bool { snapshot?.profile?.plans(part) ?? true }
    var eaten: Macros { tasks.eaten(on: now.day) }
    /// Without what was just taken out, whether or not the server knows.
    var kitchenStock: [Stock] {
        let gone = Set(outbox.filter { $0.op == "stock" && $0.amount == 0 }.compactMap(\.key))
        return (snapshot?.kitchen ?? []).filter { !gone.contains($0.key) }
    }
    var isDemo: Bool { demo != nil }
    var isImperial: Bool { snapshot?.profile?.isImperial ?? (Locale.current.measurementSystem != .metric) }

    // MARK: Doing things

    func perform(_ action: Action) {
        if let done = tasks.first(where: { $0.id == action.task }), action.op == "done" {
            justDid = done
            justDidTimer?.cancel()
            justDidTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { withAnimation(.smooth) { self?.justDid = nil } }
            }
        } else if action.op == "undo" {
            justDid = nil
        }
        outbox.append(action)
        Files.write(outbox, "outbox.json")
        rebuild()
        remind()
        if !isDemo { AppleHealth.shared.record(action) }
        Task { await flush() }
    }

    /// Takes over what was ticked off on a widget.
    func collect() async {
        for (url, action) in Board.waiting() {
            try? FileManager.default.removeItem(at: url)
            if tasks.first(where: { $0.id == action.task })?.status == .todo { perform(action) }
        }
        await flush()
    }

    func done(_ task: CueTask) { perform(Action(op: "done", task: task.id)) }
    func undo(_ task: CueTask) { perform(Action(op: "undo", task: task.id)) }
    func move(_ task: CueTask, to minute: Int) { perform(Action(op: "move", task: task.id, minute: minute)) }

    /// Comes back once everything done so far is sent, or could not be, whoever began sending it.
    func flush() async {
        if flushing == nil, !outbox.isEmpty {
            flushing = Task {
                await sendOutbox()
                flushing = nil
            }
        }
        await flushing?.value
    }

    private func sendOutbox() async {
        while !outbox.isEmpty {
            let sending = outbox
            do {
                let new: Snapshot? = try await call("POST", "act", encode(["actions": sending]))
                sent(sending)
                adopt(new)
            } catch APIError.refused {
                // It will never be accepted, so it must not hold up what comes after.
                sent(sending)
            } catch is CancellationError {
                return
            } catch {
                isOffline = true
                return
            }
        }
    }

    private func sent(_ actions: [Action]) {
        let ids = Set(actions.map(\.id))
        outbox.removeAll { ids.contains($0.id) }
        Files.write(outbox, "outbox.json")
    }

    // MARK: Staying current

    /// Runs while the app is on screen: the clock, and the server, often while it is working on something.
    func start() {
        stopLingering()
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                await self.refresh()
                try? await Task.sleep(for: .seconds(self.snapshot?.busy != nil ? 2 : 20))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// The server is working on something, or is still being asked to.
    private var isWaiting: Bool { asking > 0 || snapshot?.busy != nil }

    /// Refreshes until the server is done, and the reminders that come of it are in place.
    func catchUp() async {
        await refresh()
        while isWaiting, (try? await Task.sleep(for: .seconds(2))) != nil { await refresh() }
        await Notifications.settled()
    }

    /// Stays awake a little after the app is left. A phone that is put away right after a
    /// receipt then still learns of the reminder that comes from it.
    func linger() {
        guard isPaired, !isDemo, lingering == nil, isWaiting || !outbox.isEmpty else { return }
        let work = Task {
            await catchUp()
            if !Task.isCancelled { stopLingering() }
        }
        lingering = (work, UIApplication.shared.beginBackgroundTask { [weak self] in self?.stopLingering() })
    }

    private func stopLingering() {
        guard let (work, id) = lingering else { return }
        lingering = nil
        work.cancel()
        UIApplication.shared.endBackgroundTask(id)
    }

    private func tick() {
        let moment = Moment(Date())
        if moment != now { withAnimation(.smooth) { now = moment } }
    }

    func refresh() async {
        guard isPaired else { return }
        await collect()
        do {
            let revision = snapshot?.revision ?? ""
            let new: Snapshot? = try await call("GET", "state?revision=\(revision)")
            isOffline = false
            adopt(new)
        } catch APIError.unpaired {
            unpair()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            isOffline = true
        }
    }

    /// Medals for what was done long before are not news, so with `isHistory` nothing is said of them.
    private func adopt(_ new: Snapshot?, isHistory: Bool = false) {
        guard let new else { return }
        isOffline = false
        withAnimation(.smooth) {
            // Once only, so that what was swiped away stays away. Where they are now is where they asked, or the nearest to it.
            if new.news?.id != snapshot?.news?.id { answer = new.news.map { Answer(news: $0, sheet: hearing.last) } }
            snapshot = new
            rebuild()
        }
        if new.ready { kitchen = Attachments(); program = Attachments() }
        Files.write(new, "snapshot.json")
        lookForMedals(areOld: isHistory)
        remind()
    }

    /// Nobody needs to hear that a made-up person's lunch is ready.
    private func remind() { Notifications.schedule(isDemo ? [] : tasks) }

    private static let seenFile = "medals.json"

    private func lookForMedals(areOld: Bool = false) {
        guard let earned = snapshot?.rewards?.earned else { return }
        guard let seen = Files.read(Set<String>.self, Self.seenFile) else {
            // A phone that is new here has nothing to catch up on.
            Files.write(Set(earned.map(\.id)), Self.seenFile)
            return
        }
        let new = earned.filter { !seen.contains($0.id) }
        guard areOld else { newMedals = new; return }
        // One that was waiting to be shown still is.
        Files.write(seen.union(new.map(\.id)).subtracting(newMedals.map(\.id)), Self.seenFile)
    }

    /// Hands the new medals over, once.
    func takeMedals() -> [Rewards.Medal] {
        let new = newMedals
        newMedals = []
        Files.write((Files.read(Set<String>.self, Self.seenFile) ?? []).union(new.map(\.id)), Self.seenFile)
        return new
    }

    private func relight() {
        let minute = glance ?? now.minute
        let new = Sky(minute: minute, daylight: daylight ?? Daylight(wake: wake, bed: bed), share: share(of: minute))
        if new != sky { sky = new }
        if new.tone != tone { tone = new.tone }
    }

    private func rebuild() {
        now = Moment(Date())
        tasks = (snapshot?.tasks ?? []).applying(outbox, rack: snapshot?.program?.rack).map(\.inOurTime)
        showOnWidgets()
    }

    private func showOnWidgets() {
        let new = snapshot.flatMap { $0.ready ? $0 : nil }.map { s in
            Board(tasks: tasks.filter { $0.day >= now.day && Moment.days(from: now.day, to: $0.day) < 3 }, wake: s.wake ?? s.profile?.wake ?? 390, bed: s.bed ?? 1335, targets: s.targets, streak: s.rewards?.streak, place: place)
        }
        guard new != board else { return }
        board = new
        if let new { new.write() } else { Board.clear() }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// What Claude has to say, in one place only: the sheet it was asked in, or the page of the day.
    struct Answer {
        let news: News
        var sheet: UUID?
    }

    /// The last one, until it is swiped away.
    private(set) var answer: Answer?
    /// The open sheets that show answers, the one in front last.
    @ObservationIgnored private var hearing: [UUID] = []

    /// Gone here at once, whatever the connection is like.
    func dismissAnswer() {
        answer = nil
        Task { _ = await send("dismiss", [String: String]()) }
    }

    func hear(_ sheet: UUID) { hearing.append(sheet) }

    /// What it said has been read by the time it is closed.
    func stopHearing(_ sheet: UUID) {
        hearing.removeAll { $0 == sheet }
        if answer?.sheet == sheet { dismissAnswer() }
    }

    // MARK: Asking the server for something

    /// Sends a request that answers with a new snapshot. False, with `problem` set, when it did not work.
    @discardableResult
    func ask(_ path: String, _ body: some Encodable = [String: String]()) async -> Bool {
        asking += 1
        defer { asking -= 1 }
        do {
            let new: Snapshot? = try await call("POST", path, encode(body))
            adopt(new)
            if loop != nil { start() }
            return true
        } catch is CancellationError {
            return false
        } catch {
            problem = message(error)
            return false
        }
    }

    /// Asks for something that is not the snapshot. None when it did not work, which is said unless `quietly`.
    func fetch<T: Decodable>(_ path: String, _ body: (any Encodable)? = nil, wait: TimeInterval = 20, quietly: Bool = false) async -> T? {
        do {
            return try await call(body == nil ? "GET" : "POST", path, body.map { try encode($0) }, wait: wait)
        } catch {
            if !quietly, !(error is CancellationError), (error as? URLError)?.code != .cancelled { problem = message(error) }
            return nil
        }
    }

    /// Gets what a page shows anew, and keeps it for the next time the page opens.
    func renew<T: Codable>(_ shown: Binding<T?>, _ page: Kept) async {
        await flush()
        // The last week is there without the history.
        guard let new: T = await fetch(page.rawValue, quietly: shown.wrappedValue != nil || page == .history) else { return }
        withAnimation(.smooth) { shown.wrappedValue = new }
        Files.write(new, page.file)
    }

    /// Sends something nobody is waiting for, so a failure is only tried again later.
    func send(_ log: HealthLog, isHistory: Bool = false) async -> Bool {
        await flush()
        guard let new: Snapshot = try? await call("POST", isHistory ? "apple/history" : "apple", encode(log)) else { return false }
        adopt(new, isHistory: isHistory)
        return true
    }

    /// Likewise, for anything else.
    func send(_ path: String, _ body: some Encodable) async -> Bool {
        guard let new: Snapshot = try? await call("POST", path, encode(body)) else { return false }
        adopt(new)
        return true
    }

    func meet(_ offer: Offer) {
        leaveDemo()
        offered = offer
    }

    /// The link another phone can come in with.
    func invitation(code: String) -> URL? {
        guard let server = UserDefaults.standard.string(forKey: "server") else { return nil }
        var parts = URLComponents()
        parts.scheme = "cue"
        parts.host = "pair"
        parts.queryItems = [.init(name: "host", value: server), .init(name: "code", value: code)]
        return parts.url
    }

    /// True if the server wants a code first.
    func pair(host: String, code: String?) async -> Bool {
        struct Token: Codable { var token: String }
        defer { offered = nil }
        var address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        let isBare = !address.contains("://")
        if isBare { address = "https://" + address }
        guard URL(string: address)?.host() != nil else { problem = String(localized: "That address doesn’t look right."); return false }
        UserDefaults.standard.set(address, forKey: "server")
        do {
            let body = try encode(["name": UIDevice.current.name, "code": code].compactMapValues(\.self))
            var token: Token?
            do {
                token = try await call("POST", "pair", body)
            } catch let error as URLError where isBare && [.secureConnectionFailed, .cannotConnectToHost, .networkConnectionLost].contains(error.code) {
                // At home there is often no certificate. The phone itself only allows this on the network it is on.
                UserDefaults.standard.set(address.replacing("https://", with: "http://"), forKey: "server")
                token = try await call("POST", "pair", body)
            }
            guard let token else { return false }
            Keychain.token = token.token
            isPaired = true
            await refresh()
        } catch APIError.needsCode {
            return true
        } catch {
            problem = message(error)
        }
        return false
    }

    private static let demoFile = "demo.json"

    private static func newDemo() -> Demo? {
        Bundle.main.url(forResource: "demo", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? Demo($0, now: Moment(Date())) }
    }

    func startDemo() {
        guard let new = Self.newDemo() else { return }
        Self.forget()
        demo = new
        Files.write(new, Self.demoFile)
        adopt(new.snapshot)
        isPaired = true
    }

    /// Back to the first screen, to say where the server is.
    func leaveDemo() { if isDemo { unpair() } }

    /// Also how to leave a server for another one.
    func unpair() {
        Keychain.token = nil
        demo = nil
        isPaired = false
        isOffline = false
        snapshot = nil
        answer = nil
        outbox = []
        newMedals = []
        justDid = nil
        kitchen = Attachments()
        program = Attachments()
        drafts = [:]
        Self.forget()
        underWay = nil
        rebuild()
    }

    /// Nothing from one server belongs on the next.
    private static func forget() {
        for file in ["snapshot.json", "outbox.json", Lifting.file, seenFile, demoFile, draftsFile] + Kept.allCases.map(\.file) { Files.delete(file) }
        for key in ["setup", Voice.key, SetupView.agreed, AppleHealth.filled, AppleHealth.cycle] { UserDefaults.standard.removeObject(forKey: key) }
        Notifications.schedule([])
    }

    private func message(_ error: Error) -> String {
        if case APIError.refused(let text) = error { return text }
        if case APIError.failed(let text) = error { return text }
        return Self.unreachable
    }

    static var unreachable: String { String(localized: "Can’t reach your server. Is it on, and are you on its network?") }

    // MARK: HTTP

    private func encode(_ body: some Encodable) throws -> Data { try JSONEncoder().encode(body) }

    enum APIError: Error { case unpaired, needsCode, refused(String), failed(String) }

    /// In the demo, the phone answers itself.
    private func answer<T: Decodable>(_ path: String, _ body: Data?) throws -> T? {
        let before = demo
        // Every day starts anew, as made.
        if demo?.day != Moment(Date()).day, let new = Self.newDemo() { demo = new }
        defer { if demo != before { Files.write(demo, Self.demoFile) } }
        do { return try demo?.answer(path, body).map { try JSONDecoder().decode(T.self, from: $0) } } catch let no as Demo.Refusal { throw APIError.refused(no.text) }
    }

    private func call<T: Decodable>(_ method: String, _ path: String, _ body: Data? = nil, wait: TimeInterval = 20) async throws -> T? {
        if isDemo { return try answer(path, body) }
        guard let server = UserDefaults.standard.string(forKey: "server"), let url = URL(string: "\(server)/api/\(path)") else { throw APIError.unpaired }
        var request = URLRequest(url: url, timeoutInterval: (body?.count ?? 0) > 200_000 ? max(90, wait) : wait) // Photos, on a phone’s connection.
        request.httpMethod = method
        request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "x-timezone")
        // The one Cue is shown in, which what the server says should be in, too.
        request.setValue(Bundle.main.preferredLocalizations.first, forHTTPHeaderField: "x-language")
        let token = Keychain.token
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body
        }
        // What a server says once they have left it is nobody's any more.
        func isStillIt() -> Bool { UserDefaults.standard.string(forKey: "server") == server && Keychain.token == token }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw isStillIt() ? error : CancellationError() }
        guard isStillIt() else { throw CancellationError() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 204 { return nil }
        if (200..<300).contains(status) { return try JSONDecoder().decode(T.self, from: data) }
        let text = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? String(localized: "The server answered with an error (\(status)).")
        switch status {
        case 401: throw APIError.unpaired
        case 403: throw APIError.needsCode
        case 400: throw APIError.refused(text)
        // Anything else can come from what is in front of the server, and may be over in a minute.
        default: throw APIError.failed(text)
        }
    }
}

/// Where a server is, and the code to come in with if there is one.
struct Offer: Equatable {
    var host: String
    var code: String?
}
