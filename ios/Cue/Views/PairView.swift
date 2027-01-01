import SwiftUI

/// The address of the server, once, and a code if it asks for one.
struct PairView: View {
    @Environment(Store.self) private var store
    @State private var host = Self.short(UserDefaults.standard.string(forKey: "server") ?? "")
    @State private var isTrying = false
    /// Nil until the server asks for it.
    @State private var code: String?
    @FocusState private var focus: Field?

    private enum Field { case host, code }
    private var digits: String? { code?.filter(\.isNumber) }
    private var isReady: Bool { !host.isEmpty && (digits == nil || digits?.count == 6) && !isTrying }
    private static func short(_ address: String) -> String { address.replacingOccurrences(of: "https://", with: "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SunLoop().frame(maxHeight: 230).padding(.horizontal, -.margin).padding(.top, 30)
            Spacer(minLength: 12)
            Prose(code == nil ? "Eat, train and sleep on cue" : "Enter the code").display()
            Prose(code == nil ? "Where is your Cue server?" : "On a paired phone, it’s in You → Settings → Devices → Add a phone. No phone? Run “bun src/pair.ts” on the server.").underTitle()
            TextField("cue.example.com", text: Binding { host } set: { if $0 != host { code = nil }; host = $0 }) // Another server may not want a code.
                .font(.body.weight(.regular))
                .padding(.horizontal, 16).frame(minHeight: 56).card()
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focus, equals: .host)
                .onSubmit(connect)
                .padding(.top, 20).padding(.bottom, 12)
            if code != nil {
                TextField("6 digits", text: Binding { code ?? "" } set: { code = $0 })
                    .font(.body.weight(.regular)).monospacedDigit()
                    .padding(.horizontal, 16).frame(minHeight: 56).card()
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .code)
                    .padding(.bottom, 12)
            }
            Button(action: connect) { if isTrying { ProgressView() } else { Text("Connect") } }
                .buttonStyle(.primary)
                .disabled(!isReady)
            Button { store.startDemo() } label: {
                Text("Try the demo").font(.strong).frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect)
            }
                .buttonStyle(.plain)
                .disabled(isTrying)
        }
        .atFoot()
        .onAppear { if store.offered == nil { focus = .host } }
        .onChange(of: store.offered, initial: true) { _, new in
            guard let new, !isTrying else { return }
            host = Self.short(new.host)
            code = new.code
            connect()
        }
    }

    private func connect() {
        guard isReady else { return }
        isTrying = true
        Task {
            if await store.pair(host: host, code: digits) {
                withAnimation(.smooth) { code = "" }
                focus = .code
            }
            isTrying = false
        }
    }
}
