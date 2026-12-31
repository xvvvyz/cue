import SwiftUI

/// What planning is made of, how far it has got, and what it is on right now.
struct PlanSteps: View {
    let busy: Busy?

    static let names: [LocalizedStringResource] = ["Reading what you told Cue", "Looking up food near you", "Writing your meals", "Checking the numbers"]

    var body: some View {
        let stage = busy?.stage ?? 0
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.names.prefix(busy?.brief == true ? 1 : Self.names.count).indices, id: \.self) { i in
                HStack(alignment: .firstLine, spacing: 14) {
                    Group {
                        if i < stage { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        else if i == stage { ProgressView() }
                        else { Image(systemName: "circle").foregroundStyle(.tertiary) }
                    }
                    .font(.body)
                    .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.names[i]).font(i == stage ? .body.weight(.medium) : .body).isFirstLine()
                        if i == stage, let note = busy?.note {
                            Text(note).font(.footnote).foregroundStyle(.quiet).lineLimit(1).id(note).transition(.blurReplace)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
                .accessibilityValue(i < stage ? "Done" : i == stage ? "Now" : "")
            }
            if let busy {
                Divider().padding(.vertical, 9)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let took = context.date.timeIntervalSince1970 - busy.since / 1000, usual = busy.usual ?? 240
                    HStack {
                        Text(took > usual * 1.4 ? "Taking longer than usual" : "Usually about \(Format.minutes(max(1, Int((usual / 60).rounded()))))")
                        Spacer()
                        Text(Format.timer(took)).monospacedDigit()
                    }
                    .font(.footnote).foregroundStyle(.quiet)
                }
                .padding(.bottom, 9)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .card()
        .animation(.smooth, value: busy)
    }
}

/// While the first week is made. The sun goes over as the work gets done.
struct WaitingView: View {
    /// To look at what is there already, once there is something.
    var peek: (() -> Void)?
    @Environment(Store.self) private var store

    var body: some View {
        let busy = store.snapshot?.busy
        let failed = busy == nil ? store.snapshot?.error : nil
        VStack(alignment: .leading, spacing: 0) {
            if failed == nil {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let f = busy?.progress(at: context.date.timeIntervalSince1970 * 1000) ?? 0
                    Heavens(f: 0.04 + f * 0.92, isDark: false, radius: 18).animation(.linear(duration: 1), value: f)
                }
                .frame(maxHeight: 230).padding(.horizontal, -.margin).padding(.top, 30)
            }
            Spacer(minLength: 16)
            if let failed {
                Text("That didn’t work").display()
                Prose(failed).underTitle()
                Button("Try again") { Task { await store.ask("plan") } }.buttonStyle(.primary).padding(.top, 28)
            } else {
                Text("Building your week").display()
                PlanSteps(busy: busy).padding(.top, 20)
            }
            if let peek { Button("See today meanwhile", action: peek).buttonStyle(.primary(isSolid: false)).padding(.top, 14) }
        }
        .atFoot()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Busy {
    /// The one thing it is doing now, for a line by itself.
    @MainActor var doing: String { isPlanning ? String(localized: PlanSteps.names[stage]) : title }
}

/// The same, opened from the page while a new plan is made.
struct ProgressSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(store.snapshot?.busy?.title ?? String(localized: "Done")).display()
            PlanSteps(busy: store.snapshot?.busy)
            Spacer(minLength: 0)
        }
        .sheetMargins()
        .opens(at: 356)
        .onChange(of: store.snapshot?.busy?.isPlanning) { _, isPlanning in if isPlanning != true { dismiss() } }
    }
}
