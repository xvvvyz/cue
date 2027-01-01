import Charts
import SwiftUI

// What pages are made of besides the system’s own parts.

/// A heading with its rows on a card.
struct SheetSection<Content: View>: View {
    /// Another way to see what is on it, across from the heading.
    typealias Turn = (name: LocalizedStringResource, action: () -> Void)

    let title: String
    let turn: Turn?
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringResource, turn: Turn? = nil, @ViewBuilder content: () -> Content) { self.init(String(localized: title), turn: turn, content: content) }
    @_disfavoredOverload init(_ title: String, turn: Turn? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.turn = turn
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Heading(title)
                if let turn {
                    Spacer()
                    Button(action: turn.action) { Text(turn.name).contentTransition(.opacity).padding(12).contentShape(.rect) }
                        .buttonStyle(.plain).foregroundStyle(.tint).padding(-12).padding(.horizontal, 8)
                }
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
        }
    }
}

/// A page made of cards, as a list, so that its rows can be swiped, picked from and opened.
struct CardList<Content: View>: View {
    /// It opens with a heading, which brings its own space.
    var isHeaded = false
    @ViewBuilder let content: Content

    var body: some View {
        List { Group { content }.listRowBackground(CardFill()) }.cardList(isHeaded: isHeaded)
    }
}

/// How a workout went, once it is over.
struct Summary<Content: View>: View {
    let title: String
    let done: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Prose(title).display()
                content
            }
            .padding(EdgeInsets(top: 20, leading: .margin, bottom: 24, trailing: .margin))
            .inColumn()
        }
        .scrollIndicators(.hidden)
        .runsOut(top: true)
        .safeAreaBar(edge: .bottom) { Button("Done", action: done).buttonStyle(.primary).atFoot() }
    }
}

/// The number a card is about, and what it counts.
struct Amount: View {
    let value: String
    let name: String

    init(_ value: String, _ name: LocalizedStringResource) { self.init(value, String(localized: name)) }
    @_disfavoredOverload init(_ value: String, _ name: String) {
        self.value = value
        self.name = name
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Format.gap(to: name, 6)) {
            Text(value).numeral(.semibold, isClock: false).rolls(value)
            Text(name).foregroundStyle(.quiet).contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A name, and a line about it.
struct Named: View {
    let name: String
    let line: String?

    init(_ name: LocalizedStringResource, _ line: LocalizedStringResource?) { self.init(String(localized: name), line.map { String(localized: $0) }) }
    @_disfavoredOverload init(_ name: String, _ line: String?) {
        self.name = name
        self.line = line
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if let line { Text(line).font(.footnote).monospacedDigit().foregroundStyle(.quiet) }
        }
    }
}

/// A row for what is on its way.
struct Waiting: View {
    let what: String
    init(_ what: LocalizedStringResource) { self.what = String(localized: what) }
    @_disfavoredOverload init(_ what: String) { self.what = what }

    var body: some View { HStack(alignment: .firstLine, spacing: 12) { ProgressView(); Text(what).isFirstLine() } }
}

/// A name on the left, its amount on the right.
struct ItemRow: View {
    let item: Item
    /// What there is to say about it, below.
    var line = ""
    /// Wide enough for any weight, so that what is before it is in line as well.
    @ScaledMetric private var column: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The amount goes below when the text is very large.
            let isLarge = type.isAccessibilitySize
            let row = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
            row {
                Prose(item.name).frame(maxWidth: .infinity, alignment: .leading)
                if !item.amount.isEmpty { amount(isLarge).rolls(item.amount).layoutPriority(1) }
            }
            if !line.isEmpty { Prose(line).font(.footnote).foregroundStyle(.quiet) }
        }
    }

    @ViewBuilder
    private func amount(_ isLarge: Bool) -> some View {
        // "5×5  225lb", "3mi · 9:30/mi": the second is what it comes to, in line with those of the other rows.
        if let gap = item.amount.range(of: "  ") ?? item.amount.range(of: " · ", options: .backwards) {
            HStack(alignment: .firstTextBaseline, spacing: isLarge ? 14 : 10) {
                Text(glued(item.amount[..<gap.lowerBound])).monospacedDigit().foregroundStyle(.quiet)
                Text(measured: glued(item.amount[gap.upperBound...])).figure().frame(minWidth: isLarge ? nil : column, alignment: .trailing)
            }
        } else if item.amount.contains(where: \.isNumber) {
            Text(measured: Format.glued(item.amount)).figure()
        } else {
            Text(Format.glued(item.amount)).foregroundStyle(.quiet)
        }
    }

    private func glued(_ part: Substring) -> String { Format.glued(String(part)) }
}

