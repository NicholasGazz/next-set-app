import SwiftUI

struct BodyMassIndexTile: View {
    let weight: Double?
    @AppStorage(BodyMassIndex.heightPreference) private var height = 0.0
    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false

    private var bmi: BodyMassIndex? {
        weight.flatMap { BodyMassIndex(kilograms: $0, centimetres: height) }
    }

    var body: some View {
        Panel {
            AdaptiveRow(spacing: 8, alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    if let bmi {
                        Text("BMI \(bmi.text)").font(.headline).numeric().rolls(bmi.value)
                            .animation(Motion.landed(reduceMotion), value: bmi.value)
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
            if let bmi {
                BMIScale(value: bmi.value)
                neighbours(bmi)
            }
        }
        .sheet(isPresented: $editing) { HeightEditor(height: $height) }
    }

    /// How far the next zone is each way, under the end of the scale it's at.
    private func neighbours(_ bmi: BodyMassIndex) -> some View {
        let sides = bmi.neighbours(centimetres: height)
        return AdaptiveRow(spacing: 8) {
            if let zone = sides.lighter { neighbour(zone, "lighter", alignment: .leading) }
            FillingSpace()
            if let zone = sides.heavier { neighbour(zone, "heavier", alignment: textSize.isAccessibilitySize ? .leading : .trailing) }
        }
        .accessibilityIdentifier("physique.bmiZones")
    }

    private func neighbour(_ zone: BodyMassIndex.Neighbour, _ direction: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(zone.category.rawValue).foregroundStyle(zone.category.colour).fontWeight(.semibold)
            Text("\(max(0.1, zone.kilograms).formatted(.number.precision(.fractionLength(1)))) kg \(direction)")
                .foregroundStyle(DashboardStyle.secondary).numeric()
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}

/// The four zones along a bar, with a marker where the BMI is. The words around it say the same.
private struct BMIScale: View {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let range = 12.0...42.0

    private func share(_ value: Double) -> CGFloat {
        CGFloat((min(range.upperBound, max(range.lowerBound, value)) - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        let zones = BodyMassIndex.Category.allCases
        GeometryReader { space in
            let inset: CGFloat = 8
            let width = max(0, space.size.width - 2 * inset)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(zones.enumerated()), id: \.offset) { index, zone in
                        let start = index == 0 ? range.lowerBound : zones[index - 1].upperBound ?? range.lowerBound
                        Rectangle().fill(zone.colour)
                            .frame(width: width * (share(zone.upperBound ?? range.upperBound) - share(start)), height: 10)
                    }
                }
                .clipShape(Capsule())
                .offset(x: inset, y: 5)
                ForEach(zones.compactMap(\.upperBound), id: \.self) { limit in
                    Text(limit.formatted(.number.precision(.fractionLength(0...1))))
                        .font(.caption).numeric().foregroundStyle(DashboardStyle.secondary)
                        // Any larger and they cover each other. The distances below are in full-size text.
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .position(x: inset + width * share(limit), y: 32)
                }
                Circle().fill(Color.primary)
                    .overlay { Circle().strokeBorder(DashboardStyle.surface, lineWidth: 3) }
                    .frame(width: 20, height: 20)
                    .position(x: inset + width * share(value), y: 10)
                    .animation(reduceMotion ? nil : Motion.landed(false), value: value)
            }
        }
        .frame(height: 42)
        .accessibilityHidden(true)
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
