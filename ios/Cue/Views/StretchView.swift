import SwiftUI

/// Plays a stretching routine. Nothing to press: it counts, says when to switch, and
/// marks itself done.
struct StretchView: View {
    let task: CueTask
    let detail: StretchDetail
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var left = 5.0
    /// The few seconds between holds, to get into position.
    @State private var isMoving = true
    @State private var isPaused = false
    @State private var ticks = 0
    @State private var isOver = false

    private struct Part { var name: String; var cue: String; var seconds: Double; var isOtherSide = false }

    private var parts: [Part] {
        detail.holds.flatMap { h -> [Part] in
            let s = Double(h.seconds)
            return h.sides ? [Part(name: h.name, cue: h.cue, seconds: s), Part(name: String(localized: "Other side"), cue: h.cue, seconds: s, isOtherSide: true)] : [Part(name: h.name, cue: h.cue, seconds: s)]
        }
    }

    var body: some View {
        let parts = parts
        let part = parts[min(index, parts.count - 1)]
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                RoundButton(symbol: "xmark", label: "Close", size: 44) { dismiss() }
                Spacer()
                Text("\(index + 1) of \(parts.count)").font(.headline).monospacedDigit()
            }
            Spacer()
            ZStack {
                CardFill().clipShape(.circle)
                Circle().stroke(.primary.opacity(0.08), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: isMoving ? 0 : max(0, left / part.seconds))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: left)
                Text(isMoving ? "Get set" : "\(Int(left.rounded(.up)))")
                    .numeral(isMoving ? 34 : 92, .bold)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: Int(left.rounded(.up)))
            }
            .frame(maxWidth: 260)
            .frame(maxWidth: .infinity)
            Spacer()
            VStack(alignment: .leading, spacing: 0) {
                Prose(part.name).display()
                Prose(part.cue).frame(minHeight: 56, alignment: .top).underTitle()
            }
            .id(index)
            .transition(.blurReplace)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button(isPaused ? "Resume" : "Pause") { isPaused.toggle() }.buttonStyle(.primary(isSolid: isPaused))
                    RoundButton(symbol: "forward.end.fill", label: "Next") { next() }
                }
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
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
                    if isMoving { isMoving = false; left = parts[index].seconds; ticks += 1 } else { next() }
                }
            }
        }
    }

    private func next() {
        guard !isOver else { return }
        ticks += 1
        guard index + 1 < parts.count else {
            isOver = true
            withAnimation(.smooth(duration: 0.5)) { store.done(task) }
            dismiss()
            return
        }
        withAnimation(.smooth) { index += 1 }
        isMoving = true
        left = parts[index].isOtherSide ? 4 : 6
    }
}
