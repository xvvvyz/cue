import SwiftUI

extension Store {
    var wake: Int { snapshot?.wake ?? snapshot?.profile?.wake ?? 390 }
    var bed: Int { snapshot?.bed ?? wake + 945 }
    /// How far through the day a time is, from getting up to going to bed.
    func share(of minute: Int) -> Double { min(1, max(0, Double(minute - wake) / Double(max(1, bed - wake)))) }
    /// None until it is known where the phone is.
    var daylight: Daylight? { place.flatMap { Daylight(day: now.day, at: $0) } }
    var course: Course? { daylight.map { Course($0, wake: wake, bed: bed) } }
    var accent: Color { Color(tone.accent) }
    /// The accent with white on it.
    var fill: Color { Color(tone.fill) }
}

// MARK: - Surfaces

/// What a group of rows sits on: lighter than what is behind it, by day and by night.
struct CardFill: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Color.white.opacity(scheme == .dark ? 0.11 : 1) }
}

extension View {
    /// What is on it moves along with it, all at once.
    func card() -> some View { background { CardFill().clipShape(.rect(cornerRadius: .cardRadius)) }.geometryGroup() }

    /// Around what a sheet holds, clear of its grabber.
    func sheetMargins(bottom: CGFloat = 0) -> some View { padding(EdgeInsets(top: 34, leading: .margin, bottom: bottom, trailing: .margin)) }

    /// How high a sheet opens. With large text it takes all there is.
    func opens(at height: CGFloat) -> some View { modifier(Opening(height: height)) }

    /// No wider than is easy to read and reach, in the middle of a phone that is folded open or a window that is pulled wide. The sky goes on beside it.
    func inColumn() -> some View { frame(maxWidth: 600).frame(maxWidth: .infinity) }

    /// The buttons along the bottom, level with each other on every page.
    func atFoot() -> some View { padding(.horizontal, .margin).padding(.bottom, .foot).inColumn() }

    /// Clear of those buttons, on any page.
    func overFoot() -> some View { padding(.horizontal, .margin).padding(.bottom, .foot + .button + 12).inColumn() }

    /// The note over them, about the button it is nearest to: why to press it, or what comes after.
    func overButton() -> some View { multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.bottom, 12) }

    /// What every sheet has: a handle to pull it down by, and the same light as the page beneath, so
    /// it is part of the app and not a grey panel over it. Only a form has buttons to close it too.
    func sheetSurface(_ sky: Sky) -> some View {
        tint(Color(sky.accent))
            .inked()
            // By itself, or a list in it keeps the ink of the night when day breaks.
            .preferredColorScheme(sky.isDark ? .dark : .light)
            .presentationDragIndicator(.visible)
            .presentationBackground {
                ZStack {
                    Color(sky.ground)
                    // At night the page beneath is as dark as it gets, so what is nearer is lighter.
                    if sky.isDark { Color.white.opacity(0.09) }
                    // The light of the page, coming in from the top.
                    EllipticalGradient(stops: [1, 0.8, 0.42, 0.12, 0].enumerated().map { i, share in .init(color: Color(sky.horizon).opacity(0.6 * share), location: Double(i) / 4) }, center: .init(x: sky.light, y: 0), endRadiusFraction: 0.75)
                    Grain()
                }
            }
    }

    /// Lets a page run out before it reaches what floats over its edges, rather than showing
    /// through it. Goes on the scroll view, before the bars. Nothing goes at the top until it is scrolled,
    /// and then only by the clock: what is in a bar there, of this height, is glass for the page to pass under.
    func runsOut(top: Bool = false, bar: CGFloat = 0, isScrolled: Binding<Bool> = .constant(false)) -> some View { modifier(RunsOut(top: top, bar: bar, isScrolled: isScrolled)) }
}

private struct RunsOut: ViewModifier {
    let top: Bool
    let bar: CGFloat
    /// For what else changes once the page has moved.
    @Binding var isScrolled: Bool
    /// Eased at both ends, so that there is no line where it starts.
    private static let fade = (0...8).map { i in
        let x = Double(i) / 8
        return Gradient.Stop(color: .black.opacity(x * x * (3 - 2 * x)), location: x)
    }
    @State private var edges = Edges()

