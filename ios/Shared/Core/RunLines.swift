import Foundation

extension RunDetail {
    /// A race is as long as it says to the hundredth.
    func length(imperial: Bool) -> String { Format.length(meters, imperial: imperial, places: run == "race" ? 2 : 1) }

    /// How it reads as lines: one line for a steady run, and repeats folded for intervals.
    func lines(imperial: Bool) -> [Item] {
        guard steps.count > 1 else {
            return [Item(name: steps.first?.label ?? String(localized: "Run"), amount: length(imperial: imperial))]
        }
        func amount(_ s: Step) -> String {
            guard let seconds = s.seconds else { return Format.length(s.meters ?? 0, imperial: imperial, places: 1) }
            return seconds < 90 && Int(seconds) % 60 != 0 ? "\(Int(seconds))s" : "\(Format.number(seconds / 60)) min"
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

extension CueTask {
    /// The race a long run is there for.
    func leadsTo(_ races: [Race]?) -> Race? {
        guard case .run(let d) = detail, d.run == "long" else { return nil }
        return races?.first { Moment.days(from: day, to: $0.day) > 3 }
    }

    /// What the note of a run has besides its numbers, for a page that shows those: "check your sugar first".
    func remarks(races: [Race]?) -> String {
        var parts = note.components(separatedBy: " · ")
        // One that was made easier only says why.
        guard parts.count > 1 else { return note }
        parts.removeFirst(2)
        // The last is how far off the race is.
        if !parts.isEmpty, leadsTo(races) != nil { parts.removeLast() }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}

extension [CueTask] {
    /// The runs of the same week as this one, in order.
    func runs(inWeekOf task: CueTask) -> [CueTask] {
        let week = Moment.week(of: task.day)
        return filter { $0.kind == task.kind && ($0.id == task.id || $0.status != .skipped) && Moment.week(of: $0.day) == week }.sorted { $0.day < $1.day }
    }
}
