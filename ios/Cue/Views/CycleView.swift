import SwiftUI
import UniformTypeIdentifiers

/// The menstrual cycle: where it is now, what Cue makes of that, and the days it knows.
struct CycleView: View {
    @Environment(Store.self) private var store
    @State private var log: CycleLog?
    @State private var month = 0
    @State private var isDeleting = false

    private struct Change: Encodable {
        var on: Bool?, hormonal: Bool?, ended: Bool?, rough: Bool?, erase: Bool?
        var days: [CycleLog.Day]?
    }

    private var flows: [String: Int] { log?.days.flows ?? [:] }

    var body: some View {
        CardList {
            if let cycle = store.snapshot?.cycle {
                now(cycle)
                if !cycle.effects.isEmpty {
                    Section {
                        ForEach(cycle.effects, id: \.line) { effect in
                            Label { Prose(effect.line) } icon: { Image(systemName: effect.symbol).foregroundStyle(.tint) }.padding(.vertical, 2)
                        }
                    } header: { Heading("What Cue does").inList() }
                }
                Section { CycleMonth(month: $month, flows: flows, periods: log?.periods ?? [], next: cycle.hormonal ? nil : cycle.next, bleeding: cycle.bleeding, tap: tap).padding(.vertical, 10) } header: { Heading("Tap the days you bled").inList() }
                past
                Section {
                    Toggle(isOn: Binding(get: { cycle.hormonal }, set: { change(Change(hormonal: $0)) })) { Named("Hormonal birth control", "Pill, implant, ring or hormonal IUD") }
                    NavigationLink("Import your periods") { CycleImport { _ in await load() } }
                } header: { Apart() } footer: {
                    Footnote("The days ahead are a guess. Don’t rely on them to avoid a pregnancy or to plan one.")
                }
                Section {
                    Button("Stop tracking") { change(Change(on: false)) }.foregroundStyle(.tint)
                    Button("Delete my cycle history", role: .destructive) { isDeleting = true }.foregroundStyle(.red)
                } header: { Apart() }
            } else { start }
        }
        .navigationTitle("Cycle")
        .onAppear { if log == nil { log = Kept.cycle.read() } }
        .task(id: store.snapshot?.cycle) { await load() }
        .asking("Delete your cycle history?", "It goes from your server too, and tracking stops.", isPresented: $isDeleting, Choice("Delete", .destructive) { change(Change(erase: true)) }, .cancel)
    }

    // MARK: Now

