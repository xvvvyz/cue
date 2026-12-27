import SwiftUI

/// Whether Cue may know where the phone is, for the sun: asked for in setup, and to be changed at any time in Settings.
struct LocationRow: View {
    /// With what it is for, and nothing to press once it is on.
    var isSetup = false
    @State private var here = Whereabouts.shared

    private var state: LocalizedStringResource {
        here.isOffForAll ? "Off on this iPhone" : here.isOn ? "On" : here.status == .notDetermined ? "Off" : "Off for Cue"
    }

    var body: some View {
        if isSetup, here.isOn {
            LabeledContent("Location") { Text("On") }
        } else if isSetup {
            LocationButton { Label { Named("Use my location", "So the sun in Cue matches yours") } icon: { Image(systemName: "location") } }
                .foregroundStyle(.tint)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        } else {
            LocationButton { LabeledContent { HStack(spacing: 10) { Text(state); Chevron() } } label: { PlaceLabel("Location", "location.fill") }.contentShape(.rect) }
                .buttonStyle(.plain)
        }
    }
}

/// Goes to where location is turned on or off: the phone's own question the first time, and its Settings after that.
struct LocationButton<Label: View>: View {
    @ViewBuilder let label: Label
    @State private var here = Whereabouts.shared
    @State private var isExplaining = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { press() } label: { label }
            // There is no way to open that page itself: the nearest an app may open is its own.
            .asking("Location is off on this iPhone", "It’s off for every app. In Settings, go to Privacy & Security, then Location Services, and turn it on.", isPresented: $isExplaining, .openSettings, .cancel)
    }

    private func press() {
        if here.isOffForAll { isExplaining = true } else if here.status == .notDetermined { here.ask() } else { openURL(.settings) }
    }
}
