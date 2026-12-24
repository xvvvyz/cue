import SwiftUI

extension Trip {
    /// "Mon, Dec 28 to Sat, Jan 2"
    var days: String {
        func name(_ day: String) -> String { Moment.date(day: day, minute: 720)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? day }
        return leave == back ? name(leave) : String(localized: "trip.days", defaultValue: "\(name(leave)) to \(name(back))")
    }
}

/// Where they are going, so that meals, training and shopping go along or wait.
struct TripsView: View {
    @Environment(Store.self) private var store
    @State private var editing: Trip?

    private var trips: [Trip] { (store.snapshot?.trips ?? []).filter { $0.back >= store.now.day } }

    var body: some View {
        CardList {
            Section {
                if trips.isEmpty {
                    Prose("Meals, workouts, shopping and sleep fit around where you are.").padding(.vertical, 6)
                    Button("Add a trip", systemImage: "suitcase") { editing = blank }.foregroundStyle(.tint)
                }
                ForEach(trips) { trip in
                    Button { editing = trip } label: {
                        HStack { Named(trip.place, trip.days); Spacer(); Chevron() }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { at in for i in at { remove(trips[i]) } }
            }
        }
        .navigationTitle("Trips")
        .toolbar {
            if !trips.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { Button { editing = blank } label: { BarSymbol("plus") }.accessibilityLabel("Add a trip") }
            }
        }
        .over($editing) { trip in TripForm(trip: trip, isNew: !trips.contains { $0.id == trip.id }) }
    }

    private var blank: Trip {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        return Trip(id: UUID().uuidString, place: "", leave: Moment.name(tomorrow), back: Moment.name(Calendar.current.date(byAdding: .day, value: 3, to: tomorrow) ?? tomorrow),
                    gym: "dumbbells", kitchen: false, forWork: false, notes: "")
    }

    private func remove(_ trip: Trip) { Task { await store.ask("trip", ["remove": trip.id]) } }
}

private struct TripForm: View {
    @State var trip: Trip
    let isNew: Bool
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var dictation = Dictation()
    @State private var isSending = false
    @FocusState private var isFocused: Bool

    private func date(_ day: WritableKeyPath<Trip, String>) -> Binding<Date> {
        Binding(get: { Moment.date(day: trip[keyPath: day], minute: 720) ?? .now }, set: { trip[keyPath: day] = Moment.name($0) })
    }

    var body: some View {
        SheetForm(title: isNew ? String(localized: "New trip") : String(localized: "Trip"), canSave: !trip.place.isEmpty && !isSending, save: { send { ["trip": trip] } }) {
            Section {
                TextField("City, or where you’re staying", text: $trip.place).font(.body.weight(.medium))
            }
            Section {
                DatePicker("Leave", selection: date(\.leave), in: min(.now, Moment.date(day: trip.leave) ?? .now)..., displayedComponents: .date)
                DatePicker("Back home", selection: date(\.back), in: (Moment.date(day: trip.leave, minute: 0) ?? .now)..., displayedComponents: .date)
            }
            Section {
                Picker("Gym", selection: $trip.gym) {
                    Text("Full gym").tag("full"); Text("Dumbbells").tag("dumbbells"); Text("None").tag("none")
                }
                Toggle("Kitchen to cook in", isOn: $trip.kitchen)
                Toggle("Working there", isOn: $trip.forWork)
            }
            Section {
                HStack(alignment: .bottom, spacing: 12) {
                    TextField("Dinners out, a race, flight times…", text: $trip.notes, axis: .vertical).lineLimit(2...6).focused($isFocused).frame(maxHeight: .infinity, alignment: .top)
                    MicButton(text: $trip.notes, dictation: dictation, isTyping: $isFocused)
                }
                .padding(.vertical, 6)
            }
            if !isNew {
                Section { Button("Delete trip", role: .destructive) { send { ["remove": trip.id] } }.foregroundStyle(.red) }
            }
        }
        .onChange(of: trip.leave) { if trip.back < trip.leave { trip.back = trip.leave } }
    }

    private func send<T: Encodable>(_ body: @escaping () -> T) {
        isSending = true
        Task {
            await dictation.stop()
            if await store.ask("trip", body()) { dismiss() }
            isSending = false
        }
    }
}
