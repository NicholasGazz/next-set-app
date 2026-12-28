import XCTest
@testable import TrainingLog

/// Small text needs 4.5:1 against whatever is behind it, in light and dark and in every theme.
final class ReadabilityTests: XCTestCase {
    private func parts(_ rgb: UInt32) -> [Double] { [16, 8, 0].map { Double((rgb >> $0) & 255) / 255 } }

    private func brightness(_ parts: [Double]) -> Double {
        let linear = parts.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let pair = [brightness(a), brightness(b)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }

    private func check(_ text: UInt32, on back: [Double], _ note: String, line: UInt = #line) {
        let ratio = contrast(parts(text), back)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(note): \(String(format: "%.2f", ratio))", line: line)
    }

    /// Every look a theme can have: its name, whether it is dark, then canvas, card and field.
    private var looks: [(name: String, dark: Bool, backs: [(name: String, colour: UInt32)])] {
        AppTheme.allCases.flatMap { theme in
            let dark = theme.scheme.map { [$0 == .dark] } ?? [false, true]
            return dark.map { dark in
                ("\(theme.rawValue) \(dark ? "dark" : "light")", dark,
                 zip(["background", "card", "field"], 0..<3).map { ($0, theme.hexes[$1 * 2 + (dark ? 1 : 0)]) })
            }
        }
    }

    private func pick(_ pair: (UInt32, UInt32), _ dark: Bool) -> UInt32 { dark ? pair.1 : pair.0 }

    func testEveryTextColourCanBeReadOnEveryThemesBackgrounds() {
        var colours: [(String, (UInt32, UInt32))] = [("secondary", DashboardStyle.secondaryHexes), ("warning", DashboardStyle.cautionHexes),
                                                     ("delete", DashboardStyle.destructiveHexes)]
        colours += AccentChoice.swatches.map { ("accent \($0.rawValue)", $0.hexes) }
        colours += HighlightChoice.allCases.map { ("done \($0.rawValue)", $0.hexes) }
        colours += DayColour.allCases.map { ("day \($0.rawValue)", $0.hexes) }
        for look in looks {
            for back in look.backs {
                for (name, pair) in colours { check(pick(pair, look.dark), on: parts(back.colour), "\(name) on \(look.name) \(back.name)") }
            }
        }
    }

    func testTheLitRowCanBeReadWithEveryAccent() {
        for look in looks {
            let card = parts(look.backs[1].colour)
            for accent in AccentChoice.swatches {
                let tint = parts(pick(accent.hexes, look.dark))
                let designed = accent == .original && (look.name.hasPrefix("Original") || look.name.hasPrefix("Chalk"))
                let lit = designed ? parts(pick(DashboardStyle.litHexes, look.dark))
                    : zip(tint, card).map { $0 * DashboardStyle.litOpacity + $1 * (1 - DashboardStyle.litOpacity) }
                check(pick(accent.hexes, look.dark), on: lit, "accent \(accent.rawValue) on its lit row, \(look.name)")
                check(pick(DashboardStyle.secondaryHexes, look.dark), on: lit, "secondary on \(accent.rawValue) lit row, \(look.name)")
            }
        }
    }

    /// The colour picker offers everything, so a picked colour is moved until it can be read.
    func testAnyPickedColourCanBeReadOnEveryTheme() {
        let steps: [UInt32] = [0, 51, 102, 153, 204, 255]
        let picks = steps.flatMap { r in steps.flatMap { g in steps.map { r << 16 | g << 8 | $0 } } }
        for look in looks {
            let theme = AppTheme(rawValue: look.name.components(separatedBy: " ")[0])!
            let card = parts(look.backs[1].colour)
            var worst: [String: Double] = [:]
            func note(_ text: UInt32, on back: [Double], _ name: String) {
                worst[name] = min(worst[name] ?? 99, contrast(parts(text), back))
            }
            for rgb in picks {
                let shown = pick(PickedColour.readable(rgb, on: theme), look.dark)
                for back in look.backs { note(shown, on: parts(back.colour), back.name) }
                let share = PickedColour.litOpacity(rgb, on: theme)
                let lit = zip(parts(shown), card).map { $0 * share + $1 * (1 - share) }
                note(shown, on: lit, "lit row")
                note(pick(DashboardStyle.secondaryHexes, look.dark), on: lit, "secondary on lit row")
                note(pick(DashboardStyle.highlightInkHexes, look.dark), on: parts(shown), "tick")
            }
            // The app rounds the lit row to whole colours and this doesn't.
            for (name, ratio) in worst { XCTAssertGreaterThanOrEqual(ratio, 4.48, "\(name), \(look.name)") }
        }
    }

    func testAPickedColourThatCanBeReadIsLeftAlone() {
        XCTAssertEqual(PickedColour.readable(0x1655C9, on: .chalk).0, 0x1655C9)
        XCTAssertEqual(PickedColour.readable(0x85B9FF, on: .midnight).1, 0x85B9FF)
        let (light, dark) = PickedColour.readable(0xFF0000, on: .original)
        XCTAssertNotEqual(light, dark, "One pick, darker on light and lighter on dark")
        XCTAssertEqual(light & 0xFFFF, 0, "Still red")
        XCTAssertEqual(dark >> 16, 0xFF, "Still red")
    }

    /// The checks above trust the theme to say whether it's light or dark.
    func testAThemeLooksAsLightOrDarkAsItSays() {
        for look in looks {
            for back in look.backs { XCTAssertEqual(brightness(parts(back.colour)) < 0.2, look.dark, "\(look.name) \(back.name)") }
        }
        XCTAssertGreaterThanOrEqual(AppTheme.allCases.filter { $0.scheme == .light }.count, 8)
    }

    func testWhiteCanBeReadOnEveryFilledButtonAndTicksOnEveryDoneColour() {
        for accent in AccentChoice.swatches {
            check(accent.fillHexes.0, on: [1, 1, 1], "\(accent.rawValue) button, light")
            check(accent.fillHexes.1, on: [1, 1, 1], "\(accent.rawValue) button, dark")
        }
        for picked in [0xFFFFFF, 0xFFFF00, 0x00FF00, 0xFF0000, 0x000000, 0x8899AA] as [UInt32] {
            check(AccentChoice.readable(picked), on: [1, 1, 1], "custom button \(String(picked, radix: 16))")
        }
        for done in HighlightChoice.allCases {
            check(DashboardStyle.highlightInkHexes.0, on: parts(done.hexes.0), "\(done.rawValue) tick, light")
            check(DashboardStyle.highlightInkHexes.1, on: parts(done.hexes.1), "\(done.rawValue) tick, dark")
        }
    }

    func testDatesAreAustralianWhateverThePhonesRegion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9)))
        XCTAssertEqual(date.formatted(.australian.day().month(.wide)), "22 December")
        XCTAssertEqual(date.formatted(.australian(.abbreviated, .omitted)), "22 Dec 2026")
    }
}
