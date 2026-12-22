import SwiftUI

/// What someone is about to say, when they come from somewhere in particular.
struct Topic: Identifiable {
    let id: String
    /// Short enough for one line.
    let example: String
    /// Said for them, so a list of food does not need an explanation.
    var lead = ""
    var attached = Attachments()

    static let anything = Topic(id: "anything", example: "“Had pizza.” “Out of eggs.” “My knee hurts.”")
    static func kitchen(_ attached: Attachments = .init()) -> Topic {
        Topic(id: "kitchen", example: attached.isEmpty ? "“A dozen eggs, rice, two salmon fillets.”" : "Anything to add?", lead: "This is food I have in my kitchen now. ", attached: attached)
    }
    static func importing(_ attached: Attachments) -> Topic {
        Topic(id: "import", example: "Anything Cue should know about it?", lead: "This is my lifting program. Use it from now on. ", attached: attached)
    }
    static let program = Topic(id: "program", example: "“Squat is 235 now.” “No more rows.”", lead: "About my lifting program: ")
    static let gear = Topic(id: "gear", example: "“Two 45s, dumbbells to 50.” Or a photo.", lead: "This is what I have to lift with: ")
    static let goals = Topic(id: "goals", example: "“Break an hour in my July 17 race.”", lead: "About what I’m working toward: ")
    static let note = Topic(id: "note", example: "“Allergic to shellfish.” “I hate mornings.”", lead: "Remember this about me: ")
}

struct Message: Encodable {
    var text: String
    var images: [Photo] = []
    var files: [Upload] = []
}

/// Say anything: what you ate, what ran out, how you feel. Or show it.
struct SayView: View {
    var topic = Topic.anything
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var attached = Attachments()
    @State private var dictation = Dictation()
    @State private var isSending = false
    @FocusState private var isFocused: Bool

    private var canSend: Bool { !attached.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !attached.isEmpty { AttachmentStrip(attached: $attached, size: 96) }
            TextField("", text: $text, axis: .vertical)
                .accessibilityLabel("Tell Cue something")
                .font(.body)
                .lineLimit(2...8)
                .example(topic.id == Topic.anything.id && !store.plans(.food) ? "“My knee hurts.” “Ran 3 miles instead.”" : topic.example, in: text)
                .focused($isFocused)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                AttachButton(attached: $attached)
                Spacer()
                MicButton(text: $text, dictation: dictation, isTyping: $isFocused)
                Button(action: send) {
                    Group {
                        if isSending { ProgressView().tint(.white) } else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)) }
                    }
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.white).background(.tint.opacity(canSend ? 1 : 0.35), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(!canSend || isSending)
                .accessibilityLabel("Send")
            }
        }
        .sheetMargins(bottom: 14)
        .presentationDetents([.height(230 + (attached.photos.isEmpty ? 0 : 112) + CGFloat(attached.files.count) * 54)])
        .onAppear {
            attached = topic.attached
            isFocused = attached.isEmpty
        }
    }

    private func send() {
        isSending = true
        Task {
            await dictation.stop()
            // Open until it has arrived, so nothing typed is lost without a connection.
            if await store.ask("say", Message(text: topic.lead + text, images: attached.photos, files: attached.files)) { dismiss() }
            isSending = false
        }
    }
}

extension View {
    /// Opens the box to say something in over this page, about a topic.
    func asks(_ topic: Binding<Topic?>) -> some View { over(topic) { SayView(topic: $0) } }
}
