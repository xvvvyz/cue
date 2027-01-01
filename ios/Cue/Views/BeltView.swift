import SwiftUI

/// A run on a treadmill while it goes on: what to do now, the clock, and what to set it to, which says how far they are.
/// Without a plan for that the clock is all the phone knows of it.
struct BeltView: View {
    let recorder: RunRecorder
    let now: Date
    let title: String
    /// How long it was thought to take, in seconds.
    let expected: Double?
    /// Their heart rate, if they wear something that measures it.
    let bpm: Double?
    let imperial: Bool
    /// They set the treadmill to something else.
    let set: (Belt) -> Void

    private var steps: [RunDetail.Step] { recorder.steps }
    private var isOver: Bool { !steps.isEmpty && recorder.step == nil }
    private var left: Double? {
        let left = recorder.stepLeft(at: now)
        return left.seconds ?? left.meters.flatMap { m in recorder.belt.map { m / $0.pace } }
    }
    /// Counts down through a run in parts, and up through one that is all the same.
    private var part: RunDetail.Step? { steps.count > 1 ? recorder.step : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if steps.count > 1 { header.padding(.bottom, 14) }
            VStack(alignment: .leading, spacing: 0) {
                Prose(isOver ? String(localized: "That’s the run") : part?.label ?? title).display()
                Prose(isOver ? String(localized: "Finish when you’re ready.") : recorder.step?.cue ?? "").underTitle()
            }
            // The clock stays where it is, whether that is one line or two.
            .frame(minHeight: 120, alignment: .top)
            .id(recorder.stepIndex)
            .transition(.blurReplace)
            Spacer(minLength: 16)
            // Over minutes it moves too little in a second for that to be seen, so it need not be drawn at every frame.
            Dial(share: share, every: part?.seconds ?? expected ?? 0 > 300 ? 0 : 1, phase: recorder.stepIndex) {
                Text(number)
                    .far()
                    .rolls(number, countsDown: part?.seconds != nil)
                if let line { Text(line).font(.strong).foregroundStyle(.quiet).multilineTextAlignment(.center) }
                if let bpm {
                    Text("\(Image(systemName: "heart.fill")) \(Format.bpm(bpm))").font(.strong).monospacedDigit().foregroundStyle(.quiet)
                        .accessibilityLabel("Heart rate").accessibilityValue(Format.bpm(bpm))
                }
            }
            Spacer(minLength: 16)
            if let belt = recorder.belt { controls(belt).padding(.bottom, 16) }
            Text(after ?? " ").overButton().contentTransition(.opacity)
        }
        .animation(.smooth, value: recorder.stepIndex)
    }

    /// What it is set to, and to say so when that is something else.
    private func controls(_ belt: Belt) -> some View {
        HStack(spacing: 10) {
            dial(Format.belt(belt.speed, imperial: imperial), Format.beltUnit(imperial), "Slower", "Faster") { set(belt.faster($0, imperial: imperial)) }
            dial(Format.number(belt.incline) + "%", String(localized: "incline"), "Flatter", "Steeper") { set(belt.steeper($0)) }
        }
        .sensoryFeedback(.selection, trigger: belt)
    }

    private func dial(_ value: String, _ unit: String, _ less: LocalizedStringResource, _ more: LocalizedStringResource, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 0) {
            press("minus", less) { change(-1) }
            VStack(spacing: 0) {
                Text(value).numeral(.semibold).rolls(value)
                Text(unit).foregroundStyle(.quiet)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            press("plus", more) { change(1) }
        }
        .padding(.vertical, 8)
        .card()
    }

    /// Goes on for as long as it is held.
    private func press(_ symbol: String, _ name: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.strong).frame(width: 46, height: 56).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(.tint).buttonRepeatBehavior(.enabled).accessibilityLabel(Text(name))
    }

    /// A bar for each part, and the time until they are all done.
    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: steps.count > 8 ? 4 : 7) {
                ForEach(steps.indices, id: \.self) { i in PartBar(done: i < recorder.stepIndex ? 1 : i > recorder.stepIndex ? 0 : steps[i].time.flatMap { all in left.map { 1 - $0 / all } } ?? 0) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(min(recorder.stepIndex + 1, steps.count)) of \(steps.count)")
            if steps.allSatisfy({ (recorder.laps == nil ? $0.seconds : $0.time) != nil }) {
                Text(Format.timer(((left ?? 0) + steps.dropFirst(recorder.stepIndex + 1).reduce(0) { $0 + ($1.time ?? 0) }).rounded(.up))).font(.strong).monospacedDigit().fixedSize()
            }
        }
        .frame(height: 44)
    }

    /// How far all of it is, when they can be followed to there.
    private var far: Double? { recorder.laps == nil || steps.count != 1 ? nil : steps[0].meters }

    private var share: Double {
        if let part { return part.time.flatMap { all in left.map { min(1, max(0, $0 / all)) } } ?? 1 }
        if let far { return isOver ? 1 : min(1, recorder.meters / far) }
        guard let expected, expected > 0, !isOver else { return 1 }
        return min(1, recorder.seconds(at: now) / expected)
    }

    private var number: String {
        if let part, let meters = part.meters, part.seconds == nil { return Format.planned(meters, imperial: imperial, places: 2) }
        if part != nil, let left { return Format.timer(max(0, left).rounded(.up)) }
        return Format.timer(recorder.seconds(at: now))
    }

    private var line: String? {
        if recorder.state == .paused { return String(localized: "Paused") }
        if part != nil || isOver { return nil }
        if let far { return String(localized: "\(Format.distance(recorder.meters, imperial: imperial)) of \(Format.planned(far, imperial: imperial))") }
        return expected.map { String(localized: "of about \(Format.duration($0 / 60))") }
    }

    private var after: String? {
        if isOver || recorder.state == .paused { return recorder.laps == nil ? String(localized: "Finish to add the treadmill’s numbers.") : nil }
        if steps.indices.contains(recorder.stepIndex + 1) {
            let next = steps[recorder.stepIndex + 1], name = next.label.lowercased()
            guard let belt = next.belt, recorder.laps != nil else { return String(localized: "Then \(name)") }
            return String(localized: "Then \(name)") + ", " + Format.belt(belt, imperial: imperial)
        }
        if part != nil { return String(localized: "Last one") }
        if recorder.laps != nil { return nil }
        // Only its own screen says how far they are.
        return steps.first?.meters.map { String(localized: "Until the treadmill says \(Format.planned($0, imperial: imperial))") }
    }
}