    private struct Edges: Equatable { var top: CGFloat = 0; var bottom: CGFloat = 0; var isScrolled = false }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Edges.self) { g in
                Edges(top: g.contentInsets.top, bottom: g.contentInsets.bottom, isScrolled: g.contentOffset.y + g.contentInsets.top > 8)
            } action: { _, new in edges = new; if isScrolled != new.isScrolled { isScrolled = new.isScrolled } }
            .scrollEdgeEffectHidden(true, for: top ? .all : .bottom)
            .mask {
                VStack(spacing: 0) {
                    if top && edges.isScrolled {
                        Color.clear.frame(height: max(0, edges.top - bar - 14))
                        LinearGradient(stops: Self.fade, startPoint: .top, endPoint: .bottom).frame(height: 40)
                    }
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.26)).frame(height: edges.bottom + 24)
                }
                .ignoresSafeArea()
            }
    }
}

// MARK: - Type

// Four sizes: 28 for the one thing a page is about, 17 to read, 13 for a caption over or under something, and 76 for a number
// to read from arm's length. What is on one line is of one size: weight and colour tell its parts apart.

/// The large one. It follows the text size the phone is set to, up to where a title would stop fitting.
private struct Display: ViewModifier {
    @ScaledMetric(relativeTo: .title) private var scaled: CGFloat = 28

    func body(content: Content) -> some View {
        let size = min(scaled, 42)
        content.font(.system(size: size, weight: .semibold)).tracking(-size * 0.018).lineHeight(.multiple(factor: 1.06)).textRenderer(Tails(room: size * 0.3))
    }
}

/// Lines this close would cut the tails off the letters of the last one, so there is room to draw them in.
private struct Tails: TextRenderer {
    let room: CGFloat
    var displayPadding: EdgeInsets { .init(top: 0, leading: 0, bottom: room, trailing: 0) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

/// Numbers by themselves.
private struct Numeral: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let isClock: Bool

    init(_ size: CGFloat, _ weight: Font.Weight, _ isClock: Bool) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
        self.weight = weight
        self.isClock = isClock
    }

    func body(content: Content) -> some View {
        content.font(isClock ? .system(size: size, weight: weight).monospacedDigit() : .system(size: size, weight: weight)).tracking(-size * 0.02).lineLimit(1).minimumScaleFactor(0.4)
    }
}

extension View {
    func display() -> some View { modifier(Display()) }
    /// The line below a title. Further from it than the title's own lines are from each other.
    func underTitle() -> some View { padding(.top, 5) }
    /// A number as large as a title. `isClock` where it runs, so that it stays as wide as it is.
    func numeral(_ weight: Font.Weight = .medium, isClock: Bool = true) -> some View { modifier(Numeral(28, weight, isClock)) }
    /// One read from arm's length: a weight, a clock, how far it is.
    func far() -> some View { modifier(Numeral(76, .semibold, true)) }
    /// A number among words: what a row or a column comes to.
    func figure() -> some View { font(.body.weight(.semibold)).monospacedDigit() }

    /// A number that rolls over to the next one, along with whatever else is moving or by itself.
    func rolls(_ value: some Equatable, countsDown: Bool = false) -> some View {
        contentTransition(.numericText(countsDown: countsDown)).transaction(value: value) { if $0.animation == nil { $0.animation = .snappy(duration: 0.3) } }
    }
}

extension Text {
    /// An amount as it is on a card: its numbers stand out, and what they count is as large but quiet. One without numbers is as it is.
    init(measured text: String) {
        var all = AttributedString(), isUnit = false, hasNumber = false, isAside = false
        for c in text {
            // What is said in brackets only supports the rest.
            if c == "(" { isAside = true }
            if c.isNumber { (isUnit, hasNumber) = (false, true) } else if hasNumber, c.isLetter || c == "%" || c == "/" { isUnit = true }
            var part = AttributedString(String(c))
            if isAside || isUnit { part.swiftUI.font = .body; part.swiftUI.foregroundColor = .quiet }
            all += part
        }
        self.init(all)
    }
}

