import ImageIO
import PhotosUI
import SwiftUI

/// When a run on a treadmill was, by the phone's clock.
struct Timed: Identifiable {
    let from, to: Date
    /// Without the pauses.
    let seconds: Double
    var id: Date { to }
}

/// A run on a treadmill: photograph its screen, look over the numbers, save. Or type them.
struct TreadmillView: View {
    /// The planned run it takes the place of, when there is one.
    let task: CueTask?
    /// None for one that was not started here.
    var timed: Timed?
    let saved: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var distance = ""
    @State private var screen = Screen()
    @State private var ended = Date.now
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
        SheetForm(title: String(localized: "Treadmill run"), canSave: meters >= 50 && (screen.seconds ?? 0) >= 30 && !isReading, save: save) {
            Group {
                Section { photo }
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
                    if timed == nil { DateRow(name: "Day", date: $ended, range: Date.distantPast...Date.now) }
                }
            }
            .disabled(isReading)
        }
        .onAppear { if let timed, screen.seconds == nil { screen.seconds = timed.seconds } }
        .fullScreenCover(isPresented: $isShooting) { Camera { read($0, taken: .now) }.ignoresSafeArea() }
        .photosPicker(isPresented: $isPicking, selection: $picked, maxSelectionCount: 1, matching: .images)
        .onChange(of: picked) {
            guard let item = picked.first else { return }
            picked = []
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                read(image, taken: Self.taken(data) ?? .now)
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
            HStack(spacing: 4) {
                TextField("Optional", value: value, format: .number).foregroundStyle(.tint).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                if value.wrappedValue != nil { Text(unit).foregroundStyle(.quiet) }
            }
        } label: { Text(name) }
    }

    private func read(_ image: UIImage, taken: Date) {
        guard let photo = Photo(image) else { return }
        withAnimation(.smooth) { shot = photo.thumbnail; isReading = true }
        if timed == nil { ended = min(taken, .now) }
        Task {
            let new: Screen? = await store.fetch("run/read", ["images": [photo]], wait: 90)
            withAnimation(.smooth) {
                isReading = false
                guard let new else { shot = nil; return }
                screen = new
                screen.seconds = new.seconds ?? timed?.seconds
                distance = new.meters.map { Format.distance($0, imperial: imperial) } ?? ""
            }
        }
    }

    private func save() {
        guard let seconds = screen.seconds else { return }
        let end = (timed?.to ?? ended).epoch, day = Moment(timed?.from ?? ended).day
        let run = RunResult(startedAt: timed?.from.epoch ?? end - seconds * 1000, endedAt: end, meters: meters.rounded(), seconds: seconds, points: [], treadmill: true, incline: screen.incline, hr: screen.hr, kcal: screen.kcal)
        // The day's planned run, whether or not it was opened from there.
        let planned = task?.day == day ? task : store.tasks.first { $0.day == day && $0.kind == "run" && $0.status == .todo }
        store.perform(planned.map { Action(op: "done", task: $0.id, run: run) } ?? Action(op: "run", run: run))
        saved()
        dismiss()
    }

    /// When a photo from the library was taken, by the camera's own note.
    private static func taken(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: text)
    }
}
