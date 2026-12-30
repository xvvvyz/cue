import Foundation

/// A change to one exercise, hold or kind of part of a run, for one day.
struct Tweak: Codable, Equatable {
    var gone: Bool?
    var sets: [LiftSet]?
    var seconds: Int?
    var meters: Double?
    /// What to set a treadmill to, in km/h and percent.
    var speed: Double?
    var incline: Double?
}

// The same as the server makes of it, to show at once. Something is always left.

extension LiftDetail {
    func tweaked(_ name: String, _ to: Tweak, rack: Rack?) -> LiftDetail {
        var new = self
        let rack = rack ?? .standard(unit), was = planned ?? exercises
        new.planned = was
        if to.gone == true, exercises.contains(where: { $0.name != name }) { new.exercises.removeAll { $0.name == name } }
        for i in new.exercises.indices {
            if let sets = to.sets, new.exercises[i].name == name, let old = was.first(where: { $0.name == name }) { new.exercises[i] = sets == old.each(rack) ? old : old.with(sets) }
            let e = new.exercises[i]
            new.exercises[i].warmups = rack.leadUp(e, to: e.each(rack).first?.weight ?? e.weight, at: i)
        }
        return new
    }

    /// Not when they put it back by hand.
    var isTweaked: Bool { planned.map { $0 != exercises } ?? false }

    var untweaked: LiftDetail {
        var new = self
        new.exercises = planned ?? exercises
        new.planned = nil
        return new
    }
}

extension LiftDetail.Entry {
    /// What was typed, where it can be done and is not what there is already. A weight it has anyway stays, whatever the rack says.
    func change(to sets: [LiftSet], rack: Rack) -> Tweak? {
        let now = each(rack)
        let sets = sets.map { set in
            now.contains { $0.weight == set.weight } ? set : LiftSet(weight: rack.fit(set.weight, equipment, step: equipment == "barbell" ? nil : 0.5), reps: set.reps)
        }
        let isLoaded = weight > 0 || sets.contains { $0.weight > 0 }
        guard (1...50).contains(sets.count), sets != now, sets.allSatisfy({ $0.isPossible && $0.reps > 0 && ($0.weight > 0) == isLoaded }) else { return nil }
        return Tweak(sets: sets)
    }

    /// With other sets. The working weight is that of the heaviest.
    fileprivate func with(_ sets: [LiftSet]) -> Self {
        guard let most = sets.map(\.weight).max(), let top = sets.first(where: { $0.weight == most }) else { return self }
        var new = self
        (new.weight, new.sets, new.reps, new.note) = (top.weight, sets.count, top.reps, "")
        let all = sets.enumerated().map { i, set in
            let old = work.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            return WorkSet(percent: top.weight > 0 ? set.weight / top.weight * 100 : 100, reps: set.reps, plus: old?.reps == set.reps && old?.plus == true ? true : nil, rest: old?.rest, weight: set.weight == top.weight ? nil : set.weight)
        }
        let isAlike = all.allSatisfy { $0 == WorkSet(percent: 100, reps: top.reps) }
        new.work = isAlike ? nil : all
        if !isAlike || top.reps != reps { new.repsMax = nil }
        return new
    }
}

extension StretchDetail.Hold {
    func change(to seconds: Int) -> Tweak? { (1...7200).contains(seconds) && seconds != self.seconds ? Tweak(seconds: seconds) : nil }
}

extension StretchDetail {
    func tweaked(_ name: String, _ to: Tweak) -> StretchDetail {
        var new = self
        new.planned = planned ?? holds
        if to.gone == true, holds.contains(where: { $0.name != name }) { new.holds.removeAll { $0.name == name } }
        if let seconds = to.seconds { for i in new.holds.indices where new.holds[i].name == name { new.holds[i].seconds = seconds } }
        return new
    }

    var isTweaked: Bool { planned.map { $0 != holds } ?? false }

    var untweaked: StretchDetail { StretchDetail(holds: planned ?? holds) }
}

extension RunDetail.Part {
    /// What was typed, where it can be run and is not what there is already. The treadmill is left as it is when there is none.
    func change(seconds: Double?, meters: Double?, speed: Double?, incline: Double?) -> Tweak? {
        var new = Tweak(speed: speed ?? step.belt?.speed, incline: incline ?? step.belt?.incline)
        if let was = step.seconds { new.seconds = Int(seconds ?? was) } else { new.meters = meters ?? step.meters }
        guard (1...7200).contains(new.seconds ?? 1), (50...100_000).contains(new.meters ?? 50), (0.5...25).contains(new.speed ?? 1), (0...15).contains(new.incline ?? 0) else { return nil }
        return step.with(new) == step ? nil : new
    }
}

private extension RunDetail.Step {
    func with(_ to: Tweak) -> Self {
        var new = self
        if seconds != nil { new.seconds = to.seconds.map(Double.init) ?? seconds } else { new.meters = to.meters ?? meters }
        if let belt { new.belt = Belt(of: belt.of, speed: to.speed ?? belt.speed, incline: to.incline ?? belt.incline) }
        return new
    }

    var length: Double { meters ?? (seconds ?? 0) * (belt?.pace ?? 0) }
}

extension RunDetail {
    func tweaked(_ kind: String, _ to: Tweak) -> RunDetail {
        with((planned ?? steps).indices.map { i in steps[i].kind == kind ? (planned ?? steps)[i].with(to) : steps[i] }, planned: planned ?? steps)
    }

    var isTweaked: Bool { planned.map { $0 != steps } ?? false }

    var untweaked: RunDetail { with(planned ?? steps, planned: nil) }

    private func with(_ new: [Step], planned: [Step]?) -> RunDetail {
        var run = self
        run.meters += zip(new, steps).reduce(0) { $0 + $1.0.length - $1.1.length }
        run.steps = new
        run.planned = planned
        return run
    }
}

extension Detail {
    /// With one thing changed for the day, or without a name as it was planned.
    func tweaked(_ name: String?, _ to: Tweak?, rack: Rack?) -> Detail {
        switch self {
        case .lift(let d): if let name, let to { .lift(d.tweaked(name, to, rack: rack)) } else { .lift(d.untweaked) }
        case .stretch(let d): if let name, let to { .stretch(d.tweaked(name, to)) } else { .stretch(d.untweaked) }
        case .run(let d): if let name, let to { .run(d.tweaked(name, to)) } else { .run(d.untweaked) }
        default: self
        }
    }
}