/// Several of them.
struct ItemList: View {
    let items: [Item]
    /// Ruled, as in a card.
    var isRuled = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if isRuled, i > 0 { Divider() }
                ItemRow(item: item).padding(.vertical, isRuled ? 12 : 5)
            }
        }
        .font(.body)
    }
}

/// Up to four numbers in a row, under the large one of a card.
struct Figures: View {
    let all: [(String, LocalizedStringResource)]
    @Environment(\.dynamicTypeSize) private var type
    init(_ all: [(String, LocalizedStringResource)]) { self.all = all }

    var body: some View {
        // Under each other when the text is very large.
        if type.isAccessibilitySize {
            VStack(spacing: 10) {
                ForEach(all, id: \.1.key) { value, name in
                    HStack { Text(name).foregroundStyle(.quiet); Spacer(); Text(measured: value).figure() }.accessibilityElement(children: .combine)
                }
            }
        } else { row }
    }

    private var row: some View {
        HStack(spacing: 12) {
            // Empty ones keep the columns in line with a row above.
            ForEach(0..<max(3, all.count), id: \.self) { i in
                Group {
                    if i < all.count { column(all[i].0, String(localized: all[i].1)).transition(.blurReplace) } else { column("", "").accessibilityHidden(true) }
                }
                // The last of four ends where the card does.
                .frame(maxWidth: i == 3 ? nil : .infinity, alignment: .leading)
                // Its number and its name go together where there come to be more or fewer.
                .geometryGroup()
            }
        }
        // What stands beside it in a row is level with all of it.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
    }

    private func column(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.footnote).foregroundStyle(.quiet)
            Text(measured: value).figure().rolls(value)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

/// The weeks so far as bars, this one in full colour. A finger on them picks another, for the number above to follow.
struct WeekBars: View {
    let weeks: [Point]
    var isHours = false
    @Binding var picked: String?
    /// What to say of the week under the bars, across from where they begin.
    var note: String?

    var body: some View {
        VStack(spacing: 8) {
            Chart(weeks) { w in
                BarMark(x: .value("Week", w.day), y: .value("Amount", w.value), width: .ratio(0.62))
                    .cornerRadius(4)
                    .foregroundStyle(.tint.opacity(w.day == picked ?? weeks.last?.day ? 1 : 0.32))
            }
            .chartXSelection(value: $picked)
            .animation(.smooth(duration: 0.2), value: picked)
            .sensoryFeedback(.selection, trigger: picked) { _, new in new != nil }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Double.self) { Text(isHours ? String(localized: "\(Format.number(n))h") : Format.number(n)).font(.footnote) } } } }
            .frame(height: note == nil ? 100 : 120)
            .accessibilityHidden(true)
            if let note, let first = weeks.first {
                HStack {
                    Text(Format.date(first.day))
                    Spacer()
                    Text(note)
                }
                .font(.footnote).foregroundStyle(.quiet)
            }
        }
        .padding(.top, 16)
    }
}

/// A clock to follow from a distance: a ring that fills or runs out, around what it counts.
struct Dial<Content: View>: View {
    let share: Double
    var isFaint = false
    /// Seconds between one share and the next.
    var every = 1.0
    /// What it is counting. Another one has a ring of its own, rather than this one racing back to where that begins.
    var phase = 0
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            CardFill().clipShape(.circle)
            Group {
                Circle().stroke(.primary.opacity(0.08), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: share)
                    .stroke(.tint.opacity(isFaint ? 0.4 : 1), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: every), value: share)
                    .id(phase)
                    .transition(.opacity)
            }
            // All of it on the card, clear of its edge.
            .padding(18)
            VStack(spacing: 0) { content }.padding(.horizontal, 40)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 290, maxHeight: 290)
        .frame(maxWidth: .infinity)
    }
}

/// One of the parts of something, side by side, filled as far as it is done.
struct PartBar: View {
    let done: Double

    var body: some View {
        Capsule()
            .fill(.primary.opacity(0.14))
            .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.tint).frame(width: g.size.width * done) } }
            .clipShape(.capsule)
            .frame(height: 6)
    }
}

/// A stretch of the line of a chart, with a wash under it down to a floor when it has one.
struct ChartLine<X: Plottable>: ChartContent {
    let x: PlottableValue<X>
    let y: Double
    var floor: Double?

