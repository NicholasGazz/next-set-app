import SwiftUI

enum PhysiquePhase: String, CaseIterable, Identifiable {
    case maintenance = "Maintenance"
    case bulk = "Bulk"
    case cut = "Cut"

    var id: Self { self }

    static let preference = "nextSetPhysiquePhase"
    static let targetPreference = "nextSetTargetWeight"
}

struct PhysiqueGoalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @AppStorage(PhysiquePhase.preference) private var phase = PhysiquePhase.maintenance
    @AppStorage(PhysiquePhase.targetPreference) private var target = 0.0
    @State private var selectedPhase = PhysiquePhase.maintenance
    @State private var input = ""

    private var kilograms: Double? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        guard let kilograms = Double(value.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")),
              kilograms.isFinite, kilograms > 0 else { return nil }
        return kilograms
    }

    var body: some View {
        NumberSheet(title: "Weight goal", text: $input, label: "Target weight in kilograms",
                    note: "Clear the number for no target", saveTitle: "Save goal", canSave: kilograms != nil, save: {
            guard let kilograms else { return }
            phase = selectedPhase
            target = kilograms
            dismiss()
        }) {
            MenuRow(title: "Phase", selection: $selectedPhase) {
                ForEach(PhysiquePhase.allCases) { Text($0.rawValue).tag($0) }
            }
        }
        .onAppear {
            selectedPhase = phase
            input = target > 0 ? String(target).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".") : ""
        }
    }
}
