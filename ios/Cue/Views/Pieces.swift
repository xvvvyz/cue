import Charts
import SwiftUI

// What pages are made of besides the system’s own parts.

/// A heading with its rows on a card.
struct SheetSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(title)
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
                Prose(title).display().padding(.horizontal, 8)
                content
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 24, trailing: 20))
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

    init(_ value: String, _ name: String) {
        self.value = value
        self.name = name
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).numeral(34, .bold).contentTransition(.numericText())
            Text(name).font(.headline).foregroundStyle(.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A name, and a line about it.
struct Named: View {
    let name: String
    let line: String?

    init(_ name: String, _ line: String?) {
        self.name = name
        self.line = line
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if let line { Text(line).font(.subheadline).monospacedDigit().foregroundStyle(.quiet) }
        }
    }
}

/// A row for what is on its way.
struct Waiting: View {
    let what: String
    init(_ what: String) { self.what = what }

    var body: some View { HStack(spacing: 12) { ProgressView(); Text(what) } }
}

/// Names on the left, amounts on the right.
struct ItemList: View {
    let items: [Item]
    /// Ruled, as in a card.
    var isRuled = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if isRuled, i > 0 { Divider() }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Prose(item.name).frame(maxWidth: .infinity, alignment: .leading)
                    if !item.amount.isEmpty {
                        Text(item.amount).foregroundStyle(.quiet).monospacedDigit().layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, isRuled ? 12 : 5)
            }
        }
        .font(.body)
    }
}

/// Up to three numbers in a row, under the large one of a card.
struct Figures: View {
    let all: [(String, String)]
    @Environment(\.dynamicTypeSize) private var type
    init(_ all: [(String, String)]) { self.all = all }

    var body: some View {
        // Under each other when the text is very large.
        if type.isAccessibilitySize {
            VStack(spacing: 10) {
                ForEach(all, id: \.1) { value, name in
                    HStack { Text(name).foregroundStyle(.quiet); Spacer(); Text(value).figure() }.accessibilityElement(children: .combine)
                }
            }
        } else { row }
    }

    private var row: some View {
        HStack(spacing: 12) {
            // Empty ones keep the columns in line with a row above.
            ForEach(0..<3, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(i < all.count ? all[i].0 : "").figure()
                    Text(i < all.count ? all[i].1 : "").font(.subheadline).foregroundStyle(.quiet)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityHidden(i >= all.count)
            }
        }
    }
}

/// The weeks so far as bars, this one in full colour.
struct WeekBars: View {
    let weeks: [Point]
    var unit = ""

    var body: some View {
        Chart(weeks) { w in
            BarMark(x: .value("Week", w.day), y: .value("Amount", w.value), width: .ratio(0.62))
                .cornerRadius(4)
                .foregroundStyle(.tint.opacity(w.day == weeks.last?.day ? 1 : 0.32))
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in AxisGridLine(); AxisValueLabel { if let n = v.as(Double.self) { Text(Format.number(n) + unit).font(.subheadline) } } } }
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
            Text(value).figure()
        }
        .accessibilityElement(children: .combine)
    }
}

/// On a card that opens something.
struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary) }
}

// MARK: - Fields

/// A number to type, with its unit after it.
struct NumberField: View {
    let name: String
    @Binding var text: String
    let unit: String

    init(_ name: String, _ text: Binding<String>, _ unit: String) {
        self.name = name
        _text = text
        self.unit = unit
    }

    var body: some View {
        LabeledContent(name) {
            HStack(spacing: 4) {
                TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                Text(unit).foregroundStyle(.quiet)
            }
        }
    }
}

/// When in the day to train.
struct TrainPicker: View {
    @Binding var time: String

    var body: some View {
        Picker("Train", selection: $time) {
            Text("Morning").tag("morning"); Text("Midday").tag("midday"); Text("Evening").tag("evening")
        }
    }
}

/// A time typed as digits: 2847 becomes 28:47 as it goes.
struct ClockField: View {
    let prompt: String
    @Binding var seconds: Double?
    @State private var text = ""

    var body: some View {
        TextField(prompt, text: $text)
            .keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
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
