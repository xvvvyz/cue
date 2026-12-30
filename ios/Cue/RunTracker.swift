import AVFoundation
import CoreLocation
import Observation

/// Records a run: the phone's position, kept coming while it is locked in a pocket,
/// fed to a `RunRecorder` and saved as it goes. On a treadmill there is only the clock.
@MainActor @Observable
final class RunTracker: NSObject, CLLocationManagerDelegate {
    private static let file = "run.json"
    /// The run that is on, for the buttons on the lock screen.
    private(set) static weak var active: RunTracker?
    static var hasSaved: Bool { Files.read(Saved.self, file) != nil }

    private struct Saved: Codable {
        var task: String?
        var name: String
        var recorder: RunRecorder
        var treadmill: Bool?
    }

    enum Signal { case waiting, denied, vague, good }

    private(set) var recorder: RunRecorder?
    private(set) var signal: Signal = .waiting
    private(set) var task: String?
    private(set) var isOnTreadmill = false
    private(set) var name = String(localized: "Run")
    private(set) var now = Date()
    private(set) var haptic = 0

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let live = LiveSession(kind: "run")
    @ObservationIgnored private let voice = Voice()
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var savedAt = Date.distantPast
    @ObservationIgnored private var shownAt = Date.distantPast
    @ObservationIgnored private var imperial = true
    /// What begins as soon as the phone may say where it is.
    @ObservationIgnored private var coming: (task: CueTask, detail: RunDetail)?
    @ObservationIgnored private var isOpen = false
    /// Only roughly where the phone is, to within kilometers, which makes no run.
    private var isVague: Bool { manager.accuracyAuthorization == .reducedAccuracy }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        // Not while it is on, when the page that has it is only drawn again.
        if Self.active == nil, let saved = Files.read(Saved.self, Self.file) {
            recorder = saved.recorder
            task = saved.task
            name = saved.name
            isOnTreadmill = saved.treadmill == true
        }
    }

    /// Begins the run, at once on a treadmill and otherwise when there is leave to follow it. One that was on goes on.
    func open(task: CueTask?, detail: RunDetail?, imperial: Bool) {
        guard !isOpen else { return }
        isOpen = true
        self.imperial = imperial
        if recorder == nil, let task, let detail {
            if detail.treadmill == true { return begin(task, detail) }
            coming = (task, detail)
        }
        // The belt went on without the app, and so did the clock.
        if isOnTreadmill {
            if Voice.isOn { voice.stayAwake() }
            return keepGoing()
        }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: signal = .denied
        default: look()
        }
        // The app was closed mid-run: it comes back paused.
        if let r = recorder {
            let stoppedAt = r.lastSeen
            recorder?.pause(now: stoppedAt)
            keepGoing()
        }
    }

    private func look() {
        signal = isVague ? .vague : .waiting
        manager.startUpdatingLocation()
        if !isVague, let coming { begin(coming.task, coming.detail) }
    }

    private func begin(_ task: CueTask, _ detail: RunDetail) {
        coming = nil
        isOnTreadmill = detail.treadmill == true
        self.task = task.id
        name = task.title
        recorder = RunRecorder(steps: detail.steps, splitMeters: Format.unitMeters(imperial), half: .init(of: detail, minutes: task.minutes, onTreadmill: isOnTreadmill), onBelt: isOnTreadmill && detail.hasBelt)
        if isOnTreadmill, Voice.isOn { voice.stayAwake() }
        if detail.steps.count > 1 || recorder?.belt != nil { handle([.step(0)]) } else { haptic += 1 }
        keepGoing()
        alert()
    }

    private func keepGoing() {
        Self.active = self
        if isOnTreadmill { manager.stopUpdatingLocation() } else {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
        }
        save()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.now = .now
                let events = self.recorder?.advance(at: .now) ?? []
                self.handle(events)
                // Said here, so not once more by an alert.
                if self.isOnTreadmill, !events.isEmpty { self.save(); self.alert() }
                self.show()
            }
        }
    }

    func pause() { recorder?.pause(); haptic += 1; changed() }
    func resume() { recorder?.resume(); haptic += 1; changed() }

    /// On to the next part of a run whose distance the phone cannot know.
    func skip() { handle(recorder?.skip() ?? []); changed() }

    /// They set the treadmill to something else than planned.
    func set(_ belt: Belt) { recorder?.set(belt); changed() }

    /// They did something to it, so what was planned to be told may no longer be true.
    @discardableResult
    private func changed() -> Task<Void, Never>? {
        save()
        alert()
        return show(force: true)
    }

    /// Pause or resume from the lock screen, which does not know that the app was closed mid-run.
    static func wake(resuming: Bool) async {
        let old = RunTracker()
        guard let recorder = old.recorder else { return LiveSession.endAll() }
        old.imperial = Store.shared.isImperial
        // Without a position it only takes a clock to go on. Outdoors it stands since the last one.
        if !old.isOnTreadmill { old.recorder?.pause(now: recorder.lastSeen) } else if resuming { old.recorder?.resume() } else { old.recorder?.pause() }
        await old.changed()?.value
    }

    /// Ends the run and hands over what was recorded.
    func finish() -> RunResult? {
        recorder?.pause()
        let result = recorder.map { $0.result(now: $0.lastSeen) }
        stop()
        return result
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        recorder = nil
        isOnTreadmill = false
        Files.delete(Self.file)
        live.end()
        voice.stop()
        Notifications.sessionAlerts([])
    }

    // MARK: Position

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map {
            Fix(at: $0.timestamp, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, altitude: $0.altitude, accuracy: $0.horizontalAccuracy)
        }
        MainActor.assumeIsolated {
            guard !isOnTreadmill else { return }
            for fix in fixes {
                signal = isVague ? .vague : fix.accuracy >= 0 && fix.accuracy <= 30 ? .good : .waiting
                handle(recorder?.add(fix) ?? [])
            }
            if recorder != nil, Date.now.timeIntervalSince(savedAt) > 15 { save() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard !isOnTreadmill else { return }
            switch self.manager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse: look()
            case .denied, .restricted: signal = .denied
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    // MARK: Telling

    private func handle(_ events: [RunRecorder.Event]) {
        for event in events {
            guard let (title, body) = words(for: event, at: .now) else { show(force: true); continue }
            haptic += 1
            if Voice.isOn { voice.say("\(title). \(body)") }
        }
    }

    /// The same as alerts, for if the app was put to sleep after all, by a call for one. A moment late: awake, it has said it by then and takes them back.
    private func alert() {
        guard isOnTreadmill, Voice.isOn, let recorder else { return }
        Notifications.sessionAlerts(recorder.ahead(from: .now).enumerated().compactMap { i, next in
            guard let (title, body) = words(for: next.event, at: next.at) else { return nil }
            return .init(id: Notifications.runAlert(i), at: next.at + 3, title: title, body: body, canLog: false)
        })
    }

    /// What there is to tell of an event.
    private func words(for event: RunRecorder.Event, at time: Date) -> (title: String, body: String)? {
        guard let recorder else { return nil }
        switch event {
        case .split(let n, let seconds): return (imperial ? Format.count(n, "1 mile", "\(n) miles") : Format.count(n, "1 kilometer", "\(n) kilometers"), spoken(seconds))
        case .halfway: return (String(localized: "Halfway"), spoken(recorder.seconds(at: time)))
        case .step(let i):
            let step = recorder.steps[i], isNew = !recorder.steps[..<i].contains { $0.cue == step.cue }
            guard recorder.laps != nil, let belt = step.belt else { return (step.label, step.cue) }
            // How to go about it is said once. There is less time for it here.
            return (step.label, Format.sentences([spoken(belt, after: i > 0 ? recorder.steps[i - 1].belt : nil), isNew ? step.cue : ""]))
        case .soon(let i):
            guard let belt = recorder.steps[i].belt else { return nil }
            return (String(localized: "In \(Int(RunRecorder.notice)) seconds"), spoken(belt, after: recorder.steps[i - 1].belt))
        case .stepsDone: return (String(localized: "That’s the run"), String(localized: "Finish when you’re ready."))
        case .still, .moving: return nil
        }
    }

    /// "7.9 miles an hour", and the incline when that has to change too.
    private func spoken(_ belt: Belt, after old: Belt?) -> String {
        let n = Format.number((Double(Format.belt(belt.speed, imperial: imperial)) ?? 0))
        let speed = imperial ? String(localized: "\(n) miles an hour") : String(localized: "\(n) kilometers an hour")
        return old?.incline == belt.incline ? speed : String(localized: "\(speed), incline \(Format.number(belt.incline))%")
    }

    private func spoken(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return Format.count(s / 60, "1 minute", "\(s / 60) minutes") + (s % 60 == 0 ? "" : " \(s % 60)")
    }

    private func save() {
        guard let recorder else { return }
        savedAt = .now
        Files.write(Saved(task: task, name: name, recorder: recorder, treadmill: isOnTreadmill), Self.file)
    }

    @discardableResult
    private func show(force: Bool = false) -> Task<Void, Never>? {
        guard let r = recorder, force || Date.now.timeIntervalSince(shownAt) > 5 else { return nil }
        shownAt = .now
        let moving = r.state == .running
        let seconds = r.seconds(at: .now)
        let step = r.steps.count > 1 ? r.step?.label : nil, still = moving ? nil : String(localized: "Paused")
        return live.update(.init(
            title: step ?? still ?? name,
            line: isOnTreadmill ? (step == nil ? nil : still) ?? r.belt.map { Format.belt($0, imperial: imperial) } ?? String(localized: "On a treadmill") : Format.rate(r.averagePace(at: .now), imperial: imperial),
            distance: isOnTreadmill && r.laps == nil ? nil : Format.length(r.meters, imperial: imperial),
            restEnds: nil, runningSince: moving ? Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - seconds).rounded()) : nil, frozen: moving ? nil : Format.timer(seconds), button: r.state == .paused ? String(localized: "Resume") : String(localized: "Pause"), isPaused: r.state == .paused
        ))
    }
}

