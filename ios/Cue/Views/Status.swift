import SwiftUI

/// Quiet by default. It says when Claude is working, when something was just done and
/// can be taken back, and when there is no connection.
struct Status: View {
    /// With the page passing under it, where the date would be in the way. Bound, so that only this is drawn again.
    @Binding var isOverPage: Bool
    let showProgress: () -> Void
    @Environment(Store.self) private var store

    var body: some View {
        // Holds its place with nothing to say, or what is beside it would move to the middle.
        ZStack(alignment: .leading) {
            Color.clear.frame(height: 44)
            Group {
                if let task = store.justDid {
                    Button { withAnimation(.smooth) { store.undo(task) } } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward").padding(.horizontal, 16).frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                } else if let busy = store.snapshot?.busy {
                    Button(action: showProgress) {
                        BusyLabel(busy: busy, isOpening: busy.isPlanning)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(busy.isPlanning), in: .capsule)
                    .disabled(!busy.isPlanning)
                } else if store.isOffline {
                    Label("Offline", systemImage: "wifi.slash").padding(.horizontal, 16).frame(height: 44).glassEffect(.regular, in: .capsule)
                } else if !isOverPage {
                    Text(Date.now, format: Date.FormatStyle(capitalizationContext: .beginningOfSentence).weekday(.wide).month().day()).font(.strong).frame(height: 44)
                }
            }
            .transition(.blurReplace)
        }
        .font(.subheadline.weight(.regular))
        .animation(.smooth, value: store.snapshot?.busy)
        .animation(.smooth, value: store.justDid)
        .animation(.smooth(duration: 0.25), value: isOverPage)
    }
}

/// What Claude answered or could not do, under the top of the page until it is swiped away.
struct NewsCards: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            if let news = store.news {
                NewsCard(news: news) { store.dismissNews() }.id(news.id)
                    .transition(.asymmetric(insertion: .offset(y: -28).combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(.spring(duration: 0.45, bounce: 0.18), value: store.news?.id)
    }
}

/// At the top of a sheet things are changed from: that Claude is at it, and then what it says.
struct Answers: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack(alignment: .top) {
            if let busy = store.snapshot?.busy, store.news == nil {
                BusyLabel(busy: busy).font(.subheadline.weight(.regular)).glassEffect(.regular, in: .capsule).transition(.blurReplace)
            }
            NewsCards()
        }
        .padding(.horizontal, .margin).padding(.top, 16)
        .animation(.smooth, value: store.snapshot?.busy)
    }
}

private struct NewsCard: View {
    let news: News
    let dismiss: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset = CGSize.zero
    /// Which way the finger set off. The card keeps to it.
    @State private var axis: Axis?
    @State private var isLeaving = false
    @State private var size = CGSize(width: 350, height: 100)

    private var surface: Color { (store.sky.isDark ? Color(store.sky.ground).mix(with: .white, by: 0.15) : .white).opacity(0.97) }
    /// 1 where it is, 0 where letting go of it is sure to send it off.
    private var presence: Double { 1 - min(1, max(abs(offset.width) / size.width, -offset.height / (size.height + 60))) }

    var body: some View {
        HStack(alignment: .firstLine, spacing: 12) {
            Image(systemName: news.isError ? "exclamationmark.circle.fill" : "bubble.left.fill").font(.system(size: 17, weight: .regular)).foregroundStyle(.tint)
            Prose(Format.times(news.text)).isFirstLine().frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.rect(cornerRadius: 26))
        // Not glass: the arc would be read through the words.
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(surface).shadow(color: .black.opacity(store.sky.isDark ? 0.35 : 0.14), radius: 18, y: 8) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .opacity(isLeaving ? 0 : 0.35 + 0.65 * presence)
        .offset(offset)
        .gesture(swipe)
        .allowsHitTesting(!isLeaving)
        .sensoryFeedback(.impact(weight: .light), trigger: isLeaving)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Dismisses this")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { leave(.vertical) }
        .accessibilityAction(.escape) { leave(.vertical) }
    }

    /// Up or to a side, wherever it is held. Down it only gives a little.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { drag in
                let way = axis ?? (abs(drag.translation.width) > abs(drag.translation.height) ? .horizontal : .vertical)
                axis = way
                let y = drag.translation.height
                offset = way == .horizontal ? CGSize(width: drag.translation.width, height: 0) : CGSize(width: 0, height: y < 0 ? y : 24 * (1 - exp(-y / 90)))
            }
            .onEnded { drag in
                let way = axis ?? .vertical, end = drag.predictedEndTranslation
                axis = nil
                // Where it would come to rest if it slid on, so a flick is as good as a long pull.
                if way == .vertical ? end.height < -60 : abs(end.width) > size.width * 0.45 && end.width * drag.translation.width > 0 {
                    leave(way, isRight: end.width > 0, speed: abs(way == .vertical ? drag.velocity.height : drag.velocity.width))
                } else {
                    withAnimation(.spring(duration: 0.4, bounce: 0.25)) { offset = .zero }
                }
            }
    }

    private func leave(_ way: Axis, isRight: Bool = false, speed: CGFloat = 0) {
        let end = way == .vertical ? CGSize(width: 0, height: -size.height - 120) : CGSize(width: (size.width + 60) * (isRight ? 1 : -1), height: 0)
        let left = way == .vertical ? abs(end.height - offset.height) : abs(end.width - offset.width)
        withAnimation(.interpolatingSpring(duration: 0.4, bounce: 0, initialVelocity: min(20, speed / max(1, left)))) {
            isLeaving = true
            if !reduceMotion { offset = end }
        } completion: { dismiss() }
    }
}

/// What Claude is at.
private struct BusyLabel: View {
    let busy: Busy
    /// Leads to how far along it is.
    var isOpening = false

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(busy.isPlanning ? String(localized: PlanSteps.names[busy.stage]) : busy.title).contentTransition(.opacity)
            if isOpening { Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)) }
        }
        .padding(.horizontal, 16).frame(height: 44)
    }
}

/// How far along the day is, as a ring that closes.
struct DayRing: View {
    let share: Double

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.14), lineWidth: 4.5)
            Circle()
                .trim(from: 0, to: min(1, share))
                .stroke(.tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.8), value: share)
        }
    }
}
