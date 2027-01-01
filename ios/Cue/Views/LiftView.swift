import SwiftUI

/// A lifting session: one exercise at a time, one big button that logs the set and
/// starts the rest.
struct LiftView: View {
    let task: CueTask
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var session: LiftSession
    @State private var isStopping = false
    @State private var rang = 0
    /// How it went, once it is over.
    @State private var report: LiftReport?
    /// The best there was when it started.
    @State private var before = Store.shared.snapshot?.rewards
    /// The one being looked at.
    @State private var opened: LiftRecord?
    /// The exercise whose form is being checked.
    @State private var form: Shown?
    /// The set being looked at, when it is not the one that is next.
    @State private var look: LiftSession.Look?
    /// The exercise that was just finished on its circles, about to make way for the next one.
    @State private var finished: Finished?

    private struct Finished: Equatable { var entry: Int; var sets: [Int?] }

    init(task: CueTask, detail: LiftDetail) {
        self.task = task
        let saved = Files.read(LiftSession.self, Lifting.file)
        _session = State(initialValue: saved?.task == task.id ? saved! : LiftSession(task: task.id, detail: detail, rack: Store.shared.snapshot?.program?.rack))
    }

    var body: some View {
        ZStack {
            if let report { LiftSummary(report: report) { dismiss() }.transition(.blurReplace) } else { working.transition(.blurReplace) }
        }
        .onChange(of: session, initial: true) { old, new in
            if report == nil { Lifting.show(new, after: old) }
        }
        .task(id: finished) {
            // Time for another tap, which takes off a rep.
            guard let finished, (try? await Task.sleep(for: .seconds(1.5))) != nil, session.current == finished.entry else { return }
            withAnimation(.smooth) { session.goOn() }
        }
        // Whatever is done, it is about the next one again.
        .onChange(of: session.current) { look = nil }
        .onChange(of: session.entries.map { [$0.warmed] + $0.sets.map { $0 ?? -1 } }) { withAnimation(.snappy) { look = nil } }
        .onAppear { Lifting.changed = { new in withAnimation(.smooth) { session = new } } }
        .onDisappear { Lifting.changed = nil }
        .sensoryFeedback(.impact(weight: .medium), trigger: session.entries.map(\.share))
        .sensoryFeedback(.success, trigger: records) { old, new in new > old }
        .sensoryFeedback(.warning, trigger: rang)
        .task(id: session.hold?.ends ?? session.restEnds) {
            guard report == nil, let ends = session.hold?.ends ?? session.restEnds else { return }
            if ends > .now {
                try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow))
                if Task.isCancelled || report != nil { return }
                rang += 1
            }
            if session.hold != nil { withAnimation(.smooth) { session.settle() } } else { Lifting.refresh(session) }
        }
        .over($opened) { RecordSheet(record: $0) }
        .over($form) { FormSheet(shown: $0) }
        .asking("Throw this workout away?", isPresented: $isStopping, Choice("Throw it away", .destructive) { Lifting.end(); dismiss() }, Choice("Keep going", .plain))
    }

    private func leave(_ i: Int) {
        let e = session.entries[i]
        finished = e.isDone && !session.isDone ? Finished(entry: i, sets: e.sets) : nil
    }

    // MARK: Pieces

    private func record(_ i: Int) -> LiftRecord? {
        let e = session.entries[i]
        return session.isDeload ? nil : LiftRecord(e, over: before?.lifts.first { $0.name == e.plan.name }, unit: session.unit, day: store.now.day)
    }
    private var records: Int { session.entries.indices.count { record($0) != nil } }

    private var working: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $session.current) {
                ForEach(session.entries.indices, id: \.self) { i in
                    ExercisePage(entry: session.entries[i], look: session.shown(look, of: i), rack: session.rack, isDeload: session.isDeload && session.full?[i].isStarted != true, isRecord: record(i) != nil) {
                        session.adjust(i, up: $0)
                    } tap: {
                        session.tap(i, $0); leave(i)
                    } put: {
                        session.put(i, $0, $1); leave(i)
                    } skip: {
                        session.skip(i, $0)
                    } tapWarmup: {
                        session.tapWarmup(i, $0)
                    } skipWarmup: {
                        session.skipWarmup()
                    } lookAt: { isWarmup, set in
                        look = .init(entry: i, isWarmup: isWarmup, set: set)
                    } showRecord: {
                        opened = record(i)
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            // Once started it goes on without the page, and the page can be opened again.
            RoundButton(symbol: session.isStarted ? "chevron.down" : "xmark", label: "Close", size: 44) { if !session.isStarted { Lifting.end() }; dismiss() }
            HStack(spacing: 7) {
                ForEach(session.entries.indices, id: \.self) { i in
                    PartBar(done: session.entries[i].share)
                        .frame(height: 44).contentShape(.rect)
                        .onTapGesture { withAnimation(.smooth) { session.current = i } }
                        .accessibilityElement()
                        .accessibilityLabel(session.entries[i].plan.name)
                        .accessibilityValue("\(i + 1) of \(session.entries.count)")
                        .accessibilityAddTraits(i == session.current ? [.isButton, .isSelected] : .isButton)
                }
            }
            Text(session.startedAt, style: .timer)
                .font(.strong).monospacedDigit()
                .fixedSize()
            menu
        }
        .padding(.horizontal, .margin)
        .padding(.top, 6)
        .inColumn()
    }

    /// For the days it does not go as planned.
    private var menu: some View {
        let e = session.entries[session.current]
        return Menu {
            if let shown = Shown(e.plan.name, equipment: e.plan.equipment) { Button("Check form", systemImage: "figure.strengthtraining.traditional") { form = shown } }
            if e.isWarming { Button("Skip the warm-up", systemImage: "forward.end") { change { $0.skipWarmup() } } }
            if e.weight > 0, !e.isDone, !e.plan.timed {
                Button("10% lighter", systemImage: "minus.circle") { change { $0.ease($0.current) } }
            }
            if session.full != nil {
                Button("Back to full weight", systemImage: "arrow.uturn.backward") { change { $0.undoDeload() } }
            } else if !session.isDeload {
                // Over it and not under its name, where the system would center the symbol on all the lines. Short enough for one.
                Section("70% weight, fewer sets") {
                    Button("Deload just today", systemImage: "leaf") { change { $0.makeDeload() } }
                }
            }
            if session.isStarted {
                Section {
                    if session.hasAny { Button("Finish and save", systemImage: "checkmark") { finish() } }
                    Button("Throw it away", systemImage: "trash", role: .destructive) { isStopping = true }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Change this workout")
    }

    private func change(_ how: (inout LiftSession) -> Void) { withAnimation(.snappy) { how(&session) } }

    private var footer: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let ends = session.hold?.ends ?? session.restEnds, ends > context.date {
                    HStack(spacing: 14) {
                        Image(systemName: "timer").foregroundStyle(.tint)
                        Text(Format.timer(ends.timeIntervalSince(context.date).rounded(.up))).numeral(.semibold).contentTransition(.numericText(countsDown: true))
                        Spacer()
                        if session.hold != nil {
                            Text("Hold")
                        } else {
                            // The next set can be logged at any time, which ends the rest by itself.
                            Button("+30s") { session.restEnds = ends.addingTimeInterval(30) }.foregroundStyle(.tint)
                        }
                    }
                    .font(.strong)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .card()
                    .transition(.blurReplace)
                }
            }
            .animation(.smooth, value: session.restEnds)
            .animation(.smooth, value: session.hold)
            let entry = session.entries[session.current], shown = session.shown(look, of: session.current)
            if let shown, !session.isDone {
                // About the set on the bar above, and never about another.
                Button(back(from: shown, entry)) {
                    withAnimation(.smooth) {
                        if !shown.isWarmup { session.skipWarmup() } else if entry.isWarming { session.log(warmup: shown.set) }
                        look = nil
                    }
                }
                .buttonStyle(.primary)
            } else if !entry.isWarming, let set = entry.next, entry.isOpen(set) {
                Menu { RepChoices(goal: entry.goal) { reps in withAnimation(.smooth) { session.log(reps) } } } label: { Text(label) }
                    .menuStyle(.button).buttonStyle(.primary)
            } else {
                Button(label) {
                    if session.isDone { finish() } else { withAnimation(.smooth) { if entry.isDone { session.goOn() } else { session.log() } } }
                }
                .buttonStyle(.primary)
            }
        }
        .atFoot()
    }

    private func back(from shown: LiftSession.Look, _ entry: LiftSession.Entry) -> LocalizedStringResource {
        if !shown.isWarmup { return "Start work sets" }
        if entry.isWarming { return "Warm-up \(shown.set + 1) done" }
        guard let next = entry.next else { return "Back to work sets" }
        return "Back to set \(next + 1)"
    }

    /// Which one, so that a second press by mistake is seen. The circles say how many there are, and the reps.
    private var label: LocalizedStringResource {
        if session.isDone { return "Finish workout" }
        let e = session.entries[session.current]
        guard let set = e.next else { return "Next exercise" }
        if e.isWarming { return "Warm-up \(e.warmed + 1) done" }
        if e.plan.timed { return session.hold?.entry == session.current ? "Stop early" : "Start set \(set + 1)" }
        return "Set \(set + 1) done"
    }

    // MARK: Finishing

    private func finish() {
        let action = Action(op: "done", task: task.id, lift: session.result())
        withAnimation(.smooth(duration: 0.5)) { report = LiftReport(session, rewards: before, isTired: store.snapshot?.health?.readiness?.level == "low") }
        Lifting.end()
        store.perform(action)
    }
}