extension CGFloat {
    static let cardRadius: CGFloat = 24
    /// How high a button at the foot of a page is, and how far it is from the edge.
    static let button: CGFloat = 56
    static let foot: CGFloat = 8

    /// From the side of the screen to the cards, titles and buttons of every page and sheet: that of a list, which is wider on a large phone.
    @MainActor static let margin: CGFloat = {
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first?.screen
        return (screen?.bounds.width ?? 0) < 414 ? 16 : 20
    }()
}

// MARK: - Words

extension ShapeStyle where Self == Color {
    /// What supports the main line, on a card. Straight on the sky, everything is `primary`: there, size and weight tell lines apart.
    /// More of it at night, when what is behind it is never as dark as paper is light.
    static var quiet: Color { .ink(day: 0.62, night: 0.7) }
}

extension Color {
    static let navy = Color(red: 0.06, green: 0.10, blue: 0.19)
    /// What words are written in.
    static let ink = ink(day: 1, night: 1)
    static func ink(day: Double, night: Double) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: night) : UIColor(.navy.opacity(day)) })
    }
}

extension View {
    /// What `primary`, `secondary` and `tertiary` are on this page: one colour, let through less each time.
    func inked() -> some View { foregroundStyle(Color.ink, Color.quiet, Color.ink(day: 0.32, night: 0.45)) }
}

// The pieces below take words as `Text` does: written in the code they are looked up in the catalog,
// and a `String`, which has been already or is from the server, is shown as it is. Where a piece takes
// two and only one is written in the code, that one is `String(localized:)`.

/// Words that may wrap. The lines come out about as long as each other, so none is left with one word.
/// Beside other things, give it the room with `frame(maxWidth: .infinity)`; next to a `Spacer` it gives room away.
struct Prose: View {
    let text: String

    init(_ text: LocalizedStringResource) { self.init(String(localized: text)) }
    @_disfavoredOverload init(_ text: String) { self.text = Format.glued(text) }

    var body: some View { Balanced { Text(text) } }
}

/// A word under a card of a list. As dark as the rest, because it stands on the sky.
struct Footnote: View {
    let text: LocalizedStringResource

    init(_ text: LocalizedStringResource) { self.text = text }

    var body: some View { Prose(text).font(.footnote).foregroundStyle(.primary) }
}

extension View {
    /// What could go in a field while it is empty. The field's own prompt can't be balanced, so this is set behind it.
    func example(_ text: LocalizedStringResource, in field: String) -> some View {
        accessibilityHint(field.isEmpty ? Text(text) : Text(verbatim: ""))
            .background(alignment: .topLeading) {
                if field.isEmpty { Prose(text).foregroundStyle(Color.primary.opacity(0.5)).accessibilityHidden(true) }
            }
    }
}

/// Finds the narrowest width that takes no more lines than the full one.
private struct Balanced: Layout {
    typealias Cache = [CGFloat: CGSize]

