import SwiftUI

/// A colour as the picker's sliders see it. Brightness goes from black, through the colour, to white.
struct PickerColour: Equatable {
    /// 0 to 1, once around the colours from red to red.
    var hue: Double
    var strength: Double
    var brightness: Double

    init(hue: Double, strength: Double, brightness: Double) {
        self.hue = hue
        self.strength = strength
        self.brightness = brightness
    }

    init(rgb: UInt32) {
        let r = Double((rgb >> 16) & 255) / 255, g = Double((rgb >> 8) & 255) / 255, b = Double(rgb & 255) / 255
        let high = max(r, g, b), low = min(r, g, b), spread = high - low
        brightness = (high + low) / 2
        guard spread > 0 else {
            hue = 0
            strength = 0
            return
        }
        strength = spread / (1 - abs(high + low - 1))
        let sixth = high == r ? (g - b) / spread : high == g ? (b - r) / spread + 2 : (r - g) / spread + 4
        hue = (sixth < 0 ? sixth + 6 : sixth) / 6
    }

    var rgb: UInt32 {
        let reach = strength * min(brightness, 1 - brightness)
        return [0.0, 8, 4].reduce(0) { result, offset in
            let place = (offset + hue * 12).truncatingRemainder(dividingBy: 12)
            let part = brightness - reach * max(-1, min(place - 3, 9 - place, 1))
            return result << 8 | UInt32((min(max(part, 0), 1) * 255).rounded())
        }
    }

    var hex: String { String(format: "#%06X", rgb) }
    var isGrey: Bool { strength < 0.02 || brightness < 0.02 || brightness > 0.98 }

    /// Greys, black and white look the same in every hue, so choosing one gives them some colour as well.
    mutating func choose(hue new: Double) {
        if isGrey {
            strength = 0.9
            brightness = min(max(brightness, 0.3), 0.7)
        }
        hue = new
    }

    /// The nearest everyday name, shown over the first slider and read out by VoiceOver.
    var name: String {
        if brightness > 0.98 { return "White" }
        if brightness < 0.02 { return "Black" }
        if isGrey { return "Grey" }
        let names = [(12.0, "Red"), (30, "Orange"), (46, "Amber"), (70, "Yellow"), (110, "Lime"), (165, "Green"), (192, "Teal"),
                     (212, "Sky"), (245, "Blue"), (280, "Violet"), (318, "Magenta"), (348, "Pink")]
        return names.first { hue * 360 < $0.0 }?.1 ?? "Red"
    }

    /// A row of greys, then each hue from dark to pale.
    static let grid: [[PickerColour]] = {
        let greys = (0..<12).map { PickerColour(hue: 0, strength: 0, brightness: 1 - Double($0) / 11) }
        let hues: [Double] = [180, 205, 225, 262, 295, 335, 5, 22, 38, 52, 90, 145]
        let rows = [0.16, 0.24, 0.32, 0.4, 0.48, 0.58, 0.68, 0.79, 0.9].map { brightness in
            hues.map { PickerColour(hue: $0 / 360, strength: 0.9, brightness: brightness) }
        }
        // Through whole colours, so a cell is still found after its colour has been saved.
        return ([greys] + rows).map { $0.map { PickerColour(rgb: $0.rgb) } }
    }()
}

/// The app's own colour picker. The iPhone's is a separate process, and iOS drops the request without an error
/// if that isn't ready in 3 seconds, so a tap could do nothing.
struct ColourPickerPage: View {
    /// What the colour is for.
    let note: String
    /// Takes each colour as "#RRGGBB": a tapped one straight away, a slid one when the finger lifts.
    let pick: (String) -> Void
    @State private var colour: PickerColour
    /// The last colour handed over, so closing in the middle of a slide keeps it.
    @State private var given: PickerColour
    @State private var sliding = false
    @Environment(\.dismiss) private var dismiss

