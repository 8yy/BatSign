//
//  BSExpirationPillView.swift
//  BatSign
//
//  Created by samara on 7.05.2025.
//

import SwiftUI
import UIKit
import NimbleExtensions

// MARK: - Colour → palette

/// Data-supplied colours arrive as raw `Color` values — a repository's
/// `tintColor`, or `Color.expiration(days:)`'s system red/orange/yellow/green
/// and the grey an expired certificate is reported in. The token sheet forbids
/// painting any of those on a surface, but throwing them away outright loses
/// what the sender actually meant. This keeps the *meaning* and drops the hue:
/// what reaches the screen is `BS.danger`, `BS.warning`, `BS.success` or
/// `BS.accent`, never a colour the palette never agreed to.
///
/// `nil` means there was no hue to read — a grey or near-grey, or a colour that
/// would not resolve. Callers fall back to their own neutral.
///
/// Consumers: `BSExpirationPillView` below (certificate expiry) and the eyebrow
/// dot in `SourceNewsCardView`, where a feed's tint becomes one 6 pt dot of
/// brand colour rather than a whole card painted in an unvetted hex.
extension Color {
	func bsPaletteMatch() -> Color? {
		var hue: CGFloat = 0
		var saturation: CGFloat = 0
		var brightness: CGFloat = 0
		var alpha: CGFloat = 0
		// A monochrome colour fails this outright, and one that barely has a
		// hue fails the saturation test — both are the "expired" grey, so both
		// answer nil rather than being guessed at.
		guard UIColor(self).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha),
			saturation > 0.15,
			brightness > 0.15
		else { return nil }

		switch Double(hue) * 360 {
		case 0..<20, 340..<360: return BS.danger
		case 20..<70: return BS.warning
		case 70..<170: return BS.success
		default: return BS.accent
		}
	}
}

// MARK: - View
struct BSExpirationPillView: View {
	let title: String
	let revoked: Bool
	let expiration: Date.ExpirationInfo?

	var body: some View {
		let textLabel = revoked
			? .localized("Revoked")
			: expiration?.formatted ?? title

		let hasWarning = revoked || expiration != nil

		Text(textLabel)
			.fixedSize(horizontal: false, vertical: true)
			.font(.caption.weight(.bold))
			.textCase(hasWarning ? nil : .uppercase)
			.foregroundStyle(_foreground(hasWarning))
			.padding(.horizontal, 12)
			.frame(minHeight: 30)
			.background(_background(hasWarning))
			.clipShape(Capsule())
	}

	/// Filled states use the palette's opaque, contrast-paired status fills.
	/// Neutral states keep readable text on a chip surface.
	private func _foreground(_ hasWarning: Bool) -> Color {
		guard hasWarning else { return BS.accentText }
		if revoked { return BS.onAccent }
		return _resolvedExpiration == nil ? BSStore.secondary : BS.onAccent
	}

	private var _resolvedExpiration: Color? {
		guard let color = expiration?.color else { return nil }
		var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
		guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha),
			saturation > 0.15, brightness > 0.15 else { return nil }
		switch Double(hue) * 360 {
		case 0..<20, 340..<360: return BS.dangerFill
		case 20..<70: return BS.warningFill
		case 70..<170: return BS.successFill
		default: return BS.accent
		}
	}

	@ViewBuilder
	private func _background(_ hasWarning: Bool) -> some View {
		if revoked {
			Capsule().fill(BS.dangerFill)
		} else if let match = _resolvedExpiration {
			Capsule().fill(match)
		} else if hasWarning {
			// Expired. Grey under white was unreadable, and the muted fact of
			// it should not wear the alarm colour — a chip with label-grey text
			// says "spent" without shouting.
			Capsule().fill(BS.chipFill)
		} else if #available(iOS 26.0, *) {
			Color.clear.glassEffect(.regular.interactive(), in: Capsule())
		} else {
			Capsule().fill(BS.chipFill)
		}
	}
}
