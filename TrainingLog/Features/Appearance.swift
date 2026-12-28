import SwiftUI
import Observation

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }

    /// "#RRGGBB" for a picked colour, clamped to sRGB.
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    static func rgb(hex text: String?) -> UInt32? {
        guard var text = text?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return value
    }
}

/// Built-in colours, each with a light and a dark version.
protocol NamedColour: CaseIterable {
    var hexes: (UInt32, UInt32) { get }
}

extension NamedColour {
    /// The built-in colour that looks most like a picked one, for versions of the app that can't show the picked one.
    static func nearest(to rgb: UInt32) -> Self? {
        func distance(_ other: UInt32) -> Int {
            [16, 8, 0].reduce(0) { total, shift in
                let gap = Int((rgb >> UInt32(shift)) & 255) - Int((other >> UInt32(shift)) & 255)
                return total + gap * gap
            }
        }
        func closest(_ item: Self) -> Int { min(distance(item.hexes.0), distance(item.hexes.1)) }
        return allCases.min { closest($0) < closest($1) }
    }
}

/// A colour chosen with the colour picker. It is kept when a built-in one is chosen, to go back to.
struct PickedColour: Codable, Hashable {
    /// "#RRGGBB", as it was picked.
    var hex: String
    var on = true

    /// The colour to show, or nil while a built-in one is in use.
    var shown: Color? { on ? preview : nil }

    var preview: Color? { Color.rgb(hex: hex).map { Self.colour($0) } }

    static func colour(_ rgb: UInt32, on theme: AppTheme = Appearance.shared.custom.theme) -> Color {
        DashboardStyle.adaptive(readable(rgb, on: theme))
    }

    /// The picked colour for light and for dark. It is moved towards black or white only as far as small text needs:
    /// 4.5:1 on the theme's background, cards and fields, and on the lit row.
    static func readable(_ rgb: UInt32, on theme: AppTheme) -> (UInt32, UInt32) {
        func fit(_ side: Int) -> UInt32 {
            let backs = (0..<3).map { theme.hexes[$0 * 2 + side] }
            let dark = Contrast.brightness(backs[1]) < 0.2
            func shade(_ step: Int) -> UInt32 { mix(rgb, with: dark ? 0xFFFFFF : 0, share: Double(step) / 100) }
            func fits(_ step: Int) -> Bool {
                let colour = shade(step)
                let lit = mix(backs[1], with: colour, share: DashboardStyle.litOpacity)
                return (backs + [lit]).allSatisfy { Contrast.ratio(colour, $0) >= 4.5 }
            }
            // Further towards black or white is always easier to read, so halve the range each time.
            var low = 0, high = 100
            while low < high {
                let middle = (low + high) / 2
                if fits(middle) { high = middle } else { low = middle + 1 }
            }
            return shade(low)
        }
        return (fit(0), fit(1))
    }

    /// How strongly the lit row takes a picked accent: a little less where a pale one would make the grey text on it too faint.
    static func litOpacity(_ rgb: UInt32, on theme: AppTheme) -> Double {
        let shown = readable(rgb, on: theme)
        func fits(_ share: Double) -> Bool {
            [(shown.0, theme.hexes[2], DashboardStyle.secondaryHexes.0), (shown.1, theme.hexes[3], DashboardStyle.secondaryHexes.1)]
                .allSatisfy { colour, card, grey in Contrast.ratio(grey, mix(card, with: colour, share: share)) >= 4.5 }
        }
        return stride(from: DashboardStyle.litOpacity, to: 0.05, by: -0.01).first(where: fits) ?? 0.05
    }

    static func mix(_ rgb: UInt32, with other: UInt32, share: Double) -> UInt32 {
        [16, 8, 0].reduce(0) { result, shift in
            let from = Double((rgb >> UInt32(shift)) & 255), to = Double((other >> UInt32(shift)) & 255)
            return result << 8 | UInt32((from + (to - from) * share).rounded())
        }
    }
}

