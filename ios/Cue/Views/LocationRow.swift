import SwiftUI

/// Whether Cue may know where the phone is, for the sun: asked for in setup, and to be changed at any time in You.
struct LocationRow: View {
    /// With what it is for, and nothing to press once it is on.
    var isSetup = false
    @State private var here = Whereabouts.shared
    @State private var isExplaining = false
    @Environment(\.openURL) private var openURL

    private var state: LocalizedStringResource {
        here.isOffForAll ? "Off on this iPhone" : here.isOn ? "On" : here.status == .notDetermined ? "Off" : "Off for Cue"
    }

    var body: some View {
        Group {
            if isSetup, !here.isOn {
                Button(action: press) {
                    Label { Named("Use my location", "So the sun in Cue matches yours") } icon: { Image(systemName: "location") }
                }
                .foregroundStyle(.tint)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            } else if isSetup {
                LabeledContent("Location") { Text("On") }
            } else {
                Button(action: press) {
                    LabeledContent { HStack(spacing: 10) { Text(state); Chevron() } } label: { Label("Location", systemImage: "location") }.contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        // There is no way to open that page itself: the nearest an app may open is its own.
        .asking("Location is off on this iPhone", "It’s off for every app. In Settings, go to Privacy & Security, then Location Services, and turn it on.", isPresented: $isExplaining, Choice("Open Settings") { settings() }, Choice("Cancel", .plain))
    }

    private func press() {
        if here.isOffForAll { isExplaining = true } else if here.status == .notDetermined { here.ask() } else { settings() }
    }

    /// Cue's own page there, which has its location on it.
    private func settings() { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
}
