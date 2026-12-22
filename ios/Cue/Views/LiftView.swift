import SwiftUI

/// A lifting session: one exercise at a time, one big button that logs the set and
/// starts the rest.
struct LiftView: View {
    let task: CueTask
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var session: LiftSession
    @State private var leaving = false
    @State private var rang = 0
    /// How it went, once it is over.
    @State private var report: LiftReport?
    /// The best there was when it started.
    @State private var before = Store.shared.snapshot?.rewards
    /// The one being looked at.
    @State private var opened: LiftRecord?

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
        .confirmationDialog("Finish this workout?", isPresented: $leaving, titleVisibility: .visible) {
            if session.hasAny { Button("Finish and save") { finish() } }
            Button("Throw it away", role: .destructive) { Lifting.end(); dismiss() }
            Button("Keep going", role: .cancel) {}
        }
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
                    ExercisePage(entry: session.entries[i], rack: session.rack, isDeload: session.isDeload && session.full?[i].isStarted != true, isRecord: record(i) != nil) {
                        session.adjust(i, up: $0)
                    } tap: {
                        session.tap(i, $0)
                    } put: {
                        session.put(i, $0, $1)
                    } skip: {
                        session.skip(i, $0)
                    } tapWarmup: {
                        session.tapWarmup(i, $0)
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
            RoundButton(symbol: "xmark", label: "Leave", size: 44) { if session.isStarted { leaving = true } else { Lifting.end(); dismiss() } }
            HStack(spacing: 7) {
                ForEach(session.entries.indices, id: \.self) { i in
                    Capsule()
                        .fill(.primary.opacity(0.14))
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Capsule().fill(.tint).frame(width: g.size.width * session.entries[i].share)
                            }
                        }
                        .frame(height: 6)
                        .frame(height: 44).contentShape(.rect)
                        .onTapGesture { withAnimation(.smooth) { session.current = i } }
                }
            }
            Text(session.startedAt, style: .timer)
                .font(.headline).monospacedDigit()
                .fixedSize()
            menu
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    /// For the days it does not go as planned.
    private var menu: some View {
        let e = session.entries[session.current]
        return Menu {
            if e.isWarming { Button("Skip the warm-up", systemImage: "forward.end") { change { $0.skipWarmup() } } }
            if e.weight > 0, !e.isDone, !e.plan.timed {
                Button("10% lighter", systemImage: "minus.circle") { change { $0.ease($0.current) } }
            }
            if session.full != nil {
                Button("Back to full weight", systemImage: "arrow.uturn.backward") { change { $0.undoDeload() } }
            } else if !session.isDeload {
                // Over it and not under its name, where the system would center the symbol on all the lines.
                Section("Today only, 70% weight, fewer sets") {
                    Button("Make it a deload", systemImage: "leaf") { change { $0.makeDeload() } }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle)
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
                        Text(Format.timer(ends.timeIntervalSince(context.date).rounded(.up))).numeral(34, .bold).contentTransition(.numericText(countsDown: true))
                        Spacer()
                        if session.hold != nil {
                            Text("Hold")
                        } else {
                            // The next set can be logged at any time, which ends the rest by itself.
                            Button("+30 s") { session.restEnds = ends.addingTimeInterval(30) }.foregroundStyle(.tint)
                        }
                    }
                    .font(.headline)
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .card()
                    .transition(.blurReplace)
                }
            }
            .animation(.smooth, value: session.restEnds)
            .animation(.smooth, value: session.hold)
            let entry = session.entries[session.current]
            if !entry.isWarming, let set = entry.next, entry.isOpen(set) {
                Menu { RepChoices(goal: entry.goal) { reps in withAnimation(.smooth) { session.log(reps) } } } label: { Text(label) }
                    .menuStyle(.button).buttonStyle(.primary)
            } else {
                Button(label) {
                    if session.isDone { finish() } else { withAnimation(.smooth) { session.log() } }
                }
                .buttonStyle(.primary)
                .disabled(!session.isDone && entry.isDone)
            }
        }
        .atFoot()
    }

    /// Which one, so that a second press by mistake is seen. The circles say how many there are, and the reps.
    private var label: String {
        if session.isDone { return "Finish workout" }
        let e = session.entries[session.current]
        guard let set = e.next else { return "Done" }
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
        ForEach(max(1, goal - 3)...goal + 12, id: \.self) { n in Button(Format.count(n, "rep")) { pick(n) } }
    }
}

private struct ExercisePage: View {
    let entry: LiftSession.Entry
    let rack: Rack
    let isDeload: Bool
    /// It has beaten the best there was.
    let isRecord: Bool
    let adjust: (Bool) -> Void
    let tap: (Int) -> Void
    let put: (Int, Int?) -> Void
    let skip: ([Int]) -> Void
    let tapWarmup: (Int) -> Void
    let showRecord: () -> Void

    private var isBarbell: Bool { entry.plan.equipment == "barbell" }
    private var unit: String { rack.unit }

