import SwiftUI

/// What Cue is for, a few short questions about just that, then what Cue made of them. The facts are picked; the rest is said in
/// plain words and read by Claude: the goals while the last questions are answered, so that what
/// they come to can be looked over before anything is built on it.
struct SetupView: View {
    @Environment(Store.self) private var store
    @State private var page = Page.parts
    @State private var form = SetupForm.saved
    @State private var reading: Task<Void, Never>?
    /// The words the goals were read from, to read them again only if those change.
    @State private var readFrom: Said?
    @State private var couldNotRead = false
    @State private var isSending = false
    @State private var isTelling = false
    @State private var dictation = Dictation()
    @FocusState private var isFocused: Bool
    /// The goal that is open, from what it came to.
    @State private var editing: Aim?

    private enum Page { case parts, aim, about, train, eat, week, review }

    /// Only what the parts they picked need to know.
    private var pages: [Page] {
        guard form.trains || form.has(.food) else { return [.parts, .about] }
        return [.parts, .aim, .about] + (form.trains ? [.train] : []) + (form.has(.food) ? [.eat] : []) + [.week, .review]
    }
    private var index: Int { pages.firstIndex(of: page) ?? 0 }
    private var isLast: Bool { page == pages.last }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                ForEach(pages, id: \.self) { p in Capsule().fill(.white.opacity((pages.firstIndex(of: p) ?? 0) <= index ? 1 : 0.32)).frame(height: 5) }
            }
            .padding(.horizontal, .margin).padding(.top, 12)
            Group {
                switch page {
                case .parts: PartsPage(parts: $form.parts)
                case .aim:
                    question("What are you working toward?", nil,
                             form.has(.run) ? "Get ripped, and run a 10K in the spring." : form.has(.lift) ? "Get ripped, and bench two plates." : "Lose the last ten pounds, and stop ordering in.", $form.aim)
                case .about: AboutPage(form: $form)
                case .train:
                    if form.has(.lift) {
                        question("How do you train?", "You can import a StrongLifts, Strong or Hevy export, a spreadsheet, a PDF or a screenshot.",
                                 "Squat 5×5 at 225, bench 5×5 at 165. At home, with two 45s and four 10s… Leave it empty for StrongLifts 5×5.", $form.training, adding: $store.program)
                    } else {
                        question("How do you run?", nil, "Three times a week, about 12 miles, long run on Sundays… Leave it empty for three easy runs.", $form.training)
                    }
                case .eat:
                    question("What do you eat?", "Add photos of your fridge and cupboards to use up what you have.",
                             SetupForm.foodExample, $form.food, adding: $store.kitchen)
                case .week:
                    question("What’s your week like?", nil,
                             form.has(.food) ? "9 to 5 on weekdays, 30 minutes for dinner, Trader Joe’s…" : "9 to 5 on weekdays, an hour to train…", $form.life)
                case .review: review
                }
            }
            .transition(.blurReplace)
            .id(page)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
                .padding(.horizontal, -40)
            }
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if index > 0 { RoundButton(symbol: "chevron.left", label: "Back") { withAnimation(.smooth) { page = pages[index - 1] } } }
                    if let skipped, form.parts.contains(where: { !skipped.contains($0) }) {
                        Button(page == .eat ? "Skip food" : "Skip training") { turn(without: skipped) }.buttonStyle(.primary(isSolid: false))
                    }
                    Button { forward() } label: { if isSending { ProgressView() } else { Text(isLast ? "Build my plan" : "Next") } }
                        .buttonStyle(.primary)
                        .disabled(isSending || form.parts.isEmpty || (page == .about && !form.isReady) || (page == .review && form.goals == nil))
                }
            }
            .atFoot()
        }
        .inColumn()
        .onChange(of: form) { form.save() }
        .asking("Cue plans with Claude", "What you tell and show Cue, and any health data you allow, goes to your own server. It sends what a plan needs to Claude, an AI made by Anthropic.\n\nCue isn’t medical advice. Ask your doctor before big changes to how you eat or train.", isPresented: $isTelling, Choice("Agree") { UserDefaults.standard.set(true, forKey: Self.agreed); forward() }, .cancel)
        .onAppear { if let error = store.snapshot?.error { store.problem = error; page = pages.last ?? .parts } }
    }

    /// What leaving out this page leaves out of Cue.
    private var skipped: [Part]? { page == .eat ? [.food] : page == .train ? [.lift, .run] : nil }

    private func turn(without dropped: [Part] = []) {
        isFocused = false
        let next = pages[index + 1]
        Task {
            await dictation.stop()
            withAnimation(.smooth) {
                form.parts.removeAll { dropped.contains($0) }
                // With only sleep left there is nothing more to ask.
                page = pages.contains(next) ? next : pages.last ?? .parts
            }
            if hasSaidGoals { read() }
        }
    }

    /// Whether what the goals are made from is behind them.
    private var hasSaidGoals: Bool { [.eat, .week, .review].contains(page) }

    /// Nothing of theirs is sent before they said yes to where it goes.
    static let agreed = "agreed"

    private func question(_ title: LocalizedStringResource, _ hint: LocalizedStringResource?, _ example: LocalizedStringResource, _ text: Binding<String>, adding: Binding<Attachments>? = nil) -> some View {
        // A program may be in a file. A kitchen is only photographed.
        let isTraining = page == .train, limit = isTraining ? 8 : 10
        return QuestionPage(title: title, hint: hint) {
            // Everything there is to say or show goes in one place.
            VStack(alignment: .leading, spacing: 16) {
                if let adding, !adding.wrappedValue.isEmpty { AttachmentStrip(attached: adding, size: 92) }
                TextField("", text: text, axis: .vertical)
                    .accessibilityLabel(Text(title))
                    .lineLimit(5...)
                    .example(example, in: text.wrappedValue)
                    .focused($isFocused)
                    .pastes(into: adding, takesFiles: isTraining, limit: limit)
                HStack {
                    if let adding { AttachButton(attached: adding, title: isTraining ? "Import" : "Photos", takesFiles: isTraining, limit: limit) }
                    Spacer()
                    MicButton(text: text, dictation: dictation, isTyping: $isFocused)
                }
            }
            .padding(16)
        }
    }

    // MARK: What it comes to

    private var review: some View {
        List {
            Group {
                if let goals = form.goals {
                    GoalCards(goals: goals, parts: Set(form.parts), imperial: form.isImperial, today: store.now.day, change: change, editing: $editing)
                } else {
                    Section { Waiting("Putting it together").padding(.vertical, 6) }.listRowBackground(CardFill())
                }
                Section {} header: {
                    if couldNotRead { Prose("Cue couldn’t read your goals just now. Set them here.").font(.body).foregroundStyle(.primary).textCase(nil).listRowInsets(EdgeInsets()) }
                }
            }
        }
        .cardList(isHeaded: true)
        .edits($editing, in: form.goals, imperial: form.isImperial, change: change)
        .safeAreaInset(edge: .top, spacing: 0) {
            Prose("Here’s the plan").display()
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, .margin).padding(.top, 24).padding(.bottom, 20)
        }
        .onAppear { read() }
    }

    /// What they added to a part they then left out stays here.
    private var program: Attachments { form.trains ? store.program : Attachments() }

    private struct Said: Encodable, Equatable {
        var aim: String, training: String, units: String, sex: String
        var heightCm: Double, weightKg: Double, birthYear: Int
        var programImages: [Photo], files: [Upload], parts: [Part]
    }

    /// Has Claude work out the goals, in the background. What was put right by hand stays until the words change.
    private func read() {
        let said = Said(aim: form.aim, training: form.training, units: form.units, sex: form.sex, heightCm: form.heightCm, weightKg: form.weightKg, birthYear: form.birthYear,
                        programImages: program.photos, files: program.files, parts: form.parts.filter { $0 == .lift || $0 == .run }) // Food and sleep change no goals.
        guard said != readFrom, readFrom != nil || form.goals == nil || !isLast else { return }
        readFrom = said
        form.goals = nil
        couldNotRead = false
        reading?.cancel()
        reading = Task {
            let goals: Goals? = await store.fetch("goals/read", said, wait: 60, quietly: true)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { form.goals = goals ?? .standard(for: form.parts); couldNotRead = goals == nil }
            // Tried again when they come back to it.
            if goals == nil { readFrom = nil }
        }
    }

    /// Shows a change at once, and the training it leads to a moment later.
    private func change(_ new: Goals) {
        form.goals = new
        reading = Task {
            struct Ask: Encodable { let goals: Goals, units: String
                private enum Key: String, CodingKey { case units }
                func encode(to encoder: Encoder) throws { try goals.encode(to: encoder); var box = encoder.container(keyedBy: Key.self); try box.encode(units, forKey: .units) }
            }
            if let whole: Goals = await store.fetch("goals/preview", Ask(goals: new, units: form.units)), form.goals == new { withAnimation(.smooth) { form.goals = whole } }
        }
    }

    /// The form and the photos, as one flat object.
    private struct Answers: Encodable {
        let form: SetupForm
        let images: [Photo]
        let program: Attachments
        private enum Key: String, CodingKey { case images, programImages, files }

        func encode(to encoder: Encoder) throws {
            try form.encode(to: encoder)
            var box = encoder.container(keyedBy: Key.self)
            try box.encode(images, forKey: .images)
            try box.encode(program.photos, forKey: .programImages)
            try box.encode(program.files, forKey: .files)
        }
    }

    private func forward() {
        isFocused = false
        guard UserDefaults.standard.bool(forKey: Self.agreed) else { isTelling = true; return }
        guard isLast else { return turn() }
        isSending = true
        Task {
            await dictation.stop()
            await store.ask("setup", Answers(form: form, images: form.has(.food) ? store.kitchen.photos : [], program: program))
            isSending = false
        }
    }
}

