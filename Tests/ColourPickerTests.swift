import XCTest
@testable import TrainingLog

final class ColourPickerTests: XCTestCase {
    /// Otherwise a saved colour would open the picker on a different one.
    func testAColourComesBackTheSame() {
        for r in stride(from: UInt32(0), through: 255, by: 15) {
            for g in stride(from: UInt32(0), through: 255, by: 15) {
                for b in stride(from: UInt32(0), through: 255, by: 15) {
                    let rgb = r << 16 | g << 8 | b
                    XCTAssertEqual(PickerColour(rgb: rgb).rgb, rgb)
                }
            }
        }
        XCTAssertEqual(PickerColour(rgb: 0x0A0B0C).hex, "#0A0B0C")
    }

    func testTheSlidersMeanWhatTheySay() {
        XCTAssertEqual(PickerColour(hue: 0, strength: 1, brightness: 0.5).rgb, 0xFF0000)
        XCTAssertEqual(PickerColour(hue: 1.0 / 3, strength: 1, brightness: 0.5).rgb, 0x00FF00)
        XCTAssertEqual(PickerColour(hue: 2.0 / 3, strength: 1, brightness: 0.5).rgb, 0x0000FF)
        XCTAssertEqual(PickerColour(hue: 1, strength: 1, brightness: 0.5).rgb, 0xFF0000, "The right end is red again")
        XCTAssertEqual(PickerColour(hue: 0.4, strength: 0.7, brightness: 0).rgb, 0)
        XCTAssertEqual(PickerColour(hue: 0.4, strength: 0.7, brightness: 1).rgb, 0xFFFFFF)
        XCTAssertEqual(PickerColour(hue: 0.4, strength: 0, brightness: 0.5).rgb, 0x808080)
    }

    /// The strength and hue sliders keep their places while brightness passes through black.
    func testBlackDoesntForgetTheColour() {
        var colour = PickerColour(rgb: 0x1557C9)
        let brightness = colour.brightness
        colour.brightness = 0
        XCTAssertEqual(colour.rgb, 0)
        colour.brightness = brightness
        XCTAssertEqual(colour.rgb, 0x1557C9)
    }

    func testTheColourSliderWorksOnGreys() {
        for rgb: UInt32 in [0x000000, 0x808080, 0xFFFFFF] {
            var colour = PickerColour(rgb: rgb)
            colour.choose(hue: 0.6)
            XCTAssertFalse(colour.isGrey)
            XCTAssertEqual(colour.name, "Blue")
        }
        var blue = PickerColour(hue: 0.6, strength: 0.4, brightness: 0.8)
        blue.choose(hue: 0)
        XCTAssertEqual(blue, PickerColour(hue: 0, strength: 0.4, brightness: 0.8), "Only a grey is changed")
    }

    func testTheGridHasNoTwoAlike() {
        let grid = PickerColour.grid
        XCTAssertEqual(grid.map(\.count), Array(repeating: 12, count: 10))
        XCTAssertEqual(Set(grid.flatMap { $0 }.map(\.rgb)).count, 120)
        XCTAssertEqual(grid[0].first?.name, "White")
        XCTAssertEqual(grid[0].last?.name, "Black")
        for row in grid.dropFirst() { XCTAssertEqual(Set(row.map(\.name)).count, 12, "VoiceOver tells the columns apart") }
    }
}