/// The contrast between two colours, as the accessibility guidelines measure it.
enum Contrast {
    static func brightness(_ rgb: UInt32) -> Double {
        let linear = [16, 8, 0].map { shift -> Double in
            let part = Double((rgb >> UInt32(shift)) & 255) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let first = brightness(a), second = brightness(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}

enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case original = "Original"
    case chalk = "Chalk", paper = "Paper", sand = "Sand", butter = "Butter", sage = "Sage", sky = "Sky", lilac = "Lilac", blush = "Blush"
    case midnight = "Midnight", iron = "Iron", forest = "Forest", dusk = "Dusk", tide = "Tide", ember = "Ember", plum = "Plum"
    var id: Self { self }

    /// Canvas, surface, field and border, each as light then dark.
    var hexes: [UInt32] {
        switch self {
        case .original: return [0xF2F4F8, 0x111214, 0xFFFFFF, 0x1F2024, 0xE3E8F1, 0x33353C, 0xDCE2EC, 0x35363D]
        case .midnight: return [0x000000, 0x000000, 0x141416, 0x141416, 0x29292D, 0x29292D, 0x2A2A2E, 0x2A2A2E]
        case .chalk: return [0xF2F4F8, 0xF2F4F8, 0xFFFFFF, 0xFFFFFF, 0xE3E8F1, 0xE3E8F1, 0xDCE2EC, 0xDCE2EC]
        case .iron: return [0x17181B, 0x17181B, 0x26282D, 0x26282D, 0x393C43, 0x393C43, 0x3B3D43, 0x3B3D43]
        case .forest: return [0x0F1A14, 0x0F1A14, 0x1B2B22, 0x1B2B22, 0x2A3F33, 0x2A3F33, 0x2E4337, 0x2E4337]
        case .dusk: return [0x15121D, 0x15121D, 0x231E2F, 0x231E2F, 0x362F45, 0x362F45, 0x3A3348, 0x3A3348]
        case .paper: return Self.same(0xF7F7F5, 0xFFFFFF, 0xEAEAE6, 0xE1E1DC)
        case .sand: return Self.same(0xF6F1E7, 0xFFFDF8, 0xEDE5D6, 0xE4DBC9)
        case .butter: return Self.same(0xFBF6E2, 0xFFFEF8, 0xF0E9CE, 0xE8DFBE)
        case .sage: return Self.same(0xEEF4EE, 0xFBFDFB, 0xDFEADF, 0xD5E2D5)
        case .sky: return Self.same(0xEAF3FB, 0xFFFFFF, 0xDCE9F5, 0xD1E1F0)
        case .lilac: return Self.same(0xF3F0FA, 0xFEFDFF, 0xEBE6F7, 0xDFD8EF)
        case .blush: return Self.same(0xFBF0F2, 0xFFFDFD, 0xF4E2E6, 0xECD6DB)
        case .tide: return Self.same(0x0B1620, 0x14232F, 0x223645, 0x263B4B)
        case .ember: return Self.same(0x1A1210, 0x2A1E1A, 0x3E2E28, 0x43322C)
        case .plum: return Self.same(0x1A1018, 0x2A1B27, 0x3E2B3A, 0x432F3F)
        }
    }

    /// Each colour twice, for a theme that is always light or always dark.
    private static func same(_ colours: UInt32...) -> [UInt32] { colours.flatMap { [$0, $0] } }

    private func colour(_ index: Int) -> Color {
        DashboardStyle.adaptive(light: hexes[index * 2], dark: hexes[index * 2 + 1])
    }

    var canvas: Color { colour(0) }
    var surface: Color { colour(1) }
    var field: Color { colour(2) }
    var border: Color { colour(3) }

    /// Original follows the Appearance setting; the others are always light or dark.
    var scheme: ColorScheme? {
        switch self {
        case .original: return nil
        case .chalk, .paper, .sand, .butter, .sage, .sky, .lilac, .blush: return .light
        case .midnight, .iron, .forest, .dusk, .tide, .ember, .plum: return .dark
        }
    }

    var accent: AccentChoice {
        switch self {
        case .original, .midnight, .chalk, .sky: return .original
        case .iron: return .orange
        case .forest: return .mint
        case .dusk, .lilac: return .violet
        case .paper: return .ink
        case .sand: return .bronze
        case .butter: return .amber
        case .sage: return .teal
        case .blush: return .pink
        case .tide: return .ocean
        case .ember: return .coral
        case .plum: return .plum
        }
    }

    var highlight: HighlightChoice {
        switch self {
        case .original, .midnight, .chalk, .paper, .blush: return .mint
        case .iron, .ember, .sand: return .gold
        case .forest, .butter, .sage: return .lime
        case .dusk, .lilac, .plum: return .pink
        case .sky, .tide: return .teal
        }
    }
}

/// The colour for progress: Up next, finished sets, trained days.
enum HighlightChoice: String, Codable, CaseIterable, Identifiable, NamedColour {
    case mint = "Mint", teal = "Teal", ocean = "Ocean", blue = "Blue", indigo = "Indigo", violet = "Violet", plum = "Plum"
    case pink = "Pink", coral = "Coral", orange = "Orange", gold = "Gold", bronze = "Bronze", lime = "Lime"
    case slate = "Slate", white = "White"
    var id: Self { self }

    var colour: Color { DashboardStyle.adaptive(hexes) }

    /// Light, then dark.
    var hexes: (UInt32, UInt32) {
        switch self {
        case .mint: return (0x16764A, 0x88EDA8)
        case .blue: return (0x1655C9, 0x85B9FF)
        case .gold: return (0x8A5A00, 0xFFC56E)
        case .lime: return (0x3A7210, 0xC8F29B)
        case .pink: return (0xA83270, 0xF285B6)
        case .ocean: return (0x005A77, 0x79D8F2)
        case .white: return (0x1A1B1F, 0xFFFFFF)
        case .teal: return AccentChoice.teal.hexes
        case .indigo: return AccentChoice.indigo.hexes
        case .violet: return AccentChoice.violet.hexes
        case .plum: return AccentChoice.plum.hexes
        case .coral: return AccentChoice.coral.hexes
        case .orange: return AccentChoice.orange.hexes
        case .bronze: return AccentChoice.bronze.hexes
        case .slate: return AccentChoice.slate.hexes
        }
    }
}

enum NumberStyle: String, Codable, CaseIterable, Identifiable {
    case standard = "Standard", rounded = "Rounded", mono = "Mono"
    var id: Self { self }
    var design: Font.Design {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .mono: return .monospaced
        }
    }
}

enum Density: String, Codable, CaseIterable, Identifiable {
    case compact = "Compact", regular = "Regular", roomy = "Roomy"
    var id: Self { self }
    var factor: CGFloat {
        switch self {
        case .compact: return 0.75
        case .regular: return 1
        case .roomy: return 1.25
        }
    }
}

enum Corners: String, Codable, CaseIterable, Identifiable {
    case square = "Square", soft = "Soft", round = "Round"
    var id: Self { self }
    var factor: CGFloat {
        switch self {
        case .square: return 0.4
        case .soft: return 1
        case .round: return 1.4
        }
    }
}

enum TargetStyle: String, Codable, CaseIterable, Identifiable {
    case number = "Number", range = "Range", beat = "Beat last"
    var id: Self { self }
}

enum ChartStyle: String, Codable, CaseIterable, Identifiable {
    case line = "Line", area = "Area", bars = "Bars"
    var id: Self { self }
}

enum OneRMFormula: String, Codable, CaseIterable, Identifiable {
    case epley = "Epley", brzycki = "Brzycki", average = "Average"
    var id: Self { self }