    /// "5×5 at 225 lb", or "12, 10, 8, 6 up to 225 lb", then what there is to know about it.
    private var line: String {
        let top = entry.loads?.max() ?? entry.weight
        let how = entry.loads.map { $0.first == top ? "from" : $0.last == top ? "up to" : "at up to" } ?? "at"
        let work = top > 0 ? "\(entry.plan.scheme) \(how) \(Format.number(top)) \(unit)" : entry.plan.scheme
        return ([isDeload ? "Deload" : "", work, entry.plan.note].filter { !$0.isEmpty }).joined(separator: ". ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Prose(entry.plan.name).display().padding(.top, 22)
            Prose(line).underTitle().contentTransition(.opacity)
            Spacer(minLength: 12)
            if entry.weight > 0 || entry.plan.equipment != "bodyweight" {
                HStack(spacing: 8) {
                    // On the way up the weights are given; the one to change is the one worked with.
                    if !entry.isWarming { RoundButton(symbol: "minus", label: "Less weight", size: 50) { withAnimation(.snappy) { adjust(false) } } }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(Format.number(entry.loaded)).numeral(92, .bold).contentTransition(.numericText(value: entry.loaded))
                        Text(unit).font(.system(.body, design: .rounded, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    if !entry.isWarming { RoundButton(symbol: "plus", label: "More weight", size: 50) { withAnimation(.snappy) { adjust(true) } } }
                }
            }
            if isBarbell { Barbell(plates: rack.plates(for: entry.loaded), unit: unit).padding(.top, 12) }
            Spacer(minLength: 12)
            sets
                .padding(16)
                .card()
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 20)
    }

    /// The warm-up, then the work: one of them at a time. A circle is a set, with its reps inside.
    private var sets: some View {
        Group {
            if entry.isWarming {
                group("Warm-up", "") {
                    ForEach(entry.warmups.indices, id: \.self) { i in
                        let set = entry.warmups[i], isDone = i < entry.warmed
                        Button { withAnimation(.snappy) { tapWarmup(i) } } label: {
                            VStack(spacing: 6) {
                                circle(set.reps, isDone: isDone, isFull: true, isNext: i == entry.warmed)
                                Text("\(Format.number(set.weight)) \(unit)").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Warm-up \(i + 1), \(Format.number(set.weight)) \(unit), \(set.reps) reps, \(isDone ? "done" : "not done")")
                        .contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
                        .contextMenu {
                            Button("Skip the warm-up", systemImage: "forward.end") { withAnimation(.snappy) { tapWarmup(entry.warmups.count - 1) } }
                        }
                    }
                }
            } else {
                group("Work sets", entry.weight > 0 && entry.loads == nil ? "\(Format.number(entry.weight)) \(unit)" : "") {
                    ForEach(entry.sets.indices, id: \.self) { i in
                        let done = entry.sets[i]
                        Group {
                            if entry.isOpen(i) {
                                Menu {
                                    RepChoices(goal: entry.goal(i)) { reps in withAnimation(.snappy) { put(i, reps) } }
                                    Divider()
                                    instead(i)
                                } label: { workSet(i) }
                            } else {
                                Button { withAnimation(.snappy) { tap(i) } } label: { workSet(i) }
                                    .contentShape(.contextMenuPreview, .rect(cornerRadius: entry.loads == nil ? 28 : 12))
                                    .contextMenu {
                                        // Straight to how many it was, where a tap takes off one at a time.
                                        Picker("How many", selection: Binding(get: { done }, set: { reps in withAnimation(.snappy) { put(i, reps) } })) {
                                            ForEach(counts(i), id: \.self) { n in Text(entry.plan.timed ? "\(n) seconds" : Format.count(n, "rep")).tag(Int?.some(n)) }
                                        }
                                        .pickerStyle(.inline)
                                        .labelsHidden()
                                        instead(i)
                                    }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Set \(i + 1), \(entry.loads == nil ? "" : "\(Format.number(entry.load(i))) \(unit), ")\(done.map { "\($0) reps" } ?? "not done")")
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

    /// With its weight under it where they differ, as in the warm-up.
    private func workSet(_ i: Int) -> some View {
        let done = entry.sets[i]
        return VStack(spacing: 6) {
            circle(done ?? entry.goal(i), isDone: done != nil, isFull: (done ?? 0) >= entry.least(i), isNext: i == entry.next, isOpen: done == nil && entry.isOpen(i))
            if entry.loads != nil {
                Text(Format.number(entry.load(i)) + (entry.sets.count > 5 ? "" : " \(unit)")).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            }
        }
        .contentShape(.rect)
    }

    private func group(_ name: String, _ detail: String, @ViewBuilder _ circles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(name).font(.headline)
                Spacer()
                if isRecord {
                    Button(action: showRecord) {
                        Label("New record", systemImage: "medal.fill").fontWeight(.semibold).foregroundStyle(.tint).frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    // Easy to hit, without moving the circles down.
                    .padding(.vertical, -12)
                    .accessibilityHint("Shows what it beat")
                    .transition(.blurReplace)
                } else {
                    Text(detail).monospacedDigit().foregroundStyle(.quiet).contentTransition(.numericText()).transition(.blurReplace)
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
                Amount(Int(!isCounted ? 0 : report.moved > 0 ? report.moved : Double(report.reps)).formatted(), report.moved > 0 ? "\(report.unit) lifted" : "reps")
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
                        if row.weight > 0 { Text("\(Format.number(row.weight)) \(report.unit)").figure() }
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
