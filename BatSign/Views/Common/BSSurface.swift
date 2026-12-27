//
//  BSSurface.swift
//  BatSign
//
//  App-owned surface recipes, not a reproduction or measurement of a future OS.
//  One material layer; Reduce Transparency always selects an opaque surface.
//

import SwiftUI
import UIKit

// MARK: - Adaptive colour

extension Color {
    init(bsLight: UInt32, bsDark: UInt32) {
        self = BSAppearancePalette.color(light: bsLight, dark: bsDark)
    }

    /// Parse a user's raw color without normalizing or persisting it.
    init?(bsHexString: String) {
        var raw = bsHexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255, opacity: 1)
    }
}

// MARK: - App-owned glass presets (stored values remain compatible)

enum BSGlassLevel: Double, CaseIterable, Identifiable {
    case fullyTinted = 0
    case tinted = 0.25
    case standard = 0.5
    case clear = 0.75
    case ultraClear = 1

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .fullyTinted: return .localized("Fully Tinted")
        case .tinted: return .localized("Tinted")
        case .standard: return .localized("Default")
        case .clear: return .localized("Clear")
        case .ultraClear: return .localized("Ultra Clear")
        }
    }

    var detail: String {
        switch self {
        case .fullyTinted: return .localized("Opaque chrome with no material blur.")
        case .tinted: return .localized("A dense surface with a restrained material finish.")
        case .standard: return .localized("Balanced system glass with a readable surface.")
        case .clear: return .localized("Lighter material with a bounded neutral backing.")
        case .ultraClear: return .localized("The lightest app preset, with a readable neutral backing.")
        }
    }

    /// Bounded neutral backing, not blur radius or a system transparency setting.
    var fillOpacity: Double {
        switch self {
        case .fullyTinted: return 1
        case .tinted: return 0.99
        case .standard: return 0.98
        case .clear: return 0.97
        case .ultraClear: return 0.96
        }
    }

    // Legacy preview consumers can keep these dimensionless properties.
    var opacityScale: Double { fillOpacity }
    var blurScale: Double { 1 - rawValue * 0.5 }
}

// MARK: - Shared surface recipes

enum BSSurface {
    static let levelKey = "BatSign.liquidGlassLevel"

    static var level: BSGlassLevel {
        get {
            let raw = UserDefaults.standard.object(forKey: levelKey) as? Double ?? BSGlassLevel.standard.rawValue
            return BSGlassLevel(rawValue: raw) ?? .standard
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: levelKey) }
    }

    static var glassFill: Color { glassFill(at: level) }
    static func glassFill(at level: BSGlassLevel) -> Color { BS.cardFill.opacity(level.fillOpacity) }

    static var glassMaterial: Material { material(at: level) }
    static func material(at level: BSGlassLevel) -> Material {
        switch level {
        case .fullyTinted, .tinted: return .thickMaterial
        case .standard: return .regularMaterial
        case .clear: return .thinMaterial
        case .ultraClear: return .ultraThinMaterial
        }
    }

    static var rim: Color { BS.strokeSoft }
    // Compatibility tokens for old consumers; the shared recipe adds no extra
    // highlight, shadow, gradient, or blur layers.
    static var specular: Color { .clear }
    static var innerShadow: Color { .clear }

    static let radiusGlass: CGFloat = 34
    static let radiusPill: CGFloat = 100
    static let radiusCard: CGFloat = 20
    static let radiusControl: CGFloat = 16
    static let radiusSmall: CGFloat = 12
}

/// All panel, pill and circle surfaces share accessibility and level handling.
/// Material pixels depend on the backdrop; token contrast tests cover the
/// neutral surfaces and opaque fallback, not arbitrary composited glass pixels.
struct BSAccessibleGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(BSSurface.levelKey) private var storedLevel = BSGlassLevel.standard.rawValue

    private var level: BSGlassLevel { BSGlassLevel(rawValue: storedLevel) ?? .standard }
    private var opaque: Bool { reduceTransparency || contrast == .increased || level == .fullyTinted }

    @ViewBuilder
    private var surface: some View {
        if opaque {
            shape.fill(BS.cardFill)
        } else if #available(iOS 26.0, *) {
            // Native regular glass remains the standard recipe. A neutral
            // backing bounds backdrop changes; clear is reserved for the last preset.
            shape.fill(BSSurface.glassFill(at: level))
                .glassEffect(nativeGlass, in: shape)
        } else {
            shape.fill(BSSurface.material(at: level))
                .overlay(shape.fill(BSSurface.glassFill(at: level)))
        }
    }

    @available(iOS 26.0, *)
    private var nativeGlass: Glass {
        let glass: Glass
        switch level {
        case .fullyTinted, .tinted: glass = .regular.tint(BS.cardFill.opacity(0.25))
        case .standard: glass = .regular
        case .clear: glass = .regular.tint(BS.cardFill.opacity(0.08))
        case .ultraClear: glass = .clear
        }
        return interactive ? glass.interactive() : glass
    }

    func body(content: Content) -> some View {
        content
            .background { surface }
            .overlay {
                if interactive || contrast == .increased {
                    shape.strokeBorder(BS.controlStroke, lineWidth: contrast == .increased ? 1.5 : 1)
                        .allowsHitTesting(false)
                } else if #unavailable(iOS 26.0) {
                    shape.strokeBorder(BS.strokeSoft, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Cards keep their quiet divider normally; increased contrast adds a visible
/// boundary without reusing decorative low-opacity hairlines for controls.
struct BSCardBoundaryModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(contrast == .increased ? BS.controlStroke : BS.strokeSoft,
                              lineWidth: contrast == .increased ? 1.5 : 0.5)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func bsGlassPanel(cornerRadius: CGFloat = BSSurface.radiusGlass, interactive: Bool = false) -> some View {
        modifier(BSAccessibleGlassModifier(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), interactive: interactive))
    }

    func bsGlassPill(interactive: Bool = false) -> some View {
        modifier(BSAccessibleGlassModifier(shape: Capsule(), interactive: interactive))
    }
}

struct BSGlassButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, design: .rounded).weight(.semibold))
            .foregroundStyle(BS.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .bsGlassPill(interactive: true)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - Legacy UIKit tab bar

enum BSSurfaceTabBar {
    static func apply() {
        guard #unavailable(iOS 26.0) else { return }
        let opaque = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled || BSSurface.level == .fullyTinted
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = opaque ? nil : UIBlurEffect(style: blurStyle)
        appearance.backgroundColor = opaque ? UIColor(BS.cardFill) : UIColor(BSSurface.glassFill)
        appearance.shadowColor = UIColor(opaque ? BS.controlStroke : BS.strokeSoft)
        appearance.stackedLayoutAppearance.normal.iconColor = UIColor(BS.secondary)
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor(BS.secondary)]
        appearance.stackedLayoutAppearance.selected.iconColor = UIColor(BS.primary)
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor(BS.primary)]
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    private static var blurStyle: UIBlurEffect.Style {
        switch BSSurface.level {
        case .fullyTinted, .tinted: return .systemThickMaterial
        case .standard: return .systemMaterial
        case .clear: return .systemThinMaterial
        case .ultraClear: return .systemUltraThinMaterial
        }
    }
}
