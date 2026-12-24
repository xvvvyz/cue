import SwiftUI

/// The research behind what Cue asks of someone.
struct SourcesView: View {
    private static let all: [(LocalizedStringResource, LocalizedStringResource, Int)] = [
        ("Calories", "Mifflin and others, 1990", 2_305_711),
        ("Protein", "Morton and others, 2018", 28_698_222),
        ("Training", "World Health Organization, 2020", 33_239_350),
        ("Sleep", "American Academy of Sleep Medicine, 2015", 26_039_963),
        ("Last coffee", "Gardiner and others, 2023", 36_870_101),
        ("Food over a cycle", "Tucker and others, 2025", 39_008_822),
        ("Lifting over a cycle", "D’Souza and others, 2026", 42_160_459),
        ("Heart rate over a cycle", "Jasinski and others, 2024", 39_715_818),
    ]

    var body: some View {
        CardList {
            Section {
                ForEach(Self.all, id: \.2) { name, source, id in
                    Link(destination: URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(id)/")!) {
                        HStack { Named(name, source); Spacer(); Chevron() }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Footnote("Cue isn’t medical advice. Ask your doctor before big changes to how you eat or train.")
            }
        }
        .navigationTitle("Sources")
    }
}
