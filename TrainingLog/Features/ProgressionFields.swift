import SwiftUI

struct ProgressionFields: View {
    @Binding var rule: ProgressionRule?
    let metric: ExerciseMetric

    private func field<T>(_ key: WritableKeyPath<ProgressionRule, T>) -> Binding<T> {
        Binding(get: { (rule ?? ProgressionRule())[keyPath: key] }, set: { value in
            var copy = rule ?? ProgressionRule()
            copy[keyPath: key] = value
            rule = copy
        })
    }

    var body: some View {
        if metric == .load || metric == .added {
            Picker("Progression", selection: field(\.method)) {
                ForEach(ProgressionMethod.allCases.filter { metric == .load || $0 != .percentage }) { method in
                    Text(method.rawValue).tag(method)
                }
            }
            if let rule, rule.method != .manual {
                LabeledContent("Increment (kg)") {
                    TextField("kg", value: field(\.increment), format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                if rule.method == .percentage {
                    Stepper("1RM percentage: \(rule.percent)%", value: field(\.percent), in: 1...100)
                    LabeledContent("Tested 1RM (kg)") {
                        TextField("Use estimate", value: field(\.measuredMax), format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                if rule.method == .reserve {
                    Stepper("Target RIR: \(rule.reserve)", value: field(\.reserve), in: 0...10)
                }
            }
        }
    }
}
