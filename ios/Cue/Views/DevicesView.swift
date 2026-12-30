import CoreImage.CIFilterBuiltins
import SwiftUI

private struct Device: Codable, Identifiable {
    var id: String
    /// iOS calls every one of them "iPhone", so when it was used tells them apart.
    var name: String
    var at: Double
    var seen: Double?
    var isThis: Bool
}
private struct Answer: Codable { var devices: [Device] }

/// The phones that can get in, and a way to stop one that is lost.
struct DevicesView: View {
    @Environment(Store.self) private var store
    @State private var devices: [Device]?
    @State private var removing: Device?
    @State private var isBusy = false
    @State private var leaving = false

    var body: some View {
        CardList {
            Section {
                if let devices {
                    ForEach(devices) { device in
                        HStack {
                            Named(device.isThis ? String(localized: "This iPhone") : device.name, line(device))
                            Spacer()
                            if !device.isThis {
                                Button("Remove", role: .destructive) { removing = device }.buttonStyle(.borderless).foregroundStyle(.red)
                                    .accessibilityLabel("Remove \(device.name), \(line(device))")
                                    .asking("Remove this phone?", "It can’t get in any more, and what it has of yours is erased the next time Cue connects there.", isPresented: Binding(get: { removing?.id == device.id }, set: { if !$0 { removing = nil } }), Choice("Remove", .destructive) { remove(device) }, .cancel)
                            }
                        }
                    }
                } else {
                    Waiting("Looking")
                }
            }
            Section { NavigationLink { AddPhoneView() } label: { Label("Add a phone", systemImage: "plus") } }
            Section {
                Button("Use another server") { leaving = true }.foregroundStyle(.tint)
                    .asking("Use another server?", "This one keeps everything it has. What it hasn’t received yet is lost.", isPresented: $leaving, Choice("Disconnect", .destructive) { store.unpair() }, .cancel)
            }
        }
        .disabled(isBusy)
        .navigationTitle("Devices")
        .task { if let new: Answer = await store.fetch("devices") { withAnimation(.smooth) { devices = new.devices } } }
    }

    private func line(_ device: Device) -> String {
        func day(_ at: Double) -> String { Date(timeIntervalSince1970: at / 1000).formatted(.dateTime.month().day()) }
        let paired = String(localized: "Paired \(day(device.at))")
        guard !device.isThis, let seen = device.seen else { return paired }
        return paired + " · " + String(localized: "Last used \(day(seen))")
    }

    private func remove(_ device: Device) {
        isBusy = true
        Task {
            if let new: Answer = await store.fetch("devices/remove", ["id": device.id]) { withAnimation(.smooth) { devices = new.devices } }
            isBusy = false
        }
    }
}

/// What another phone scans to come in. It closes once one has.
private struct AddPhoneView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var picture: CGImage?

    private struct Code: Codable { var code: String; var until: Double }

    var body: some View {
        CardList {
            Section {
                VStack(spacing: 16) {
                    if let picture, let code {
                        Image(decorative: picture, scale: 1).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 240)
                            .padding(14).background(.white, in: .rect(cornerRadius: 18)) // Cameras want it dark on light, at night too.
                            .accessibilityElement().accessibilityLabel("Code to scan with the new phone")
                        Text("\(code.prefix(3)) \(code.suffix(3))").font(.title2.weight(.medium)).monospacedDigit().textSelection(.enabled)
                            .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                    } else {
                        Waiting("Looking")
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            } footer: {
                Footnote("Install Cue on the new phone, then point its camera at this. Or enter your server’s address there, then these numbers.")
            }
        }
        .navigationTitle("Add a phone")
        .task { await invite() }
    }

    /// Keeps a good code on screen until a phone has used it.
    private func invite() async {
        guard let before: Answer = await store.fetch("devices") else { return dismiss() }
        let known = Set(before.devices.map(\.id))
        while !Task.isCancelled {
            guard let new: Code = await store.fetch("devices/code", [String: String]()) else { return dismiss() }
            code = new.code
            picture = store.invitation(code: new.code).flatMap(Self.draw)
            let end = Date(timeIntervalSince1970: new.until / 1000 - 30)
            while !Task.isCancelled, .now < end {
                try? await Task.sleep(for: .seconds(2))
                if let now: Answer = await store.fetch("devices", quietly: true), now.devices.contains(where: { !known.contains($0.id) }) { return dismiss() }
            }
        }
    }

    private static func draw(_ url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
