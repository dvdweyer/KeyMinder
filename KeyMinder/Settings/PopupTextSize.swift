// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum PopupTextSize: Int, CaseIterable {
    case small, standard, large

    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .standard: 1
        case .large: 1.2
        }
    }

    var label: String {
        switch self {
        case .small: String(localized: "Small")
        case .standard: String(localized: "Default")
        case .large: String(localized: "Large")
        }
    }
}

extension UserDefaults {
    var popupTextSize: PopupTextSize {
        get { (object(forKey: "popupTextSize") as? Int).flatMap(PopupTextSize.init(rawValue:)) ?? .standard }
        set { set(newValue.rawValue, forKey: "popupTextSize") }
    }
}
