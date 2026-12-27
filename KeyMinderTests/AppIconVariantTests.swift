// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class AppIconVariantTests: XCTestCase {
    func testIconFollowsTheTriggerOnlyWhileBothSettingsAreOn() {
        for modifier in DoubleTapModifier.allCases {
            XCTAssertEqual(AppIconVariant.matching(trigger: modifier, isEnabled: true, matchesTrigger: true),
                           modifier.appIconVariant)
            XCTAssertEqual(AppIconVariant.matching(trigger: modifier, isEnabled: true, matchesTrigger: false), .command)
            XCTAssertEqual(AppIconVariant.matching(trigger: modifier, isEnabled: false, matchesTrigger: true), .command)
        }
    }

    func testTextSizesKeepTheirStoredValues() {
        XCTAssertEqual(PopupTextSize.allCases.map(\.rawValue), [0, 1, 2, 3])
        XCTAssertEqual(PopupTextSize(rawValue: 2), .large)
        XCTAssertEqual(PopupTextSize.extraLarge.scale, 1.5)
    }
}
