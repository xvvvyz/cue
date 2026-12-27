import MapKit
import SwiftUI

/// A run: distance first, then time and pace, and what to do now if it has steps. On a treadmill, time first,
/// and what its screen said once it is over.
struct RunView: View {
    let task: CueTask?
    let detail: RunDetail?
    /// Starts the clock right away.
    var onTreadmill = false
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tracker = RunTracker()
    @State private var finished: RunResult?
    @State private var honors: RunHonors?
    @State private var throwingAway = false
    @State private var timed: Timed?

    private var imperial: Bool { store.isImperial }
    private var unit: String { Format.unit(imperial) }

    var body: some View {
        ZStack {
            if finished == nil, !onTreadmill, !tracker.isOnTreadmill { around }
            if let finished {
                summary(finished).transition(.blurReplace)
            } else if let recorder = tracker.recorder {
                running(recorder).transition(.blurReplace)
            } else {
                ready.transition(.blurReplace)
            }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: tracker.haptic)
        .onAppear { if onTreadmill, tracker.recorder == nil { startTreadmill() } else { tracker.warmUp(imperial: imperial) } }
        // It is looked at from a stride away, and is not in a pocket.
        .staysOn(tracker.isOnTreadmill)
        .over($timed) { timed in TreadmillView(task: planned, timed: timed) { tracker.stop(); dismiss() } }
        .asking("Throw this run away?", isPresented: $throwingAway, Choice("Throw it away", .destructive) { tracker.stop(); dismiss() }, Choice("Keep going", .plain))
    }

