import PhotosUI
import SwiftUI

/// When a run on a treadmill was, by the phone's clock.
struct Timed: Identifiable {
    let from, to: Date
    /// Without the pauses. None when it was too short to be the run.
    let seconds: Double?
    /// What it came to at the speeds it was set to, and those. Nothing when nobody said.
    let meters: Double
    let laps: [Lap]
    /// The average, if something measured it.
    let hr: Double?
    var id: Date { to }

    /// The average, by time.
    var incline: Double? {
        let all = laps.reduce(0) { $0 + $1.seconds }
        return all > 0 ? (laps.reduce(0) { $0 + $1.incline * $1.seconds } / all * 10).rounded() / 10 : nil
    }
}

/// A run on a treadmill: look over the numbers, save. Those Cue did not follow come from a photo of its screen, or are typed.
struct TreadmillView: View {
    /// The planned run it takes the place of, when there is one.
    let task: CueTask?
    let timed: Timed
    let saved: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var distance = ""
    @State private var screen = Screen()
    @State private var shot: UIImage?
    @State private var isReading = false
    @State private var isShooting = false
    @State private var isPicking = false
    @State private var picked: [PhotosPickerItem] = []

    private var imperial: Bool { store.isImperial }
    private var unit: String { Format.unit(imperial) }
    private var meters: Double { Format.typed(distance) * Format.unitMeters(imperial) }
    private var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        SheetForm(title: String(localized: "Treadmill run"), canSave: meters >= 50 && (screen.seconds ?? 0) >= 30 && !isReading, isLong: true, save: save) {
            Group {
                if timed.laps.isEmpty { Section { photo } }
                Section {
                    NumberField("Distance", $distance, unit)
                    LabeledContent("Time") { ClockField(prompt: "0:00", seconds: $screen.seconds) }
                    if meters > 0, let seconds = screen.seconds {
                        LabeledContent("Pace") { Text(Format.rate(seconds / meters, imperial: imperial)).monospacedDigit() }
                    }
                }
                Section {
                    optional("Incline", $screen.incline, "%")
                    optional("Average heart rate", $screen.hr, String(localized: "bpm"))
                    optional("Calories", $screen.kcal, "kcal")
                }
                // For what it says itself, which is a little closer.
                if !timed.laps.isEmpty { Section { photo } }
            }
            .disabled(isReading)
        }
        .onAppear {
            guard screen == Screen() else { return }
            screen = Screen(seconds: timed.seconds, incline: timed.incline, hr: timed.hr)
            if timed.meters >= 50 { distance = Format.distance(timed.meters, imperial: imperial) }
        }
        .fullScreenCover(isPresented: $isShooting) { Camera { read($0) }.ignoresSafeArea() }
        .photosPicker(isPresented: $isPicking, selection: $picked, maxSelectionCount: 1, matching: .images)
        .onChange(of: picked) {
            guard let item = picked.first else { return }
            picked = []
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                read(image)
            }
        }
    }

    @ViewBuilder
    private var photo: some View {
        if let shot {
            HStack(spacing: 14) {
                Image(uiImage: shot).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
                if isReading { ProgressView(); Text("Reading the screen") } else {
                    Button("Use another photo") { withAnimation(.smooth) { self.shot = nil } }.foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 6)
        } else {
            if hasCamera { Button("Photograph the screen", systemImage: "camera") { isShooting = true }.foregroundStyle(.tint) }
            Button("Choose a photo of the screen", systemImage: "photo.on.rectangle") { isPicking = true }.foregroundStyle(.tint)
        }
    }

    private func optional(_ name: LocalizedStringResource, _ value: Binding<Double?>, _ unit: String) -> some View {
        LabeledContent {
            HStack(spacing: Format.gap(to: unit)) {
                TextField("Optional", value: value, format: .number).foregroundStyle(.tint).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                if value.wrappedValue != nil { Text(unit).foregroundStyle(.quiet) }
            }
        } label: { Text(name) }
    }

    private func read(_ image: UIImage) {
        // With how long it was by the phone's clock, which tells a time from a pace.
        struct Request: Encodable { let images: [Photo], seconds: Double? }
        guard let photo = Photo(image) else { return }
        withAnimation(.smooth) { shot = photo.thumbnail; isReading = true }
        Task {
            let new: Screen? = await store.fetch("run/read", Request(images: [photo], seconds: timed.seconds), wait: 90)
            withAnimation(.smooth) {
                isReading = false
                guard let new else { shot = nil; return }
                screen = new
                screen.seconds = new.seconds ?? timed.seconds
                screen.incline = new.incline ?? timed.incline
                screen.hr = new.hr ?? timed.hr
                distance = (new.meters ?? (timed.meters >= 50 ? timed.meters : nil)).map { Format.distance($0, imperial: imperial) } ?? ""
            }
        }
    }

    private func save() {
        guard let seconds = screen.seconds else { return }
        let end = timed.to.epoch, day = Moment(timed.from).day
        // No later than it can have been, whatever the clock here says.
        let start = min(timed.from.epoch, end - seconds * 1000)
        let run = RunResult(startedAt: start, endedAt: end, meters: meters.rounded(), seconds: seconds, points: [], treadmill: true, laps: timed.laps.isEmpty ? nil : timed.laps, incline: screen.incline, hr: screen.hr, kcal: screen.kcal)
        // The one it was started from, whichever day that is for, or else the day's.
        let planned = task ?? store.tasks.first { $0.day == day && $0.kind == "run" && $0.status == .todo }
        store.perform(planned.map { Action(op: "done", task: $0.id, run: run) } ?? Action(op: "run", run: run))
        saved()
        dismiss()
    }
}
