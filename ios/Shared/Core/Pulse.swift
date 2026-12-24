import Foundation

/// The heart rate over a workout.
struct Pulse: Equatable {
    /// A moment of it: how far in, the average around then, and the highest.
    struct Beat: Equatable, Identifiable {
        var seconds: Double
        var bpm: Double
        var high: Double
        var id: Double { seconds }
    }
    /// Something that happened in the workout, at a moment of it.
    struct Mark: Equatable, Identifiable {
        var seconds: Double
        var name: String
        /// What it is part of: the exercise of a set.
        var group: String?
        var isMinor = false
        var id: String { "\(seconds) \(name)" }
    }
    let beats: [Beat]
    let average, highest: Double

    /// Nil when there is too little to draw.
    init?(_ beats: [Beat]) {
        guard beats.count > 3 else { return nil }
        self.beats = beats.sorted { $0.seconds < $1.seconds }
        average = beats.reduce(0) { $0 + $1.bpm } / Double(beats.count)
        highest = beats.map(\.high).max() ?? 0
    }

    /// The one that says what was going on at a moment.
    static func mark(near seconds: Double, in marks: [Mark], within: Double) -> Mark? {
        marks.nearest(seconds, \.seconds).flatMap { abs($0.seconds - seconds) <= within ? $0 : nil }
    }

    /// How high the heart got in each exercise, in the order they were done: from a little before its first
    /// set, for the set itself, to a little after its last, when the heart catches up.
    func peaks(_ marks: [Mark]) -> [(name: String, bpm: Double)] {
        var order: [String] = []
        for m in marks { if let g = m.group, !order.contains(g) { order.append(g) } }
        return order.compactMap { name in
            let own = marks.filter { $0.group == name }.map(\.seconds)
            guard let first = own.first, let last = own.last else { return nil }
            return beats.filter { $0.seconds >= first - 45 && $0.seconds <= last + 30 }.map(\.high).max().map { (name, $0) }
        }
    }

    /// The heart rate at any moment, between the two around it.
    func bpm(at seconds: Double) -> Double {
        guard let i = beats.firstIndex(where: { $0.seconds >= seconds }) else { return beats.last?.bpm ?? 0 }
        guard i > 0 else { return beats[0].bpm }
        let a = beats[i - 1], b = beats[i]
        return a.bpm + (b.bpm - a.bpm) * (seconds - a.seconds) / max(1, b.seconds - a.seconds)
    }

    /// How long a moment is, for about a hundred of them. A watch measures every five seconds at best.
    static func step(_ seconds: Double) -> Int { max(10, Int((seconds / 100).rounded(.up))) }

    /// Measured all along, as a watch does in a workout, and not only now and then, as it does all day.
    func isSteady(over seconds: Double) -> Bool { Double(beats.count * Pulse.step(seconds)) > seconds / 2 }
}