    func makeCache(subviews: Subviews) -> Cache { [:] }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = [:] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        fit(proposal.width, subviews[0], &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGFloat? {
        guard guide == .firstTextBaseline || guide == .lastTextBaseline else { return nil }
        return bounds.minY + subviews[0].dimensions(in: ProposedViewSize(bounds.size))[guide]
    }

    private func fit(_ width: CGFloat?, _ text: LayoutSubview, _ cache: inout Cache) -> CGSize {
        let whole = text.sizeThatFits(.unspecified)
        guard let width, width.isFinite, whole.width > width else { return whole }
        // A stack asking how small it can get.
        guard width > 1 else { return text.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        if let known = cache[width] { return known }
        let full = text.sizeThatFits(ProposedViewSize(width: width, height: nil))
        // Every line but the last is nearly full, so the answer is never under half.
        var low = width / 2, high = width
        while high - low > 2 {
            let middle = (low + high) / 2
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > full.height + 1 { low = middle } else { high = middle }
        }
        let size = CGSize(width: high.rounded(.up), height: full.height)
        cache[width] = size
        return size
    }
}

/// Which step it is, level with its first line in a `firstLine` row.
struct StepNumber: View {
    let number: Int

    init(_ number: Int) { self.number = number }

    var body: some View {
        Text("\(number)").font(.strong).monospacedDigit().foregroundStyle(.tint)
            .frame(width: 28, height: 28).background(.tint.opacity(0.13), in: .circle)
    }
}

/// The heading over a card. The same size, inset and gap wherever there is one.
struct Heading: View {
    let text: String

    init(_ text: LocalizedStringResource) { self.text = String(localized: text) }
    @_disfavoredOverload init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.strong).foregroundStyle(.primary).textCase(nil)
            .padding(.horizontal, 8).padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Stands where a heading would, over a card that is not part of what the last heading is about.
struct Apart: View {
    var body: some View { Color.clear.frame(height: 20).listRowInsets(EdgeInsets()).accessibilityHidden(true) }
}

extension View {
    /// A list that looks like the pages made of cards: 16 between cards, 28 above a heading.
    /// `isHeaded` when it opens with a heading, which brings its own space.
    func cardList(isHeaded: Bool = false) -> some View {
        listSectionSpacing(16)
            .labelStyle(RowLabelStyle())
            .toggleStyle(Switch())
            .contentMargins(.top, isHeaded ? 0 : 12, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
            .scrollContentBackground(.hidden)
            // A page that is opened from another is white by itself.
            .containerBackground(.clear, for: .navigation)
    }

    /// The heading of a list's section, set as `Heading` is on a page.
    func inList() -> some View { padding(.top, 12).listRowInsets(EdgeInsets()) }

    /// A row of a list that is no card, or brings its own.
    func bare() -> some View { listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
}

/// A symbol in the bar at the top, which does not follow the night by itself.
struct BarSymbol: View {
    let name: String
    @Environment(Store.self) private var store

    init(_ name: String) { self.name = name }

    var body: some View { Image(systemName: name).foregroundStyle(store.tone.isDark ? .white : .navy) }
}

// MARK: - Rows

extension VerticalAlignment {
    private enum FirstLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }

    /// Puts the middle of a symbol, checkbox or number level with the middle of the row's first
    /// line, however many lines follow. The text that is the first line says so with `isFirstLine`.
    static let firstLine = VerticalAlignment(FirstLine.self)
}

/// The middle of a capital letter, which is what a symbol beside it looks level with.
private struct IsFirstLine: ViewModifier {
    @ScaledMetric private var middle: CGFloat

    init(_ size: CGFloat, _ style: Font.TextStyle) { _middle = ScaledMetric(wrappedValue: size * 0.352, relativeTo: style) }

    func body(content: Content) -> some View {
        content.alignmentGuide(.firstLine) { [middle] d in d[.firstTextBaseline] - middle }
    }
}

extension View {
    /// `size` is the point size of `style` at the standard text size.
    func isFirstLine(_ size: CGFloat = 17, _ style: Font.TextStyle = .body) -> some View { modifier(IsFirstLine(size, style)) }
}

/// A row that opens with a symbol: all of them the same size, in one column, level with the first line of what they stand for.
struct RowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstLine, spacing: 14) {
            configuration.icon.font(.system(size: 17, weight: .regular)).imageScale(.medium).frame(width: 26)
            configuration.title.isFirstLine()
        }
    }
}

// MARK: - Buttons

/// The one thing to press. In the colour of the hour when it is time, clear when it can wait.
struct PrimaryButtonStyle: ButtonStyle {
    var isSolid = true
    /// For what can’t be had back.
    var isDestructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.strong)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(isSolid ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: .button)
            .contentShape(.capsule)
            .modifier(Solid(isSolid: isSolid, isDestructive: isDestructive))
            .opacity(isEnabled ? 1 : 0.4)
    }

    private struct Solid: ViewModifier {
        let isSolid: Bool
        let isDestructive: Bool
        @Environment(Store.self) private var store

        func body(content: Content) -> some View {
            content.glassEffect(isSolid ? .regular.tint(isDestructive ? Color(red: 0.78, green: 0.22, blue: 0.24) : store.fill).interactive() : .regular.interactive(), in: .capsule)
        }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func primary(isSolid: Bool) -> PrimaryButtonStyle { PrimaryButtonStyle(isSolid: isSolid) }
    static var destructive: PrimaryButtonStyle { PrimaryButtonStyle(isDestructive: true) }
}

