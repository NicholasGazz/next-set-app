import SwiftUI

struct BodyMassIndexTile: View {
    let weight: Double?
    @AppStorage(BodyMassIndex.heightPreference) private var height = 0.0
    @Environment(\.appAccent) private var accent
    @State private var editing = false

    private var bmi: BodyMassIndex? {
        weight.flatMap { BodyMassIndex(kilograms: $0, centimetres: height) }
    }

    var body: some View {
        Panel {
            AdaptiveRow(spacing: 8, alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    if let bmi {
                        Text("BMI \(bmi.value.formatted(.number.precision(.fractionLength(1))))").font(.headline).numeric()
                        Text("\(Text(bmi.category.rawValue).foregroundStyle(bmi.category.colour).fontWeight(.semibold)). BMI can’t tell muscle from fat.")
                            .font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    } else {
                        Text("BMI").font(.headline)
                        Text(height > 0 ? "Log a weigh-in to see your BMI." : "Add your height to see your BMI.")
                            .font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                FillingSpace()
                Button { editing = true } label: {
                    Text("Height").font(.subheadline).foregroundStyle(accent.accent)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityValue(height > 0 ? "\(height.formatted()) centimetres" : "Not set")
            }
        }
        .sheet(isPresented: $editing) { HeightEditor(height: $height) }
    }
}

private extension BodyMassIndex.Category {
    var colour: Color {
        switch self {
        case .underweight: DashboardStyle.accent
        case .healthy: DashboardStyle.record
        case .overweight: DashboardStyle.adaptive(light: 0x8A5107, dark: 0xF6B550)
        case .obesity: DashboardStyle.adaptive(light: 0xAE2940, dark: 0xFF8493)
        }
    }
}

private struct HeightEditor: View {
    @Binding var height: Double
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var input = ""

    private var centimetres: Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        guard let value = Double(text.replacingOccurrences(of: separator, with: ".")),
              value.isFinite, value > 0 else { return nil }
        return value
    }

    var body: some View {
        NumberSheet(title: "Height", text: $input, label: "Height in centimetres", unit: "cm", note: "Used for your BMI only",
                    saveTitle: "Save height", canSave: centimetres != nil, save: {
            guard let centimetres else { return }
            height = centimetres
            dismiss()
        }) { EmptyView() }
        .onAppear { if height > 0 { input = height.formatted(.number.grouping(.never)) } }
    }
}
