import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case original = "Original", mint = "Mint", ocean = "Ocean", violet = "Violet", amber = "Amber"
    case pink = "Pink", orange = "Orange", red = "Red", custom = "Custom"
    var id: Self { self }

    /// The swatches offered in Look and feel; Custom has its own colour picker.
    static var swatches: [AccentChoice] { allCases.filter { $0 != .custom } }

    var label: String { self == .original ? "Blue" : rawValue }

    var accent: Color {
        if self == .custom, let rgb = Color.rgb(hex: Appearance.shared.custom.customAccent) { return Color(rgb: rgb) }
        return DashboardStyle.adaptive(hexes)
    }

    /// Light, then dark. Custom reads the chosen colour above, and this is what stands in if there is none.
    var hexes: (UInt32, UInt32) {
        switch self {
        case .original, .custom: return (0x1655C9, 0x85B9FF)
        case .mint: return (0x146840, 0x83EBAB)
        case .ocean: return (0x005A77, 0x79D8F2)
        case .violet: return (0x6240A7, 0xC3A9FF)
        case .amber: return (0x895015, 0xFFC47D)
        case .pink: return (0xA83270, 0xF285B6)
        case .orange: return (0x9A4A00, 0xFFA24C)
        case .red: return (0xB3261E, 0xFF8493)
        }
    }

    /// Button fill behind white text.
    var fill: Color {
        if self == .custom, let rgb = Color.rgb(hex: Appearance.shared.custom.customAccent) {
            return Color(rgb: Self.readable(rgb))
        }
        return DashboardStyle.adaptive(fillHexes)
    }

    /// A picked colour, darkened until white text on it reaches 4.5:1.
    static func readable(_ rgb: UInt32) -> UInt32 {
        let parts = [16, 8, 0].map { Double((rgb >> $0) & 255) / 255 }
        var share = 0.6
        while share > 0.05 {
            let shade = parts.map { ($0 * share * 255).rounded() / 255 }
            let linear = shade.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            let brightness = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            if 1.05 / (brightness + 0.05) >= 4.5 {
                return shade.reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
            }
            share -= 0.05
        }
        return 0x111318
    }

    var fillHexes: (UInt32, UInt32) {
        switch self {
        case .original, .custom: return (0x1F54D9, 0x3568E8)
        case .mint: return (0x14663D, 0x14663D)
        case .ocean: return (0x005773, 0x005773)
        case .violet: return (0x5C3B99, 0x5C3B99)
        case .amber: return (0x7D4A17, 0x7D4A17)
        case .pink: return (0x992B66, 0x992B66)
        case .orange: return (0x994A00, 0x994A00)
        case .red: return (0xA8211F, 0xA8211F)
        }
    }
}

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue = AccentChoice.original
}

extension EnvironmentValues {
    var appAccent: AccentChoice {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}

enum TargetTextColour: String, Codable, CaseIterable, Identifiable {
    case green = "Green", blue = "Blue", ocean = "Ocean", violet = "Violet", amber = "Amber", primary = "Primary text"
    case red = "Red"
    static let preference = "nextSetTargetTextColour"
    var id: Self { self }

    var colour: Color {
        switch self {
        case .green: DashboardStyle.record
        case .blue: AccentChoice.original.accent
        case .ocean: AccentChoice.ocean.accent
        case .violet: AccentChoice.violet.accent
        case .amber: AccentChoice.amber.accent
        case .primary: Color.primary
        case .red: AccentChoice.red.accent
        }
    }
}

enum DayTileSize: String, Codable, CaseIterable, Identifiable {
    case small = "Small", standard = "Standard", large = "Large"
    static let preference = "nextSetDayTileSize"
    var id: Self { self }
    var inset: CGFloat {
        switch self {
        case .small: 4
        case .standard: 12
        case .large: 24
        }
    }
}

enum AppIconChoice: String, CaseIterable, Identifiable {
    case ring = "Blue ring", original = "Original"
    var id: Self { self }
    /// The alternate icon's name in the asset catalogue; nil is the main icon.
    var alternateName: String? { self == .ring ? nil : "AppIconOriginal" }

    @MainActor static var current: AppIconChoice {
        UIApplication.shared.alternateIconName == nil ? .ring : .original
    }

    /// Notes the icon in use, so a backup can include it.
    @MainActor static func record() {
        UserDefaults.standard.set(current.rawValue, forKey: SettingKey.appIcon)
    }