    func value(epley: Double?, brzycki: Double?) -> Double? {
        switch self {
        case .epley: return epley
        case .brzycki: return brzycki ?? epley
        case .average:
            if let epley, let brzycki { return (epley + brzycki) / 2 }
            return epley ?? brzycki
        }
    }

    var explanation: String {
        switch self {
        case .epley: return "Epley: load × (1 + reps / 30), for 2–10 reps. Singles use the lifted load."
        case .brzycki: return "Brzycki: load × 36 / (37 − reps), for 2–10 reps. Singles use the lifted load."
        case .average: return "The average of the Epley and Brzycki estimates, for 2–10 reps. Singles use the lifted load."
        }
    }
}

enum HomeCard: String, Codable, CaseIterable, Identifiable {
    case upNext, weeklyGoal, thisWeek, quickStats, bodyWeight, latestRecord, allDays, progress
    var id: Self { self }

    var title: String {
        switch self {
        case .upNext: return "Up next"
        case .weeklyGoal: return "Weekly goal"
        case .quickStats: return "Quick stats"
        case .thisWeek: return "This week"
        case .bodyWeight: return "Body weight"
        case .latestRecord: return "Latest record"
        case .allDays: return "All days"
        case .progress: return "Progress"
        }
    }

    var hint: String {
        switch self {
        case .upNext: return "Start or skip the next day"
        case .weeklyGoal: return "Ring showing sessions this week"
        case .quickStats: return "Sets, volume and streak"
        case .thisWeek: return "Day-by-day strip"
        case .bodyWeight: return "Latest weigh-in and trend"
        case .latestRecord: return "Your newest tested 1RM"
        case .allDays: return "Grid of every program day"
        case .progress: return "Your last week or month beside the one before"
        }
    }

