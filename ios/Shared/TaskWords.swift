import Foundation

extension CueTask {
    /// What pressing the button does, in the words of the task.
    var action: LocalizedStringResource {
        switch kind {
        case "wake": "I’m up"
        case "weigh": "Enter weight"
        case "meal": "Eaten"
        case "prep": minutes > 5 ? "Start cooking" : "Done"
        case "shop": "Open list"
        case "lift": "Start workout"
        case "run": "Start run"
        case "stretch": "Start stretching"
        case "sleep": "Good night"
        default: "Done"
        }
    }

    /// What takes back that it was done or skipped.
    var undoing: LocalizedStringResource { status == .skipped ? "Undo skip" : "Not done" }

    /// What kind of thing it is, in a word.
    var label: LocalizedStringResource {
        switch detail {
        case .meal(let d): ["breakfast": "Breakfast", "lunch": "Lunch", "snack": "Snack", "dinner": "Dinner"][d.slot] ?? "Extra"
        case .prep: minutes > 5 && kind != "carry" ? "Cook" : "Kitchen"
        case .shop: "Shop"
        case .lift: "Lift"
        case .run(let d): d.run == "race" ? "Race day" : "Run"
        case .stretch: "Stretch"
        case .weigh: "Weigh in"
        case .simple: kind == "sleep" ? "Evening" : kind == "wake" ? "Morning" : kind == "pack" ? "Trip" : kind == "freeze" ? "Kitchen" : "To do"
        }
    }

    var symbol: String {
        switch detail {
        case .meal(let d): d.slot == "breakfast" ? "cup.and.saucer.fill" : ["snack", "extra"].contains(d.slot) ? "carrot.fill" : "fork.knife"
        case .prep: kind == "carry" ? "takeoutbag.and.cup.and.straw.fill" : minutes > 5 ? "frying.pan.fill" : "refrigerator.fill"
        case .shop: "basket.fill"
        case .lift: "dumbbell.fill"
        case .run(let d): d.run == "race" ? "flag.checkered" : "figure.run"
        case .stretch: "figure.flexibility"
        case .weigh: "scalemass.fill"
        case .simple: kind == "sleep" ? "moon.fill" : kind == "wake" ? "sun.horizon.fill" : kind == "pack" ? "suitcase.fill" : kind == "freeze" ? "snowflake" : "circle.fill"
        }
    }

    /// The one line under the title.
    var summary: String {
        let parts = note.components(separatedBy: " · ")
        switch detail {
        case .meal(let d):
            // The slot goes without saying. What follows it, if anything, is worth keeping.
            let numbers = Format.kcal(d.macros.kcal) + " · " + String(localized: "\(Format.grams(d.macros.protein)) protein")
            // Where to get it has a line to itself.
            return ([numbers] + parts.dropFirst()).joined(separator: d.out == true ? "\n" : " · ")
        // And so has the store.
        case .shop: return parts[0] + "\n" + parts.dropFirst().joined(separator: " · ")
        default: return note
        }
    }

    /// The summary where there is little room: the one number it comes to, "6mi", and what else there is to know,
    /// "about 55min, 12 weeks to go", in fewer and fewer words. What is only about the hour, such as getting up, has no number.
    var gist: (number: String?, rest: [String]) {
        var parts = Format.close(note).components(separatedBy: " · ")
        let time = Format.duration(Double(minutes))
        func fewer(_ parts: [String]) -> [String] { parts.indices.reversed().map { parts[...$0].joined(separator: ", ") }.filter { !$0.isEmpty } }
        switch detail {
        case .meal(let d): return (Format.kcal(d.macros.kcal), [String(localized: "\(Format.grams(d.macros.protein)) protein")])
        case .lift(let d):
            let all = d.exercises.map(\.name)
            return (time, all.isEmpty ? [] : [all.joined(separator: ", "), Format.count(all.count, "1 exercise", "\(all.count) exercises")])
        case .stretch(let d): return (time, [Format.count(d.holds.count, "1 stretch", "\(d.holds.count) stretches")])
        case .prep: return (time, fewer(parts))
        // One that was made easier only says why.
        case .run: return parts.count > 1 ? (parts[0], fewer(Array(parts.dropFirst()))) : (time, fewer(parts))
        case .shop(let d):
            let items = parts.firstIndex { $0.hasPrefix("\(d.items.count) ") }.map { parts.remove(at: $0) }
            return (items, fewer(parts))
        default: return (nil, fewer(parts))
        }
    }

    /// Lines worth seeing without opening it: what goes in the bowl, how the run goes. A workout and a stretch show their own.
    func glance(imperial: Bool) -> [Item] {
        func plain(_ steps: [String]) -> [Item] { steps.map { Item(name: $0, amount: "") } }
        return switch detail {
        case .meal(let d): d.items.count > 1 || d.steps.isEmpty ? d.items : plain(d.steps)
        case .prep(let d): d.items.isEmpty ? plain(d.steps) : d.items
        // All in one go there are no parts to it, only how to go about it.
        case .run(let d): d.steps.count > 1 ? d.lines(imperial: imperial) : plain([d.cue].filter { !$0.isEmpty })
        case .simple(let steps): plain(steps)
        case .lift, .stretch, .shop, .weigh: []
        }
    }

    /// What there is to see by opening it, with some of those lines left out.
    func more(hidden: Int) -> LocalizedStringResource? {
        let isRecipe: Bool
        switch detail {
        case .meal(let d): if d.steps.isEmpty { return nil }; isRecipe = d.out != true
        // With nothing to put in, its steps are on the card.
        case .prep(let d): if d.steps.isEmpty || d.items.isEmpty && hidden == 0 { return nil }; isRecipe = true
        // How it went.
        case .run: if status != .done { return nil }; isRecipe = false
        case .lift, .stretch, .shop, .weigh, .simple: return nil
        }
        if hidden > 0 { return isRecipe ? "\(hidden) more, and the recipe" : "\(hidden) more, and the details" }
        return isRecipe ? "Recipe" : "Details"
    }

    /// Whether there is anything to it that is not on its card.
    var hasPage: Bool {
        switch detail {
        case .shop, .weigh: true
        default: more(hidden: 0) != nil
        }
    }

    /// Something to start and go through on a screen of its own.
    var isSession: Bool {
        switch detail {
        case .lift, .run, .stretch: true
        default: false
        }
    }

    /// Done with one tap, as opposed to something to open and go through.
    var isQuick: Bool {
        switch detail {
        case .shop, .weigh: false
        case .prep: minutes <= 5
        default: !isSession
        }
    }
}
