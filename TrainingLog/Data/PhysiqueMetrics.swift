import Foundation

struct BodyMassIndex {
    enum Category: String, CaseIterable {
        case underweight = "Underweight"
        case healthy = "Healthy range"
        case overweight = "Overweight"
        case obesity = "Obesity range"

        var upperBound: Double? {
            switch self {
            case .underweight: 18.5
            case .healthy: 25
            case .overweight: 30
            case .obesity: nil
            }
        }
    }

    static let heightPreference = "nextSetHeightCentimetres"

    let value: Double

    init?(kilograms: Double, centimetres: Double) {
        guard kilograms.isFinite, kilograms > 0, centimetres.isFinite, centimetres > 0 else { return nil }
        let metres = centimetres / 100
        let value = kilograms / (metres * metres)
        guard value.isFinite, value > 0 else { return nil }
        self.value = value
    }

    /// Rounded down, so it never reads as the zone above.
    var text: String { value.formatted(.number.precision(.fractionLength(1)).rounded(rule: .down)) }

    var category: Category {
        Category.allCases.first { category in
            category.upperBound.map { value < $0 } ?? true
        } ?? .obesity
    }

    struct Neighbour: Equatable {
        let category: Category
        let kilograms: Double
    }

    /// The zones on either side, and how much lighter or heavier each one starts.
    func neighbours(centimetres: Double) -> (lighter: Neighbour?, heavier: Neighbour?) {
        let kilogramsPerPoint = pow(centimetres / 100, 2)
        let zones = Category.allCases
        guard let index = zones.firstIndex(of: category) else { return (nil, nil) }
        let lighter = index == 0 ? nil : zones[index - 1].upperBound.map {
            Neighbour(category: zones[index - 1], kilograms: (value - $0) * kilogramsPerPoint)
        }
        let heavier = category.upperBound.map {
            Neighbour(category: zones[index + 1], kilograms: ($0 - value) * kilogramsPerPoint)
        }
        return (lighter, heavier)
    }
}

struct WeightTrend {
    enum Direction {
        case up, down, steady
    }

    let kilogramsPerWeek: Double

    var direction: Direction {
        if abs(kilogramsPerWeek) < 0.1 { return .steady }
        return kilogramsPerWeek > 0 ? .up : .down
    }

    init?(samples: [(date: Date, kg: Double)], days: Int, now: Date = .now, calendar: Calendar = .current) {
        guard days >= 2,
              let start = calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now))
        else { return nil }

        let recent = samples.filter { $0.date >= start && $0.date <= now && $0.kg.isFinite && $0.kg > 0 }
        let byDay = Dictionary(grouping: recent) { calendar.startOfDay(for: $0.date) }
        guard byDay.count >= 2 else { return nil }

        let points = byDay.compactMap { day, readings -> (x: Double, y: Double)? in
            guard let offset = calendar.dateComponents([.day], from: start, to: day).day else { return nil }
            let average = readings.reduce(0.0) { $0 + $1.kg } / Double(readings.count)
            return (Double(offset), average)
        }
        guard points.count >= 2 else { return nil }

        let count = Double(points.count)
        let meanX = points.reduce(0.0) { $0 + $1.x } / count
        let meanY = points.reduce(0.0) { $0 + $1.y } / count
        let cross = points.reduce(0.0) { $0 + ($1.x - meanX) * ($1.y - meanY) }
        let squares = points.reduce(0.0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        let rate = 7 * cross / squares
        guard rate.isFinite else { return nil }
        kilogramsPerWeek = rate
    }
}

enum RollingWeightAverage {
    /// Readings are in ascending timestamp order, as supplied by the weigh-in query.
    static func series(_ readings: [WeighIn], days: Int, calendar: Calendar = .current) -> [Double] {
        var start = 0
        var end = 0
        var sum = 0.0
        var averages: [Double] = []
        averages.reserveCapacity(readings.count)
        while end < readings.count {
            let date = readings[end].recordedAt
            let day = calendar.startOfDay(for: date)
            let cutoff = calendar.date(byAdding: .day, value: 1 - days, to: day) ?? day
            while start < end && readings[start].recordedAt < cutoff {
                sum -= readings[start].kilograms
                start += 1
            }
            if start == end { sum = 0 }
            let firstAtDate = end
            repeat {
                sum += readings[end].kilograms
                end += 1
            } while end < readings.count && readings[end].recordedAt == date
            let mean = sum / Double(end - start)
            averages.append(contentsOf: repeatElement(mean, count: end - firstAtDate))
        }
        return averages
    }
}

enum WeightChartSelection {
    static func nearest(_ readings: [WeighIn], date: Date, kg: Double?) -> WeighIn? {
        guard let nearest = ChartLookup.nearestDate(readings, to: date, by: \.recordedAt) else { return nil }
        let first = ChartLookup.lowerBound(count: readings.count) { readings[$0].recordedAt >= nearest }
        guard let kg else { return readings[first] }
        let end = ChartLookup.lowerBound(count: readings.count) { readings[$0].recordedAt > nearest }
        return readings[first..<end].min { abs($0.kilograms - kg) < abs($1.kilograms - kg) }
    }
}
