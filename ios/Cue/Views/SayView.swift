import SwiftUI

/// What someone is about to say, when they come from somewhere in particular.
struct Topic: Identifiable {
    /// What was typed and not sent is there again under the same one.
    var id: String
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
        topic.id = task.id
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

/// Something to say, as far as it is.
struct Draft: Equatable {
    var text = ""
    var attached = Attachments()
    var isEmpty: Bool { attached.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
    @State private var draft = Draft()
    @State private var dictation = Dictation()
    @State private var isSending = false
    @State private var id = UUID()
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !draft.attached.isEmpty { AttachmentStrip(attached: $draft.attached, size: 96) }
            TextField("", text: $draft.text, axis: .vertical)
                .accessibilityLabel("Tell Cue something")
                .font(.body)
                .lineLimit(2...8)
                .example(topic.example, in: draft.text)
                .focused($isFocused)
                .pastes(into: $draft.attached)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                AttachButton(attached: $draft.attached)
                Spacer()
                MicButton(text: $draft.text, dictation: dictation, isTyping: $isFocused)
                Button(action: send) {
                    Group {
                        if isSending { ProgressView().tint(.white) } else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .semibold)) }
                    }
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.white).background(.tint.opacity(draft.isEmpty ? 0.35 : 1), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(draft.isEmpty || isSending)
                .accessibilityLabel("Send")
            }
        }
        .sheetMargins(bottom: 14)
        .opens(at: 230 + (draft.attached.photos.isEmpty ? 0 : 112) + CGFloat(draft.attached.files.count) * 54)
        .onAppear {
            var draft = store.drafts[topic.id] ?? Draft()
            draft.attached.photos += topic.attached.photos
            draft.attached.files += topic.attached.files
            self.draft = draft
            isFocused = topic.attached.isEmpty
        }
        .onChange(of: draft) { store.drafts[topic.id] = draft.isEmpty ? nil : draft }
    }

    private func send() {
        isSending = true
        Task {
            await dictation.stop()
            // Another one once anything in it is different.
            let sent = ([id] + draft.attached.photos.map(\.id) + draft.attached.files.map(\.id)).map(\.uuidString) + [String(draft.text.hashValue)]
            // Open until it has arrived, so nothing typed is lost without a connection.
            if await store.ask("say", Message(id: sent.joined(separator: " "), text: topic.lead + draft.text, images: draft.attached.photos, files: draft.attached.files)) {
                draft = Draft()
                dismiss()
            }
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

/// Opens the box to say something in, and turns while Claude is at what was said. More can be said meanwhile.
struct TellButton: View {
    /// With words on it, across the foot of a page. Otherwise round, beside the thing to press.
    var isWide = false
    let action: () -> Void
    @Environment(Store.self) private var store

    var body: some View {
        let busy = store.snapshot?.busy
        Group {
            if isWide {
                Button(action: action) {
                    Label { Text(busy?.doing ?? String(localized: "Change something")).contentTransition(.opacity) } icon: { Image(systemName: .tell).turning(busy != nil) }
                }
                .buttonStyle(.primary(isSolid: false))
            } else {
                // The page of the day says at its top that Claude is planning.
                RoundButton(symbol: .tell, label: "Tell Cue something", isBusy: busy?.isPlanning == false, action: action)
                    .accessibilityValue(busy?.doing ?? "")
            }
        }
        .animation(.smooth, value: busy)
    }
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
                    TellButton(isWide: true) { topic = about }.atFoot()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = topic == nil }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
            .asks($topic)
    }
}
