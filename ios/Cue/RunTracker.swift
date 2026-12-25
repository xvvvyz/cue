import AVFoundation
import CoreLocation
import Observation

/// Records a run: the phone's position, kept coming while it is locked in a pocket,
/// fed to a `RunRecorder` and saved as it goes.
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
    }

    enum Signal { case waiting, denied, vague, good }

    private(set) var recorder: RunRecorder?
    private(set) var signal: Signal = .waiting
    private(set) var task: String?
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
    /// Only roughly where the phone is, to within kilometers, which makes no run.
    private var isVague: Bool { manager.accuracyAuthorization == .reducedAccuracy }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        if let saved = Files.read(Saved.self, Self.file) {
            recorder = saved.recorder
            task = saved.task
            name = saved.name
        }
    }

    /// Looks for satellites while the start screen is up, so the run begins with a good fix.
    func warmUp(imperial: Bool) {
        self.imperial = imperial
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
    }

    func begin(task: CueTask?, steps: [RunDetail.Step]) {
        self.task = task?.id
        name = task?.title ?? String(localized: "Run")
        recorder = RunRecorder(steps: steps, splitMeters: Format.unitMeters(imperial))
        haptic += 1
        if steps.count > 1, let first = steps.first { voice.say("\(first.label). \(first.cue)") }
        keepGoing()
    }

    private func keepGoing() {
        Self.active = self
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        save()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.now = .now
                self.handle(self.recorder?.advance(at: .now) ?? [])
                self.show()
            }
        }
    }

    func pause() { recorder?.pause(); haptic += 1; save(); show(force: true) }
    func resume() { recorder?.resume(); haptic += 1; save(); show(force: true) }

    /// The app was closed mid-run, which the lock screen does not know until something is pressed on it.
    static func freeze() async {
        let old = RunTracker()
        guard let recorder = old.recorder else { return LiveSession.endAll() }
        old.imperial = Store.shared.isImperial
        old.recorder?.pause(now: recorder.lastSeen)
        old.save()
        await old.show(force: true)?.value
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
        Files.delete(Self.file)
        live.end()
        voice.stop()
    }

    // MARK: Position

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map {
            Fix(at: $0.timestamp, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, altitude: $0.altitude, accuracy: $0.horizontalAccuracy)
        }
        MainActor.assumeIsolated {
            for fix in fixes {
                signal = isVague ? .vague : fix.accuracy >= 0 && fix.accuracy <= 30 ? .good : .waiting
                handle(recorder?.add(fix) ?? [])
            }
            if recorder != nil, Date.now.timeIntervalSince(savedAt) > 15 { save() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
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
        guard let recorder else { return }
        for event in events {
            switch event {
            case .split(let n, let seconds):
                haptic += 1
                voice.say("\(imperial ? Format.count(n, "1 mile", "\(n) miles") : Format.count(n, "1 kilometer", "\(n) kilometers")). \(spoken(seconds)).")
            case .step(let i):
                haptic += 1
                voice.say("\(recorder.steps[i].label). \(recorder.steps[i].cue)")
            case .stepsDone:
                haptic += 1
                voice.say(String(localized: "That’s the run. Finish when you’re ready."))
            case .still, .moving: show(force: true)
            }
        }
    }

    private func spoken(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return Format.count(s / 60, "1 minute", "\(s / 60) minutes") + (s % 60 == 0 ? "" : " \(s % 60)")
    }

    private func save() {
        guard let recorder else { return }
        savedAt = .now
        Files.write(Saved(task: task, name: name, recorder: recorder), Self.file)
    }

    @discardableResult
    private func show(force: Bool = false) -> Task<Void, Never>? {
        guard let r = recorder, force || Date.now.timeIntervalSince(shownAt) > 5 else { return nil }
        shownAt = .now
        let moving = r.state == .running
        let seconds = r.seconds(at: .now)
        return live.update(.init(
            title: r.step.flatMap { r.steps.count > 1 ? $0.label : nil } ?? (moving ? name : String(localized: "Paused")),
            line: Format.rate(r.averagePace(at: .now), imperial: imperial),
            distance: Format.length(r.meters, imperial: imperial),
            restEnds: nil, runningSince: moving ? Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - seconds).rounded()) : nil, frozen: Format.timer(seconds), button: r.state == .paused ? String(localized: "Resume") : String(localized: "Pause"), isPaused: r.state == .paused
        ))
    }
}

/// Speaks over music, which dips and comes back.
@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String) {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? audio.setActive(true)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func stop() { synthesizer.stopSpeaking(at: .word) }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if !synthesizer.isSpeaking { Self.letMusicBack() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { Self.letMusicBack() }

    private nonisolated static func letMusicBack() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}
