import SwiftUI

/// The page of setup with things to pick, most of which the phone may know already.
struct AboutPage: View {
    @Binding var form: SetupForm
    @State private var isImporting = false

    var body: some View {
        Form {
            Group {
                if form.has(.food) { Section { BodyFields(form: $form) } header: { title } }
                Section {
                    WakePicker(time: $form.wake, isPlain: true)
                    if form.trains { TrainPicker(time: $form.train, isPlain: true) }
                    if form.has(.food) { ZipField(zip: $form.zip) } else {
                        SexPicker(sex: $form.sex)
                        if form.trains { UnitsPicker(units: $form.units) }
                    }
                    if form.sex == "female" {
                        Toggle(isOn: $form.cycle) { Named("Plan around my cycle", "Kept on your server") }
                        if form.cycle {
                            Button { isImporting = true } label: {
                                HStack { Named(String(localized: "Import your periods"), form.periods > 0 ? Format.count(form.periods, "Got 1 period", "Got \(form.periods) periods") : String(localized: "From Apple Health, Flo, Clue or drip")); Spacer(); Chevron() }.contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    LocationRow(isSetup: true)
                } header: { if !form.has(.food) { title } }
            }
            .listRowBackground(CardFill())
        }
        .cardList(isHeaded: true)
        .scrollDismissesKeyboard(.interactively)
        .over($isImporting) { NavigationStack { CycleImport { form.periods = $0 } } }
    }

    private var title: some View {
        Text("About you").display().foregroundStyle(.primary).textCase(nil)
            .padding(.top, 24).padding(.bottom, 20).listRowInsets(EdgeInsets())
    }
}

private struct SexPicker: View {
    @Binding var sex: String
    var body: some View { Picker("Sex", selection: $sex) { Text("Male").tag("male"); Text("Female").tag("female") } }
}

private struct UnitsPicker: View {
    @Binding var units: String
    var body: some View { Picker("Units", selection: $units) { Text("Pounds, miles").tag("imperial"); Text("Kilos, kilometers").tag("metric") } }
}

private struct ZipField: View {
    @Binding var zip: String
    var body: some View {
        LabeledContent("ZIP code") {
            TextField("For your grocery store", text: $zip).textContentType(.postalCode).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).foregroundStyle(.tint)
        }
    }
}

/// What calories are worked out from. The rows of a section.
private struct BodyFields: View {
    @Binding var form: SetupForm
    @State private var weight = ""
    @State private var isAsking = false
    @Environment(Store.self) private var store

    private var imperial: Bool { form.isImperial }
    private static let thisYear = Calendar.days.component(.year, from: .now)

    var body: some View {
        if AppleHealth.isAvailable, !AppleHealth.shared.isOn { fill("Fill in from Apple Health", "heart", useHealth) }
        SexPicker(sex: $form.sex)
        Picker("Born", selection: $form.birthYear) {
            ForEach((Self.thisYear - 95...Self.thisYear - 14).reversed(), id: \.self) { Text(String($0)).tag($0) }
        }
        UnitsPicker(units: $form.units)
        Picker("Height", selection: Binding(get: { Int((form.heightCm / (imperial ? 2.54 : 1)).rounded()) }, set: { form.heightCm = Double($0) * (imperial ? 2.54 : 1) })) {
            ForEach(imperial ? 48...84 : 120...215, id: \.self) { Text(verbatim: imperial ? "\($0 / 12)′ \($0 % 12)″" : Format.amount("\($0)", "cm")).tag($0) }
        }
        NumberField("Weight", $weight, imperial ? "lb" : "kg")
            .onAppear(perform: showWeight)
            .onChange(of: weight) { read() }
            .onChange(of: form.units) { read() }
        // What Cue plans is counted already.
        if !(form.has(.lift) && form.has(.run)) {
            Picker(form.trains ? "Other exercise" : "Exercise", selection: $form.exerciseDays) {
                ForEach(0...7, id: \.self) { n in Text(n == 0 ? String(localized: "None") : Format.count(n, "1 day a week", "\(n) days a week")).tag(n) }
            }
        }
    }

    private func fill(_ title: LocalizedStringResource, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label { Text(title) } icon: { Image(systemName: symbol) } }.foregroundStyle(.tint).disabled(isAsking)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// Puts in what is known and leaves the rest as it was.
    private func take(birthYear: Int?, heightCm: Double?, weightKg: Double?) {
        if let birthYear { form.birthYear = min(max(birthYear, Self.thisYear - 95), Self.thisYear - 14) }
        if let heightCm { form.heightCm = min(max(heightCm, 122), 213) }
        if let weightKg { form.weightKg = weightKg; showWeight() }
    }

    /// One permission, for the form now and the watch from here on.
    private func useHealth() {
        isAsking = true
        Task {
            do {
                try await AppleHealth.shared.turnOn(aboutThem: true)
                let person = await AppleHealth.shared.person()
                if let sex = person.sex { form.sex = sex }
                take(birthYear: person.birthYear, heightCm: person.heightCm, weightKg: person.weightKg)
            } catch { store.problem = error.localizedDescription }
            isAsking = false
        }
    }

    private func showWeight() {
        if form.weightKg > 0 { weight = Format.number(((form.weightKg * Format.perKilo(imperial)) * 10).rounded() / 10) }
    }

    private func read() {
        form.weightKg = Format.typed(weight) / Format.perKilo(imperial)
    }
}

/// What setup would have asked, for someone who has Cue plan their food only now.
struct FoodStart: View {
    @State private var form: SetupForm
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(profile: Profile) {
        var form = SetupForm()
        form.parts = Part.allCases.filter { $0 == .food || profile.plans($0) }
        form.sex = profile.sex ?? form.sex
        form.birthYear = profile.birthYear ?? form.birthYear
        form.heightCm = profile.heightCm ?? form.heightCm
        form.weightKg = profile.weightKg
        form.units = profile.units
        form.zip = profile.zip
        form.food = profile.food
        form.exerciseDays = profile.exerciseDays ?? 0
        _form = State(initialValue: form)
    }

    var body: some View {
        SheetForm(title: String(localized: "Plan my food"), canSave: form.isReady, isLong: true, save: save) {
            Section {
                TextField("", text: $form.food, axis: .vertical).lineLimit(3...8).accessibilityLabel("What do you eat?").example(SetupForm.foodExample, in: form.food)
            } header: { Heading("What do you eat?").inList() }
            Section { BodyFields(form: $form) }
            Section { ZipField(zip: $form.zip) }
        }
    }

    private func save() {
        struct Start: Encodable { let off: [Part], sex: String, birthYear: Int, heightCm: Double, weightKg: Double, units: String, zip: String, food: String, exerciseDays: Int }
        Task {
            let off = (store.snapshot?.profile?.off ?? []).filter { $0 != .food }
            if await store.ask("profile", Start(off: off, sex: form.sex, birthYear: form.birthYear, heightCm: form.heightCm, weightKg: form.weightKg, units: form.units, zip: form.zip, food: form.food, exerciseDays: form.exerciseDays)) { dismiss() }
        }
    }
}