    /// Opens on the colour picked earlier, or on `start` without one.
    init(note: String, hex: String?, start: Color, pick: @escaping (String) -> Void) {
        let first = PickerColour(rgb: Color.rgb(hex: hex ?? start.hexString) ?? 0)
        self.note = note
        self.pick = pick
        _colour = State(initialValue: first)
        _given = State(initialValue: first)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Pick with", selection: $sliding) {
                        Text("Grid").tag(false)
                        Text("Sliders").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if sliding { sliders } else { grid }
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 14).fill(Color(rgb: colour.rgb)).frame(width: 64, height: 64)
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(DashboardStyle.border, lineWidth: 1) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Your colour").font(.headline)
                            Text(note).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(spoken(colour))
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle("Pick a custom colour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { cross }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("colour.close")
                }
            }
        }
        .presentationDetents([.height(560), .large])
        // Otherwise iOS 26 shows its own colour below the page.
        .presentationBackground(DashboardStyle.canvas)
        .onDisappear { give() }
    }

    @ViewBuilder private var cross: some View {
        let mark = Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(DashboardStyle.secondary)
        // iOS 26 puts its own circle around it.
        if #available(iOS 26, *) { mark } else { mark.frame(width: 30, height: 30).background(DashboardStyle.field, in: Circle()) }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<PickerColour.grid.count, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<PickerColour.grid[row].count, id: \.self) { column in
                        cell(PickerColour.grid[row][column]).accessibilityIdentifier("colour.cell.\(row).\(column)")
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(DashboardStyle.border, lineWidth: 1) }
    }

    private func cell(_ item: PickerColour) -> some View {
        let chosen = item.rgb == colour.rgb
        return Button {
            colour = item
            give()
        } label: {
            Rectangle().fill(Color(rgb: item.rgb))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if chosen {
                        Rectangle().strokeBorder(Color.black, lineWidth: 4)
                        Rectangle().strokeBorder(Color.white, lineWidth: 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(spoken(item))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var sliders: some View {
        VStack(spacing: 22) {
            ColourSlider(name: "Colour", shown: colour.name, value: Binding(get: { colour.hue }, set: { colour.choose(hue: $0) }),
                         track: (0...6).map { shade(hue: Double($0) / 6, strength: 1, brightness: 0.5) },
                         thumb: shade(hue: colour.hue, strength: 1, brightness: 0.5), finished: give)
            ColourSlider(name: "Strength", shown: percent(colour.strength), value: $colour.strength,
                         track: [0, 1].map { shade(hue: colour.hue, strength: $0, brightness: colour.brightness) },
                         thumb: Color(rgb: colour.rgb), finished: give)
            ColourSlider(name: "Brightness", shown: percent(colour.brightness), value: $colour.brightness,
                         track: [0, 0.5, 1].map { shade(hue: colour.hue, strength: colour.strength, brightness: $0) },
                         thumb: Color(rgb: colour.rgb), finished: give)
        }
        .padding(.vertical, 8)
    }

    private func shade(hue: Double, strength: Double, brightness: Double) -> Color {
        Color(rgb: PickerColour(hue: hue, strength: strength, brightness: brightness).rgb)
    }

    private func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    private func spoken(_ colour: PickerColour) -> String {
        colour.name == "White" || colour.name == "Black" ? colour.name : "\(colour.name), \(percent(colour.brightness)) bright"
    }

    private func give() {
        guard colour.rgb != given.rgb else { return }
        given = colour
        pick(colour.hex)
    }
}

/// A slider that shows the colours it goes through.
private struct ColourSlider: View {
    let name: String
    let shown: String
    @Binding var value: Double
    let track: [Color]
    let thumb: Color
    let finished: () -> Void
    private static let size: CGFloat = 32

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(name)
                Spacer(minLength: 0)
                Text(shown).foregroundStyle(DashboardStyle.secondary).numeric()
            }
            GeometryReader { space in
                let travel = max(space.size.width - Self.size, 1), edge = Self.size / 2 / max(space.size.width, 1)
                ZStack(alignment: .leading) {
                    // The colours start and end where the middle of the thumb does.
                    Capsule().fill(LinearGradient(colors: track, startPoint: UnitPoint(x: edge, y: 0.5), endPoint: UnitPoint(x: 1 - edge, y: 0.5)))
                        .overlay { Capsule().strokeBorder(DashboardStyle.border, lineWidth: 1) }
                        .frame(height: 30)
                    Circle().fill(thumb)
                        .overlay { Circle().strokeBorder(Color.white, lineWidth: 4) }
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .frame(width: Self.size, height: Self.size)
                        .offset(x: travel * CGFloat(value))
                }
                .frame(height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value = Double(min(max(($0.location.x - Self.size / 2) / travel, 0), 1)) }
                    .onEnded { _ in finished() })
            }
            .frame(height: 44)
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(shown)
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1)
            finished()
        }
        .accessibilityIdentifier("colour.slider.\(name)")
    }
}
