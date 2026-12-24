import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Lets a text field take a picture or a file that is pasted in it, along with words. Goes on the field.
    func pastes(into attached: Binding<Attachments>?, takesFiles: Bool = true, limit: Int = 8) -> some View {
        background { if let attached { Pasting(attached: attached, takesFiles: takesFiles, limit: limit).accessibilityHidden(true) } }
    }
}

/// SwiftUI’s own field only offers to paste words. The text view that is under it takes more, once it is told to.
private struct Pasting: UIViewRepresentable {
    @Binding var attached: Attachments
    let takesFiles: Bool
    let limit: Int
    @Environment(Store.self) private var store

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        view.receiver = context.coordinator
        return view
    }

    func updateUIView(_ view: Finder, context: Context) {
        context.coordinator.take = { found in
            do {
                try withAnimation(.smooth) {
                    switch found {
                    case .image(let image): if attached.photos.count < limit, let photo = Photo(image) { attached.photos.append(photo) }
                    case .file(let name, let bytes): try attached.add(name, bytes)
                    }
                }
            } catch { store.problem = error.localizedDescription }
        }
        context.coordinator.types = takesFiles ? Upload.types : [.image]
        view.look()
    }

    func makeCoordinator() -> Receiver { Receiver() }

    enum Found: Sendable { case image(UIImage), file(String, Data) }

    /// Looks for the text view it is behind.
    final class Finder: UIView {
        weak var receiver: Receiver?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            look()
            // The field can come a moment later.
            Task { [weak self] in self?.look() }
        }

        func look() {
            func text(in view: UIView) -> UITextView? { view as? UITextView ?? view.subviews.lazy.compactMap(text).first }
            guard window != nil, let receiver, !receiver.isAttending(in: window) else { return }
            var above = superview
            for _ in 0..<8 {
                guard let here = above else { return }
                if let field = text(in: here) { receiver.attend(field); return }
                above = here.superview
            }
        }
    }

    @MainActor final class Receiver: NSObject, UITextPasteDelegate {
        var types: [UTType] = []
        var take: (Found) -> Void = { _ in }

        private weak var field: UITextView?

        override init() {
            super.init()
            for name in [UIPasteboard.changedNotification, UIApplication.didBecomeActiveNotification] { NotificationCenter.default.addObserver(self, selector: #selector(offer), name: name, object: nil) }
        }

        /// Has its field, and that is still on the page.
        func isAttending(in window: UIWindow?) -> Bool { field?.window === window && field?.pasteDelegate === self }

        func attend(_ field: UITextView) {
            self.field = field
            if field.pasteDelegate !== self {
                field.pasteDelegate = self
                field.pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: ([.text, .url] + types).map(\.identifier))
            }
            offer()
        }

        /// A text view only says Paste for a picture while its text could be styled, which brings a menu for
        /// that along. So it is while there is a picture to paste. Asking whether there is one does not read it.
        @objc private func offer() {
            let hasImage = UIPasteboard.general.hasImages
            if let field, field.allowsEditingTextAttributes != hasImage { field.allowsEditingTextAttributes = hasImage }
        }

        func textPasteConfigurationSupporting(_ field: any UITextPasteConfigurationSupporting, transform item: any UITextPasteItem) {
            let provider = item.itemProvider
            // Copied words have no name. A file of them does.
            guard let type = types.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }), type == .image || provider.suggestedName != nil else { return item.setDefaultResult() }
            item.setNoResult()
            if type == .image, provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { @Sendable image, _ in
                    guard let image = image as? UIImage else { return }
                    Task { @MainActor in self.take(.image(image)) }
                }
            } else {
                let name = provider.suggestedName ?? String(localized: "File")
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable url, _ in
                    guard let url, let bytes = try? Data(contentsOf: url) else { return }
                    let full = (name as NSString).pathExtension.isEmpty ? "\(name).\(url.pathExtension)" : name
                    Task { @MainActor in self.take(.file(full, bytes)) }
                }
            }
        }
    }
}
