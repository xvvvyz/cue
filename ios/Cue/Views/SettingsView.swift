import SwiftUI

/// The few things worth setting: what is planned and when, what Cue knows, and what it may use on this phone.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var startingOver = false
    @State private var startingFood = false

    var body: some View {
        NavigationStack {
            CardList(isHeaded: true) {
                if let profile = store.snapshot?.profile {
                    if !store.isDemo { Parts(profile: profile, startFood: { startingFood = true }) }
                    Section {
                        NavigationLink { NotesView() } label: { PlaceLabel("What Cue remembers", "bookmark.fill", profile.notes.isEmpty ? nil : "\(profile.notes.count)") }
                    } header: { Apart() }
                    Preferences(profile: profile)
                }
                Section {
                    if AppleHealth.isAvailable {
                        NavigationLink { AppleHealthView() } label: { PlaceLabel("Apple Health", "heart.fill", String(localized: AppleHealth.shared.isOn ? "On" : "Off")) }
                    }
                    LocationRow()
                } header: { Heading("On this iPhone").inList() }
                Section {
                    if !store.isDemo { NavigationLink { DevicesView() } label: { PlaceLabel("Devices", "iphone") } }
                    NavigationLink { SourcesView() } label: { PlaceLabel("Where the numbers come from", "book.fill") }
                    Link(destination: URL(string: "https://cuefor.me/privacy")!) { PlaceLabel("Privacy", "hand.raised.fill") }.foregroundStyle(.primary)
                    // It asks first, so it need not shout.
                    if !store.isDemo { Button { startingOver = true } label: { PlaceLabel("Start over", "arrow.counterclockwise") }.foregroundStyle(.primary) }
                } header: { Apart() }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            .asking("Start over?", store.snapshot?.cycle == nil ? "Your workouts, weight and sleep are kept." : "Your workouts, weight, sleep and cycle are kept.", isPresented: $startingOver, Choice("Erase my plan and setup", .destructive) { Task { await store.ask("reset") }; dismiss() }, .cancel)
        }
        .overlay(alignment: .top) { Answers() }
        .over($startingFood) { if let profile = store.snapshot?.profile { FoodStart(profile: profile) } }
    }
}

/// The same choice as in setup, to change at any time.
private struct Parts: View {
    let profile: Profile
    /// Food takes a few answers first.
    let startFood: () -> Void
    @Environment(Store.self) private var store
    /// To be sure of first, because something of theirs goes with it.
    @State private var stopping: Part?

    var body: some View {
        Section {
            ForEach(Part.allCases) { part in
                Toggle(isOn: Binding(get: { profile.plans(part) }, set: { turn(part, $0) })) { PlaceLabel(part.name, part.symbol) }
                    .asking(part == .food ? "Stop planning food?" : "Stop planning runs?", part == .food ? "The meals and groceries planned for the days ahead go away." : "Your races go away too.", isPresented: Binding(get: { stopping == part }, set: { if !$0 { stopping = nil } }), Choice("Stop", .destructive) { set(part, false) }, .cancel)
            }
        } header: { Heading("What Cue plans").inList() }
    }

    private func turn(_ part: Part, _ isOn: Bool) {
        if part == .food, isOn { startFood() }
        else if !isOn, part == .food || (part == .run && store.snapshot?.races?.isEmpty == false) { stopping = part }
        else { set(part, isOn) }
    }

    private func set(_ part: Part, _ isOn: Bool) {
        Task {
            switch part {
            case .food, .sleep:
                await store.ask("profile", ["off": (profile.off ?? []).filter { $0 != part } + (isOn ? [] : [part])])
            case .lift, .run:
                guard var goals = store.snapshot?.goals else { return }
                if part == .lift { goals.liftsPerWeek = isOn ? 3 : 0 } else { goals.runsPerWeek = isOn ? 3 : 0 }
                if part == .run, !isOn { goals.races = [] }
                await store.ask("goals", goals)
            }
        }
    }
}

/// When and how they like things.
private struct Preferences: View {
    let profile: Profile
    @Environment(Store.self) private var store
    @AppStorage(Voice.key) private var isTalking = true
    @AppStorage(MapApp.key) private var maps = ""

    private func bind<T: Encodable>(_ key: String, _ value: T) -> Binding<T> {
        Binding(get: { value }, set: { new in Task { await store.ask("profile", [key: new]) } })
    }

    var body: some View {
        Section {
            WakePicker(time: bind("wake", profile.wake))
            Picker(selection: bind("sleepNeed", profile.sleepNeed)) {
                ForEach(Array(Set(stride(from: 420, through: 570, by: 30)).union([profile.sleepNeed])).sorted(), id: \.self) { Text(Format.duration(Double($0))).tag($0) }
            } label: { PlaceLabel("Hours of sleep", "bed.double.fill") }
            if profile.trains { TrainPicker(time: bind("train", profile.train)) }
            if profile.plans(.run) { Toggle(isOn: $isTalking) { PlaceLabel("Voice on runs", "speaker.wave.2.fill") } }
            if profile.plans(.food) {
                Picker(selection: bind("shopDay", profile.shopDay)) {
                    ForEach(0..<7, id: \.self) { Text(Calendar.current.standaloneWeekdaySymbols[$0].localizedCapitalized).tag($0) }
                } label: { PlaceLabel("Shopping day", "cart.fill") }
                if MapApp.installed.count > 1 { directions }
            }
        } header: { Heading("Preferences").inList() }
    }

    private var directions: some View {
        let app = MapApp.chosen(maps)
        return Picker(selection: Binding(get: { app }, set: { maps = $0?.rawValue ?? "" })) {
            Text("Ask").tag(MapApp?.none)
            ForEach(MapApp.installed) { Text($0.name).tag(MapApp?.some($0)) }
        } label: { PlaceLabel("Directions", "map.fill") }
    }
}
