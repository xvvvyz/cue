import SwiftUI

/// The ways food gets into the kitchen besides shopping from the list.
private enum Way: String, Identifiable { case camera, library, receipt, words; var id: String { rawValue } }

/// What there is to eat, by where it is kept.
struct KitchenView: View {
    @Environment(Store.self) private var store
    @State private var topic: Topic?
    @State private var isShooting = false
    @State private var isPicking = false
    @State private var isScanning = false
    /// The photos being chosen are of a receipt, on a device that has no scanner.
    @State private var isReceipt = false

    private var ways: [(Way, LocalizedStringResource, String)] {
        (UIImagePickerController.isSourceTypeAvailable(.camera) ? [(.camera, "Photograph your food", "camera")] : [])
            + [(.library, "Choose photos of your food", "photo.on.rectangle"), (.receipt, "Scan a receipt", "doc.viewfinder"), (.words, "Say or type it", "bubble.left")]
    }

    private static let places: [(key: String, name: LocalizedStringResource)] = [("fridge", "Fridge"), ("freezer", "Freezer"), ("counter", "Counter"), ("pantry", "Pantry")]

    var body: some View {
        let stock = store.snapshot?.kitchen ?? []
        CardList(isHeaded: !stock.isEmpty) {
            if let busy = store.snapshot?.busy, !busy.isPlanning {
                Section { Waiting(busy.kind == "receipt" ? busy.title : String(localized: "Updating your kitchen")) }
            }
            if stock.isEmpty {
                Section {
                    ForEach(ways, id: \.0) { way, name, symbol in Button(name, systemImage: symbol) { add(way) }.foregroundStyle(.tint) }
                }
            }
            ForEach(Self.places, id: \.key) { place in
                let items = stock.filter { $0.location == place.key }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in
                            HStack(alignment: .firstTextBaseline) {
                                Named(item.name, expiry(item))
                                Spacer()
                                Text(amount(item)).foregroundStyle(.quiet).monospacedDigit()
                            }
                        }
                        .onDelete { at in for i in at { store.perform(Action(op: "stock", key: items[i].key, amount: 0)) } }
                    } header: { Heading(place.name).inList() }
                }
            }
        }
        .navigationTitle("Kitchen")
        .toolbar {
            if !stock.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(ways, id: \.0) { way, name, symbol in Button(name, systemImage: symbol) { add(way) } }
                    } label: {
                        BarSymbol("plus")
                    }
                    .accessibilityLabel("Add food")
                }
            }
        }
        .asks($topic)
        .fullScreenCover(isPresented: $isShooting) { Camera { show([$0]) }.ignoresSafeArea() }
        .fullScreenCover(isPresented: $isScanning) { Scanner { read($0) }.ignoresSafeArea() }
        .picksPhotos($isPicking) { if isReceipt { read($0) } else { show($0) } }
    }

    private func add(_ way: Way) {
        isReceipt = way == .receipt
        switch way {
        case .camera: isShooting = true
        case .library: isPicking = true
        case .receipt: if Scanner.isSupported { isScanning = true } else { isPicking = true }
        case .words: topic = .kitchen()
        }
    }

    /// Once the camera has closed, with room for more of them and a word or two.
    private func show(_ images: [UIImage]) {
        let photos = images.compactMap { Photo($0) }
        guard !photos.isEmpty else { return }
        Task { try? await Task.sleep(for: .seconds(0.6)); topic = .kitchen(Attachments(photos: photos)) }
    }

    private func read(_ pages: [UIImage]) {
        let photos = pages.compactMap(Photo.page)
        if !photos.isEmpty { Task { await store.ask("receipt", ["images": photos]) } }
    }

    private func amount(_ s: Stock) -> String {
        if s.isPortion { return s.amount == 1 ? String(localized: "1 portion") : String(localized: "\(Format.number((s.amount * 4).rounded() / 4)) portions") }
        guard let pack = s.packGrams, pack > 0, let label = s.packLabel else { return "\(Int(s.amount)) g" }
        let packs = s.amount / pack
        if abs(packs - 1) < 0.05 { return label }
        if packs > 1 { return "\(Format.number((packs * 2).rounded() / 2)) × \(label)" }
        return packs < 0.15 ? String(localized: "Almost out") : String(localized: "\(Int((packs * 10).rounded() * 10))% of \(label)")
    }

    /// Only once it is worth knowing.
    private func expiry(_ s: Stock) -> String? {
        guard let day = s.expires, s.location != "freezer" else { return nil }
        let left = Moment.days(from: store.now.day, to: day)
        if left < 0 { return String(localized: "Past its date") }
        return left > 5 ? nil : left == 0 ? String(localized: "Use today") : String(localized: "Good until \(Format.day(day, today: store.now.day, inSentence: true))")
    }
}
