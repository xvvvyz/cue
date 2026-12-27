import Foundation

/// What there is to lift with at home. Nil is as much of anything as it takes, as in a gym.
struct Gear: Codable, Equatable {
    struct Plates: Codable, Equatable { var weight: Double; var pairs: Int }
    var plates: [Plates]?
    /// The weight of one, for each size there is.
    var dumbbells: [Double]?
}

/// The bar and what can go on it. The weights it finds are the ones the server does.
struct Rack: Equatable {
    var bar: Double
    var unit: String
    var gear: Gear?

    /// The bar of any gym, with all the plates it takes.
    static func standard(_ unit: String) -> Rack { Rack(bar: unit == "lb" ? 45 : 20, unit: unit) }

    private var plateStep: Double { unit == "lb" ? 5 : 2.5 }

    /// Every way to fill one side with the plates there are: what it weighs, and the plates, heaviest first.
    private func sides(_ plates: [Gear.Plates]) -> [Int: [Double]] {
        // In hundredths, so that weights can be told apart.
        var found: [Int: [Double]] = [0: []]
        for plate in plates.sorted(by: { $0.weight > $1.weight }) {
            for (side, on) in found {
                for n in 1...max(1, plate.pairs) {
                    let key = side + Int((plate.weight * 100).rounded()) * n, stack = on + Array(repeating: plate.weight, count: n)
                    // The fewest to carry, and of those the heaviest first.
                    if let old = found[key], (old.count, stack.lexicographicallyPrecedes(old) ? 0 : 1) <= (stack.count, 0) { continue }
                    found[key] = stack
                }
            }
        }
        return found
    }

    /// Every weight there is for a kind of exercise, lightest first, or nil where anything goes.
    private func weights(_ equipment: String) -> [Double]? {
        switch equipment {
        case "dumbbell": gear?.dumbbells
        // Kilos come as 20, 10, 5 and 2.5 unless they say, so there are 5 between one weight and the next.
        case "barbell": gear?.plates.map { sides($0).keys.sorted().map { bar + Double($0) / 50 } } ?? (unit == "kg" ? (0...120).map { bar + Double($0) * 5 } : nil)
        default: nil
        }
    }

    /// The closest that can be loaded. Of two as close it is the lighter.
    func fit(_ weight: Double, _ equipment: String, step: Double? = nil) -> Double {
        guard weight > 0 else { return weight }
        if let have = weights(equipment), !have.isEmpty { return have.min { abs($0 - weight) < abs($1 - weight) - 0.001 }! }
        let step = step ?? (equipment == "barbell" ? plateStep : 1)
        return max(equipment == "barbell" ? bar : step, (weight / step).rounded() * step)
    }

    /// What a set at a share of the working weight is loaded with.
    func load(_ weight: Double, percent: Double, _ equipment: String) -> Double {
        percent == 100 ? weight : fit(weight * percent / 100, equipment, step: plateStep)
    }

    /// A working weight as it will be loaded, and what a good workout adds to it.
    func working(_ weight: Double, adding increment: Double, _ equipment: String) -> (weight: Double, more: Double) {
        guard let have = weights(equipment), !have.isEmpty else { return (weight, increment) }
        let now = fit(weight, equipment)
        return (now, max(0, (have.first { $0 >= now + increment - 0.001 } ?? have.last!) - now))
    }

    /// The next weight up or down.
    func next(_ weight: Double, up: Bool, _ equipment: String) -> Double {
        if let have = weights(equipment), !have.isEmpty {
            return (up ? have.first { $0 > weight + 0.001 } : have.last { $0 < weight - 0.001 }) ?? weight
        }
        let step = equipment == "barbell" ? plateStep : unit == "lb" ? 2.5 : 1
        return max(equipment == "barbell" ? bar : 0, weight + (up ? step : -step))
    }

    /// The bar, then up to three climbing sets.
    func warmups(to weight: Double) -> [LiftSet] {
        guard weight > bar * 1.2 else { return [] }
        var sets = [LiftSet(weight: bar, reps: 5)]
        for (share, reps) in [(0.55, 5), (0.75, 3), (0.9, 2)] {
            let w = fit(weight * share, "barbell")
            if w >= sets.last!.weight + plateStep * 2, w < weight { sets.append(.init(weight: w, reps: reps)) }
        }
        return sets
    }

    /// The warm-up of one exercise. Later ones start on muscles already warm, so they skip the empty bar.
    func leadUp(_ e: LiftDetail.Entry, to weight: Double, at index: Int) -> [LiftSet] {
        e.equipment == "barbell" && !e.timed ? Array(warmups(to: weight).dropFirst(index == 0 ? 0 : 1)) : []
    }

    /// Plates for one side of the bar, heaviest first.
    func plates(for weight: Double) -> [Double] {
        // Something lifted elsewhere may not be there to load. Then it is shown with ordinary plates.
        if let own = gear?.plates, let stack = sides(own)[Int(((weight - bar) * 50).rounded())] { return stack }
        let sizes: [Double] = unit == "lb" ? [45, 35, 25, 10, 5, 2.5, 1.25] : [20, 10, 5, 2.5, 1.25]
        var side = (weight - bar) / 2
        var out: [Double] = []
        for size in sizes { while side >= size - 0.001 { out.append(size); side -= size } }
        return out
    }
}