    /// Changes the Home Screen icon. iOS shows its own message when it changes.
    @MainActor static func use(_ choice: AppIconChoice) async throws {
        guard choice != current, UIApplication.shared.supportsAlternateIcons else { return }
        try await UIApplication.shared.setAlternateIconName(choice.alternateName)
        record()
    }
}

/// Look and feel: theme, colours, number style, density, corners and app icon.
struct AppearanceSettingsView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Bindable private var store = Appearance.shared
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system
    @AppStorage(SettingKey.accent) private var accent: AccentChoice = .original
    @AppStorage(TargetTextColour.preference) private var targetColour: TargetTextColour = .green
    @State private var icon: AppIconChoice = AppIconChoice.current
    @State private var iconFailed = false

    private var customAccent: Binding<Color> {
        Binding {
            Color.rgb(hex: store.custom.customAccent).map { Color(rgb: $0) } ?? DashboardStyle.accent
        } set: { colour in
            store.custom.customAccent = colour.hexString
            accent = .custom
        }
    }

    var body: some View {
        ThemedList {
            Section(heading: "Preview") { preview.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            Section(heading: "Theme") {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(AppTheme.allCases) { theme in themeButton(theme) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
                .scrollIndicators(.hidden)
                .listRowInsets(EdgeInsets())
                if store.custom.theme == .original {
                    Picker("Light or dark", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                NavigationLink {
                    ColourList(title: "Accent", hint: "The next set, buttons and charts. A very dark or very light custom colour can be hard to read on some themes.", items: AccentChoice.swatches,
                               colour: { $0.accent }, name: { $0.label }, selection: $accent) {
                        ColorPicker("Custom colour", selection: customAccent, supportsOpacity: false)
                    }
                } label: { colourRow("Accent", accent.label, accent.accent) }
                NavigationLink {
                    ColourList(title: "Done", hint: "Saved sets and days you trained.", items: HighlightChoice.allCases,
                               colour: { $0.colour }, name: { $0.rawValue }, selection: $store.custom.highlight) { EmptyView() }
                } label: { colourRow("Done", store.custom.highlight.rawValue, store.custom.highlight.colour) }
                NavigationLink {
                    ColourList(title: "Target numbers", hint: "The reps to aim for while you log.", items: TargetTextColour.allCases,
                               colour: { $0.colour }, name: { $0.rawValue }, selection: $targetColour) { EmptyView() }
                } label: { colourRow("Target numbers", targetColour.rawValue, targetColour.colour) }
            }
            Section {
                Picker("Numbers", selection: $store.custom.numberStyle) {
                    ForEach(NumberStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Density", selection: $store.custom.density) {
                    ForEach(Density.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Corners", selection: $store.custom.corners) {
                    ForEach(Corners.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section(heading: "App icon") {
                HStack(spacing: 16) {
                    ForEach(AppIconChoice.allCases) { choice in iconButton(choice) }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Look and feel")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t change the icon", isPresented: $iconFailed) { Button("OK") {} }
    }

    /// A saved set and the next one, as the logging screen shows them.
    private var preview: some View {
        let stacked = textSize >= .xxLarge
        return Panel {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    SetNumber(text: "2", lit: false, plain: true)
                    Text("120 kg × 8").font(.body.weight(.semibold)).numeric()
                    Spacer(minLength: 8)
                    SavedTick()
                }
                VStack(alignment: .leading, spacing: 4) {
                    if stacked {
                        Text("Set 3, target 8 reps").font(.headline).numeric().frame(minHeight: 44)
                        previewField("120", unit: "kg")
                        previewField("–", unit: "reps")
                    } else {
                        HStack(spacing: 0) {
                            SetNumber(text: "3", lit: true)
                            previewField("120") { EmptyView() }
                            Text("×").foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 6)
                            previewField("") { TargetLabel(label: "Target", value: "8", lit: true) }
                            Circle().strokeBorder(accent.accent, lineWidth: 2).frame(width: 32, height: 32)
                                .frame(width: 44, height: 44, alignment: .trailing)
                        }
                    }
                    Text("Last 120 × 7 · Best at 120 kg: 7").font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric()
                        .padding(.leading, stacked ? 0 : 44)
                }
                .padding(.vertical, 8).padding(.horizontal, 10)
                .background(DashboardStyle.lit(accent), in: RoundedRectangle(cornerRadius: DashboardStyle.radius(14)))
                .padding(.horizontal, -10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: a saved set and the next set")
    }

    private func previewField(_ text: String, unit: String) -> some View {
        previewField(text) { Text(unit).font(.body).foregroundStyle(DashboardStyle.secondary) }
    }

    private func previewField<Trailing: View>(_ text: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.title3.weight(.semibold)).numeric()
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(DashboardStyle.surface, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(11)))
        .overlay { RoundedRectangle(cornerRadius: DashboardStyle.radius(11)).strokeBorder(DashboardStyle.border, lineWidth: 1) }
    }

    private func colourRow(_ title: String, _ name: String, _ colour: Color) -> some View {
        HStack(spacing: 8) {
            ValueRow(title, value: name)
            Circle().fill(colour).frame(width: 22, height: 22).accessibilityHidden(true)
        }
    }

    private func themeButton(_ theme: AppTheme) -> some View {
        let selected = store.custom.theme == theme
        return Button {
            store.custom.theme = theme
            store.custom.highlight = theme.highlight
            accent = theme.accent
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 18).fill(theme.previewCanvas)
                    .frame(width: 72, height: 72)
                    .overlay { Circle().fill(theme.accent.accent).frame(width: 26, height: 26) }
                    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(DashboardStyle.secondary.opacity(0.5), lineWidth: 1) }
                    // The Original theme follows the phone, so it's drawn dark like the rest.
                    .environment(\.colorScheme, theme == .chalk ? .light : .dark)
                    .padding(4)
                    .overlay { if selected { RoundedRectangle(cornerRadius: 22).strokeBorder(accent.accent, lineWidth: 3) } }
                HStack(spacing: 3) {
                    if selected { Image(systemName: "checkmark").font(.caption2.weight(.bold)).accessibilityHidden(true) }
                    Text(theme.rawValue)
                }
                .font(.footnote.weight(selected ? .bold : .regular)).foregroundStyle(Color.primary).fixedSize()
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.rawValue + " theme")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func iconButton(_ choice: AppIconChoice) -> some View {
        Button {
            Task { await setIcon(choice) }
        } label: {
            VStack(spacing: 6) {
                AppIconPreview(choice: choice)
                    .frame(width: 62, height: 62)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(icon == choice ? DashboardStyle.accent : Color.clear, lineWidth: 2.5)
                    }
                Text(choice.rawValue).font(.footnote).foregroundStyle(.primary)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(choice.rawValue + " app icon")
        .accessibilityAddTraits(icon == choice ? .isSelected : [])
    }

    @MainActor private func setIcon(_ choice: AppIconChoice) async {
        do {
            try await AppIconChoice.use(choice)
            icon = AppIconChoice.current
        } catch {
            iconFailed = true
        }
    }
}

/// One colour a row, by name, with a tick on the one in use.
private struct ColourList<Item: Hashable, Extra: View>: View {
    let title: String
    let hint: String
    let items: [Item]
    let colour: (Item) -> Color
    let name: (Item) -> String
    @Binding var selection: Item
    @ViewBuilder var extra: Extra
    @Environment(\.appAccent) private var accent

    var body: some View {
        ThemedList {
            Section {
                ForEach(items, id: \.self) { item in
                    Button {
                        selection = item
                    } label: {
                        HStack(spacing: 12) {
                            Circle().fill(colour(item)).frame(width: 26, height: 26).accessibilityHidden(true)
                            Text(name(item)).foregroundStyle(Color.primary)
                            Spacer(minLength: 0)
                            if selection == item {
                                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(accent.accent).accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(selection == item ? .isSelected : [])
                }
                extra
            } footer: {
                Note(hint)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A drawn copy of each app icon for the picker.
struct AppIconPreview: View {
    let choice: AppIconChoice

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size.width
            let line = size * 0.094
            ZStack {
                if choice == .ring {
                    RoundedRectangle(cornerRadius: size * 0.2237)
                        .fill(LinearGradient(colors: [.white, Color(rgb: 0xE4EBFA)], startPoint: .top, endPoint: .bottom))
                    Circle().stroke(Color(rgb: 0xD3DDF3), lineWidth: line)
                        .frame(width: size * 0.594, height: size * 0.594)
                    Circle().trim(from: 0, to: 0.75)
                        .stroke(Color(rgb: 0x1F5CE6), style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: size * 0.594, height: size * 0.594)
                    Path { path in
                        path.move(to: CGPoint(x: size * 0.459, y: size * 0.387))
                        path.addLine(to: CGPoint(x: size * 0.572, y: size * 0.5))
                        path.addLine(to: CGPoint(x: size * 0.459, y: size * 0.613))
                    }
                    .stroke(Color(rgb: 0x13213F), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                } else {
                    RoundedRectangle(cornerRadius: size * 0.2237).fill(Color(rgb: 0x0B0B0C))
                    Image(systemName: "dumbbell.fill").font(.system(size: size * 0.42))
                        .foregroundStyle(Color(rgb: 0xF4F4F5))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