    var defaultOn: Bool { self != .bodyWeight && self != .latestRecord }
}

struct HomeCardSetting: Codable, Equatable, Identifiable {
    var card: HomeCard
    var on: Bool
    var id: HomeCard { card }
}

enum TileDetail: String, Codable, CaseIterable, Identifiable {
    case exercises = "Exercises", sets = "Sets", lastDate = "Last date", topSet = "Last top set", nextBadge = "Next badge"
    var id: Self { self }
}

enum DayColour: String, Codable, CaseIterable, Identifiable, NamedColour {
    case orange, blue, green, violet, pink, ocean, amber, red, grey
    var id: Self { self }
    var name: String { rawValue.capitalized }

    var colour: Color { DashboardStyle.adaptive(hexes) }

    /// Light, then dark.
    var hexes: (UInt32, UInt32) {
        switch self {
        case .orange: return (0x9A4A00, 0xFFA24C)
        case .blue: return (0x1655C9, 0x85B9FF)
        case .green: return (0x16764A, 0x83EBAB)
        case .violet: return (0x6844BB, 0xC3A9FF)
        case .pink: return (0xA83270, 0xF285B6)
        case .ocean: return (0x005A77, 0x79D8F2)
        case .amber: return (0x8A5A00, 0xFFC56E)
        case .red: return (0xB3261E, 0xFF8493)
        case .grey: return (0x5B5F69, 0xA3A6AE)
        }
    }
}

/// Something with one of the day colours, or a picked one.
protocol Coloured {
    /// The colour in use, or the closest one to `picked`, which is what versions before 4.4 show.
    var colour: DayColour { get set }
    /// Added in 4.4.
    var picked: PickedColour? { get set }
}

extension Coloured {
    var shownColour: Color { picked?.shown ?? colour.colour }
    var usesPicked: Bool { picked?.on == true }

    mutating func choose(_ named: DayColour) {
        colour = named
        picked?.on = false
    }

    mutating func pick(_ hex: String) {
        picked = PickedColour(hex: hex)
        colour = Color.rgb(hex: hex).flatMap { DayColour.nearest(to: $0) } ?? colour
    }
}

struct DayStyle: Codable, Equatable, Coloured {
    var colour: DayColour
    var icon: String
    var picked: PickedColour?

    static let icons = ["arrow.up", "arrow.down", "figure.strengthtraining.traditional", "dumbbell.fill",
                        "figure.run", "flame.fill", "bolt.fill", "heart.fill", "star.fill", "mountain.2.fill"]