    var body: some ChartContent {
        if let floor {
            AreaMark(x: x, yStart: .value("From", floor), yEnd: .value("To", y))
                .interpolationMethod(.monotone).foregroundStyle(.linearGradient(colors: [.accentColor.opacity(0.24), .accentColor.opacity(0)], startPoint: .top, endPoint: .bottom))
        }
        LineMark(x: x, y: .value("To", y))
            .interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)).foregroundStyle(.tint)
    }
}

/// The point of a chart its number is of. Under a finger it has a line through it.
struct ChartPoint<X: Plottable>: ChartContent {
    let x: PlottableValue<X>
    let y: Double
    var isPicked = true

    var body: some ChartContent {
        if isPicked { RuleMark(x: x).lineStyle(StrokeStyle(lineWidth: 1.5)).foregroundStyle(.primary.opacity(0.28)) }
        PointMark(x: x, y: .value("To", y)).symbolSize(110).foregroundStyle(.tint)
    }
}

/// One of a few, side by side, in the size of the text around it.
struct Switcher<Value: Hashable>: View {
    let options: [(Value, LocalizedStringResource)]
    @Binding var value: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { option, name in
                let isOn = option == value
                Button { withAnimation(.snappy) { value = option } } label: {
                    Text(name).fontWeight(isOn ? .medium : .regular).foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 38).contentShape(.capsule)
                        .background { if isOn { CardFill().clipShape(.capsule).matchedGeometryEffect(id: "on", in: space) } }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.primary.opacity(0.07), in: .capsule)
        .sensoryFeedback(.selection, trigger: value)
    }
}

/// The best there has been of something, with a small picture of it.
struct RecordRow<Preview: View>: View {
    let name: String
    let value: String
    let day: String
    @ViewBuilder let preview: Preview
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 14) {
            preview
            Named(name, Format.day(day, today: store.now.day))
            Spacer()
            Text(measured: value).figure()
        }
        .accessibilityElement(children: .combine)
    }
}

/// On a card that opens something.
struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.footnote.weight(.medium)).foregroundStyle(.tertiary) }
}

// MARK: - Fields

/// What a row leads to. Its symbol is solid and quiet, as those of the day are; an outline in colour is something to do.
struct PlaceLabel: View {
    let name: LocalizedStringResource
    let symbol: String
    /// How it stands there, at the other end.
    var state: String?
    @Environment(\.dynamicTypeSize) private var type

    init(_ name: LocalizedStringResource, _ symbol: String, _ state: String? = nil) { (self.name, self.symbol, self.state) = (name, symbol, state) }

    var body: some View {
        if let state {
            if type.isAccessibilitySize { LabeledContent { Text(state) } label: { label } } else {
                // `LabeledContent` puts what is too long for it on a line below.
                HStack(spacing: 8) { label.layoutPriority(1); Text(state).frame(maxWidth: .infinity, alignment: .trailing) }.lineLimit(1)
            }
        } else { label }
    }

    private var label: some View { Label { Text(name) } icon: { Image(systemName: symbol).foregroundStyle(.quiet) } }
}

/// A number to type, with its unit after it.
struct NumberField: View {
    let name: LocalizedStringResource
    @Binding var text: String
    let unit: String

    init(_ name: LocalizedStringResource, _ text: Binding<String>, _ unit: String = "") {
        self.name = name
        _text = text
        self.unit = unit
    }

    var body: some View {
        LabeledContent {
            UnitField(text: $text, unit: unit)
        } label: { Text(name) }
    }
}

