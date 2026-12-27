import SwiftUI

/// The few things worth setting: what is planned and when, what Cue may use, and what it knows.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var startingOver = false
    @State private var leaving = false
    @State private var topic: Topic?
    @State private var startingFood = false
    @AppStorage(Voice.key) private var isTalking = true
    @AppStorage(MapApp.key) private var maps = ""

    var body: some View {
        NavigationStack {
            CardList(isHeaded: true) {
                if let profile = store.snapshot?.profile {
                    if !store.isDemo { Parts(profile: profile, startFood: { startingFood = true }, planAgain: planAgain) }
                    Routine(profile: profile)
                }
                Section {
                    if AppleHealth.isAvailable {
                        NavigationLink { AppleHealthView() } label: { PlaceLabel("Apple Health", "heart.fill", String(localized: AppleHealth.shared.isOn ? "On" : "Off")) }
                    }
                    LocationRow()
                    if store.plans(.run) { Toggle(isOn: $isTalking) { PlaceLabel("Voice on runs", "speaker.wave.2.fill") } }
                    if store.plans(.food), MapApp.installed.count > 1 { directions }
                    if !store.isDemo { NavigationLink { DevicesView() } label: { PlaceLabel("Devices", "iphone") } }
                } header: { Heading("App").inList() }
                if store.snapshot?.profile != nil { Notes { topic = .note } }
                Section {
                    NavigationLink("Where the numbers come from") { SourcesView() }
                    Link("Privacy", destination: URL(string: "https://cuefor.me/privacy")!).foregroundStyle(.tint)
                } header: { Heading("About").inList() }
                if !store.isDemo {
                    Section {
                        Button("Use another server") { leaving = true }.foregroundStyle(.tint)
                        Button("Start over", role: .destructive) { startingOver = true }.foregroundStyle(.red)
                    } header: { Apart() }
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            .scrollDismissesKeyboard(.interactively)
            .asking("Start over?", store.snapshot?.cycle == nil ? "Your workouts, weight and sleep are kept." : "Your workouts, weight, sleep and cycle are kept.", isPresented: $startingOver, Choice("Erase my plan and setup", .destructive) { Task { await store.ask("reset") }; dismiss() }, .cancel)
            .asking("Use another server?", "This one keeps everything it has. What it hasn’t received yet is lost.", isPresented: $leaving, Choice("Disconnect", .destructive) { store.unpair() }, .cancel)
        }
        .overlay(alignment: .top) { Answers() }
        .asks($topic)
        .over($startingFood) { if let profile = store.snapshot?.profile { FoodStart(profile: profile) } }
    }

    private func planAgain() {
        Task { await store.ask("plan", ["reason": "They asked for something different."]) }
        dismiss()
    }

    private var directions: some View {
        let app = MapApp.chosen(maps)
        return Picker(selection: Binding(get: { app }, set: { maps = $0?.rawValue ?? "" })) {
            Text("Ask").tag(MapApp?.none)
            ForEach(MapApp.installed) { Text($0.name).tag(MapApp?.some($0)) }
        } label: { PlaceLabel("Directions", "map.fill") }
    }
}

/// The same choice as in setup, to change at any time.
private struct Parts: View {
    let profile: Profile
    /// Food takes a few answers first.
    let startFood: () -> Void
    let planAgain: () -> Void
    @Environment(Store.self) private var store
    /// To be sure of first, because something of theirs goes with it.
    @State private var stopping: Part?

    var body: some View {
        Section {
            ForEach(Part.allCases) { part in
                PartToggle(part: part, isOn: Binding(get: { profile.plans(part) }, set: { turn(part, $0) }))
                    .asking(part == .food ? "Stop planning food?" : "Stop planning runs?", part == .food ? "The meals and groceries planned for the days ahead go away." : "Your races go away too.", isPresented: Binding(get: { stopping == part }, set: { if !$0 { stopping = nil } }), Choice("Stop", .destructive) { set(part, false) }, .cancel)
            }
            if store.plans(.food) {
                Button("Plan my food again", action: planAgain)
                    .foregroundStyle(store.snapshot?.busy == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.quiet))
                    .disabled(store.snapshot?.busy != nil)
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

private struct Routine: View {
    let profile: Profile
    @Environment(Store.self) private var store

    private func bind<T: Encodable>(_ key: String, _ value: T) -> Binding<T> {
        Binding(get: { value }, set: { new in Task { await store.ask("profile", [key: new]) } })
    }

    var body: some View {
        Section {
            WakePicker(time: bind("wake", profile.wake))
            Picker("Sleep", selection: bind("sleepNeed", profile.sleepNeed)) {
                ForEach(Array(Set(stride(from: 420, through: 570, by: 30)).union([profile.sleepNeed])).sorted(), id: \.self) { Text(Format.duration(Double($0))).tag($0) }
            }
            if profile.trains { TrainPicker(time: bind("train", profile.train)) }
            if profile.plans(.food) {
                Picker("Shopping day", selection: bind("shopDay", profile.shopDay)) {
                    ForEach(0..<7, id: \.self) { Text(Calendar.current.standaloneWeekdaySymbols[$0].localizedCapitalized).tag($0) }
                }
            }
        } header: { Heading("Routine").inList() }
    }
}

/// What it learned about them, each to be put right where it stands. One that is emptied is forgotten.
private struct Notes: View {
    let remember: () -> Void
    @Environment(Store.self) private var store
    @State private var notes: [Note] = []
    /// What is on its way to the server. Until it is there, what is here is newer.
    @State private var sent: [String]?
    @FocusState private var editing: UUID?

    private struct Note: Identifiable { let id = UUID(); var text: String }
    private var saved: [String] { store.snapshot?.profile?.notes ?? [] }

    var body: some View {
        Section {
            ForEach($notes) { $note in
                let isRead = editing != note.id && !note.text.isEmpty
                TextField("Leave empty to forget", text: $note.text, axis: .vertical)
                    // Until it is typed in it is read, with its lines as even as any other.
                    .foregroundStyle(isRead ? AnyShapeStyle(.clear) : AnyShapeStyle(.primary))
                    .background(alignment: .topLeading) { if isRead { Prose(note.text).accessibilityHidden(true) } }
                    .focused($editing, equals: note.id)
                    .submitLabel(.done)
                    // Return is for being done with it, not for another line.
                    .onChange(of: note.text) { _, new in
                        guard new.contains("\n") else { return }
                        note.text = new.replacingOccurrences(of: "\n", with: " ")
                        editing = nil
                    }
                    .onChange(of: editing) { [id = note.id] old, _ in if old == id { save() } }
                    .onDisappear { [id = note.id] in if editing == id { save() } }
            }
            .onDelete { at in notes.remove(atOffsets: at); save() }
            Button("Add something", systemImage: "plus", action: remember).foregroundStyle(.tint)
                .onChange(of: saved, initial: true) { show() }
        } header: { Heading("What Cue remembers").inList() }
    }

    /// As the server has it, but never under their fingers.
    private func show() {
        guard editing == nil, sent == nil, notes.map(\.text) != saved else { return }
        notes = saved.map { Note(text: $0) }
    }

    private func save() {
        let new = notes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard new != sent ?? saved else { return show() }
        sent = new
        Task {
            await store.ask("profile", ["notes": new])
            guard sent == new else { return }
            sent = nil
            // Also when it did not work: then it is as it was.
            show()
        }
    }
}
