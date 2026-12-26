// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class ColorContrastTests: XCTestCase {
    private let light = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1)
    private let dark = NSColor(srgbRed: 0.17, green: 0.17, blue: 0.17, alpha: 1)
    // Fixed values, because the system colours change between macOS versions.
    private let yellow = NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)
    private let blue = NSColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1)
    private let graphite = NSColor(srgbRed: 0.55, green: 0.55, blue: 0.55, alpha: 1)

    func testContrastOfBlackAndWhite() throws {
        XCTAssertEqual(try XCTUnwrap(NSColor.black.contrast(with: .white)), 21, accuracy: 0.01)
    }

    func testLegibleColoursStayUnchanged() {
        XCTAssertEqual(blue.legible(on: light), blue)
        XCTAssertEqual(blue.legible(on: dark), blue)
        XCTAssertEqual(yellow.legible(on: dark), yellow)
        XCTAssertEqual(graphite.legible(on: dark), graphite)
    }

    func testFaintColoursReachTheTextMinimum() throws {
        let navy = NSColor(srgbRed: 0, green: 0, blue: 0.4, alpha: 1)
        for (color, background) in [(yellow, light), (graphite, light), (navy, dark),
                                    (.white, light), (.black, dark)] {
            let contrast = try XCTUnwrap(color.legible(on: background).contrast(with: background))
            XCTAssertGreaterThanOrEqual(contrast, 4.5)
            XCTAssertLessThan(contrast, 5.5, "no darker or lighter than needed")
        }
    }

    func testDarkenedYellowKeepsItsHue() throws {
        let result = try XCTUnwrap(yellow.legible(on: light).usingColorSpace(.sRGB))
        XCTAssertEqual(result.hueComponent, yellow.hueComponent, accuracy: 0.02)
        XCTAssertGreaterThan(result.saturationComponent, 0.9)
    }

    func testPopupVariantFollowsTheAppearance() throws {
        for (name, background, changes) in [(NSAppearance.Name.aqua, light, true), (.darkAqua, dark, false)] {
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let resolved = yellow.popupTextVariant.usingColorSpace(.sRGB)
                XCTAssertGreaterThanOrEqual(resolved?.contrast(with: background) ?? 0, 4.5)
                XCTAssertEqual(resolved != yellow, changes)
            }
        }
    }
}
