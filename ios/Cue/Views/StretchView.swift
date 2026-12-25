import SwiftUI

/// Plays a stretching routine. Nothing to press: it counts, says when to switch, and
/// marks itself done.
struct StretchView: View {
    let task: CueTask
    private let holds: [StretchDetail.Hold]
    private let parts: [Part]
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var left: Double
    /// The few seconds between holds, to get into position.
    @State private var isMoving = true
    @State private var isPaused = false
    @State private var ticks = 0
    @State private var isOver = false

    /// A hold, or one side of it.
    private struct Part {
        let hold: Int
        let seconds: Double
        let side: Int?
        /// To get into position. Changing sides takes less.
        var ready: Double { side == 1 ? 4 : 6 }
    }

    init(task: CueTask, detail: StretchDetail) {
        self.task = task
        holds = detail.holds
        parts = detail.holds.enumerated().flatMap { i, h in (h.sides ? [0, 1] : [nil]).map { Part(hold: i, seconds: Double(h.seconds), side: $0) } }
        _left = State(initialValue: parts.first?.ready ?? 0)
    }

    private var part: Part { parts[index] }
    /// How much of what is being counted is left.
    private var share: Double { min(1, max(0, left / (isMoving ? part.ready : part.seconds))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 0) {
                Prose(holds[part.hold].name).display()
                Prose(holds[part.hold].cue).underTitle()
            }
            .padding(.top, 22)
            // The clock stays where it is, whether that is one line or two.
            .frame(minHeight: 120, alignment: .top)
            .id(part.hold)
            .transition(.blurReplace)
            Spacer(minLength: 16)
            clock
            Spacer(minLength: 16)
            Text(upNext).frame(maxWidth: .infinity).contentTransition(.opacity)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    RoundButton(symbol: "backward.end.fill", label: "Back") { back() }
                    Button(isPaused ? "Resume" : "Pause") { isPaused.toggle() }.buttonStyle(.primary(isSolid: isPaused))
                    RoundButton(symbol: "forward.end.fill", label: "Next") { next() }
                }
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .sensoryFeedback(.impact(weight: .heavy), trigger: ticks)
        .onChange(of: ticks) { Chime.play() }
        .task(id: isPaused) {
            guard !isPaused else { return }
            var last = Date.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled || isOver { return }
                left -= Date.now.timeIntervalSince(last)
                last = .now
                if left <= 0 {
                    if isMoving { isMoving = false; left = part.seconds; ticks += 1 } else { next() }
                }
            }
        }
    }

    // MARK: Pieces

    /// A bar for each stretch, as a workout has for each exercise, and the time until it is all done.
    private var header: some View {
        HStack(spacing: 14) {
            RoundButton(symbol: "xmark", label: "Close", size: 44) { dismiss() }
            HStack(spacing: 7) {
                ForEach(holds.indices, id: \.self) { i in
                    Capsule()
                        .fill(.primary.opacity(0.14))
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(.tint).frame(width: g.size.width * done(i)) }
                        }
                        .clipShape(.capsule)
                        .frame(height: 6)
                        .frame(height: 44).contentShape(.rect)
                        .onTapGesture { if let first = parts.firstIndex(where: { $0.hold == i }) { go(to: first) } }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(part.hold + 1) of \(holds.count)")
            Text(Format.timer(remaining.rounded(.up))).font(.headline).monospacedDigit().fixedSize()
        }
    }

    /// Fills while they get into position, then runs out.
    private var clock: some View {
        ZStack {
            CardFill().clipShape(.circle)
            Group {
                Circle().stroke(.primary.opacity(0.08), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: isMoving ? 1 - share : share)
                    .stroke(.tint.opacity(isMoving ? 0.4 : 1), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: left)
            }
            // All of it on the card, clear of its edge.
            .padding(18)
            VStack(spacing: 0) {
                Text(isMoving ? String(localized: "Get set") : "\(Int(left.rounded(.up)))")
                    .numeral(isMoving ? 34 : 92, .bold)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: Int(left.rounded(.up)))
                if let side = part.side {
                    Text(side == 0 ? "First side" : "Other side").font(.headline).foregroundStyle(.quiet).contentTransition(.opacity)
                }
            }
            .padding(.horizontal, 40)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 290, maxHeight: 290)
        .frame(maxWidth: .infinity)
    }

    private var upNext: LocalizedStringResource {
        guard index + 1 < parts.count else { return "Last one" }
        return part.side == 0 ? "Then the other side" : "Next: \(holds[parts[index + 1].hold].name)"
    }

    /// How much of a stretch is done, over both sides.
    private func done(_ hold: Int) -> Double {
        guard hold == part.hold else { return hold < part.hold ? 1 : 0 }
        return (Double(part.side ?? 0) + (isMoving ? 0 : 1 - share)) / (holds[hold].sides ? 2 : 1)
    }

    private var remaining: Double {
        parts[(index + 1)...].reduce(max(0, left) + (isMoving ? part.seconds : 0)) { $0 + $1.ready + $1.seconds }
    }

    // MARK: Moving on

    private func next() {
        guard !isOver else { return }
        ticks += 1
        guard index + 1 < parts.count else {
            isOver = true
            withAnimation(.smooth(duration: 0.5)) { store.done(task) }
            dismiss()
            return
        }
        go(to: index + 1)
    }

    /// To the start of this one, or right at its start to the one before, as with a song.
    private func back() {
        let isAtStart = isMoving || part.seconds - left < 3
        go(to: isAtStart ? max(0, index - 1) : index)
    }

    private func go(to part: Int) {
        guard !isOver else { return }
        withAnimation(.smooth) {
            index = part
            isMoving = true
            left = parts[part].ready
        }
    }
}
