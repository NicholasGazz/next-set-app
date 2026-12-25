import Foundation

enum TrainingCSV {
    static func workouts(_ sessions: [WorkoutSession]) throws -> Data {
        var rows = [["session_id", "started", "finished", "session_notes", "exercise_id", "exercise", "exercise_notes",
                     "exercise_order", "set_order", "set_type", "tracking", "external_kg", "reps", "seconds", "rir", "rpe", "completed"]]
        let date = ISO8601DateFormatter()
        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            let prefix = [session.id.uuidString, date.string(from: session.startedAt),
                          session.finishedAt.map(date.string(from:)) ?? "", session.notes]
            let exercises = try session.exercises()
            if exercises.isEmpty { rows.append(prefix + Array(repeating: "", count: 13)) }
            for (i, exercise) in exercises.enumerated() {
                let movement = prefix + [exercise.key, exercise.name, exercise.notes, String(i + 1)]
                if exercise.sets.isEmpty { rows.append(movement + Array(repeating: "", count: 9)) }
                for (j, set) in exercise.sets.enumerated() {
                    let fields = [String(j + 1), set.kind.rawValue, set.mode.rawValue,
                                  set.mode.usesLoad ? set.weight.replacingOccurrences(of: ",", with: ".") : "",
                                  set.mode == .timed ? "" : set.reps, set.mode == .timed ? set.reps : "",
                                  set.rir.map(String.init) ?? "", set.rpe.map { String($0) } ?? "",
                                  set.completedAt.map(date.string(from:)) ?? ""]
                    rows.append(movement + fields)
                }
            }
        }
        return encode(rows)
    }

    static func physique(_ weights: [WeighIn], _ measures: [BodyMeasurement]) -> Data {
        let dates = ISO8601DateFormatter()
        var records = weights.map { ($0.recordedAt, [$0.id.uuidString, dates.string(from: $0.recordedAt), "Body weight", String($0.kilograms), "kg"]) }
        records += measures.map { ($0.date, [$0.id.uuidString, dates.string(from: $0.date), $0.site, String($0.value), $0.site == "Body fat" ? "%" : "cm"]) }
        return encode([["id", "recorded", "measurement", "value", "unit"]] + records.sorted { $0.0 < $1.0 }.map { $0.1 })
    }

    static func encode(_ rows: [[String]]) -> Data {
        let text = rows.map { row in
            row.map { field in
                let initial = field.trimmingCharacters(in: .whitespacesAndNewlines).first
                let formula = initial.map { "=+-@".contains($0) } ?? false
                let safe = (formula ? "'" : "") + field
                return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
        return Data(text.utf8)
    }
}
