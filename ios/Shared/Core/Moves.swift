import Foundation

/// Which animation shows how a lift or a stretch is done. Names are whatever someone or the plan calls it, in
/// English or Spanish, so all the usual ones are here. One that isn't has none: the wrong one is worse.
enum Moves {
    /// - Parameter equipment: What the plan says it is done with, for a "Bench Press" that is with dumbbells.
    static func id(for name: String, equipment: String = "") -> String? {
        let words = words(name)
        let id = ids[words.union(self.words(equipment))] ?? ids[words]
        return id.flatMap { barbell.contains($0) && !["", "barbell"].contains(equipment) ? nil : $0 }
    }

    /// By the words in it, in any order and without those that change nothing.
    private static func words(_ name: String) -> Set<String> {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .replacing(#/\(.*?\)|['’]/#, with: "").replacing("rdl", with: "romanian deadlift")
        return Set(plain.split { !$0.isLetter && !$0.isNumber }.map { word in
            let one = word.count > 2 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : String(word)
            return same[one] ?? one
        }).subtracting(empty)
    }

    private static let same = [
        "db": "dumbbell", "mancuerna": "dumbbell", "bb": "barbell", "barra": "barbell", "maquina": "machine", "polea": "cable",
        "single": "one", "pushup": "push", "pullup": "pull", "chinup": "chin", "stepup": "step",
    ]
    private static let empty: Set<String> = [
        "a", "al", "con", "de", "del", "el", "en", "from", "la", "las", "lo", "los", "on", "the", "to", "up", "with", "un", "una",
        "weighted", "lastrada", "conventional", "convencional", "flat", "plano", "standard", "strict",
    ]
    /// Those that only look right with a barbell.
    private static let barbell: Set<String> = ["back-squat", "deadlift", "bench-press", "incline-bench-press", "barbell-row", "overhead-press", "romanian-deadlift", "barbell-curl"]

    static let names: [String: [String]] = [
        // Stretches
        "couch": ["Couch stretch", "Estiramiento en el sofá"],
        "hamstring": ["Lying hamstring", "Isquiotibiales en el suelo"],
        "calf": ["Wall calf stretch", "Pantorrilla en la pared"],
        "figure4": ["Figure four", "Figura cuatro"],
        "pigeon": ["Pigeon", "Paloma"],
        "frog": ["Frog", "Rana"],
        "chest": ["Doorway chest", "Pecho en la puerta"],
        "child": ["Child’s pose reach", "Postura del niño lateral"],
        "book": ["Open book", "Libro abierto"],
        "squat": ["Deep squat", "Sentadilla profunda"],
        "twist": ["Lying twist", "Torsión en el suelo"],
        "legs": ["Legs up the wall", "Piernas en la pared"],
        // Barbell
        "back-squat": ["Squat", "Back squat", "Barbell squat", "Barbell back squat", "Sentadilla", "Sentadilla con barra", "Sentadilla trasera"],
        "deadlift": ["Deadlift", "Barbell deadlift", "Peso muerto", "Peso muerto con barra"],
        "bench-press": ["Bench press", "Bench", "Barbell bench press", "Press de banca", "Press de banca con barra", "Press banca", "Banca"],
        "incline-bench-press": ["Incline bench press", "Incline bench", "Incline press", "Incline barbell press", "Incline barbell bench press", "Press inclinado", "Press de banca inclinado", "Press inclinado con barra", "Press de banca inclinado con barra"],
        "barbell-row": ["Barbell row", "Bent-over row", "Bent-over barbell row", "Remo con barra"],
        "overhead-press": ["Overhead press", "OHP", "Military press", "Standing overhead press", "Barbell overhead press", "Barbell shoulder press", "Press militar", "Press militar con barra", "Press de hombros con barra"],
        "romanian-deadlift": ["Romanian deadlift", "RDL", "Barbell Romanian deadlift", "Barbell RDL", "Peso muerto rumano", "Peso muerto rumano con barra"],
        "barbell-curl": ["Barbell curl", "Barbell biceps curl", "Curl con barra", "Curl de bíceps con barra"],
        "hip-thrust": ["Hip thrust", "Barbell hip thrust", "Empuje de cadera", "Empuje de cadera con barra", "Hip thrust con barra"],
        // Dumbbells
        "dumbbell-bench-press": ["Dumbbell bench press", "Dumbbell press de banca", "Dumbbell chest press", "Press de pecho con mancuernas"],
        "incline-dumbbell-press": ["Incline dumbbell press", "Incline dumbbell bench press", "Press inclinado con mancuernas", "Press de banca inclinado con mancuernas"],
        "floor-press": ["Floor press", "Dumbbell floor press", "Press en el suelo", "Press en el suelo con mancuernas"],
        "dumbbell-row": ["Dumbbell row", "One-arm dumbbell row", "One-arm row", "Remo con mancuerna", "Remo a una mano", "Remo a una mano con mancuerna"],
        "dumbbell-romanian-deadlift": ["Dumbbell Romanian deadlift", "Dumbbell RDL", "Peso muerto rumano con mancuernas"],
        "dumbbell-shoulder-press": ["Dumbbell shoulder press", "Dumbbell overhead press", "Standing dumbbell shoulder press", "Press de hombros con mancuernas", "Press militar con mancuernas"],
        "dumbbell-split-squat": ["Split squat", "Dumbbell split squat", "Sentadilla dividida", "Sentadilla dividida con mancuernas"],
        "bulgarian-split-squat": ["Bulgarian split squat", "Dumbbell Bulgarian split squat", "Sentadilla búlgara", "Sentadilla búlgara con mancuernas"],
        "goblet-squat": ["Goblet squat", "Dumbbell goblet squat", "Sentadilla goblet", "Sentadilla copa"],
        "dumbbell-curl": ["Dumbbell curl", "Dumbbell biceps curl", "Standing dumbbell curl", "Curl con mancuernas", "Curl de bíceps con mancuernas"],
        "lateral-raise": ["Lateral raise", "Dumbbell lateral raise", "Side raise", "Elevación lateral", "Elevaciones laterales", "Elevaciones laterales con mancuernas"],
        "rear-delt-fly": ["Rear delt fly", "Dumbbell rear delt fly", "Reverse fly", "Dumbbell reverse fly", "Pájaros", "Pájaros con mancuernas"],
        "farmers-carry": ["Farmer’s carry", "Farmer’s walk", "Dumbbell farmer’s carry", "Paseo del granjero", "Caminata del granjero"],
        // Machines and cables
        "lat-pulldown": ["Lat pulldown", "Lat pull-down", "Cable lat pulldown", "Lat pulldown machine", "Jalón al pecho", "Jalón al pecho en polea"],
        "seated-cable-row": ["Seated cable row", "Cable row", "Seated row", "Seated row machine", "Machine row", "Remo sentado", "Remo en polea", "Remo sentado en polea", "Remo en máquina"],
        "leg-press": ["Leg press", "Leg press machine", "Prensa de piernas", "Prensa"],
        "leg-curl": ["Leg curl", "Seated leg curl", "Leg curl machine", "Hamstring curl", "Curl de piernas", "Curl femoral", "Curl femoral sentado"],
        "leg-extension": ["Leg extension", "Leg extension machine", "Extensión de piernas", "Extensiones de piernas", "Extensión de cuádriceps", "Extensiones de cuádriceps"],
        "chest-press-machine": ["Chest press", "Chest press machine", "Press de pecho en máquina"],
        "shoulder-press-machine": ["Shoulder press machine", "Press de hombros en máquina"],
        "face-pull": ["Face pull", "Cable face pull", "Jalón a la cara", "Face pull en polea"],
        "triceps-pushdown": ["Triceps pushdown", "Cable triceps pushdown", "Triceps pressdown", "Extensión de tríceps en polea", "Jalón de tríceps"],
        // The body alone
        "pull-up": ["Pull-up", "Dominadas"],
        "chin-up": ["Chin-up", "Dominadas supinas"],
        "dip": ["Dips", "Parallel bar dips", "Fondos", "Fondos en paralelas"],
        "push-up": ["Push-up", "Flexiones", "Flexiones de pecho", "Lagartijas"],
        "wall-push-up": ["Wall push-up", "Flexiones en la pared"],
        "pike-push-up": ["Pike push-up", "Flexiones en pica"],
        "plank": ["Plank", "Forearm plank", "Plancha"],
        "side-plank": ["Side plank", "Plancha lateral"],
        "hanging-knee-raise": ["Hanging knee raise", "Elevación de rodillas colgado"],
        "hanging-leg-raise": ["Hanging leg raise", "Elevación de piernas colgado"],
        "glute-bridge": ["Glute bridge", "Puente de glúteo"],
        "single-leg-glute-bridge": ["Single-leg glute bridge", "Puente de glúteo a una pierna"],
        "reverse-lunge": ["Reverse lunge", "Dumbbell reverse lunge", "Zancada hacia atrás", "Zancada inversa"],
        "step-up": ["Step-up", "Dumbbell step-up", "Subida al cajón", "Subidas al banco"],
        "calf-raise": ["Calf raise", "Standing calf raise", "Dumbbell calf raise", "Elevación de talones", "Elevación de pantorrillas"],
        "superman": ["Superman", "Superman hold"],
        "bird-dog": ["Bird dog"],
        "dead-bug": ["Dead bug", "Bicho muerto"],
        "sit-to-stand": ["Sit-to-stand", "Chair sit-to-stand", "Sit-to-stand squat", "Bodyweight squat to chair", "Sentarse y levantarse", "Levantarse de la silla"],
    ]
    private static let ids = Dictionary(names.flatMap { id, names in names.map { (words($0), id) } }) { first, _ in first }
}
