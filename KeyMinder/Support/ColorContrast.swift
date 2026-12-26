// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// WCAG contrast between opaque sRGB colours.
extension NSColor {
    var relativeLuminance: CGFloat? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        func linear(_ component: CGFloat) -> CGFloat {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }

    func contrast(with other: NSColor) -> CGFloat? {
        guard let a = relativeLuminance, let b = other.relativeLuminance else { return nil }
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The colour itself when it reaches 3:1 on `background`, else darkened or lightened to
    /// 4.5:1. The lower bar keeps the system accent colours, blue among them, as they are.
    func legible(on background: NSColor) -> NSColor {
        guard let rgb = usingColorSpace(.sRGB), let backgroundLuminance = background.relativeLuminance,
              let contrast = rgb.contrast(with: background), contrast < 3 else { return self }
        let target: NSColor = backgroundLuminance > 0.179 ? .black : .white
        for step in 1...50 {
            guard let mixed = rgb.blended(withFraction: CGFloat(step) / 50, of: target),
                  let contrast = mixed.contrast(with: background) else { return self }
            if contrast >= 4.5 { return mixed }
        }
        return target
    }

    /// A dynamic version of this colour for text on the popup's material.
    var popupTextVariant: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var result = self
            appearance.performAsCurrentDrawingAppearance {
                result = self.legible(on: NSColor(srgbRed: isDark ? 0.17 : 0.93, green: isDark ? 0.17 : 0.93,
                                                  blue: isDark ? 0.17 : 0.93, alpha: 1))
            }
            return result
        }
    }
}
