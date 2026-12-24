import SwiftUI

/// Apple Health: on or off, and what that does.
struct AppleHealthView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var health = AppleHealth.shared
    @State private var isBusy = false

    var body: some View {
        CardList {
            Section {
                if !health.isOn {
                    Prose("Your sleep and recovery set how hard each day is. Workouts and weigh-ins sync both ways.").padding(.vertical, 6)
                } else {
                    LabeledContent("Last synced", value: health.isFilling ? String(localized: "Getting earlier years") : health.syncedAt?.formatted(.relative(presentation: .named)) ?? String(localized: "Not since Cue opened"))
                }
            }
            Section {
                if health.isOn {
                    Button("Sync now") { run { await health.sync(all: true) } }.foregroundStyle(.tint)
                    Button("Choose what Cue reads") { openURL(.health) }.foregroundStyle(.tint)
                    Button("Turn off", role: .destructive) { health.turnOff() }.foregroundStyle(.red)
                } else {
                    Button("Turn on") { run { do { try await health.turnOn() } catch { store.problem = error.localizedDescription } } }
                        .buttonStyle(.primary).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            } footer: {
                if health.isOn { Footnote("To choose what Cue reads, tap your picture in Health, then Apps, then Cue.") }
            }
        }
        .disabled(isBusy)
        .navigationTitle("Apple Health")
    }

    private func run(_ work: @escaping () async -> Void) {
        isBusy = true
        Task { await work(); isBusy = false }
    }
}
