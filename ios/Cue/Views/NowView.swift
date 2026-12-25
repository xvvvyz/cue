import SwiftUI

/// One surface. The day is an arc across the top, the thing to do now is under it, and
/// the rest of the week is below that.
struct NowView: View {
    @Environment(Store.self) private var store
    @State private var sheet: Sheet?
    @State private var session: Session?
    /// Looked at by moving the sun, instead of what is due.
    @State private var looking: String?
    @State private var position = ScrollPosition(edge: .top)
    @State private var isAway = false
    @State private var isScrolled = false
    @State private var showsEarlier = false
    /// What to open once the sheet in front has closed.
    @State private var afterSheet: Session?
    @State private var taps = 0

    enum Sheet: Identifiable {
        case task(CueTask), say, you, progress, rewards, medals([Rewards.Medal])
        var id: String {
            switch self {
            case .task(let t): t.id
            case .say: "say"
            case .you: "you"
            case .progress: "progress"
            case .rewards: "rewards"
            case .medals: "medals"
            }
        }
    }

    enum Session: Identifiable {
        case lift(CueTask, LiftDetail), run(CueTask?, RunDetail?), stretch(CueTask, StretchDetail)
        var id: String {
            switch self {
            case .lift(let t, _), .stretch(let t, _): t.id
            case .run: "run"
            }
        }
    }

    /// What fills the screen: the task looked at, or the one to do now.
    private var shown: Focus? {
        if let looking, let task = store.tasks.first(where: { $0.id == looking }) { return Focus(task: task, isDue: true) }
        return store.focus
    }

    var body: some View {
        let shown = shown
        let today = store.tasks.filter { $0.day == store.now.day }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SunArc(tasks: today, shown: shown?.task.id) { looking = $0?.id }.frame(height: 170)
                Hero(focus: shown, isLooking: looking != nil, skip: { act("skip", $0) }, later: { store.move($0, to: $1); toNow() }) { sheet = .task($0) }
                    .padding(.horizontal, 16).padding(.top, 24)
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(days(from: 0)) { DayCard(day: $0, open: { sheet = .task($0) }, act: act) }
                    if !days(before: 0).isEmpty {
                        if showsEarlier { ForEach(days(before: 0)) { DayCard(day: $0, open: { sheet = .task($0) }, act: act) } }
                        Button(showsEarlier ? "Hide earlier days" : "Show earlier days") { withAnimation(.smooth) { showsEarlier.toggle() } }
                            .buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(store.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 200 } action: { _, new in isAway = new }
        .runsOut(top: true, bar: 48, isScrolled: $isScrolled)
        .safeAreaBar(edge: .bottom) { bar(shown) }
        // Over the page rather than in it, so a long answer does not push it down. Outside the bar, touches would go through it.
        .overlay(alignment: .top) { NewsCards().padding(.horizontal, 16).padding(.top, 12) }
        .safeAreaBar(edge: .top) { top }
        .sensoryFeedback(.success, trigger: taps)
        .sheet(item: $sheet, onDismiss: { session = afterSheet; afterSheet = nil }) { sheet in
            Group {
                switch sheet {
                case .task(let task): TaskSheet(id: task.id) { start($0) }
                case .say: SayView(topic: .now(shown?.task))
                case .you: YouView()
                case .progress: ProgressSheet()
                case .rewards: NavigationStack { RewardsView().toolbarTitleDisplayMode(.inlineLarge) }
                case .medals(let medals): MedalSheet(medals: medals, isNew: true)
                }
            }
            .showsProblems(!store.isAsking)
            .sheetSurface(store.sky)
        }
        .fullScreenCover(item: $session) { session in
            Group {
                switch session {
                case .lift(let task, let detail): LiftView(task: task, detail: detail).staysOn()
                case .run(let task, let detail): RunView(task: task, detail: detail)
                case .stretch(let task, let detail): StretchView(task: task, detail: detail).staysOn()
                }
            }
            .background { SkyView(sky: store.sky) }
            .preferredColorScheme(store.sky.isDark ? .dark : .light)
            .showsProblems()
            .tint(store.accent)
        }
        .onChange(of: sheet != nil || session != nil) { _, isCovered in store.isCovered = isCovered }
        .onChange(of: store.now.day) { toNow() }
        .task(id: store.newMedals.isEmpty || sheet != nil || session != nil) {
            // A moment after whatever earned them has closed.
            guard !store.newMedals.isEmpty, sheet == nil, session == nil, (try? await Task.sleep(for: .seconds(0.9))) != nil else { return }
            sheet = .medals(store.takeMedals())
        }
        .onChange(of: store.opening, initial: true) { open(store.opening) }
        .task {
            if !store.isDemo { await Notifications.ask() }
            restore()
        }
    }

    // MARK: Pieces

    private var top: some View {
        HStack(alignment: .top, spacing: 12) {
            Status(isOverPage: $isScrolled) { sheet = .progress }.frame(maxWidth: .infinity, alignment: .leading)
            if let days = store.snapshot?.rewards?.streak.days, days > 1 {
                Button { sheet = .rewards } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill").foregroundStyle(store.accent).symbolEffect(.bounce, value: days)
                        Text("\(days)").figure().contentTransition(.numericText())
                    }
                    .padding(.horizontal, 14).frame(height: 44).contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel(Format.count(days, "1 day on plan", "\(days) days on plan"))
            }
            Button { sheet = .you } label: {
                ring
                    .frame(width: 24, height: 24)
                    .padding(10)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("You")
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    /// Today's calories, or how much of the day is done for someone who has no food in it.
    private var ring: DayRing {
        if let target = store.snapshot?.targets?.kcal { return DayRing(share: target > 0 ? store.eaten.kcal / target : 0) }
        let today = store.tasks.filter { $0.day == store.now.day }
        return DayRing(share: today.isEmpty ? 0 : Double(today.count { $0.status == .done }) / Double(today.count))
    }

    private func bar(_ shown: Focus?) -> some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                // Scrolled down the page, or with the sun moved.
                if isAway || looking != nil { RoundButton(symbol: isAway ? "arrow.up" : "arrow.uturn.backward", label: "Back to now") { toNow() } }
                if let task = shown?.task {
                    if task.status == .todo {
                        Button { press(task) } label: { Text(store.action(task)).contentTransition(.opacity) }
                            .buttonStyle(.primary(isSolid: shown?.isDue == true))
                    } else {
                        Button(task.undoing) { store.undo(task); toNow() }.buttonStyle(.primary(isSolid: false))
                    }
                } else {
                    Spacer()
                }
                RoundButton(symbol: "bubble.left.fill", label: "Tell Cue something") { sheet = .say }
            }
        }
        .atFoot()
        .animation(.smooth(duration: 0.3), value: isAway)
        .animation(.smooth(duration: 0.3), value: looking == nil)
    }

