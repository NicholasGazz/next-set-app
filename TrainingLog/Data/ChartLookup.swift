import Foundation

enum ChartLookup {
    /// Callers supply the chronological order already used to draw the chart.
    static func lowerBound(count: Int, where matches: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = low + (high - low) / 2
            if matches(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    static func nearestDate<T>(_ rows: [T], to date: Date, by key: KeyPath<T, Date>) -> Date? {
        guard !rows.isEmpty else { return nil }
        let next = lowerBound(count: rows.count) { rows[$0][keyPath: key] >= date }
        if next == 0 { return rows[0][keyPath: key] }
        let previous = rows[next - 1][keyPath: key]
        guard next < rows.count else { return previous }
        let following = rows[next][keyPath: key]
        return date.timeIntervalSince(previous) <= following.timeIntervalSince(date) ? previous : following
    }

    /// Keep both endpoints and the local extremes in each bucket, in time order.
    static func envelope<T>(_ rows: [T], limit: Int = 360, value: (T) -> Double) -> [T] {
        guard rows.count > limit, limit >= 4 else { return rows }
        let buckets = (limit - 2) / 2
        var result = [rows[0]]
        for bucket in 0..<buckets {
            let start = 1 + bucket * (rows.count - 2) / buckets
            let end = 1 + (bucket + 1) * (rows.count - 2) / buckets
            var low = start, high = start
            for i in start..<end {
                if value(rows[i]) < value(rows[low]) { low = i }
                if value(rows[i]) > value(rows[high]) { high = i }
            }
            result.append(rows[min(low, high)])
            if low != high { result.append(rows[max(low, high)]) }
        }
        result.append(rows[rows.count - 1])
        return result
    }
}