/// A card that opens gives a little under the finger.
struct CardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isDown = configuration.isPressed
        configuration.label
            .scaleEffect(isDown && !reduceMotion ? 0.975 : 1)
            .opacity(isDown ? 0.85 : 1)
            .animation(.snappy(duration: isDown ? 0.15 : 0.35), value: isDown)
    }
}

/// A round glass button with one symbol.
struct RoundButton: View {
    let symbol: String
    let label: LocalizedStringResource
    var size: CGFloat = .button
    var symbolSize: CGFloat?
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize ?? size * 0.34, weight: .regular))
                .turning(isBusy)
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text(label))
    }
}

extension View {
    /// A wheel in place of a symbol, in the room it had, so that nothing beside it moves.
    func turning(_ isBusy: Bool) -> some View {
        opacity(isBusy ? 0 : 1).scaleEffect(isBusy ? 0.6 : 1)
            .overlay { if isBusy { ProgressView().tint(Color.ink).transition(.scale(scale: 0.6).combined(with: .opacity)) } }
    }
}

/// A circle that fills when the thing beside it is done.
struct Tick: View {
    let isOn: Bool
    var symbol = "checkmark.circle.fill"
    @Environment(Store.self) private var store
    private var isNight: Bool { store.tone.isDark }

    var body: some View {
        Image(systemName: isOn ? symbol : "circle")
            .font(.system(size: 24, weight: isOn ? .regular : .light))
            .symbolRenderingMode(isOn ? .palette : .monochrome)
            // White at night, as the moon is: the accent is too near the colour of the card.
            .foregroundStyle(!isOn ? AnyShapeStyle(.tertiary) : AnyShapeStyle(isNight ? Color(store.tone.ground) : .white), isNight ? .white : store.fill)
            .contentTransition(.symbolEffect(.replace))
            .animation(.smooth(duration: 0.3), value: isOn)
    }
}

/// Beside a number that beats every one before it.
struct RecordMark: View {
    var body: some View { Image(systemName: "medal.fill").imageScale(.small).foregroundStyle(.tint).accessibilityLabel("Record") }
}

// MARK: - Sheets

private struct Over<Item: Identifiable, Page: View>: ViewModifier {
    @Binding var item: Item?
    @ViewBuilder let page: (Item) -> Page
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content
            .sheet(item: $item) { page($0).showsProblems().sheetSurface(store.sky) }
            .onChange(of: item != nil) { _, isOpen in store.isAsking = isOpen }
            // Closed from below, with this still open on top.
            .onDisappear { if item != nil { store.isAsking = false } }
    }
}

private struct Opened: Identifiable { let id = 0 }

extension View {
    /// Opens a page over a sheet, which then leaves it to the page to say what went wrong.
    func over<Item: Identifiable>(_ item: Binding<Item?>, @ViewBuilder page: @escaping (Item) -> some View) -> some View { modifier(Over(item: item, page: page)) }

    func over(_ isOpen: Binding<Bool>, @ViewBuilder page: @escaping () -> some View) -> some View {
        over(Binding(get: { isOpen.wrappedValue ? Opened() : nil }, set: { isOpen.wrappedValue = $0 != nil })) { _ in page() }
    }
}

/// What can be answered to a question.
struct Choice {
    enum Kind { case main, destructive, plain }
    let name: String
    let kind: Kind
    let act: () -> Void

    init(_ name: LocalizedStringResource, _ kind: Kind = .main, act: @escaping () -> Void = {}) { self.init(verbatim: String(localized: name), kind, act: act) }
    init(verbatim name: String, _ kind: Kind = .main, act: @escaping () -> Void = {}) {
        self.name = name
        self.kind = kind
        self.act = act
    }

    static var cancel: Choice { Choice("Cancel", .plain) }
    @MainActor static var openSettings: Choice { Choice("Open Settings") { UIApplication.shared.open(.settings) } }
    @MainActor static var openHealth: Choice { Choice("Open Health") { UIApplication.shared.open(.health) } }
}

