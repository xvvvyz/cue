import SwiftUI
import UniformTypeIdentifiers

/// A file for Cue to read: an export, a spreadsheet, a PDF.
struct Upload: Encodable, Identifiable, Equatable {
    let id = UUID()
    let name: String
    let bytes: Data

    static let types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText, .text, .json, .pdf, .image]
        + ["org.openxmlformats.spreadsheetml.sheet", "org.openxmlformats.wordprocessingml.document"].compactMap { UTType($0) }

    private enum Key: String, CodingKey { case name, data }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(name, forKey: .name)
        try box.encode(bytes.base64EncodedString(), forKey: .data)
    }
}

/// What goes along with some words.
struct Attachments: Equatable {
    var photos: [Photo] = []
    var files: [Upload] = []
    var isEmpty: Bool { photos.isEmpty && files.isEmpty }

    /// Adds what was chosen in Files. A picture becomes a photo, whatever format it is in.
    mutating func add(_ result: Result<[URL], Error>) throws {
        for url in try result.get() {
            let isOpen = url.startAccessingSecurityScopedResource()
            defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
            let bytes = try Data(contentsOf: url)
            if let image = UIImage(data: bytes), let photo = Photo(image) { photos.append(photo); continue }
            guard bytes.count < 8_000_000 else { throw Dictation.Trouble("\(url.lastPathComponent) is too large. Cue reads files up to 8 MB.") }
            files.append(Upload(name: url.lastPathComponent, bytes: bytes))
        }
    }
}

/// One button for the camera, the photo library and Files.
struct AttachButton: View {
    @Binding var attached: Attachments
    /// With words, where it is what the page is about.
    var title: String?
    /// As a row of a list, without a surface of its own.
    var isRow = false
    var takesFiles = true
    var limit = 8
    @Environment(Store.self) private var store
    @State private var isShooting = false
    @State private var isPicking = false
    @State private var isImporting = false

    var body: some View {
        Menu {
            if takesFiles { Button("Choose a file", systemImage: "folder") { isImporting = true } }
            Button("Choose photos", systemImage: "photo.on.rectangle") { isPicking = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Take a photo", systemImage: "camera") { isShooting = true } }
        } label: {
            Group {
                if isRow, let title {
                    Label(title, systemImage: "square.and.arrow.down").frame(maxWidth: .infinity, alignment: .leading)
                } else if let title {
                    Label(title, systemImage: takesFiles ? "paperclip" : "camera.fill").font(.headline).padding(.horizontal, 18).frame(height: 48)
                } else {
                    Image(systemName: "plus").font(.system(size: 18, weight: .medium)).frame(width: 48, height: 48)
                }
            }
            .contentShape(.capsule)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .background(.primary.opacity(isRow ? 0 : 0.07), in: .capsule)
        .accessibilityLabel(title ?? "Add a photo or file")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Upload.types, allowsMultipleSelection: true) { result in
            do { try withAnimation(.smooth) { try attached.add(result) } } catch { store.problem = error.localizedDescription }
        }
        .picksPhotos($isPicking, limit: max(1, limit - attached.photos.count)) { $0.forEach(add) }
        .fullScreenCover(isPresented: $isShooting) { Camera(done: add).ignoresSafeArea() }
    }

    private func add(_ image: UIImage) {
        guard attached.photos.count < limit, let photo = Photo(image) else { return }
        withAnimation(.smooth) { attached.photos.append(photo) }
    }
}

/// What is attached, each with a way to take it off again.
struct AttachmentStrip: View {
    @Binding var attached: Attachments
    var size: CGFloat = 84

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !attached.photos.isEmpty { PhotoStrip(photos: $attached.photos, size: size).frame(height: size) }
            ForEach(attached.files) { file in
                HStack(spacing: 10) {
                    Image(systemName: "doc.text.fill").foregroundStyle(.tint)
                    Text(file.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Button { withAnimation(.smooth) { attached.files.removeAll { $0.id == file.id } } } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.bold)).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(file.name)")
                }
                .padding(.leading, 16)
                .background(.tint.opacity(0.12), in: .capsule)
                .transition(.blurReplace)
            }
        }
    }
}