/// How many reps a set came to, when it was as many as you can.
private struct RepChoices: View {
    let goal: Int
    let pick: (Int) -> Void

    var body: some View {
        ForEach(max(1, goal - 3)...goal + 12, id: \.self) { n in Button(Format.reps(n)) { pick(n) } }
    }
}

private struct ExercisePage: View {
    let entry: LiftSession.Entry
    let look: LiftSession.Look?
    let rack: Rack
    let isDeload: Bool
    /// It has beaten the best there was.
    let isRecord: Bool
    let adjust: (Bool) -> Void
    let tap: (Int) -> Void
    let put: (Int, Int?) -> Void
    let skip: ([Int]) -> Void
    let tapWarmup: (Int) -> Void
    let skipWarmup: () -> Void
    let lookAt: (Bool, Int) -> Void
    let showRecord: () -> Void

    private var isBarbell: Bool { entry.plan.equipment == "barbell" }
    private var unit: String { rack.unit }
    /// Whether it is the warm-up that shows.
    private var isWarmup: Bool { look?.isWarmup ?? entry.isWarming }
    private var loaded: Double { entry.loaded(look) }
    /// The weight to change is the one worked with, and the one that is next.
    private var canAdjust: Bool { !isWarmup && (look == nil || look?.set == entry.next) }

