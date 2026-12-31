import BackgroundTasks
import SwiftUI

@main
struct CueApp: App {
    @State private var store = Store.shared
    @Environment(\.scenePhase) private var phase

    init() {
        // The titles of pages, as the app sets its own.
        UINavigationBar.appearance().titleTextAttributes = [.foregroundColor: UIColor(Color.ink), .font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .medium))]
        UINavigationBar.appearance().largeTitleTextAttributes = [.foregroundColor: UIColor(Color.ink), .font: UIFontMetrics(forTextStyle: .title1).scaledFont(for: .systemFont(ofSize: 28, weight: .semibold), maximumPointSize: 42)]
        Notifications.shared.setUp()
        AppleHealth.shared.watch()
        DoneIntent.collect = { await Store.shared.collect() }
        TellIntent.open = { Store.shared.opening = "say" }
        SessionIntent.act = { move in
            switch move {
            case .pause: if let run = RunTracker.active { run.pause() } else { await RunTracker.wake(resuming: false) }
            case .resume: if let run = RunTracker.active { run.resume() } else { await RunTracker.wake(resuming: true) }
            default: await Lifting.act(move)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(store.accent)
                // Set here as well, because what the window is told, it does at once. This way day fades into night, also under a finger.
                .environment(\.colorScheme, store.tone.isDark ? .dark : .light)
                .animation(.smooth(duration: 0.45), value: store.tone.isDark)
                .preferredColorScheme(store.tone.isDark ? .dark : .light)
                .onOpenURL(perform: open)
        }
        .onChange(of: phase, initial: true) { _, phase in
            switch phase {
            case .active:
                store.start()
                Whereabouts.shared.look()
                Task { await AppleHealth.shared.sync() }
            case .background:
                store.stop()
                store.linger()
                wakeLater()
            default: break
            }
        }
        // Picks up a new plan, and its reminders, on days the app is not opened.
        .backgroundTask(.appRefresh("co.xvyz.cue.refresh")) {
            await wakeLater()
            await AppleHealth.shared.sync()
            await Store.shared.catchUp()
            // Again, now that it is known whether the server is done.
            await wakeLater()
        }
    }

    private func wakeLater() {
        let request = BGAppRefreshTaskRequest(identifier: "co.xvyz.cue.refresh")
        // Sooner when the server is still working on something, which can come with a reminder.
        request.earliestBeginDate = .now.addingTimeInterval(store.snapshot?.busy == nil ? 2 * 3600 : 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// cue://pair?host=…&code=… from a paired phone, or without the code from the server's page, and cue://task?id=… from a widget.
    private func open(_ url: URL) {
        func value(_ name: String) -> String? { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value }
        if url.host() == "pair", !store.isPaired || store.isDemo, let host = value("host") {
            store.meet(Offer(host: host, code: value("code")))
        } else if url.host() == "task" {
            store.opening = value("id")
        }
    }
}

/// Apart from what is on it, which stays as it is while the sun is dragged.
private struct PageSky: View {
    @Environment(Store.self) private var store

    // Slow by itself, and under a finger along with the words on it.
    var body: some View { SkyView(sky: store.sky).animation(.smooth(duration: store.glance == nil ? 1 : 0.45), value: store.sky) }
}

struct RootView: View {
    @Environment(Store.self) private var store
    /// Looking around while the first week is still being made.
    @State private var isPeeking = false

    /// There is no food yet, only what the phone can work out from the setup.
    private var isFirst: Bool {
        guard let s = store.snapshot, s.plan == nil, store.plans(.food) else { return false }
        return s.busy?.isPlanning == true || s.error != nil
    }

    var body: some View {
        ZStack {
            PageSky()
            if !store.isPaired {
                PairView().transition(.blurReplace)
            } else if let snapshot = store.snapshot {
                if snapshot.ready {
                    if (snapshot.tasks.isEmpty && (store.plans(.food) || snapshot.busy?.isPlanning == true)) || (isFirst && !isPeeking) {
                        WaitingView(peek: snapshot.tasks.isEmpty ? nil : { withAnimation(.smooth) { isPeeking = true } }).transition(.blurReplace)
                    } else {
                        NowView().transition(.blurReplace)
                    }
                } else if snapshot.busy != nil {
                    WaitingView().transition(.blurReplace)
                } else {
                    SetupView().transition(.blurReplace)
                }
            } else if store.isOffline {
                VStack(alignment: .leading, spacing: 20) {
                    Prose(Store.unreachable)
                    Button("Use another server") { store.unpair() }.buttonStyle(.primary)
                }
                .padding(.margin)
                .transition(.blurReplace)
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .inked()
        .animation(.smooth, value: store.isPaired)
        .animation(.smooth, value: store.snapshot?.ready)
        .animation(.smooth, value: isFirst)
        .showsProblems(store.isCovered == false)
    }
}