    private func now(_ cycle: Cycle) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                if let day = cycle.day {
                    Amount(String(localized: "Day \(day)"), cycle.hormonal || !cycle.regular ? String(localized: "of your cycle") : String(localized: "of about \(cycle.length)"))
                    if cycle.phase != nil, !cycle.hormonal { CycleBar(cycle: cycle, today: store.now.day) }
                    if let line = outlook(cycle) { Prose(line).foregroundStyle(.quiet) }
                } else {
                    Prose("When did your last period start? Tap the day below, or import your periods.")
                }
                if let concern = cycle.concern {
                    Label { Prose(concern) } icon: { Image(systemName: "stethoscope").foregroundStyle(.tint) }
                }
            }
            .padding(.vertical, 8)
            Button(cycle.isBleeding ? "My period is over" : "My period started today", systemImage: cycle.isBleeding ? "checkmark" : "drop.fill") {
                change(cycle.isBleeding ? Change(ended: true) : Change(days: [.init(day: store.now.day, flow: 3)]))
            }
            .foregroundStyle(.tint)
            if store.snapshot?.profile?.trains == true {
                Toggle(isOn: Binding(get: { cycle.rough }, set: { change(Change(rough: $0)) })) { Named("Rough day", "Makes today’s training lighter") }
            }
        }
    }

    /// Why there is no telling when the next one is.
    private func outlook(_ cycle: Cycle) -> String? {
        if cycle.hormonal { return nil }
        if !cycle.regular { return String(localized: "Your cycles vary too much to say when the next one is.") }
        if let late = cycle.late { return Format.count(late, "Your period is 1 day late, so Cue leaves everything as usual until it starts.", "Your period is \(late) days late, so Cue leaves everything as usual until it starts.") }
        return nil
    }

    // MARK: What is known

    @ViewBuilder
    private var past: some View {
        let cycles = log?.cycles ?? []
        if !cycles.isEmpty {
            Section {
                ForEach(cycles.prefix(6), id: \.period.id) { period, length in
                    HStack {
                        Named(Format.date(period.from), period.guess == true ? String(localized: "Started") : Format.count(period.days, "1 day long", "\(period.days) days long"))
                        Spacer()
                        if let length { Text("\(length)-day cycle").monospacedDigit().foregroundStyle(.quiet) }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Heading("Your periods").inList() }
        }
    }

    private var start: some View {
        Group {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Prose("Tell Cue when your period starts, or import it from Apple Health, Flo, Clue or drip.")
                    Prose("Your meals, recovery and weight then take your cycle into account.")
                    Prose("It stays on your iPhone and your own server.")
                }
                .padding(.vertical, 6)
            }
            Section { Button("Turn on") { change(Change(on: true)) }.buttonStyle(.primary).bare() }
        }
    }

    // MARK: Changing it

    private func tap(_ day: String) {
        guard day <= store.now.day else { return }
        let flow = (flows[day] ?? 0) >= 2 ? 0 : 3
        // At once, and the server has the last word.
        withAnimation(.snappy) { log = CycleLog(days: (log?.days ?? []).filter { $0.day != day } + [.init(day: day, flow: flow)], periods: log?.periods ?? []) }
        change(Change(days: [.init(day: day, flow: flow)]))
    }

    private func change(_ change: Change) {
        if change.erase == true { AppleHealth.shared.turnOffCycle(); log = nil; Files.delete(Kept.cycle.file) }
        Task { await store.ask("cycle", change); await load() }
    }

    private func load() async {
        if store.snapshot?.cycle != nil { await store.renew($log, .cycle) }
    }
}

/// The cycle from end to end: the period, the days up to ovulation and those after, and where today is.
/// Below it is what today is part of, and at its end when the next one starts.
private struct CycleBar: View {
    let cycle: Cycle
    let today: String

    private var due: String? {
        guard let next = cycle.next else { return nil }
        guard next > today, let from = Moment.day(next, plus: -cycle.margin), let to = Moment.day(next, plus: cycle.margin) else { return String(localized: "any day now") }
        return Format.dates(max(today, from), to)
    }

    var body: some View {
        let length = max(cycle.length, cycle.day ?? 1), first = max(1, length - 14 - cycle.bleeding)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let whole = g.size.width - 6, unit = whole / CGFloat(length)
                HStack(spacing: 3) {
                    part(1).frame(width: unit * CGFloat(cycle.bleeding))
                    part(0.24).frame(width: unit * CGFloat(first))
                    part(0.5).frame(width: unit * 14)
                }
                .overlay(alignment: .leading) {
                    Circle().fill(.white).stroke(.tint, lineWidth: 4).frame(width: 18, height: 18)
                        .offset(x: min(g.size.width - 18, max(0, unit * (CGFloat(cycle.day ?? 1) - 0.5) - 9)))
                }
            }
            .frame(height: 18)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { now; Spacer(minLength: 12); then }
                VStack(alignment: .leading, spacing: 2) { now; then }
            }
            .font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    private var now: some View { Text(cycle.phase == "period" ? "Your period" : cycle.phase == "first" ? "Before ovulation" : "After ovulation").fontWeight(.medium).lineLimit(1) }

    @ViewBuilder
    private var then: some View { if let due { Text("Next period \(due)").monospacedDigit().foregroundStyle(.quiet).lineLimit(1) } }

    private func part(_ shade: Double) -> some View { Capsule().fill(.tint.opacity(shade)).frame(height: 10).frame(maxHeight: .infinity) }
}

