import SwiftUI

/// Medals just earned, or one looked at again.
struct MedalSheet: View {
    let medals: [Rewards.Medal]
    let isNew: Bool
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            if let medal = medals.first, medals.count == 1 {
                MedalView(medal: medal, size: 190).modifier(Pop(isShown: isShown))
                Text(medal.name).display().multilineTextAlignment(.center).padding(.top, 28)
                Text(medal.day.map { Format.day($0, today: store.now.day) } ?? String(localized: "\(Int(medal.share * 100))% there")).font(.headline).underTitle()
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12, alignment: .top)], spacing: 20) {
                    ForEach(Array(medals.prefix(6).enumerated()), id: \.element.id) { i, medal in
                        VStack(spacing: 8) {
                            MedalView(medal: medal, size: 96).modifier(Pop(isShown: isShown, delay: Double(i) * 0.08))
                            Text(medal.label ?? medal.name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
                Text("\(medals.count) new medals").display().padding(.top, 28)
            }
            Spacer(minLength: 24)
            if isNew { Button("Nice") { dismiss() }.buttonStyle(.primary) }
        }
        .frame(maxWidth: .infinity)
        .opacity(isShown ? 1 : 0)
        .atFoot()
        .presentationDetents([.height(480), .large])
        .sensoryFeedback(.success, trigger: isShown) { _, _ in isNew }
        .onAppear {
            if isNew { Chime.play() }
            withAnimation(.smooth) { isShown = true }
        }
    }
}

/// A lift's new best, and the one it beat.
struct RecordSheet: View {
    let record: LiftRecord
    @State private var isShown = false

    private var medal: Rewards.Medal {
        let best = record.new
        return .init(id: "record", kind: "record", value: best.weight > 0 && !best.timed ? Format.number(best.weight) : "\(best.reps)", name: String(localized: "New record"), day: best.day, share: 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            MedalView(medal: medal, size: 170).modifier(Pop(isShown: isShown))
            Text(record.new.line(record.unit)).display().multilineTextAlignment(.center).padding(.top, 24)
            Text(verbatim: "\(record.new.name), \(record.gain)").font(.headline).multilineTextAlignment(.center).underTitle()
            Spacer(minLength: 24)
            RecordRow(name: String(localized: "Best before"), value: record.old.line(record.unit), day: record.old.day) { LiftPreview(name: record.old.name, weight: record.old.weight) }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .card()
        }
        .frame(maxWidth: .infinity)
        .opacity(isShown ? 1 : 0)
        .atFoot()
        .presentationDetents([.height(480), .large])
        .onAppear { withAnimation(.smooth) { isShown = true } }
    }
}

/// Springs up from small, a little askew.
private struct Pop: ViewModifier {
    let isShown: Bool
    var delay = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isSmall = !isShown && !reduceMotion
        content.scaleEffect(isSmall ? 0.4 : 1).rotationEffect(.degrees(isSmall ? -24 : 0))
            .animation(.spring(duration: 0.7, bounce: 0.45).delay(delay), value: isShown)
    }
}