    /// What VoiceOver calls an icon.
    static func spokenName(_ icon: String) -> String {
        switch icon {
        case "arrow.up": "Up arrow"
        case "arrow.down": "Down arrow"
        case "figure.strengthtraining.traditional": "Person lifting"
        case "dumbbell.fill": "Dumbbell"
        case "figure.run": "Runner"
        case "flame.fill": "Flame"
        case "bolt.fill": "Lightning bolt"
        case "heart.fill": "Heart"
        case "star.fill": "Star"
        case "mountain.2.fill": "Mountains"
        default: icon.replacingOccurrences(of: ".", with: " ")
        }
    }

    /// A starting colour and icon from the day's name.
    static func automatic(for title: String) -> DayStyle {
        let name = title.lowercased()
        if name.contains("push") { return DayStyle(colour: .orange, icon: "arrow.up") }
        if name.contains("pull") { return DayStyle(colour: .blue, icon: "arrow.down") }
        if name.contains("leg") || name.contains("lower") {
            return DayStyle(colour: .green, icon: "figure.strengthtraining.traditional")
        }
        if name.contains("upper") { return DayStyle(colour: .violet, icon: "dumbbell.fill") }
        return DayStyle(colour: .grey, icon: "dumbbell.fill")
    }
}

/// A lift shown on the 1RM tab.
struct TrackedLift: Codable, Hashable, Identifiable, Coloured {
    var key: String
    var name: String
    var colour: DayColour
    var picked: PickedColour?
    var id: String { key }

    static let defaults = [
        TrackedLift(key: "squat", name: "Squat", colour: .violet),
        TrackedLift(key: "bench-press", name: "Bench", colour: .blue),
        TrackedLift(key: "deadlift", name: "Deadlift", colour: .green)
    ]
}

/// Every customisation added with the 2.0 settings screens, stored as one JSON value.
/// Missing or unreadable fields fall back to their defaults, so older and newer copies load.
struct CustomSettings: Codable, Equatable {
    var theme = AppTheme.original
    var highlight = HighlightChoice.mint
    var customAccent: String?
    /// Added in 4.4. `highlight` and the target colour hold the closest built-in ones, for earlier versions.
    var pickedHighlight: PickedColour?
    var pickedTarget: PickedColour?
    var numberStyle = NumberStyle.standard
    var density = Density.regular
    var corners = Corners.soft
    var homeCards = HomeCard.allCases.map { HomeCardSetting(card: $0, on: $0.defaultOn) }
    var dayColours = true
    var tileDetails: [TileDetail] = [.exercises, .sets, .lastDate, .nextBadge]
    var dayStyles: [String: DayStyle] = [:]
    var weekStartsSunday = false
    /// Added in 4.2: a program day for each weekday, instead of the days in order.
    var week = WeekSchedule()
    var weeklyGoal = 4
    var showLast = true
    var showBest = true
    var showTarget = true
    var showRIR = false
    var weightStep = 2.5
    var nextSkipsWeight = false
    var haptics = true
    /// Type the sets, then save them together, as before 3.2.
    var oldTracker = false
    var targetStyle = TargetStyle.number
    var suggestWeight = true
    var pinned: [String] = []
    var defaultMonths = 3
    var chartStyle = ChartStyle.area
    var showPoints = true
    var formula = OneRMFormula.epley
    var lifts = TrackedLift.defaults
    /// Added in 4.4: a set heavier than the exercise's 1RM raises it. See `RaisedMax`.
    var raisesMaxes = false
    var measurementSites = ["Waist", "Chest", "Hips", "Upper arm", "Thigh", "Calf", "Body fat"]
    var rollingDays = 7
    var showBMI = true

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let base = CustomSettings()
        theme = value(.theme, base.theme)
        highlight = value(.highlight, base.highlight)
        customAccent = value(.customAccent, base.customAccent)
        pickedHighlight = value(.pickedHighlight, base.pickedHighlight)
        pickedTarget = value(.pickedTarget, base.pickedTarget)
        numberStyle = value(.numberStyle, base.numberStyle)
        density = value(.density, base.density)
        corners = value(.corners, base.corners)
        homeCards = value(.homeCards, base.homeCards)
        dayColours = value(.dayColours, base.dayColours)
        tileDetails = value(.tileDetails, base.tileDetails)
        dayStyles = value(.dayStyles, base.dayStyles)
        weekStartsSunday = value(.weekStartsSunday, base.weekStartsSunday)
        week = value(.week, base.week)
        weeklyGoal = min(max(value(.weeklyGoal, base.weeklyGoal), 1), 14)
        showLast = value(.showLast, base.showLast)
        showBest = value(.showBest, base.showBest)
        showTarget = value(.showTarget, base.showTarget)
        showRIR = value(.showRIR, base.showRIR)
        weightStep = value(.weightStep, base.weightStep)
        nextSkipsWeight = value(.nextSkipsWeight, base.nextSkipsWeight)
        haptics = value(.haptics, base.haptics)
        oldTracker = value(.oldTracker, base.oldTracker)
        targetStyle = value(.targetStyle, base.targetStyle)
        suggestWeight = value(.suggestWeight, base.suggestWeight)
        pinned = value(.pinned, base.pinned)
        defaultMonths = value(.defaultMonths, base.defaultMonths)
        chartStyle = value(.chartStyle, base.chartStyle)
        showPoints = value(.showPoints, base.showPoints)
        formula = value(.formula, base.formula)
        lifts = value(.lifts, base.lifts)
        raisesMaxes = value(.raisesMaxes, base.raisesMaxes)
        measurementSites = value(.measurementSites, base.measurementSites)
        rollingDays = value(.rollingDays, base.rollingDays)
        showBMI = value(.showBMI, base.showBMI)
        // Cards added in later versions appear at the end, switched to their default.
        for card in HomeCard.allCases where !homeCards.contains(where: { $0.card == card }) {
            homeCards.append(HomeCardSetting(card: card, on: card.defaultOn))
        }
        if !(weightStep.isFinite && weightStep > 0) { weightStep = base.weightStep }
    }