/// A month to tap days in. What is only expected has a rim, and what is known is filled.
private struct CycleMonth: View {
    @Binding var month: Int
    let flows: [String: Int]
    let periods: [CycleLog.Period]
    let next: String?
    let bleeding: Int
    let tap: (String) -> Void
    @Environment(Store.self) private var store

    private var first: Date {
        let calendar = Calendar.current, today = Moment.date(day: store.now.day, minute: 720) ?? .now
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
        return calendar.date(byAdding: .month, value: month, to: start) ?? start
    }

    /// The days on the way to being known: the rest of a period of which only the start is, and the next one.
    private var expected: Set<String> {
        let open = periods.filter { $0.guess == true }.flatMap { p in (0..<p.days).compactMap { Moment.day(p.from, plus: $0) } }
        let ahead = next.map { from in (0..<bleeding).compactMap { Moment.day(from, plus: $0) } } ?? []
        return Set(open + ahead)
    }

    var body: some View {
        let calendar = Calendar.current, first = first, expected = expected
        let blank = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let names = calendar.veryShortStandaloneWeekdaySymbols
        VStack(spacing: 10) {
            HStack {
                turn("chevron.left", "Month before", -1)
                Text(first.formatted(Date.FormatStyle(capitalizationContext: .beginningOfSentence).month(.wide).year())).font(.strong).frame(maxWidth: .infinity)
                turn("chevron.right", "Next month", 1).disabled(month >= 1).opacity(month >= 1 ? 0.3 : 1)
            }
            // All of it at once: a lazy grid sizes itself again while the list scrolls, and the two never agree.
            VStack(spacing: 4) {
                HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in Text(names[(i + calendar.firstWeekday - 1) % 7]).font(.subheadline).foregroundStyle(.quiet).frame(maxWidth: .infinity) } }.accessibilityHidden(true)
                ForEach(0..<(blank + days + 6) / 7, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            let n = week * 7 + i - blank + 1
                            if (1...days).contains(n) {
                                let day = Moment.name(calendar.date(byAdding: .day, value: n - 1, to: first) ?? first)
                                cell(n, day, isExpected: expected.contains(day))
                            } else { Color.clear.frame(maxWidth: .infinity).frame(height: 42) }
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: flows)
    }