/// A question, and a card to answer it in.
private struct QuestionPage<Content: View>: View {
    let title: LocalizedStringResource
    let hint: LocalizedStringResource?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Prose(title).display()
                if let hint { Prose(hint).underTitle() }
                content.card().padding(.top, 20)
            }
            .padding(.top, 24)
            .padding(.horizontal, .margin)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }
}

/// The parts there are, to leave out what is not wanted.
private struct PartsPage: View {
    @Binding var parts: [Part]

    var body: some View {
        QuestionPage(title: "What should Cue plan?", hint: "Turn off what you don’t need. You can turn it back on later.") {
            VStack(spacing: 0) {
                ForEach(Part.allCases) { part in
                    if part != Part.allCases.first { Divider().padding(.leading, 56).padding(.trailing, 16) }
                    Toggle(isOn: Binding(get: { parts.contains(part) }, set: { isOn in
                        parts = Part.allCases.filter { $0 == part ? isOn : parts.contains($0) }
                    })) {
                        Label { Named(part.name, part.about) } icon: { Image(systemName: part.symbol).foregroundStyle(.quiet) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                }
            }
            .labelStyle(RowLabelStyle())
            .toggleStyle(Switch())
        }
    }
}

struct SetupForm: Codable, Equatable {
    var parts = Part.allCases
    var aim = ""
    /// What Cue made of it, as they left it.
    var goals: Goals?
    var sex = "male"
    var birthYear = 1995
    var heightCm = 178.0
    var weightKg = 0.0
    var units = Locale.current.measurementSystem == .metric ? "metric" : "imperial"
    var goal = "recomp"
    var wake = 390
    var train = "evening"
    var zip = ""
    var training = ""
    var food = ""
    var life = ""

    /// Days a week of exercise that Cue does not plan.
    var exerciseDays = 0
    /// Track periods, and take them into account.
    var cycle = false
    /// How many of them came from another app. They are on the server already.
    var periods = 0

    func has(_ part: Part) -> Bool { parts.contains(part) }
    var trains: Bool { has(.lift) || has(.run) }
    var isImperial: Bool { units == "imperial" }
    static let foodExample: LocalizedStringResource = "Love salmon and tacos. No mushrooms. Allergic to…"

    /// The body and the store matter to food only.
    var isReady: Bool { !has(.food) || (weightKg > 25 && !zip.isEmpty) }

    /// Kept as it is typed, so a failed try does not lose it.
    static var saved: SetupForm {
        let blank = SetupForm()
        guard let data = UserDefaults.standard.data(forKey: "setup"), let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let new = try? JSONEncoder().encode(blank), let all = try? JSONSerialization.jsonObject(with: new) as? [String: Any],
              // One saved by an older version has less in it.
              let whole = try? JSONSerialization.data(withJSONObject: all.merging(saved) { $1 }) else { return blank }
        return (try? JSONDecoder().decode(SetupForm.self, from: whole)) ?? blank
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "setup") }
}
