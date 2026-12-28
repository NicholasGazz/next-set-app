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
    case original = "Original", indigo = "Indigo", violet = "Violet", plum = "Plum", pink = "Pink", coral = "Coral", red = "Red"
    case orange = "Orange", amber = "Amber", gold = "Gold", bronze = "Bronze", lime = "Lime", mint = "Mint", teal = "Teal"
    case ocean = "Ocean", slate = "Slate", ink = "Ink", custom = "Custom"
    var id: Self { self }

    /// The swatches offered in Look and feel; Custom has its own colour picker.
    static var swatches: [AccentChoice] { allCases.filter { $0 != .custom } }

    var label: String { self == .original ? "Blue" : rawValue }

    var accent: Color {
        if self == .custom, let rgb = Color.rgb(hex: Appearance.shared.custom.customAccent) { return PickedColour.colour(rgb) }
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
        case .teal: return (0x006A64, 0x5FE0D0)
        case .indigo: return (0x4148B8, 0xAEB4FF)
        case .lime: return (0x3F6A00, 0xC4EE7A)
        case .coral: return (0xA93A24, 0xFF9C86)
        case .plum: return (0x862E86, 0xEDA0EC)
        case .bronze: return (0x7A4B2E, 0xE3B797)
        case .slate: return (0x44546A, 0xB4C3D6)
        case .gold: return (0x7D5A00, 0xF7D25C)
        // Black on a light theme and near white on a dark one.
        case .ink: return (0x1A1B1F, 0xE6E8EC)
        }
    }

    /// The closest colour that versions before 4.2 have, for backups.
    var earlier: AccentChoice {
        switch self {
        case .indigo, .slate, .ink: return .original
        case .plum: return .violet
        case .coral: return .red
        case .gold, .bronze: return .amber
        case .lime: return .mint
        case .teal: return .ocean
        case .original, .mint, .ocean, .violet, .amber, .pink, .orange, .red, .custom: return self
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
        case .teal, .indigo, .lime, .coral, .plum, .bronze, .slate, .gold: return (hexes.0, hexes.0)
        case .ink: return (0x1A1B1F, 0x55585F)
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

enum TargetTextColour: String, Codable, CaseIterable, Identifiable, NamedColour {
    case green = "Green", teal = "Teal", ocean = "Ocean", blue = "Blue", indigo = "Indigo", violet = "Violet", plum = "Plum"
    case pink = "Pink", coral = "Coral", red = "Red", orange = "Orange", amber = "Amber", gold = "Gold", bronze = "Bronze"
    case lime = "Lime", slate = "Slate", primary = "Primary text"
    static let preference = "nextSetTargetTextColour"
    var id: Self { self }

    var colour: Color { self == .primary ? Color.primary : DashboardStyle.adaptive(hexes) }

    /// Light, then dark.
    var hexes: (UInt32, UInt32) {
        switch self {
        case .green: DashboardStyle.recordHexes
        case .blue: AccentChoice.original.hexes
        case .ocean: AccentChoice.ocean.hexes
        case .violet: AccentChoice.violet.hexes
        case .amber: AccentChoice.amber.hexes
        case .primary: (0x000000, 0xFFFFFF)
        case .red: AccentChoice.red.hexes
        case .teal: AccentChoice.teal.hexes
        case .indigo: AccentChoice.indigo.hexes
        case .plum: AccentChoice.plum.hexes
        case .pink: AccentChoice.pink.hexes
        case .coral: AccentChoice.coral.hexes
        case .orange: AccentChoice.orange.hexes
        case .gold: AccentChoice.gold.hexes
        case .bronze: AccentChoice.bronze.hexes
        case .lime: AccentChoice.lime.hexes
        case .slate: AccentChoice.slate.hexes
        }
    }
}

extension TargetTextColour {
    /// The closest colour that versions before 4.2 have, for backups.
    var earlier: TargetTextColour {
        switch self {
        case .teal: .ocean
        case .indigo: .blue
        case .plum: .violet
        case .pink, .coral: .red
        case .orange, .gold, .bronze: .amber
        case .lime: .green
        case .slate: .primary
        case .green, .blue, .ocean, .violet, .amber, .primary, .red: self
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
    // The names are in backups, so they can't change.
    case ring = "Blue ring", original = "Original", tally = "Tally", loadedBar = "Loaded bar", knurl = "Knurl"
    case barbell = "Barbell", mintArrows = "Mint arrows", chalk = "Chalk", cobalt = "Cobalt", iron = "Iron"
    case heavySingle = "Heavy single", platePlay = "Plate play", setStack = "Set stack", monogram = "Monogram"
    case goalRing = "Goal ring", knurledBar = "Knurled bar", progression = "Progression"
    var id: Self { self }

    /// "Loaded bar" is LoadedBar in the asset catalogue. project.yml lists every alternate icon as well.
    private var asset: String {
        rawValue.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
    /// The alternate icon's name in the asset catalogue; nil is the main icon.
    var alternateName: String? { self == .ring ? nil : "AppIcon" + asset }
    /// A small copy for Look and feel, as an app can't show its own icons.
    var picture: String { "Icon" + asset }

    @MainActor static var current: AppIconChoice {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .ring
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
    @Environment(\.colorScheme) private var scheme
    @Bindable private var store = Appearance.shared
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system
    @AppStorage(SettingKey.accent) private var accent: AccentChoice = .original
    @AppStorage(TargetTextColour.preference) private var targetColour: TargetTextColour = .green
    @State private var icon: AppIconChoice = AppIconChoice.current
    @State private var iconFailed = false

    private var targetShown: Color { store.custom.pickedTarget?.shown ?? targetColour.colour }

    var body: some View {
        ThemedList {
            Section(heading: "Preview") { preview.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            Section(heading: "Theme") {
                themeRow("Light, and Original, which follows your iPhone", AppTheme.allCases.filter { $0.scheme != .dark })
                themeRow("Dark", AppTheme.allCases.filter { $0.scheme == .dark })
                if store.custom.theme == .original {
                    Picker("Light or dark", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                NavigationLink {
                    ColourList(title: "Accent", hint: "The next set, buttons and charts.", items: AccentChoice.swatches,
                               colour: { $0.accent }, name: { $0.label }, selection: accent,
                               picked: store.custom.customAccent.map { PickedColour(hex: $0, on: accent == .custom) },
                               choose: { accent = $0 }) { hex in
                        store.custom.customAccent = hex
                        accent = .custom
                    }
                } label: { colourRow("Accent", accent.label, accent.accent) }
                NavigationLink {
                    ColourList(title: "Done", hint: "Saved sets and days you trained.", items: HighlightChoice.allCases,
                               colour: { $0.colour }, name: { $0.rawValue }, selection: store.custom.highlight,
                               picked: store.custom.pickedHighlight, choose: { store.custom.choose($0) }) {
                        store.custom.pickHighlight($0)
                    }
                } label: {
                    colourRow("Done", store.custom.pickedHighlight?.on == true ? "Custom" : store.custom.highlight.rawValue, store.custom.highlightColour)
                }
                NavigationLink {
                    ColourList(title: "Target numbers", hint: "The reps to aim for while you log.", items: TargetTextColour.allCases,
                               colour: { $0.colour }, name: { $0.rawValue }, selection: targetColour,
                               picked: store.custom.pickedTarget, choose: {
                        targetColour = $0
                        store.custom.pickedTarget?.on = false
                    }) { hex in
                        store.custom.pickedTarget = PickedColour(hex: hex)
                        targetColour = Color.rgb(hex: hex).flatMap { TargetTextColour.nearest(to: $0) } ?? targetColour
                    }
                } label: {
                    colourRow("Target numbers", store.custom.pickedTarget?.on == true ? "Custom" : targetColour.rawValue, targetShown)
                }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 140 : 72), alignment: .top)], spacing: 14) {
                    ForEach(AppIconChoice.allCases) { choice in iconButton(choice) }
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

    private func themeRow(_ title: String, _ themes: [AppTheme]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.footnote).foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 16).padding(.top, 10)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(themes) { theme in themeButton(theme) }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
        }
        .listRowInsets(EdgeInsets())
    }

    /// One of the theme's colours, half as it looks in light mode and half in dark. Only Original differs.
    private func halves(_ theme: AppTheme, _ colour: Int) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color(rgb: theme.hexes[colour * 2]))
            Rectangle().fill(Color(rgb: theme.hexes[colour * 2 + 1]))
        }
    }

    private func themeButton(_ theme: AppTheme) -> some View {
        let selected = store.custom.theme == theme
        return Button {
            store.custom.theme = theme
            store.custom.choose(theme.highlight)
            accent = theme.accent
        } label: {
            VStack(spacing: 6) {
                // A card on the background, with the theme's accent and Done colours.
                halves(theme, 0)
                    .frame(width: 72, height: 72)
                    .overlay { halves(theme, 1).frame(width: 52, height: 34).clipShape(RoundedRectangle(cornerRadius: 9)) }
                    .overlay {
                        HStack(spacing: 8) {
                            Circle().fill(theme.accent.accent).frame(width: 16, height: 16)
                            Circle().fill(theme.highlight.colour).frame(width: 16, height: 16)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(DashboardStyle.secondary.opacity(0.5), lineWidth: 1) }
                    .environment(\.colorScheme, theme.scheme ?? scheme)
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
                Image(choice.picture).resizable()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 13.5))
                    .overlay { RoundedRectangle(cornerRadius: 13.5).strokeBorder(DashboardStyle.border, lineWidth: 1) }
                    .padding(4)
                    .overlay { if icon == choice { RoundedRectangle(cornerRadius: 17.5).strokeBorder(accent.accent, lineWidth: 3) } }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if icon == choice { Image(systemName: "checkmark").font(.caption2.weight(.bold)).accessibilityHidden(true) }
                    Text(choice.rawValue).multilineTextAlignment(.center)
                }
                .font(.footnote.weight(icon == choice ? .bold : .regular)).foregroundStyle(Color.primary)
            }
            .frame(maxWidth: .infinity)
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

/// One colour a row, by name, with a tick on the one in use, and the colour picker under them.
struct ColourList<Item: Hashable>: View {
    let title: String
    let hint: String
    let items: [Item]
    let colour: (Item) -> Color
    let name: (Item) -> String
    let selection: Item
    /// The colour picked earlier, if there is one, and whether it is in use.
    let picked: PickedColour?
    let choose: (Item) -> Void
    /// Takes the new colour as "#RRGGBB", or the earlier one again when its row is tapped.
    let pick: (String) -> Void
    @State private var picking = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        ThemedList {
            Section {
                ForEach(items, id: \.self) { item in
                    let chosen = picked?.on != true && selection == item
                    Button { choose(item) } label: { row(colour(item), name(item), chosen: chosen) }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                HStack(spacing: 12) {
                    if let picked, let shown = picked.preview {
                        Button { pick(picked.hex) } label: { row(shown, "Custom colour", chosen: picked.on) }
                            .buttonStyle(PressStyle())
                            .accessibilityAddTraits(picked.on ? .isSelected : [])
                    }
                    ColourWell(title: picked == nil ? "Custom colour" : nil, hex: picked?.hex, start: colour(selection)) { picking = true }
                }
            } footer: {
                Note(hint + " A custom colour is made a little darker or lighter if it would be hard to read on your theme.")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // Not from its row: the list can make the row again when the colour changes, and the picker started over.
        .sheet(isPresented: $picking) { ColourPickerPage(note: hint, hex: picked?.hex, start: colour(selection), pick: pick) }
    }

    private func row(_ colour: Color, _ name: String, chosen: Bool) -> some View {
        HStack(spacing: 12) {
            Circle().fill(colour).frame(width: 26, height: 26).accessibilityHidden(true)
            Text(name).foregroundStyle(Color.primary)
            Spacer(minLength: 0)
            if chosen {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(accent.accent).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 32).contentShape(Rectangle())
    }
}

/// The round button for the colour picker. The page it is on shows the picker.
struct ColourWell: View {
    /// The whole row opens the picker when it has a title.
    var title: String?
    /// The colour picked earlier. Without one the picker opens on `start`.
    let hex: String?
    let start: Color
    let open: () -> Void
    private static let rainbow = [Color.red, .yellow, .green, .cyan, .blue, .purple, .red]
    private var shown: Color { Color.rgb(hex: hex).map { Color(rgb: $0) } ?? start }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                if let title {
                    Text(title).foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                }
                Circle().fill(shown).padding(5)
                    .overlay { Circle().strokeBorder(AngularGradient(colors: Self.rainbow, center: .center), lineWidth: 3) }
                    .frame(width: 28, height: 28)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Pick a custom colour")
        .accessibilityIdentifier("colour.pick")
    }
}