    private func toNow() {
        withAnimation(.smooth(duration: 0.5)) {
            looking = nil
            store.glance = nil
            position.scrollTo(edge: .top)
        }
    }

    /// From a widget, a control or a shortcut. What is up now is on the page already.
    private func open(_ id: String?) {
        guard let id else { return }
        store.opening = nil
        guard session == nil else { return }
        toNow()
        if id == "say" { sheet = .say; return }
        if id == store.focus?.task.id { sheet = nil } else if let task = store.tasks.first(where: { $0.id == id }) { sheet = .task(task) }
    }

    // MARK: Doing

    /// The main button. Quick things are done at once; the rest open what they need.
    private func press(_ task: CueTask) {
        switch task.detail {
        case .shop, .weigh: sheet = .task(task)
        case .prep where task.minutes > 5: sheet = .task(task)
        case .lift, .run, .stretch: start(task)
        default: act("done", task)
        }
    }

    private func act(_ op: String, _ task: CueTask) {
        // Something with a session, ticked off from the list, still counts as done as planned.
        var action = Action(op: op, task: task.id)
        if op == "done", case .lift(let detail) = task.detail {
            if task.id == store.underWay, let saved = Files.read(LiftSession.self, Lifting.file), saved.hasAny { action.lift = saved.result() } else {
                var s = LiftSession(task: task.id, detail: detail, now: .now.addingTimeInterval(TimeInterval(-task.minutes * 60)))
                s.fill()
                action.lift = s.result()
            }
        }
        if op == "done", case .shop = task.detail { sheet = .task(task); return }
        if op == "done", case .weigh = task.detail { sheet = .task(task); return }
        if task.id == store.underWay { Lifting.end() }
        taps += 1
        withAnimation(.smooth(duration: 0.5)) { store.perform(action) }
        if looking != nil { toNow() }
    }

    private func start(_ task: CueTask) {
        let next: Session? = switch task.detail {
        case .lift(let d) where !d.exercises.isEmpty: .lift(task, d)
        case .run(let d): .run(task, d)
        case .stretch(let d) where !d.holds.isEmpty: .stretch(task, d)
        default: nil
        }
        if sheet == nil { session = next } else { afterSheet = next; sheet = nil }
    }

    /// Goes back into a workout the app was closed in the middle of.
    private func restore() {
        guard session == nil else { return }
        if RunTracker.hasSaved {
            session = .run(nil, nil)
        } else if let saved = Files.read(LiftSession.self, Lifting.file), let task = store.tasks.first(where: { $0.id == saved.task }),
                  task.status == .todo, saved.isStarted, saved.startedAt > .now.addingTimeInterval(-4 * 3600), case .lift(let d) = task.detail {
            session = .lift(task, d)
        } else {
            // Too long ago to go on with, but what was done still counts.
            if let saved = Files.read(LiftSession.self, Lifting.file), saved.hasAny, store.tasks.first(where: { $0.id == saved.task })?.status == .todo {
                store.perform(Action(op: "done", task: saved.task, lift: saved.result(now: saved.lastDone ?? saved.startedAt)))
            }
            // Left on the lock screen by one that is over.
            Lifting.end()
        }
    }

    // MARK: Days

    private func days(from first: Int) -> [Day] { days { $0 >= first } }
    private func days(before first: Int) -> [Day] { days { $0 < first }.reversed() }

    private func days(_ isWanted: (Int) -> Bool) -> [Day] {
        Dictionary(grouping: store.tasks, by: \.day)
            .filter { isWanted(Moment.days(from: store.now.day, to: $0.key)) }
            .sorted { $0.key < $1.key }
            .map { Day(id: $0.key, tasks: $0.value) }
    }
}

private extension View {
    /// Keeps the screen lit, for what is followed from a distance.
    func staysOn() -> some View {
        onAppear { UIApplication.shared.isIdleTimerDisabled = true }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
