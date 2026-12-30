import SwiftUI
import Charts

/// The app's colours and shapes, shared by every screen. Theme colours, the highlight,
/// corners and spacing come from `Appearance`, so screens redraw when they change.
enum DashboardStyle {
    private static var custom: CustomSettings { Appearance.shared.custom }

    static var canvas: Color { custom.theme.canvas }
    static var surface: Color { custom.theme.surface }
    static var field: Color { custom.theme.field }
    static var border: Color { custom.theme.border }
    /// Last time, dates and units. Darker in light mode than the system's grey, which is too faint to read small.
    static let secondaryHexes: (UInt32, UInt32) = (0x555B68, 0xA9AEB9)
    static let secondary = adaptive(secondaryHexes)
    static let accent = adaptive(light: 0x1655C9, dark: 0x85B9FF)
    static let action = adaptive(light: 0x1F54D9, dark: 0x3568E8)
    static let recordHexes: (UInt32, UInt32) = (0x16764A, 0x83EBAB)
    static let record = adaptive(recordHexes)
    static let cautionHexes: (UInt32, UInt32) = (0x8A5A00, 0xFFC56E)
    static let caution = adaptive(cautionHexes)
    static let destructiveHexes: (UInt32, UInt32) = (0xB3261E, 0xFF8493)
    static let destructive = adaptive(destructiveHexes)

    /// Progress colour: Up next, finished sets, trained days.
    static var highlightColour: Color { custom.highlightColour }
    /// Text and icons drawn on the highlight colour.
    static let highlightInkHexes: (UInt32, UInt32) = (0xFFFFFF, 0x101114)
    static var highlightInk: Color { custom.highlightInk }

    /// Behind the next set and a chosen row: a little of the accent, or the design's own blue on its own cards.
    static func lit(_ accent: AccentChoice) -> Color {
        let theme = custom.theme
        if accent == .custom, let rgb = Color.rgb(hex: custom.customAccent) {
            return accent.accent.opacity(PickedColour.litOpacity(rgb, on: theme))
        }
        return accent == .original && (theme == .original || theme == .chalk)
            ? adaptive(litHexes) : accent.accent.opacity(litOpacity)
    }
    static let litOpacity = 0.13
    static let litHexes: (UInt32, UInt32) = (0xE6EDFC, 0x24304A)

    /// Under a line on a graph, fading towards the bottom.
    static func glow(_ colour: Color) -> LinearGradient {
        LinearGradient(colors: [colour.opacity(0.25), colour.opacity(0.03)], startPoint: .top, endPoint: .bottom)
    }

    /// A corner radius scaled by the Corners setting.
    static func radius(_ base: CGFloat) -> CGFloat { (base * custom.corners.factor).rounded() }
    /// Padding or spacing scaled by the Density setting.
    static func space(_ base: CGFloat) -> CGFloat { (base * custom.density.factor).rounded() }

    static func adaptive(_ hexes: (UInt32, UInt32)) -> Color { adaptive(light: hexes.0, dark: hexes.1) }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

struct Panel<Content: View>: View {
    var inset: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardStyle.space(12)) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DashboardStyle.space(inset))
            .background(DashboardStyle.surface, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(18)))
    }
}

struct DashboardHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
    }
}

/// A heading with its control beside it, or below it when the text is too large for both.
struct HeadingRow<Trailing: View>: View {
    let title: String
    var alignment: VerticalAlignment = .center
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: 4) {
                DashboardHeading(title: title)
                Spacer(minLength: 8)
                trailing
            }
            VStack(alignment: .leading, spacing: 0) {
                DashboardHeading(title: title)
                HStack(spacing: 4) { trailing }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension View {
    /// Labels inside a chart stop growing here, or they cover each other and the lines.
    /// The same figures are in full-size text beside every chart.
    func chartTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility2) }
}

/// The app's button. A screen has one filled button; the rest are tinted.
struct DashboardAction: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let radius = DashboardStyle.radius(14)
        return configuration.label
            .font(.callout.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 12)
            .foregroundStyle(primary ? accent.ink : accent.accent)
            .background(primary ? accent.fill : DashboardStyle.field, in: RoundedRectangle(cornerRadius: radius))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: radius))
    }
}

struct DashboardRow: View {
    let title: String
    @Environment(\.appAccent) private var accent
    let icon: String
    var subtitle: String? = nil
    var value: String? = nil
    var showsChevron = true
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 32

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(accent.accent)
                .frame(width: tile, height: tile)
                .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(9)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(DashboardStyle.secondary) }
            }
            Spacer(minLength: 4)
            if let value { Text(value).font(.body).foregroundStyle(DashboardStyle.secondary).numeric() }
            if showsChevron { Chevron() }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Says a row opens something.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            .foregroundStyle(DashboardStyle.secondary).accessibilityHidden(true)
    }
}

struct TrendPoint {
    let date: Date
    let value: Double
}

struct TrendPlot: View {
    let points: [TrendPoint]
    let color: Color
    let unit: String
    let label: String
    var height: CGFloat = 168

    var body: some View {
        let style = Appearance.shared.custom.chartStyle
        let dots = Appearance.shared.custom.showPoints || points.count == 1
        let values = points.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? low
        let spread = max((high - low) * 0.14, abs(high) * 0.025, 0.1)
        let baseline = style == .bars ? 0 : max(0, low - spread)
        Chart(Array(ChartLookup.envelope(points, value: { $0.value }).enumerated()), id: \.offset) { _, point in
            if style == .bars {
                BarMark(x: .value("Date", point.date, unit: .day), yStart: .value(unit, baseline), yEnd: .value(unit, point.value))
                    .foregroundStyle(color.opacity(0.85))
            } else if points.count > 1 {
                if style == .area {
                    AreaMark(x: .value("Date", point.date), yStart: .value(unit, baseline), yEnd: .value(unit, point.value))
                        .foregroundStyle(DashboardStyle.glow(color))
                }
                LineMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            if dots && style != .bars {
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .symbolSize(24).foregroundStyle(color)
            }
            // The latest value, which is the number above the chart.
            if style != .bars, point.date == points.last?.date {
                PointMark(x: .value("Date", point.date), y: .value(unit, point.value))
                    .symbolSize(70).foregroundStyle(color)
            }
        }
        .chartYScale(domain: baseline...(high + spread))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(dash: [4, 4])).foregroundStyle(DashboardStyle.border)
                AxisValueLabel().foregroundStyle(DashboardStyle.secondary)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel(anchor: .topTrailing) {
                        Text(date, format: .dateTime.day().month(.abbreviated)).foregroundStyle(DashboardStyle.secondary).fixedSize()
                    }
                }
            }
        }
        .chartTextSize()
        .modifier(ChartInspection(points: points.map { InspectionPoint(date: $0.date, value: $0.value, label: label) },
                                  unit: unit, height: height))
    }
}
