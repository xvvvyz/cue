import SwiftUI

/// What someone is about to say, when they come from somewhere in particular.
struct Topic: Identifiable {
    let id: String
    /// What the empty box says: one short question, about where they are.
    let example: LocalizedStringResource
    /// Said for them, so a list of food does not need an explanation.
    var lead = ""
    var attached = Attachments()

    static let anything = Topic(id: "anything", example: "What should change?")
    /// From the page of the day, about what is up.
    static func now(_ task: CueTask?) -> Topic {
        let question: LocalizedStringResource = switch task?.kind {
        case "wake": "How did you sleep?"
        case "meal": "Eating something else?"
        case "prep": "Missing something?"
        case "shop": "Need anything else?"
        case "lift", "run", "stretch": "Not up for it, or something hurts?"
        case "sleep": "Up late tonight?"
        default: "What’s going on?"
        }
        return Topic(id: "anything", example: question)
    }
    /// From the page of a task, which may be another day's.
    static func about(_ task: CueTask) -> Topic {
        var topic = now(task)
        topic.lead = "About \(task.title) on \(task.day): "
        return topic
    }
    static func kitchen(_ attached: Attachments = .init()) -> Topic {
        Topic(id: "kitchen", example: attached.isEmpty ? "What do you have?" : "Anything to add?", lead: "This is food I have in my kitchen now. ", attached: attached)
    }
    static let program = Topic(id: "program", example: "What should change?", lead: "About my lifting program: ")
    static let goals = Topic(id: "goals", example: "What are you working toward?", lead: "About what I’m working toward: ")
    static let note = Topic(id: "note", example: "What should Cue remember?", lead: "Remember this about me: ")
}

struct Message: Encodable {
    /// The same when it is sent again, so the server does not take it twice.
    var id: String
    var text: String
    var images: [Photo] = []
    var files: [Upload] = []
}

/// Say anything: what you ate, what ran out, how you feel. Or show it.
struct SayView: View {
    let topic: Topic
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var attached = Attachments()
    @State private var dictation = Dictation()
    @State private var isSending = false
    @State private var id = UUID()
    @FocusState private var isFocused: Bool

    private var canSend: Bool { !attached.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !attached.isEmpty { AttachmentStrip(attached: $attached, size: 96) }
            TextField("", text: $text, axis: .vertical)
                .accessibilityLabel("Tell Cue something")
                .font(.body)
                .lineLimit(2...8)
                .example(topic.example, in: text)
                .focused($isFocused)
                .pastes(into: $attached)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                AttachButton(attached: $attached)
                Spacer()
                MicButton(text: $text, dictation: dictation, isTyping: $isFocused)
                Button(action: send) {
                    Group {
                        if isSending { ProgressView().tint(.white) } else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .semibold)) }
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
        .opens(at: 230 + (attached.photos.isEmpty ? 0 : 112) + CGFloat(attached.files.count) * 54)
        .onAppear {
            attached = topic.attached
            isFocused = attached.isEmpty
        }
    }

    private func send() {
        isSending = true
        Task {
            await dictation.stop()
            // Another one once anything in it is different.
            let sent = ([id] + attached.photos.map(\.id) + attached.files.map(\.id)).map(\.uuidString) + [String(text.hashValue)]
            // Open until it has arrived, so nothing typed is lost without a connection.
            if await store.ask("say", Message(id: sent.joined(separator: " "), text: topic.lead + text, images: attached.photos, files: attached.files)) { dismiss() }
            isSending = false
        }
    }
}

extension View {
    /// Opens the box to say something in over this page, about a topic.
    func asks(_ topic: Binding<Topic?>) -> some View { over(topic) { SayView(topic: $0) } }

    /// Always within reach at the foot of a page: whatever else about it should be different, in words.
    func changes(_ about: Topic) -> some View { modifier(Changing(about: about)) }
}

private struct Changing: ViewModifier {
    let about: Topic
    @State private var topic: Topic?
    /// Something on the page itself is being typed in, which this would only be in the way of.
    @State private var isTyping = false

    func body(content: Content) -> some View {
        content
            .runsOut()
            .safeAreaBar(edge: .bottom) {
                if !isTyping {
                    Button("Change something", systemImage: .tell) { topic = about }.buttonStyle(.primary(isSolid: false)).atFoot()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = topic == nil }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
            .asks($topic)
    }
}
