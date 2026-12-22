import PhotosUI
import SwiftUI
import VisionKit

/// A picture for Claude to look at: small enough to send, large enough to read a label.
struct Photo: Encodable, Identifiable, Equatable {
    let id = UUID()
    let jpeg: Data
    let thumbnail: UIImage

    init?(_ image: UIImage, side: CGFloat = 1568) {
        guard let jpeg = image.fitting(side).jpegData(compressionQuality: 0.75) else { return nil }
        self.jpeg = jpeg
        thumbnail = image.fitting(320)
    }

    /// For a receipt: small print, often on a long strip.
    static func page(_ image: UIImage) -> Photo? { Photo(image, side: 2400) }

    static func == (a: Photo, b: Photo) -> Bool { a.id == b.id }

    private enum Key: String, CodingKey { case media, data }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode("image/jpeg", forKey: .media)
        try box.encode(jpeg.base64EncodedString(), forKey: .data)
    }
}

/// The photo library, and what was chosen from it once it has loaded.
private struct PicksPhotos: ViewModifier {
    @Binding var isPresented: Bool
    let limit: Int
    let done: ([UIImage]) -> Void
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $picked, maxSelectionCount: limit, matching: .images)
            .onChange(of: picked) {
                guard !picked.isEmpty else { return }
                let items = picked
                picked = []
                Task {
                    var images: [UIImage] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { images.append(image) }
                    }
                    done(images)
                }
            }
    }
}

extension View {
    func picksPhotos(_ isPresented: Binding<Bool>, limit: Int = 8, done: @escaping ([UIImage]) -> Void) -> some View {
        modifier(PicksPhotos(isPresented: isPresented, limit: limit, done: done))
    }
}

private extension UIImage {
    func fitting(_ side: CGFloat) -> UIImage {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let ratio = min(1, side / max(pixels.width, pixels.height, 1))
        let target = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

struct PhotoStrip: View {
    @Binding var photos: [Photo]
    var size: CGFloat = 84

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(photos) { photo in
                    Image(uiImage: photo.thumbnail).resizable().scaledToFill()
                        .frame(width: size, height: size).clipShape(.rect(cornerRadius: 18))
                        .overlay(alignment: .topTrailing) {
                            Button { withAnimation(.smooth) { photos.removeAll { $0.id == photo.id } } } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6)).font(.body)
                                    .frame(width: 36, height: 36).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove photo")
                        }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

struct Camera: UIViewControllerRepresentable {
    let done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: Camera
        init(_ parent: Camera) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let photo = info[.originalImage] as? UIImage { parent.done(photo) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// Apple's document scanner: it finds the paper, takes the picture itself and flattens it.
struct Scanner: UIViewControllerRepresentable {
    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }
    let done: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, @MainActor VNDocumentCameraViewControllerDelegate {
        let parent: Scanner
        init(_ parent: Scanner) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.done((0..<min(scan.pageCount, 8)).map(scan.imageOfPage(at:)))
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.dismiss() }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { parent.dismiss() }
    }
}
