import SwiftUI

/// The list, in the order you walk the store. A scan of the receipt ends the trip, and
/// from then on it says what was bought.
struct ShopView: View {
    let task: CueTask
    let detail: ShopDetail
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var got: Set<String> = []
    @AppStorage(MapApp.key) private var maps = ""
    @State private var pickingMaps = false
    @State private var asking = false
    /// Ticked off or sent, so the sheet is on its way out.
    @State private var isOver = false
    @State private var scanning = false
    @State private var choosing = false
    /// A scan that has not reached the server yet.
    @State private var receipt: [Photo] = []
    @State private var isSending = false

    init(task: CueTask, detail: ShopDetail) {
        self.task = task
        self.detail = detail
        _got = State(initialValue: Set(UserDefaults.standard.stringArray(forKey: "got:\(task.id)") ?? []))
    }

    private var isOpen: Bool { task.status == .todo }
    private var missing: [ShopDetail.Entry] { detail.items.filter { !got.contains($0.food) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                SheetTitle(task: task)
                if isOpen, !detail.address.isEmpty { place }
                ForEach(detail.sections, id: \.name) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        Heading(section.name)
                        VStack(spacing: 0) {
                            ForEach(section.items) { item in
                                if item.id != section.items.first?.id { Divider().padding(.leading, isOpen ? 58 : 16).padding(.trailing, 16) }
                                row(item)
                            }
                        }
                        .card()
                    }
                }
            }
            .sheetMargins(bottom: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .runsOut()
        .safeAreaBar(edge: .bottom) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    if isOpen {
                        RoundButton(symbol: "checkmark", label: missing.isEmpty || got.isEmpty ? "Got everything" : "Done, \(missing.count) left") { finish() }
                        Button { scan() } label: {
                            if isSending { ProgressView() } else { Label(scanLabel, systemImage: "doc.viewfinder") }
                        }
                        .buttonStyle(.primary)
                    } else {
                        if task.status == .done, !isReading {
                            RoundButton(symbol: "doc.viewfinder", label: scanLabel) { scan() }
                        }
                        Button("Not done") { store.undo(task); dismiss() }.buttonStyle(.primary(isSolid: false))
                    }
                }
            }
            .disabled(isSending)
            .atFoot()
        }
        .confirmationDialog("What about the \(missing.count) you didn’t tick?", isPresented: $asking, titleVisibility: .visible) {
            Button("I got them") { complete(missing: []) }
            Button("They didn’t have them") { complete(missing: missing.map(\.food)) }
        }
        .fullScreenCover(isPresented: $scanning) { Scanner { read($0) }.ignoresSafeArea() }
        .picksPhotos($choosing, done: read)
        .sensoryFeedback(.selection, trigger: got)
        .sensoryFeedback(.success, trigger: isOver)
    }

    private var place: some View {
        Button { directions() } label: {
            HStack(alignment: .firstLine, spacing: 14) {
                // In the same column as the checkboxes below.
                Image(systemName: "location.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Prose(detail.store).font(.headline).isFirstLine()
                    // The street is enough to know which one. Tapping it gives the way there.
                    Text(detail.address.prefix { $0 != "," }).font(.subheadline).foregroundStyle(.quiet).lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Chevron()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(.rect)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens directions")
        .confirmationDialog("Which app do you use for directions?", isPresented: $pickingMaps, titleVisibility: .visible) {
            ForEach(MapApp.installed) { app in
                Button(app.name) { maps = app.rawValue; directions(in: app) }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ShopDetail.Entry) -> some View {
        if isOpen {
            Button {
                if got.contains(item.food) { got.remove(item.food) } else { got.insert(item.food) }
                UserDefaults.standard.set(Array(got), forKey: "got:\(task.id)")
            } label: {
                entry(item)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(got.contains(item.food) ? .isSelected : [])
        } else {
            entry(item).accessibilityElement(children: .combine)
        }
    }

    /// With something to tick only while the trip is open.
    private func entry(_ item: ShopDetail.Entry) -> some View {
        let isGot = isOpen && got.contains(item.food)
        return HStack(alignment: .firstLine, spacing: 14) {
            if isOpen { Tick(isOn: isGot).frame(width: 28) }
            VStack(alignment: .leading, spacing: 2) {
                Prose(item.name).font(.body.weight(.semibold)).strikethrough(isGot).isFirstLine()
                Prose("\(item.product), \(item.packLabel)").font(.subheadline).foregroundStyle(.quiet)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if item.packs > 1 { Text("×\(item.packs)").font(.body.weight(.bold)).foregroundStyle(.tint) }
                if let price = item.price { Text("$" + String(format: "%.2f", price * Double(item.packs))).foregroundStyle(.quiet) }
            }
            .font(.subheadline)
            .monospacedDigit()
            .layoutPriority(1)
        }
        .opacity(isGot ? 0.45 : 1)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    private var isReading: Bool { store.snapshot?.busy?.kind == "receipt" }

    private var scanLabel: String { receipt.isEmpty ? "Scan receipt" : "Send receipt again" }

    /// Or sends again what did not reach the server.
    private func scan() {
        if !receipt.isEmpty { send() } else if Scanner.isSupported { scanning = true } else { choosing = true }
    }

    private func read(_ pages: [UIImage]) {
        receipt = pages.compactMap(Photo.page)
        if !receipt.isEmpty { send() }
    }

    private func send() {
        struct Scan: Encodable { var task: String; var images: [Photo] }
        isSending = true
        Task {
            if await store.ask("receipt", Scan(task: task.id, images: receipt)) {
                // The ticks stay, for if it cannot be read and the trip is still open.
                receipt = []
                isOver = true
                dismiss()
            }
            isSending = false
        }
    }

    private func finish() {
        if got.isEmpty || missing.isEmpty { complete(missing: []) } else { asking = true }
    }

    private func complete(missing: [String]) {
        store.perform(Action(op: "done", task: task.id, missing: missing.isEmpty ? nil : missing))
        UserDefaults.standard.removeObject(forKey: "got:\(task.id)")
        isOver = true
        dismiss()
    }

    private func directions() {
        if let app = MapApp.chosen(maps) { directions(in: app) } else { pickingMaps = true }
    }

    private func directions(in app: MapApp) {
        if let url = app.directions(to: "\(detail.store), \(detail.address)") { openURL(url) }
    }
}
