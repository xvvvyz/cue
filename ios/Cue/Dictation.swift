import AVFoundation
import Speech
import SwiftUI

/// Turns speech into text on the phone, word by word as it is said.
@MainActor @Observable
final class Dictation {
    enum Phase { case off, starting, on }
    private(set) var phase = Phase.off

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var feed: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var interruptions: Task<Void, Never>?

    struct Trouble: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Cue may not use the microphone.
    struct Denied: Error {}

    /// Starts listening and calls `write` with all of the text each time there is more of it.
    func start(after text: String, write: @escaping (String) -> Void) async throws {
        guard phase == .off else { return }
        phase = .starting
        do {
            guard await AVAudioApplication.requestRecordPermission() else { throw Denied() }
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) else { throw Trouble(String(localized: "Dictation isn’t available in your language on this iPhone.")) }
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            // The language is downloaded once, if the phone does not have it.
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
            // Closed while it was getting ready.
            guard phase == .starting else { return }

            try AVAudioSession.sharedInstance().setCategory(.record, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let natural = engine.inputNode.outputFormat(forBus: 0)
            guard natural.sampleRate > 0, let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: natural),
                  let converter = AVAudioConverter(from: natural, to: format) else { throw Trouble(String(localized: "The microphone isn’t available right now.")) }
            guard phase == .starting else { release(); return }
            let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            self.analyzer = analyzer
            self.feed = feed
            listening = Task {
                var settled = text, latest = text
                do {
                    for try await result in transcriber.results {
                        latest = Self.join(settled, String(result.text.characters))
                        if result.isFinal { settled = latest }
                        write(latest)
                    }
                } catch {}
            }
            try await analyzer.start(inputSequence: input)
            guard phase == .starting else { return }
            Self.tap(engine.inputNode, natural, converter, format, feed)
            engine.prepare()
            try engine.start()
            interruptions = Task { [weak self] in
                // A call, or headphones pulled out.
                for await _ in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) { await self?.stop() }
            }
            phase = .on
        } catch {
            await stop()
            throw error
        }
    }

    /// Stops listening and waits for the last words.
    func stop() async {
        guard phase != .off else { return }
        phase = .off
        interruptions?.cancel()
        let isHearing = engine.isRunning
        if isHearing {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        feed?.finish()
        if isHearing { try? await analyzer?.finalizeAndFinishThroughEndOfInput() } else { await analyzer?.cancelAndFinishNow() }
        await listening?.value
        (analyzer, feed, listening) = (nil, nil, nil)
        release()
    }

    private func release() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }

    /// The tap is called on the audio thread, so it is made away from the main one.
    nonisolated private static func tap(_ node: AVAudioInputNode, _ natural: AVAudioFormat, _ converter: AVAudioConverter, _ format: AVAudioFormat, _ feed: AsyncStream<AnalyzerInput>.Continuation) {
        node.installTap(onBus: 0, bufferSize: 4096, format: natural) { buffer, _ in
            let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / natural.sampleRate).rounded(.up)) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            var isGiven = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = isGiven ? .noDataNow : .haveData
                defer { isGiven = true }
                return isGiven ? nil : buffer
            }
            if out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
        }
    }

    nonisolated static func join(_ a: String, _ b: String) -> String {
        a.isEmpty || b.isEmpty || a.last!.isWhitespace || b.first!.isWhitespace ? a + b : a + " " + b
    }
}

/// Speak instead of typing. Tap again to stop.
struct MicButton: View {
    @Binding var text: String
    let dictation: Dictation
    /// The field the words go in. Typing over what is being said would lose one or the other, so they take turns.
    @FocusState.Binding var isTyping: Bool
    @Environment(Store.self) private var store
    @State private var isDenied = false

    var body: some View {
        Button(action: toggle) {
            Group {
                switch dictation.phase {
                case .off: Image(systemName: "mic.fill")
                case .starting: ProgressView()
                case .on: Image(systemName: "waveform").symbolEffect(.variableColor.iterative.reversing).foregroundStyle(.white)
                }
            }
            .font(.system(size: 17, weight: .regular))
            .frame(width: 48, height: 48)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(dictation.phase == .on ? AnyShapeStyle(store.fill) : AnyShapeStyle(.primary.opacity(0.07)), in: .circle)
        .animation(.smooth, value: dictation.phase)
        .sensoryFeedback(.impact, trigger: dictation.phase == .on)
        .accessibilityLabel(dictation.phase == .off ? "Speak instead of typing" : "Stop listening")
        .onChange(of: isTyping) { if isTyping { Task { await dictation.stop() } } }
        .onDisappear { Task { await dictation.stop() } }
        .asking("Cue can’t hear you", "The microphone is off for Cue.", isPresented: $isDenied, .openSettings, .cancel)
    }

    private func toggle() {
        Task {
            guard dictation.phase == .off else { return await dictation.stop() }
            isTyping = false
            do { try await dictation.start(after: text) { text = $0 } } catch is Dictation.Denied { isDenied = true } catch { store.problem = error.localizedDescription }
        }
    }
}