/// The number of such a row by itself.
struct UnitField: View {
    @Binding var text: String
    let unit: String
    /// The same for all, where there are columns of them.
    var width: CGFloat?
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: Format.gap(to: unit)) {
            TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: width)
                // As everything there is to tap.
                .foregroundStyle(.tint)
                .focused($isTyping)
                // So that what is typed takes the place of what was there, once the tap has put the cursor somewhere.
                .onChange(of: isTyping) { if isTyping { Task { UIApplication.shared.sendAction(#selector(UIResponder.selectAll), to: nil, from: nil, for: nil) } } }
            if !unit.isEmpty { Text(unit).foregroundStyle(.quiet) }
        }
        // All of the row's height and the unit too: the digits alone are a small thing to hit.
        .padding(.vertical, 14).padding(.horizontal, 8).contentShape(.rect)
        .onTapGesture { isTyping = true }
        .padding(.vertical, -14).padding(.horizontal, -8)
    }
}

/// When they get up.
struct WakePicker: View {
    @Binding var time: Int
    /// Among rows that have no symbols either.
    var isPlain = false

    var body: some View {
        Picker(selection: $time) {
            // Whatever is set now is in the list, even between quarter hours.
            ForEach(Array(Set(stride(from: 240, through: 660, by: 15)).union([time])).sorted(), id: \.self) { Text(Format.clock($0)).tag($0) }
        } label: { if isPlain { Text("Wake up") } else { PlaceLabel("Wake up", "sunrise.fill") } }
    }
}

/// When in the day to train.
struct TrainPicker: View {
    @Binding var time: String
    /// Among rows that have no symbols either.
    var isPlain = false

    var body: some View {
        Picker(selection: $time) {
            Text("Morning").tag("morning"); Text("Midday").tag("midday"); Text("Evening").tag("evening")
        } label: { if isPlain { Text("Train") } else { PlaceLabel("Train", "figure.strengthtraining.traditional") } }
    }
}

/// A day or a time of day, in a row that looks and stands as high as a `Picker`. The system's own puts it in a pill
/// that makes its row taller than the others.
struct DateRow: View {
    let name: LocalizedStringResource
    @Binding var date: Date
    var range = Date.distantPast...Date.distantFuture
    var isTime = false
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            LabeledContent {
                HStack(spacing: 5) {
                    Text(date.formatted(date: isTime ? .omitted : .abbreviated, time: isTime ? .shortened : .omitted)).monospacedDigit()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).accessibilityHidden(true)
                }
                .foregroundStyle(.tint)
                .popover(isPresented: $isOpen, arrowEdge: .top) { picker.labelsHidden().padding(12).presentationCompactAdaptation(.popover) }
            } label: { Text(name) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var picker: some View {
        if isTime {
            DatePicker(selection: $date, in: range, displayedComponents: .hourAndMinute) { Text(name) }.datePickerStyle(.wheel).frame(width: 240)
        } else {
            DatePicker(selection: $date, in: range, displayedComponents: .date) { Text(name) }.datePickerStyle(.graphical).frame(width: 320)
        }
    }
}

/// A time typed as digits: 2847 becomes 28:47 as it goes.
struct ClockField: View {
    let prompt: LocalizedStringResource
    @Binding var seconds: Double?
    @State private var text = ""

    var body: some View {
        TextField(text: $text) { Text(prompt) }
            .keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(.tint)
            .onAppear { text = seconds.map(Format.timer) ?? "" }
            .onChange(of: text) {
                // The digits as typed, so that 90 can still become 9000 on the way to an hour and a half.
                let digits = String(text.filter(\.isNumber).drop { $0 == "0" }.suffix(6))
                let shown = digits.isEmpty ? "" : Self.dotted(digits)
                if shown != text { text = shown }
                seconds = Format.seconds(digits: digits)
            }
            .onChange(of: seconds) { if seconds != Format.seconds(digits: text) { text = seconds.map(Format.timer) ?? "" } }
    }

    private static func dotted(_ digits: String) -> String {
        let d = String(repeating: "0", count: max(0, 3 - digits.count)) + digits
        let s = d.suffix(2), rest = d.dropLast(2)
        return rest.count > 2 ? "\(rest.dropLast(2)):\(rest.suffix(2)):\(s)" : "\(rest):\(s)"
    }
}

extension Binding where Value == Int {
    /// Minutes after midnight, for a picker of times.
    @MainActor var clock: Binding<Date> {
        Binding<Date>(get: { Moment.date(day: "2001-01-01", minute: wrappedValue) ?? .now }, set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }
}

extension View {
    /// Fills a page with what it last showed, then with what the server has, and again when it is pulled down.
    func keeps<T: Codable>(_ shown: Binding<T?>, _ page: Kept) -> some View { modifier(Keeping(shown: shown, page: page)) }
}

private struct Keeping<T: Codable>: ViewModifier {
    @Binding var shown: T?
    let page: Kept
    @Environment(Store.self) private var store
    /// Not again on the way back from a page it leads to.
    @State private var isRenewed = false

    func body(content: Content) -> some View {
        content
            // Here and not with the state, which is made anew for every link to the page.
            .onAppear { if shown == nil { shown = page.read() } }
            .task {
                guard !isRenewed else { return }
                await store.renew($shown, page)
                isRenewed = !Task.isCancelled
            }
            .refreshable { await store.renew($shown, page) }
    }
}