    /// Where they are, fading into the page.
    private var around: some View {
        GeometryReader { geo in
            Map(position: .constant(.userLocation(fallback: .automatic)), interactionModes: []) {
                UserAnnotation()
                if let points = tracker.recorder?.points, points.count > 1 {
                    MapPolyline(coordinates: points.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) })
                        .stroke(store.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
            }
            .mapStyle(.plain)
            // Keeps the map's own label above where it fades.
            .safeAreaPadding(.bottom, 130)
            // And where they are clear of the card that says what to do.
            .safeAreaPadding(.top, (tracker.recorder?.steps.count ?? 0) > 1 ? 190 : 60)
            .frame(height: geo.size.height * 0.56)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0.05), .init(color: .black, location: 0.2), .init(color: .black, location: 0.68), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
        }
        .ignoresSafeArea()
        .opacity(tracker.signal == .good ? 1 : 0)
        .animation(.smooth(duration: 0.8), value: tracker.signal == .good)
        .accessibilityHidden(true)
    }

    // MARK: Before

    private var ready: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundButton(symbol: "xmark", label: "Close", size: 44) { tracker.stop(); dismiss() }
            Spacer()
            Prose(task?.title ?? String(localized: "Run")).display()
            if let detail {
                ItemList(items: detail.lines(imperial: imperial), isRuled: true).padding(.horizontal, 16).padding(.vertical, 2).card().padding(.top, 16)
                if detail.steps.count == 1, let cue = detail.steps.first?.cue { Prose(cue).padding(.top, 14) }
            }
            Group {
                switch tracker.signal {
                case .denied: Label("Cue needs your location to measure a run", systemImage: "location.slash")
                case .vague: Label("Cue needs your precise location to measure a run", systemImage: "location.slash")
                case .waiting: Label("Finding you", systemImage: "location")
                case .good: Label("GPS ready", systemImage: "location.fill").foregroundStyle(.tint)
                }
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity)
            .padding(.top, 28).padding(.bottom, 18)
            Group {
                if tracker.signal == .denied { LocationButton { Text("Turn on location") } } else if tracker.signal == .vague { LocationButton { Text("Turn on precise location") } } else {
                    Button("Start") { withAnimation(.smooth) { tracker.begin(task: task, detail: detail, imperial: imperial) } }
                }
            }
            .buttonStyle(.primary)
            Button("Start on a treadmill") { withAnimation(.smooth) { startTreadmill() } }.buttonStyle(.primary(isSolid: false)).padding(.top, 12)
        }
        .padding(.horizontal, .margin)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: During

    private func startTreadmill() { tracker.begin(task: task, detail: detail, onTreadmill: true, imperial: imperial) }

    private func running(_ r: RunRecorder) -> some View {
        let now = tracker.now
        let isPaused = r.state == .paused
        return VStack(alignment: .leading, spacing: 0) {
            if tracker.isOnTreadmill {
                BeltView(recorder: r, now: now, title: tracker.name, expected: planned.map { Double($0.minutes * 60) }, imperial: imperial).padding(.bottom, 20)
            } else {
                if r.steps.count > 1 { coach(r, now) }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Format.distance(r.meters, imperial: imperial))
                        .numeral(108, .bold)
                        .contentTransition(.numericText(value: r.meters))
                        .animation(.smooth, value: Int(r.meters / 10))
                    Text(unit).numeral(34)
                }
                // The space a figure this big has on its left, so it starts where the ones below do.
                .padding(.leading, -5)
                HStack(alignment: .top, spacing: 0) {
                    figure(Format.timer(r.seconds(at: now)), r.state == .still ? "Waiting for you" : "Time")
                    figure(Format.pace(r.currentPace ?? r.averagePace(at: now), imperial: imperial), "Pace")
                    figure(Format.pace(r.averagePace(at: now), imperial: imperial), "Average")
                }
                .padding(.top, 6).padding(.bottom, 32)
            }
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if isPaused {
                        RoundButton(symbol: "trash", label: "Throw away") { throwingAway = true }
                        Button("Resume") { withAnimation(.smooth) { tracker.resume() } }.buttonStyle(.primary(isSolid: false))
                        Button("Finish", action: finish).buttonStyle(.primary)
                    } else {
                        Button("Pause", systemImage: "pause.fill") { withAnimation(.smooth) { tracker.pause() } }.buttonStyle(.primary)
                        // The treadmill says when they have gone as far as a part of it asks, and the phone cannot tell.
                        if tracker.isOnTreadmill, r.steps.count > 1, r.step != nil { RoundButton(symbol: "forward.end.fill", label: "Next") { withAnimation(.smooth) { tracker.skip() } } }
                    }
                }
            }
        }
        .padding(.horizontal, .margin)
        .padding(.vertical, 8)
    }

    private func coach(_ r: RunRecorder, _ now: Date) -> some View {
        let left = r.stepLeft(at: now)
        return VStack(alignment: .leading, spacing: 4) {
            if let step = r.step {
                HStack(alignment: .firstTextBaseline) {
                    Text(step.label).font(.headline)
                    Spacer()
                    Text(left.seconds.map { Format.timer($0.rounded(.up)) } ?? left.meters.map { Format.length($0, imperial: imperial) } ?? "")
                        .figure().foregroundStyle(.tint)
                }
                Prose(step.cue).foregroundStyle(.quiet)
                if r.steps.indices.contains(r.stepIndex + 1) {
                    Text("Then \(r.steps[r.stepIndex + 1].label.lowercased())").foregroundStyle(.quiet).padding(.top, 6)
                }
            } else {
                Text("That’s the run").font(.headline)
            }
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.top, 4)
    }

    private func figure(_ value: String, _ name: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).numeral(34)
            Text(name)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: After

    /// Still today's planned run, even if the app was closed and came back without it.
    private var planned: CueTask? { task ?? store.tasks.first { $0.id == tracker.task } }

    private func finish() {
        if tracker.isOnTreadmill, let recorder = tracker.recorder {
            guard recorder.seconds(at: .now) >= 30 else { throwingAway = true; return }
            timed = Timed(from: recorder.startedAt, to: .now, seconds: recorder.seconds(at: .now).rounded())
            return
        }
        // Too short to be one, which they should know before it is gone.
        guard let recorder = tracker.recorder, recorder.meters >= 50 else { throwingAway = true; return }
        guard let result = tracker.finish() else { dismiss(); return }
        // Before it is one of the runs it is held against.
        honors = RunHonors(meters: result.meters, efforts: result.efforts ?? [:], before: store.snapshot?.rewards)
        withAnimation(.smooth) { finished = result }
        store.perform(tracker.task == nil ? Action(op: "run", run: result) : Action(op: "done", task: tracker.task, run: result))
    }

    private func summary(_ run: RunResult) -> some View {
        Summary(title: honors?.title ?? tracker.name, done: { dismiss() }) {
            RunReport(run: RunItem(
                id: "", day: store.now.day, name: tracker.name, startedAt: run.startedAt, endedAt: run.endedAt, meters: run.meters, seconds: run.seconds,
                treadmill: false, climb: run.climb, points: run.points, efforts: run.efforts
            ), records: honors?.keys ?? [])
        }
        .sensoryFeedback(.success, trigger: finished != nil, condition: { _, _ in honors?.title != nil })
    }
}
