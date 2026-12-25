import Foundation

enum ExerciseMetric: String, Codable, CaseIterable, Identifiable {
    case load = "Weight and reps"
    case bodyweight = "Bodyweight reps"
    case added = "Added weight"
    case assisted = "Assistance"
    case timed = "Timed hold"

    var id: Self { self }
    var usesLoad: Bool { self == .load || self == .added || self == .assisted }
    var loadLabel: String {
        switch self {
        case .added: return "Added kg"
        case .assisted: return "Assistance kg"
        default: return "kg"
        }
    }
}

/// A RepDB exercise: its name, and muscle tags that stay hidden and only feed Muscle-group sets.
struct CatalogueEntry: Decodable, Identifiable {
    let id: String
    let name: String
    let primary, secondary: [String]
    let bodyweight, timed: Bool
    var defaultMetric: ExerciseMetric { timed ? .timed : bodyweight ? .bodyweight : .load }
}

enum ExerciseCatalogue {
    static let aliases = [
        "barbell bench press": "bench-press", "barbell row": "barbell-row",
        "barbell squat": "squat", "cable row": "seated-cable-row", "deadlift": "deadlift",
        "dumbbell bench press": "db-bench-press", "dumbbell curl": "bicep-curl",
        "lat pulldown": "lat-pulldown", "leg curl": "leg-curl", "leg extension": "leg-extension",
        "leg press": "leg-press", "overhead press": "ohp", "romanian deadlift": "romanian-deadlift",
        "triceps pushdown": "tricep-pushdown"
    ]
    static let entries: [CatalogueEntry] = {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "json", subdirectory: "ExerciseCatalogue"),
              let bytes = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([CatalogueEntry].self, from: bytes) else { return [] }
        return rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()
    static let aliasesByID = Dictionary(grouping: aliases.keys, by: { aliases[$0] ?? "" })
    static let searchNames: [String: [String]] = Dictionary(uniqueKeysWithValues: entries.map { entry in
        (entry.id, [entry.name, entry.id.replacingOccurrences(of: "-", with: " ")] + (aliasesByID[entry.id] ?? []))
    })
    static let muscles = Set(entries.flatMap { $0.primary + $0.secondary }).sorted()
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let names: [String: String] = {
        var result = aliases
        for row in entries { result[row.name.lowercased()] = row.id }
        return result
    }()
    static func key(_ name: String, id: String? = nil) -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return id ?? names[normalized] ?? "custom:" + normalized
    }
    static func label(_ slug: String) -> String {
        slug.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized
    }
}
