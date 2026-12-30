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
    @State private var scrolled = Scrolled()
    /// What to open once the sheet in front has closed.
    @State private var afterSheet: Session?
    @State private var taps = 0

    /// How far down the page is. Nothing is drawn from it, so nothing is drawn again as it changes.
    private final class Scrolled { var y: CGFloat = 0 }
    private struct Card: Equatable { var height: CGFloat; var ticked: Int }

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
                SunArc(tasks: today, shown: shown?.task.id) { task in
                    // With the list below, which moves as far as the card is higher or lower.
                    if looking != task?.id { withAnimation(.smooth(duration: 0.35)) { looking = task?.id } }
                }
                .frame(height: 170)
                Hero(focus: shown, isLooking: looking != nil) { sheet = .task($0) }
                    .padding(.horizontal, .margin).padding(.top, 24)
                    // Ticking something off below can put another card here, of another height. The list stays under the finger.
                    .onGeometryChange(for: Card.self) { [ticked = store.tasks.count { $0.status != .todo }] in Card(height: $0.size.height, ticked: ticked) } action: { old, new in
                        if isScrolled, old.ticked != new.ticked { position.scrollTo(y: max(0, scrolled.y + new.height - old.height)) }
                    }
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(store.tasks.filter { $0.day >= store.now.day }.byDay) { DayCard(day: $0, open: { sheet = .task($0) }, done: done) }
                }
                .padding(.horizontal, .margin)
                .padding(.bottom, 24)
            }
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
            scrolled.y = y
            if isAway != (y > 200) { isAway = y > 200 }
        }
        .runsOut(top: true, bar: 48, isScrolled: $isScrolled)
        .safeAreaBar(edge: .bottom) { bar(shown) }
        // Over the page rather than in it, so a long answer does not push it down. Outside the bar, touches would go through it.
        .overlay(alignment: .top) { NewsCards().padding(.horizontal, .margin).padding(.top, 12) }
        .safeAreaBar(edge: .top) { top }
        .sensoryFeedback(.success, trigger: taps)
        .sheet(item: $sheet, onDismiss: { session = afterSheet; afterSheet = nil }) { sheet in
            Group {
                switch sheet {
                case .task(let task): TaskSheet(id: task.id, start: start)
                case .say: SayView(topic: .now(shown?.task))
                case .you: YouView(start: start, done: done)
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
                        Text("\(days)").figure().rolls(days)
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
        .padding(.horizontal, .margin)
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
                        Button { press(task) } label: { Text(store.action(task)).contentTransition(.opacity) }.buttonStyle(.primary)
                    } else {
                        Button(task.undoing) { withAnimation(.smooth(duration: 0.5)) { store.undo(task) }; toNow() }.buttonStyle(.primary(isSolid: false))
                    }
                } else {
                    Spacer()
                }
                RoundButton(symbol: .tell, label: "Tell Cue something") { sheet = .say }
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
        sheet = id == store.focus?.task.id ? nil : store.tasks.first { $0.id == id }.map { .task($0) }
    }

    // MARK: Doing

    /// The main button. Quick things are done at once; the rest open what they need.
    private func press(_ task: CueTask) {
        // Where to run is chosen on its sheet.
        if task.isSession, task.kind != "run" { start(task) } else if task.isQuick { done(task) } else { sheet = .task(task) }
    }

    /// Or not done after all.
    private func done(_ task: CueTask) {
        let motion: Animation? = isScrolled ? nil : .smooth(duration: 0.5)
        if task.status != .todo { return withAnimation(motion) { store.undo(task) } }
        // Something with a session, ticked off from the list, still counts as done as planned.
        var action = Action(op: "done", task: task.id)
        switch task.detail {
        case .shop, .weigh: sheet = .task(task); return
        case .lift(let detail):
            if task.id == store.underWay, let saved = Files.read(LiftSession.self, Lifting.file), saved.hasAny { action.lift = saved.result() } else {
                // One from a day gone by was done then, or it would count as today's.
                let length = TimeInterval(task.minutes * 60)
                let start = (task.day < store.now.day ? Moment.date(day: task.day, minute: task.minute) : nil) ?? .now.addingTimeInterval(-length)
                var s = LiftSession(task: task.id, detail: detail, rack: store.snapshot?.program?.rack, now: start)
                s.fill()
                action.lift = s.result(now: start.addingTimeInterval(length))
            }
        default: break
        }
        if task.id == store.underWay { Lifting.end() }
        taps += 1
        withAnimation(motion) { store.perform(action) }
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
}

extension View {
    /// Keeps the screen lit, for what is followed from a distance.
    func staysOn(_ isOn: Bool = true) -> some View {
        onChange(of: isOn, initial: true) { UIApplication.shared.isIdleTimerDisabled = isOn }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