extension URL {
    /// Cue's own page in Settings, with its location, microphone and notifications on it.
    static let settings = URL(string: UIApplication.openSettingsURLString)!
    /// The Health app, which keeps what Cue may read. It has no way to go straight to that page.
    static let health = URL(string: "x-apple-health://")!
}

private struct Opening: ViewModifier {
    let height: CGFloat
    @Environment(\.dynamicTypeSize) private var type

    func body(content: Content) -> some View {
        content.presentationDetents([type >= .xxxLarge ? .large : .height(height)])
    }
}

/// A page in a sheet no higher than it is long, so what can be tapped is near the thumb. What there is no room for scrolls.
struct SheetPage<Content: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @State private var length: CGFloat = 400
    @State private var foot: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .sheetMargins(bottom: 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { length = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .runsOut()
        .safeAreaBar(edge: .bottom) { footer.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { foot = $0 } }
        .presentationDetents([.height(length + foot)])
    }
}

private struct Asking: ViewModifier {
    let title: LocalizedStringResource
    let line: LocalizedStringResource?
    @Binding var isPresented: Bool
    let answers: [Choice]
    @Environment(Store.self) private var store
    @State private var height: CGFloat = 300
    @State private var chosen: (() -> Void)?

    func body(content: Content) -> some View {
        // What was chosen waits for the sheet to be gone, since it often closes the page below as well.
        content.sheet(isPresented: $isPresented, onDismiss: { let act = chosen; chosen = nil; act?() }) {
            VStack(alignment: .leading, spacing: 0) {
                Prose(title).display()
                if let line { Prose(line).underTitle() }
                GlassEffectContainer(spacing: 12) {
                    VStack(spacing: 12) {
                        ForEach(answers, id: \.name) { answer in
                            Button(answer.name) { chosen = answer.act; isPresented = false }
                                .buttonStyle(answer.kind == .destructive ? .destructive : .primary(isSolid: answer.kind == .main))
                        }
                    }
                }
                .padding(.top, 28)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheetMargins(bottom: 8)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
            .sheetSurface(store.sky)
        }
    }
}

extension View {
    /// A question that has to be answered first, in a sheet as large as it needs. Pulled down, nothing happens.
    func asking(_ title: LocalizedStringResource, _ line: LocalizedStringResource? = nil, isPresented: Binding<Bool>, _ answers: Choice...) -> some View {
        modifier(Asking(title: title, line: line, isPresented: isPresented, answers: answers))
    }
    func asking(_ title: LocalizedStringResource, isPresented: Binding<Bool>, _ answers: [Choice]) -> some View {
        modifier(Asking(title: title, line: nil, isPresented: isPresented, answers: answers))
    }
}

/// The usual switch, dark enough for its white knob.
struct Switch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Filled(configuration: configuration) }

    private struct Filled: View {
        let configuration: Configuration
        @Environment(Store.self) private var store
        var body: some View { Toggle(configuration).toggleStyle(.switch).tint(store.fill) }
    }
}

/// A form in a sheet of its own: a cross to leave it as it was, and a tick to save.
struct SheetForm<Content: View>: View {
    let title: String
    let canSave: Bool
    /// More than half a page of it.
    var isLong = false
    let save: () -> Void
    @ViewBuilder let content: Content
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { Group { content }.listRowBackground(CardFill()) }
                .cardList()
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { BarSymbol("xmark") }.accessibilityLabel("Close") }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", systemImage: "checkmark", action: save).tint(store.fill).disabled(!canSave) }
                }
        }
        .presentationDetents(isLong ? [.large] : [.medium, .large])
    }
}

// MARK: - Problems

private struct Problems: ViewModifier {
    let isActive: Bool
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content.alert("That didn’t work", isPresented: Binding(get: { isActive && store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.problem ?? "")
        }
    }
}

extension View {
    /// Says what went wrong. An alert from below a sheet closes the sheet, so whatever is on top shows it.
    func showsProblems(_ isActive: Bool = true) -> some View { modifier(Problems(isActive: isActive)) }
}
