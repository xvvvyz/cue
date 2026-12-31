import Foundation

extension RunDetail {
    /// A race is as long as it says to the hundredth.
    func length(imperial: Bool) -> String { Format.planned(meters, imperial: imperial, places: run == "race" ? 2 : 1) }

    /// What to keep in mind, when it is the same all the way.
    var cue: String { steps.count == 1 ? steps[0].cue : "" }

    /// One kind of part, and the first of them where it comes back.
    struct Part: Equatable {
        var kind: String
        var name: String
        var count: Int
        var step: Step
    }

    /// What it is made of, with repeats folded into one.
    var parts: [Part] {
        ["warm", "steady", "hard", "easy", "cool"].compactMap { kind in
            let all = steps.filter { $0.kind == kind }
            guard let first = all.first else { return nil }
            // "Hard 1 of 4" is four times hard, and so is "Fuerte 1 de 4".
            let name = first.label.replacing(#/ \d+ \p{L}+ \d+$/#, with: "")
            return Part(kind: kind, name: kind == "easy" ? String(localized: "Easy between") : all.count > 1 ? "\(all.count) × \(name.lowercased())" : name, count: all.count, step: first)
        }
    }

    /// Whether it says what to set a treadmill to.
    var isOnBelt: Bool { treadmill == true && hasBelt }

    /// "7.4mph · 1%  10m": how long a part is, after what to set a treadmill to for it.
    func amount(_ part: Part, imperial: Bool) -> String {
        let s = part.step
        let long = s.seconds.map { $0 < 90 && Int($0) % 60 != 0 ? "\(Int($0))s" : Format.amount($0 / 60, "min") } ?? Format.planned(s.meters ?? 0, imperial: imperial)
        return isOnBelt ? (s.belt.map { Format.belt($0, imperial: imperial) + "  " } ?? "") + long : long
    }
}
