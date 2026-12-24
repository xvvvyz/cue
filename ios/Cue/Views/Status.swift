import SwiftUI

/// Quiet by default. It says when Claude is working or has answered, when something
/// was just done and can be taken back, and when there is no connection.
struct Status: View {
    /// With the page passing under it, where the date would be in the way. Bound, so that only this is drawn again.
    @Binding var isOverPage: Bool
    let showProgress: () -> Void
    @Environment(Store.self) private var store

    var body: some View {
        Group {
            if let task = store.justDid {
                Button { withAnimation(.smooth) { store.undo(task) } } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").padding(.horizontal, 16).frame(height: 44)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            } else if let busy = store.snapshot?.busy {
                Button(action: showProgress) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(busy.isPlanning ? String(localized: PlanSteps.names[busy.stage]) : busy.title).contentTransition(.opacity)
                        if busy.isPlanning { Image(systemName: "chevron.right").font(.subheadline.weight(.bold)) }
                    }
                    .padding(.horizontal, 16).frame(height: 44)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(busy.isPlanning), in: .capsule)
                .disabled(!busy.isPlanning)
            } else if let text = store.snapshot?.reply?.text ?? store.snapshot?.error {
                Button { Task { await store.ask("dismiss") } } label: {
                    HStack(alignment: .firstLine, spacing: 12) {
                        Prose(Format.times(text)).multilineTextAlignment(.leading).isFirstLine(15, .subheadline)
                        Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(.quiet)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
                .accessibilityHint("Dismisses this")
            } else if store.isOffline {
                Label("Offline", systemImage: "wifi.slash").padding(.horizontal, 16).frame(height: 44).glassEffect(.regular, in: .capsule)
            } else if !isOverPage {
                Text(Date.now, format: Date.FormatStyle(capitalizationContext: .beginningOfSentence).weekday(.wide).month().day()).font(.headline).frame(height: 44)
            }
        }
        .font(.subheadline.weight(.medium))
        .transition(.blurReplace)
        .animation(.smooth, value: store.snapshot?.busy)
        .animation(.smooth, value: store.snapshot?.reply)
        .animation(.smooth, value: store.justDid)
        .animation(.smooth(duration: 0.25), value: isOverPage)
    }
}

/// How far along the day is, as a ring that closes.
struct DayRing: View {
    let share: Double

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.14), lineWidth: 4.5)
            Circle()
                .trim(from: 0, to: min(1, share))
                .stroke(.tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.8), value: share)
        }
    }
}
