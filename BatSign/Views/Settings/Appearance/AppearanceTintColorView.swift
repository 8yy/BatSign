//
//  AppearanceTintColorView.swift
//  BatSign
//

import SwiftUI
import UIKit

/// Kept as a standalone destination for any existing callers; Appearance embeds
/// these same controls directly, without an intermediary settings page.
struct AppearanceTintColorView: View {
	var body: some View {
		Form {
			Section {
				AppearanceTintColorControls()
			} footer: {
				Text(.localized("Your original color is preserved. Display colors adapt for contrast in light and dark appearances."))
			}
			.listRowBackground(BS.cardFill)
		}
		.scrollContentBackground(.hidden)
		.background(BS.screen.ignoresSafeArea())
		.tint(BS.accentText)
		.navigationTitle(.localized("Accent Color"))
	}
}

struct AppearanceTintColorControls: View {
	@Environment(\.colorScheme) private var _colorScheme
	// Empty is a read-only fallback for an absent preference, not a new default
	// written to storage. The palette resolves absence to the app's existing blue.
	@AppStorage("BatSign.userTintColor") private var _selectedColorHex = ""

	private let _options: [(name: String, rgb: UInt32)] = [
		("Blue", 0x0088FF),
		("Purple", 0x7856D8),
		("Rose", 0xC93667),
		("Orange", 0xBF5700),
		("Green", 0x267C43),
		("Teal", 0x007D86)
	]

	private var _selectedRGB: UInt32? {
		var hex = _selectedColorHex.trimmingCharacters(in: .whitespacesAndNewlines)
		if hex.hasPrefix("#") { hex.removeFirst() }
		guard hex.count == 6 else { return nil }
		return UInt32(hex, radix: 16)
	}

	private var _customColor: Binding<Color> {
		Binding(
			get: {
				Color(bsHex: _selectedRGB ?? 0x0088FF)
			},
			set: { color in
				// Resolve and convert to sRGB. Keep the user's valid chosen RGB, not
				// the contrast-adjusted display role, and never save failed conversion.
				let traits = UITraitCollection(userInterfaceStyle: _colorScheme == .dark ? .dark : .light)
				let resolved = UIColor(color).resolvedColor(with: traits)
				guard let space = CGColorSpace(name: CGColorSpace.sRGB),
					  let converted = resolved.cgColor.converted(to: space, intent: .defaultIntent, options: nil),
					  let components = converted.components, components.count >= 3,
					  components.prefix(3).allSatisfy({ $0.isFinite }) else { return }
				let rgb = components.prefix(3).map { Int((min(1, max(0, $0)) * 255).rounded()) }
				_selectedColorHex = String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])
			}
		)
	}

	var body: some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 10)], spacing: 10) {
			ForEach(_options, id: \.rgb) { option in
				_option(option)
			}
		}
		.padding(.vertical, 8)

		ColorPicker(.localized("Custom Color"), selection: _customColor, supportsOpacity: false)
			.accessibilityHint(.localized("Choose an accent color. Its display brightness adapts for contrast."))
			.accessibilityIdentifier("appearance.tint.custom")

		HStack(spacing: 12) {
			Image(systemName: "checkmark")
				.font(.body.weight(.semibold))
				.foregroundStyle(BS.onAccent)
				.frame(width: 44, height: 44)
				.background(BS.accent, in: RoundedRectangle(cornerRadius: BS.radiusSmall))
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 3) {
				Text(.localized("Accent Preview"))
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(BS.accentText)
				Text(.localized("Buttons and readable highlights"))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 4)
		.accessibilityElement(children: .combine)
	}

	private func _option(_ option: (name: String, rgb: UInt32)) -> some View {
		let selected = (_selectedRGB ?? 0x0088FF) == option.rgb
		let display = Color(uiColor: BS.accentUIColor(for: String(format: "#%06X", option.rgb)))
		return Button {
			guard !selected else { return }
			BSHaptics.tap()
			_selectedColorHex = String(format: "#%06X", option.rgb)
		} label: {
			VStack(spacing: 7) {
				Circle()
					.fill(display)
					.frame(width: 30, height: 30)
					.overlay {
						if selected {
							Image(systemName: "checkmark")
								.font(.caption.weight(.bold))
								.foregroundStyle(Color.white)
						}
					}
				Text(.localized(option.name))
					.font(.caption.weight(.medium))
					.foregroundStyle(.primary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.padding(8)
			.frame(maxWidth: .infinity, minHeight: 72)
			.background(BS.chipFill, in: RoundedRectangle(cornerRadius: BS.radiusSmall))
			.overlay {
				RoundedRectangle(cornerRadius: BS.radiusSmall)
					.strokeBorder(selected ? BS.accentText : BS.controlStroke, lineWidth: selected ? 2 : 1)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(.localized(option.name))
		.accessibilityValue(selected ? String.localized("Selected") : String.localized("Not selected"))
		.accessibilityAddTraits(selected ? .isSelected : [])
		.accessibilityIdentifier("appearance.tint.preset.\(option.name.lowercased())")
	}
}