    private func turn(_ symbol: String, _ label: LocalizedStringResource, _ by: Int) -> some View {
        Button { withAnimation(.snappy) { month += by } } label: { Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(.tint).accessibilityLabel(Text(label))
    }

    private func cell(_ n: Int, _ day: String, isExpected: Bool) -> some View {
        let flow = flows[day] ?? 0, isOn = flow >= 2, isToday = day == store.now.day, isAhead = day > store.now.day
        return Button { tap(day) } label: {
            Text("\(n)").monospacedDigit().fontWeight(isOn || isToday ? .semibold : .regular)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(.tint) : isAhead ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
                .frame(width: 38, height: 38)
                .background { if isOn { Circle().fill(store.fill) } else if isExpected, flows[day] == nil { Circle().strokeBorder(.tint, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])) } }
                .overlay(alignment: .bottom) { if flow == 1 { Circle().fill(.tint).frame(width: 5, height: 5).offset(y: -2) } }
                .frame(maxWidth: .infinity, minHeight: 42)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isAhead)
        .accessibilityLabel(Format.date(day))
        .accessibilityValue(isOn ? "Period" : flow == 1 ? "Spotting" : isExpected ? "Expected" : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// From Apple Health, or from the file another app gives.
struct CycleImport: View {
    /// With how many periods came in.
    let changed: (Int) async -> Void
    @Environment(Store.self) private var store
    /// Where they are being got from now, and where they last came from.
    @State private var busy: Source?
    @State private var found: (source: Source, count: Int)?
    @State private var isPicking = false
    @State private var isEmpty = false

    private enum Source { case health, file }

    var body: some View {
        CardList {
            if AppleHealth.isAvailable {
                Section {
                    way(.health, "Get them from Apple Health", "heart", "Looking in Apple Health", fromHealth)
                } header: { Heading("Apple Health").inList() } footer: { Footnote("Clue and Apple’s own Cycle Tracking keep them there. New ones then follow by themselves.") }
            }
            Section {
                way(.file, "Choose the file", "doc", "Reading your periods") { isPicking = true }
            } header: { Heading("From a file").inList() } footer: { Footnote("Your iPhone reads it and sends only the days of your periods. A PDF goes to your server, where Claude reads it.") }
            Section {
                how("Flo", "In Flo, tap your picture, then Report for a doctor, and save the PDF to Files. It has your last six cycles. For all of them, ask for your data as JSON in Help, Contact us.")
                how("Clue", "In Clue, open the settings and ask for a copy of your data. Choose measurements.json.")
                how("drip", "In drip, open the settings and export your data. Choose the CSV file.")
            } header: { Heading("How to get it").inList() }
        }
        .animation(.smooth, value: busy)
        .sensoryFeedback(.success, trigger: found?.count) { $1 != nil }
        .navigationTitle("Import your periods")
        .asking("No periods found", "Apple Health has none, or Cue may not read them. To let it, tap your picture in Health, then Apps, then Cue.", isPresented: $isEmpty, .openHealth, .cancel)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .pdf]) { result in
            do { try read(result.get()) } catch let e where !(e is CycleFile.Unknown) { store.problem = e.localizedDescription } catch { store.problem = String(localized: "Cue can’t find periods in that file.") }
        }
    }

    /// A place to get them from. What came of it stands in the same card, so nothing else on the page moves.
    @ViewBuilder
    private func way(_ source: Source, _ name: LocalizedStringResource, _ symbol: String, _ doing: LocalizedStringResource, _ act: @escaping () -> Void) -> some View {
        if busy == source {
            Label { Text(doing) } icon: { ProgressView() }
        } else {
            Button(action: act) { Label { Text(name) } icon: { Image(systemName: symbol) } }.foregroundStyle(.tint).disabled(busy != nil)
        }
        if let found, found.source == source, busy != source {
            Label { Text(Format.count(found.count, "Got 1 period", "Got \(found.count) periods")) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
        }
    }

    private func how(_ name: String, _ line: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name); Prose(line).font(.subheadline).foregroundStyle(.quiet) }.padding(.vertical, 2)
    }

    private func read(_ url: URL) throws {
        let bytes = try url.picked()
        // Made to be looked at, so there is no telling how it is laid out.
        let isReport = bytes.starts(with: Data("%PDF-".utf8))
        var file = Attachments()
        if isReport { try file.add(url.lastPathComponent, bytes) } // Says so when it is too large.
        let known = isReport ? nil : try CycleFile.read(bytes, today: store.now.day)
        busy = .file
        Task {
            let days = if let known { known } else { await reported(file) }
            if let days, await store.ask("cycle", ["imported": days]) { await tell(CycleLog(days: days).periods.count, .file) }
            busy = nil
        }
    }

    private func reported(_ file: Attachments) async -> [CycleLog.Day]? {
        struct Found: Decodable { let days: [CycleLog.Day] }
        let found: Found? = await store.fetch("cycle/read", ["files": file.files], wait: 90)
        return found?.days
    }

    private func fromHealth() {
        busy = .health
        Task {
            do {
                if let count = try await AppleHealth.shared.turnOnCycle() {
                    if count > 0 { await tell(count, .health) } else { isEmpty = true }
                } else { store.problem = Store.unreachable }
            } catch { store.problem = error.localizedDescription }
            busy = nil
        }
    }

    private func tell(_ periods: Int, _ source: Source) async {
        found = (source, periods)
        await changed(periods)
    }
}
