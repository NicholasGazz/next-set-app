import Charts
import SwiftUI

struct InspectionPoint: Equatable {
    let date: Date
    let value: Double
    let label: String

    static func nearest(in points: [Self], date: Date, value: Double?) -> [Self] {
        guard let nearest = ChartLookup.nearestDate(points, to: date, by: \.date),
              let interval = Calendar.current.dateInterval(of: .day, for: nearest) else { return [] }
        let start = ChartLookup.lowerBound(count: points.count) { points[$0].date >= interval.start }
        let end = ChartLookup.lowerBound(count: points.count) { points[$0].date >= interval.end }
        let day = points[start..<end]
        let best = day.min { a, b in
            if let value, abs(a.value - value) != abs(b.value - value) {
                return abs(a.value - value) < abs(b.value - value)
            }
            return abs(a.date.timeIntervalSince(date)) < abs(b.date.timeIntervalSince(date))
        }
        guard let best else { return [] }
        return day.filter { $0.date == best.date && $0.value == best.value }
    }
}

struct ChartInspection: ViewModifier {
    let points: [InspectionPoint]
    let unit: String
    let height: CGFloat
    @State private var selection: [InspectionPoint] = []
    /// The hint goes once a value has been read on any chart.
    @AppStorage("chartReadOnce") private var used = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content.chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        let select: (CGPoint) -> Void = { point in
                            let x = min(max(point.x, 0), frame.width)
                            guard let date: Date = proxy.value(atX: x) else { return }
                            let value: Double? = proxy.value(atY: point.y)
                            selection = InspectionPoint.nearest(in: points, date: date, value: value)
                        }
                        if let item = selection.first, let x = proxy.position(forX: item.date),
                           let y = proxy.position(forY: item.value) {
                            Circle().strokeBorder(.primary, lineWidth: 2)
                                .frame(width: 13, height: 13)
                                .position(x: frame.minX + x, y: frame.minY + y)
                                .animation(Motion.read(reduceMotion), value: item)
                                .allowsHitTesting(false)
                        }
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .frame(width: frame.width, height: frame.height)
                            .chartTouch(select)
                            .position(x: frame.midX, y: frame.midY)
                            .accessibilityHidden(true)
                    }
                }
            }.frame(height: height)
            ForEach(Array(selection.enumerated()), id: \.offset) { _, item in
                Text("\(Text("\(item.value.formatted(.number.precision(.fractionLength(0...2)))) \(unit)").fontWeight(.semibold)), \(item.date.formatted(.australian(.abbreviated, .omitted)))")
                    .font(.footnote).monospacedDigit()
                    .accessibilityLabel("\(item.label), \(item.value.formatted(.number.precision(.fractionLength(0...2)))) \(unit), \(item.date.formatted(.australian(.abbreviated, .omitted)))")
            }
            if selection.isEmpty && !used && points.count > 1 {
                Text("Touch the chart to read a value").font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
        }
        .onChange(of: points) { selection = [] }
        .onChange(of: selection) { if !selection.isEmpty { used = true } }
        .sensoryFeedback(.selection, trigger: selection) { _, new in !new.isEmpty && Appearance.shared.custom.haptics }
    }
}