/// Speaks over music, which dips and comes back.
@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    /// Whether they want to be talked to on a run.
    static let key = "runVoice"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private let synthesizer = AVSpeechSynthesizer()
    /// Silence under the music, while the app has to go on with the phone locked and there is no position to keep it going.
    private var hush: AVAudioPlayer?
    private var calls: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Until `stop`.
    func stayAwake() {
        guard hush == nil else { return }
        hush = try? AVAudioPlayer(data: Self.silence)
        hush?.numberOfLoops = -1
        keepQuiet()
        // After a phone call it is up to the app to go on.
        calls = Task { [weak self] in
            for await note in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification).map({ $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt }) where note == AVAudioSession.InterruptionType.ended.rawValue {
                self?.keepQuiet()
            }
        }
    }

    private func keepQuiet() {
        guard let hush else { return }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, options: .mixWithOthers)
        try? audio.setActive(true)
        hush.play()
    }

    /// A second of nothing, as a sound file: 8000 samples of one byte, where 128 is the middle.
    private static let silence: Data = {
        func bytes(_ n: UInt32, _ count: Int = 4) -> [UInt8] { (0..<count).map { UInt8(n >> (8 * $0) & 255) } }
        let count: UInt32 = 8000
        return Data(Array("RIFF".utf8) + bytes(36 + count) + Array("WAVEfmt ".utf8) + bytes(16) + bytes(1, 2) + bytes(1, 2) + bytes(count) + bytes(count) + bytes(1, 2) + bytes(8, 2) + Array("data".utf8) + bytes(count)) + Data(repeating: 128, count: Int(count))
    }()

    func say(_ text: String) {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? audio.setActive(true)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func stop() {
        calls?.cancel()
        hush?.stop()
        let wasAwake = hush != nil
        hush = nil
        if !synthesizer.stopSpeaking(at: .word), wasAwake { letMusicBack() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in if !self.synthesizer.isSpeaking { self.letMusicBack() } }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { Task { @MainActor in self.letMusicBack() } }

    private func letMusicBack() {
        hush?.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        keepQuiet()
    }
}
