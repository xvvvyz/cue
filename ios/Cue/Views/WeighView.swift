import SwiftUI

/// The weight of the morning, two flicks from the last one.
struct WeighView: View {
    let task: CueTask
    let last: Double
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tenths = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(task.title).display().frame(maxWidth: .infinity, alignment: .leading).sheetMargins()
            // Whole pounds or kilos, then tenths: two flicks from last time.
            HStack(spacing: 0) {
                wheel(store.isImperial ? 60..<600 : 30..<300, Binding(get: { tenths / 10 }, set: { tenths = $0 * 10 + tenths % 10 })) { "\($0)" }
                wheel(0..<10, Binding(get: { tenths % 10 }, set: { tenths = tenths / 10 * 10 + $0 })) { ".\($0)" }
                Text(store.isImperial ? "lb" : "kg").font(.body).frame(width: 44)
            }
            .padding(.horizontal, 40)
            Button("Save") {
                let value = Double(tenths) / 10
                withAnimation(.smooth(duration: 0.5)) { store.perform(Action(op: "done", task: task.id, weightKg: value / Format.perKilo(store.isImperial))) }
                dismiss()
            }
            .buttonStyle(.primary)
            .atFoot()
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { tenths = Int((last * Format.perKilo(store.isImperial) * 10).rounded()) }
        .opens(at: 372)
    }

    private func wheel(_ range: Range<Int>, _ value: Binding<Int>, _ text: @escaping (Int) -> String) -> some View {
        Picker("", selection: value) {
            ForEach(range, id: \.self) { Text(text($0)).numeral(34).monospacedDigit().tag($0) }
        }
        .pickerStyle(.wheel)
    }
}