    /// The colour for done things, by the picker or by name.
    var highlightColour: Color { pickedHighlight?.shown ?? highlight.colour }

    mutating func choose(_ named: HighlightChoice) {
        highlight = named
        pickedHighlight?.on = false
    }

    mutating func pickHighlight(_ hex: String) {
        pickedHighlight = PickedColour(hex: hex)
        highlight = Color.rgb(hex: hex).flatMap { HighlightChoice.nearest(to: $0) } ?? highlight
    }

    func style(for plan: TrainingPlan) -> DayStyle {
        dayStyles[plan.id.uuidString] ?? DayStyle.automatic(for: plan.title)
    }

    var enabledCards: [HomeCard] { homeCards.filter(\.on).map(\.card) }
}

/// The app's customisation, shared by every screen. Screens that read it redraw when it
/// changes. It is kept in UserDefaults, the reinstall copy and backups.
@Observable final class Appearance {
    static let shared = Appearance()
    static let key = "nextSetCustomisation"

    var custom: CustomSettings {
        didSet { if custom != oldValue { store() } }
    }

    private init() {
        custom = Self.load(.standard)
    }

    static func load(_ defaults: UserDefaults) -> CustomSettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(CustomSettings.self, from: $0) } ?? CustomSettings()
    }

    /// Reads the settings again, for example after a backup restore.
    func reload(_ defaults: UserDefaults = .standard) {
        custom = Self.load(defaults)
    }

    private func store() {
        guard let data = try? JSONEncoder().encode(custom) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
        try? SavedCustomisation.save()
    }
}

private struct NumericStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.fontDesign(Appearance.shared.custom.numberStyle.design).monospacedDigit()
    }
}

extension View {
    /// Numbers in the chosen number style.
    func numeric() -> some View { modifier(NumericStyle()) }
}
