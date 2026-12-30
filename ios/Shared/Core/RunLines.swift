import Foundation

extension RunDetail {
    /// A race is as long as it says to the hundredth.
    func length(imperial: Bool) -> String { Format.planned(meters, imperial: imperial, places: run == "race" ? 2 : 1) }

    /// What to keep in mind, when it is the same all the way.
    var cue: String { steps.count == 1 ? steps[0].cue : "" }

    /// How it reads as lines: each part with how long it is, and repeats folded into one. On a treadmill also what to set it to.
    func lines(imperial: Bool, onBelt: Bool? = nil) -> [Item] {
        let onBelt = (onBelt ?? (treadmill == true)) && hasBelt
        func amount(_ s: Step) -> String { [long(s), onBelt ? s.belt.map { Format.belt($0, imperial: imperial) } : nil].compactMap(\.self).joined(separator: " · ") }
        func long(_ s: Step) -> String {
            guard let seconds = s.seconds else { return Format.planned(s.meters ?? 0, imperial: imperial) }
            return seconds < 90 && Int(seconds) % 60 != 0 ? "\(Int(seconds))s" : Format.amount(seconds / 60, "min")
        }
        let hard = steps.filter { $0.kind == "hard" }
        var out = steps.filter { ["warm", "steady"].contains($0.kind) }.map { Item(name: $0.label, amount: amount($0)) }
        if let first = hard.first {
            // "Hard 1 of 4" is four times hard, and so is "Fuerte 1 de 4".
            let name = first.label.replacing(#/ \d+ \p{L}+ \d+$/#, with: "")
            out.append(Item(name: hard.count > 1 ? "\(hard.count) × \(name.lowercased())" : name, amount: amount(first)))
            if let rest = steps.first(where: { $0.kind == "easy" }) { out.append(Item(name: String(localized: "Easy between"), amount: amount(rest))) }
        }
        if let cool = steps.last(where: { $0.kind == "cool" }) { out.append(Item(name: cool.label, amount: amount(cool))) }
        return out
    }
}
