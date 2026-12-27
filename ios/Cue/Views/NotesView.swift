import SwiftUI

/// What it learned about them, each to be put right where it stands. One that is emptied is forgotten.
struct NotesView: View {
    @Environment(Store.self) private var store
    @State private var topic: Topic?
    @State private var notes: [Note] = []
    /// What is on its way to the server. Until it is there, what is here is newer.
    @State private var sent: [String]?
    @FocusState private var editing: UUID?

    private struct Note: Identifiable { let id = UUID(); var text: String }
    private var saved: [String] { store.snapshot?.profile?.notes ?? [] }

    var body: some View {
        CardList {
            Section {
                ForEach($notes) { $note in
                    let isRead = editing != note.id && !note.text.isEmpty
                    TextField("Leave empty to forget", text: $note.text, axis: .vertical)
                        // Until it is typed in it is read, with its lines as even as any other.
                        .foregroundStyle(isRead ? AnyShapeStyle(.clear) : AnyShapeStyle(.primary))
                        .background(alignment: .topLeading) { if isRead { Prose(note.text).accessibilityHidden(true) } }
                        .focused($editing, equals: note.id)
                        .submitLabel(.done)
                        // Return is for being done with it, not for another line.
                        .onChange(of: note.text) { _, new in
                            guard new.contains("\n") else { return }
                            note.text = new.replacingOccurrences(of: "\n", with: " ")
                            editing = nil
                        }
                        .onChange(of: editing) { [id = note.id] old, _ in if old == id { save() } }
                        .onDisappear { [id = note.id] in if editing == id { save() } }
                }
                .onDelete { at in notes.remove(atOffsets: at); save() }
                Button("Add something", systemImage: "plus") { topic = .note }.foregroundStyle(.tint)
                    .onChange(of: saved, initial: true) { show() }
            }
        }
        .navigationTitle("What Cue remembers")
        .scrollDismissesKeyboard(.interactively)
        .asks($topic)
    }

    /// As the server has it, but never under their fingers.
    private func show() {
        guard editing == nil, sent == nil, notes.map(\.text) != saved else { return }
        notes = saved.map { Note(text: $0) }
    }

    private func save() {
        let new = notes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard new != sent ?? saved else { return show() }
        sent = new
        Task {
            await store.ask("profile", ["notes": new])
            guard sent == new else { return }
            sent = nil
            // Also when it did not work: then it is as it was.
            show()
        }
    }
}
