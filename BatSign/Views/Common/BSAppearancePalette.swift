//
//  BSAppearancePalette.swift
//  BatSign
//
//  Dynamic semantic roles. User tint storage remains raw and unchanged; display
//  colors are resolved from UIKit traits and adapted for their actual role.
//

import SwiftUI
import UIKit

enum BSAppearancePalette {
    static func color(light: UInt32, dark: UInt32, highLight: UInt32? = nil, highDark: UInt32? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let hex = traits.userInterfaceStyle == .dark
                ? (high ? (highDark ?? dark) : dark)
                : (high ? (highLight ?? light) : light)
            return UIColor(rgb: hex)
        })
    }

    static let defaultTintHex = "#0088FF"
    static let darkCardHex: UInt32 = 0x1C1C1C
    private static let lightWellHex: UInt32 = 0xEAEAEA
    private static let darkElevatedHex: UInt32 = 0x303030

    static func accentFill() -> Color {
        Color(uiColor: UIColor { traits in
            accentUIColor(for: UserDefaults.standard.string(forKey: "BatSign.userTintColor")).resolvedColor(with: traits)
        })
    }

    static func accentText() -> Color {
        Color(uiColor: UIColor { traits in
            accentTextUIColor(for: UserDefaults.standard.string(forKey: "BatSign.userTintColor")).resolvedColor(with: traits)
        })
    }

    /// No-write preview API. nil/invalid values use the canonical default.
    static func accentUIColor(for hex: String?) -> UIColor {
        UIColor { traits in
            let raw = parse(hex) ?? 0x0088FF
            return UIColor(rgb: contrastAdjusted(raw, against: 0xFFFFFF,
                minimum: traits.accessibilityContrast == .high ? 7 : 4.5, darken: true))
        }
    }

    static func accentTextUIColor(for hex: String?) -> UIColor {
        UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let raw = parse(hex) ?? 0x0088FF
            // Check the most demanding neutral surface, including elevated cards.
            let background = dark ? darkElevatedHex : lightWellHex
            return UIColor(rgb: contrastAdjusted(raw, against: background,
                minimum: traits.accessibilityContrast == .high ? 7 : 4.5, darken: !dark))
        }
    }

    private static func parse(_ hex: String?) -> UInt32? {
        guard var value = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 else { return nil }
        return UInt32(value, radix: 16)
    }

    static func contrastAdjusted(_ rgb: UInt32, against background: UInt32, minimum: Double, darken: Bool) -> UInt32 {
        if ratio(rgb, background) >= minimum { return rgb }
        let components = [Double((rgb >> 16) & 255), Double((rgb >> 8) & 255), Double(rgb & 255)]
        let target = darken ? 0.0 : 255.0
        for step in 1...256 {
            let t = Double(step) / 256
            let c = components.map { UInt32(clamping: Int(($0 + (target - $0) * t).rounded())) }
            let candidate = c[0] << 16 | c[1] << 8 | c[2]
            if ratio(candidate, background) >= minimum { return candidate }
        }
        return darken ? 0x000000 : 0xFFFFFF
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func luminance(_ rgb: UInt32) -> Double {
        func channel(_ c: UInt32) -> Double {
            let x = Double(c) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((rgb >> 16) & 255) + 0.7152 * channel((rgb >> 8) & 255) + 0.0722 * channel(rgb & 255)
    }

    /// A deeper fill that stays dynamic; never extract components from a SwiftUI Color.
    static func accentDeep() -> Color {
        Color(uiColor: UIColor { traits in
            let raw = parse(UserDefaults.standard.string(forKey: "BatSign.userTintColor")) ?? 0x0088FF
            let fill = contrastAdjusted(raw, against: 0xFFFFFF, minimum: traits.accessibilityContrast == .high ? 7 : 4.5, darken: true)
            return UIColor(rgb: fill).withBrightnessScale(0.82)
        })
    }

    static func elevatedCard() -> Color {
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let elevated = traits.userInterfaceLevel == .elevated
            return UIColor(rgb: dark ? (elevated ? darkElevatedHex : 0x262626) : (elevated ? 0xF2F2F2 : lightWellHex))
        })
    }
}

private extension UIColor {
    func withBrightnessScale(_ scale: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: s, brightness: b * scale, alpha: a)
    }

    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