    /// "5×5 at 225lb", or "12, 10, 8, 6 up to 225lb", then what there is to know about it.
    private var line: String {
        let top = entry.loads?.max() ?? entry.weight
        let sets = entry.plan.scheme, most = Format.amount(top, unit)
        let work = if top <= 0 { sets }
            else if entry.loads.map({ $0.min() == top }) ?? true { String(localized: "\(sets) at \(most)") }
            else if entry.loads?.first == top { String(localized: "\(sets) from \(most)") }
            else if entry.loads?.last == top { String(localized: "\(sets) up to \(most)") }
            else { String(localized: "\(sets) at up to \(most)") }
        return Format.sentences([isDeload ? String(localized: "Deload") : "", work, entry.plan.note])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Prose(entry.plan.name).display().padding(.top, 22)
            Prose(line).underTitle().contentTransition(.opacity)
            Spacer(minLength: 12)
            if entry.weight > 0 || entry.plan.hasWeight {
                HStack(spacing: 8) {
                    if canAdjust { RoundButton(symbol: "minus", label: "Less weight", size: 50) { withAnimation(.snappy) { adjust(false) } } }
                    HStack(alignment: .firstTextBaseline, spacing: Format.gap(to: unit, 5)) {
                        Text(Format.number(loaded)).far().contentTransition(.numericText(value: loaded))
                        Text(unit).numeral()
                    }
                    .frame(maxWidth: .infinity)
                    if canAdjust { RoundButton(symbol: "plus", label: "More weight", size: 50) { withAnimation(.snappy) { adjust(true) } } }
                }
            }
            if isBarbell { Barbell(plates: rack.plates(for: loaded), unit: unit).padding(.top, 12) }
            Spacer(minLength: 12)
            sets
                .padding(16)
                .card()
                .padding(.bottom, 16)
        }
        .padding(.horizontal, .margin)
        .inColumn()
    }

    /// The warm-up, then the work: one of them at a time, with the other a tap away. A circle is a set, with its reps inside.
    private var sets: some View {
        Group {
            if isWarmup {
                group {
                    ForEach(entry.warmups.indices, id: \.self) { i in
                        let set = entry.warmups[i], isDone = i < entry.warm
                        Button { withAnimation(.snappy) { if entry.isWarming, isDone || i == look?.set ?? entry.warmed { tapWarmup(i) } else { lookAt(true, i) } } } label: {
                            VStack(spacing: 6) {
                                circle(set.reps, isDone: isDone, isFull: true, isNext: i == look?.set ?? entry.warmed)
                                weight(set.weight, isNext: i == look?.set ?? entry.warmed)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Warm-up \(i + 1), \(Format.amount(set.weight, unit)), \(Format.reps(set.reps)), \(isDone ? String(localized: "done") : String(localized: "not done"))")
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
                        .contextMenu {
                            if entry.isWarming {
                                Button("Skip the warm-up", systemImage: "forward.end") { withAnimation(.snappy, skipWarmup) }
                            } else if !entry.isStarted {
                                Button(isDone ? "Not done" : "Warm up after all", systemImage: "arrow.uturn.backward") { withAnimation(.snappy) { tapWarmup(i) } }
                            }
                        }
                    }
                }
            } else {
                group {
                    ForEach(entry.sets.indices, id: \.self) { i in
                        let done = entry.sets[i]
                        Group {
                            if entry.isWarming {
                                Button { withAnimation(.snappy) { lookAt(false, i) } } label: { workSet(i) }
                            } else if entry.isOpen(i) {
                                Menu {
                                    RepChoices(goal: entry.goal(i)) { reps in withAnimation(.snappy) { put(i, reps) } }
                                    Divider()
                                    instead(i)
                                } label: { workSet(i) }
                            } else {
                                Button { withAnimation(.snappy) { tap(i) } } label: { workSet(i) }
                                    .contentShape(.contextMenuPreview, .rect(cornerRadius: isWeighed ? 12 : 28))
                                    .contextMenu {
                                        // Straight to how many it was, where a tap takes off one at a time.
                                        Picker("How many", selection: Binding(get: { done }, set: { reps in withAnimation(.snappy) { put(i, reps) } })) {
                                            ForEach(counts(i), id: \.self) { n in Text(entry.plan.timed ? String(localized: "\(n) seconds") : Format.reps(n)).tag(Int?.some(n)) }
                                        }
                                        .pickerStyle(.inline)
                                        .labelsHidden()
                                        instead(i)
                                    }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: [String(localized: "Set \(i + 1)"), entry.loads == nil ? "" : Format.amount(entry.load(i), unit), done.map(Format.reps) ?? String(localized: "not done")].filter { !$0.isEmpty }.joined(separator: ", ")))
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.blurReplace)
    }

    /// What a set can have come to: a little over what was asked, and down from there.
    private func counts(_ i: Int) -> [Int] {
        let goal = entry.goal(i), step = entry.plan.timed ? 10 : 1
        let near = (-5...2).map { goal + $0 * step }.filter { $0 > 0 }
        return Set(near + [entry.sets[i] ?? 0].filter { $0 > 0 }).sorted(by: >)
    }

    /// For a set that was not done, or won't be.
    @ViewBuilder
    private func instead(_ i: Int) -> some View {
        let left = entry.sets.indices.filter { entry.sets[$0] == nil }
        if entry.sets[i] != nil {
            Button("Not done", systemImage: "arrow.uturn.backward") { withAnimation(.snappy) { put(i, nil) } }
        } else {
            Button("Skip this set", systemImage: "forward") { withAnimation(.smooth) { skip([i]) } }
            if left.count > 1 { Button("Skip all \(left.count) left", systemImage: "forward.end") { withAnimation(.smooth) { skip(left) } } }
        }
    }

    /// With its weight under it where they differ, and where there is a warm-up, so that nothing moves between the two.
    private var isWeighed: Bool { entry.loads != nil || !entry.warmups.isEmpty }

    private func workSet(_ i: Int) -> some View {
        let done = entry.sets[i]
        return VStack(spacing: 6) {
            circle(done ?? entry.goal(i), isDone: done != nil, isFull: (done ?? 0) >= entry.least(i), isNext: i == look?.set ?? entry.next, isOpen: done == nil && entry.isOpen(i))
            if isWeighed {
                weight(entry.load(i), isNext: i == look?.set ?? entry.next)
            }
        }
        .contentShape(.rect)
    }

    /// Under a circle. The unit is by the big number above, and only the set that is next stands out.
    private func weight(_ weight: Double, isNext: Bool) -> some View {
        Text(Format.number(weight)).fontWeight(isNext ? .medium : .regular).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(isNext ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet)).contentTransition(.numericText())
    }

    private func group(@ViewBuilder _ circles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if entry.warmups.isEmpty {
                    Text("Work sets").font(.strong)
                    Spacer()
                } else {
                    Switcher(options: [(true, LocalizedStringResource("lift.warmup", defaultValue: "Warm-up")), (false, "Work sets")], value: Binding(get: { isWarmup }, set: { lookAt($0, $0 ? min(entry.warmed, entry.warmups.count - 1) : 0) }))
                }
                if isRecord {
                    Button(action: showRecord) {
                        // As high as the switch beside it, and coloured like it.
                        Image(systemName: "medal.fill").font(.system(size: 17)).foregroundStyle(.tint).frame(width: 44, height: 44)
                            .background(.primary.opacity(0.07), in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    // Without that switch, it would move the circles down.
                    .padding(.vertical, -12)
                    .accessibilityLabel("New record")
                    .accessibilityHint("Shows what it beat")
                    .transition(.blurReplace)
                } else if entry.warmups.isEmpty, entry.weight > 0, entry.loads == nil {
                    Text(Format.amount(entry.weight, unit)).monospacedDigit().foregroundStyle(.quiet).contentTransition(.numericText()).transition(.blurReplace)
                }
            }
            HStack(alignment: .top, spacing: 10) { circles() }
        }
    }

    private func circle(_ reps: Int, isDone: Bool, isFull: Bool, isNext: Bool, isOpen: Bool = false) -> some View {
        ZStack {
            Circle().fill(!isDone ? AnyShapeStyle(.primary.opacity(0.06)) : isFull ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.22)))
            Circle().strokeBorder(.tint, lineWidth: isNext ? 2.5 : 0)
            Text("\(reps)\(isOpen ? "+" : "")")
                .figure()
                .foregroundStyle(isDone && isFull ? .white : .primary)
                .contentTransition(.numericText())
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 56)
        .contentShape(.circle)
    }
}

/// The last page: what was good about it, and what it came to.
private struct LiftSummary: View {
    let report: LiftReport
    let done: () -> Void
    @State private var isCounted = false

    var body: some View {
        Summary(title: report.title, done: done) {
            VStack(alignment: .leading, spacing: 0) {
                let count = Int(!isCounted ? 0 : report.moved > 0 ? report.moved : Double(report.reps)).formatted()
                Amount(report.moved > 0 ? Format.amount(count, report.unit) : count, report.moved > 0 ? "lifted" : "reps")
                Divider().padding(.vertical, 14)
                Figures([(Format.duration(report.seconds / 60), "Time"), ("\(report.sets)", "Sets"), ("\(report.reps)", "Reps")])
            }
            .padding(16)
            .card()
            VStack(spacing: 0) {
                ForEach(report.rows, id: \.name) { row in
                    if row != report.rows.first { Divider() }
                    HStack(spacing: 14) {
                        LiftPreview(name: row.name, weight: row.weight)
                        Named(row.name, [row.sets, row.gain ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                        if row.gain != nil { RecordMark() }
                        Spacer()
                        if row.weight > 0 { Text(measured: Format.amount(row.weight, report.unit)).figure() }
                    }
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
            .card()
        }
        .sensoryFeedback(.success, trigger: isCounted)
        .onAppear { withAnimation(.smooth(duration: 1.1).delay(0.25)) { isCounted = true } }
    }
}
