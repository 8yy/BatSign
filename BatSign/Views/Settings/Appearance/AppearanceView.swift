//
//  AppearanceView.swift
//  BatSign
//

import SwiftUI
import UIKit

struct AppearanceView: View {
	@Environment(\.dynamicTypeSize) private var _dynamicTypeSize
	@Environment(\.colorSchemeContrast) private var _contrast
	@Environment(\.accessibilityReduceTransparency) private var _reduceTransparency
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@AppStorage("BatSign.userInterfaceStyle") private var _style = UIUserInterfaceStyle.unspecified.rawValue
	@AppStorage("BatSign.liquidGlassLevel") private var _glassLevel = BSGlassLevel.standard.rawValue
	@AppStorage("islandSkin") private var _islandSkin = "pixel"

	private var _styleBinding: Binding<Int> {
		Binding(
			get: { UIUserInterfaceStyle(rawValue: _style)?.rawValue ?? 0 },
			set: { BSAppearanceStyle.stored = $0 }
		)
	}

	private var _levelBinding: Binding<BSGlassLevel> {
		Binding(
			get: { BSGlassLevel(rawValue: _glassLevel) ?? .standard },
			set: { _glassLevel = $0.rawValue }
		)
	}

	var body: some View {
		Form {
			Section {
				LazyVGrid(columns: _themeColumns, spacing: 12) {
					_themeChoice(.unspecified, title: "System")
					_themeChoice(.light, title: "Light")
					_themeChoice(.dark, title: "Dark")
				}
				.padding(.vertical, 8)
			} header: {
				Text(.localized("Theme"))
			} footer: {
				Text(.localized("System follows your device’s appearance, including its schedule."))
			}
			.listRowBackground(BS.cardFill)

			Section {
				AppearanceTintColorControls()
			} header: {
				Text(.localized("Accent Color"))
			} footer: {
				Text(.localized("Your chosen color is kept. BatSign adjusts its brightness for readable buttons, links, and selection marks in each appearance."))
			}
			.listRowBackground(BS.cardFill)

			Section {
				ForEach(BSGlassLevel.allCases) { level in
					BSGlassLevelRow(level: level, selected: _levelBinding)
				}
			} header: {
				Text(.localized("Liquid Glass"))
			} footer: {
				Text(.localized("Reduce Transparency takes priority over the glass preset."))
			}
			.listRowBackground(BS.cardFill)

			Section {
				Picker(.localized("Dynamic Island Skin"), selection: $_islandSkin) {
					Text(.localized("Pixel Bat (default)")).tag("pixel")
					Text(.localized("Winged Bat")).tag("bat")
					Text(.localized("Minimal")).tag("minimal")
					Text(.localized("Block Press")).tag("block")
				}
				if !_hasLiveActivityExtension {
					Label(.localized("Live Activity is unavailable in this signed build. Its extension needs a matching provisioning profile."), systemImage: "info.circle")
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
			} header: {
				Text(.localized("Live Activity"))
			}
			.listRowBackground(BS.cardFill)

			Section {
				_status("Increase Contrast", enabled: _contrast == .increased)
				_status("Reduce Transparency", enabled: _reduceTransparency)
				_status("Reduce Motion", enabled: _reduceMotion)
			} header: {
				Text(.localized("System Accessibility"))
			} footer: {
				Text(.localized("These settings are managed in iOS Settings → Accessibility → Display & Text Size or Motion. BatSign follows them automatically."))
			}
			.listRowBackground(BS.cardFill)
			.accessibilityIdentifier("appearance.system-summary")
		}
		.formStyle(.grouped)
		.scrollContentBackground(.hidden)
		.background(BS.groupedScreen.ignoresSafeArea())
		.tint(BS.accentText)
		.navigationTitle(.localized("Appearance"))
		.navigationBarTitleDisplayMode(.inline)
		.accessibilityIdentifier("appearance.form")
	}

	private var _themeColumns: [GridItem] {
		_dynamicTypeSize.isAccessibilitySize
			? [GridItem(.flexible())]
			: [GridItem(.adaptive(minimum: 80), spacing: 12)]
	}

	private var _hasLiveActivityExtension: Bool {
		(Bundle.main.builtInPlugInsURL.flatMap {
			try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
		} ?? []).contains { $0.pathExtension == "appex" && $0.lastPathComponent.contains("LiveActivity") }
	}

	private func _status(_ title: String, enabled: Bool) -> some View {
		LabeledContent {
			Text(enabled ? String.localized("On") : String.localized("Off"))
				.foregroundStyle(.secondary)
		} label: {
			Text(.localized(title))
		}
	}

	private func _themeChoice(_ style: UIUserInterfaceStyle, title: String) -> some View {
		let selected = _styleBinding.wrappedValue == style.rawValue
		return Button {
			guard !selected else { return }
			BSHaptics.tap()
			_styleBinding.wrappedValue = style.rawValue
		} label: {
			VStack(spacing: 10) {
				BSThemePreview(style: style)
					.frame(height: 94)
					.accessibilityHidden(true)
				Text(.localized(title))
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.fixedSize(horizontal: false, vertical: true)
				Image(systemName: selected ? "checkmark.circle.fill" : "circle")
					.font(.body)
					.foregroundStyle(selected ? BS.accentText : BS.secondary)
					.accessibilityHidden(true)
			}
			.padding(8)
			.frame(maxWidth: .infinity, minHeight: 44)
			.background(BS.chipFill, in: RoundedRectangle(cornerRadius: BS.radiusSmall))
			.overlay {
				RoundedRectangle(cornerRadius: BS.radiusSmall)
					.strokeBorder(selected ? BS.accentText : BS.controlStroke, lineWidth: selected ? 2 : 1)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(.localized(title))
		.accessibilityValue(selected ? String.localized("Selected") : String.localized("Not selected"))
		.accessibilityHint(.localized("Changes the app’s appearance"))
		.accessibilityAddTraits(selected ? .isSelected : [])
		.accessibilityIdentifier("appearance.theme.\(title.lowercased())")
	}
}

/// Decorative miniature only; the button carries the accessible name and state.
private struct BSThemePreview: View {
	let style: UIUserInterfaceStyle

	var body: some View {
		HStack(spacing: 0) {
			if style != .dark { _half(dark: false) }
			if style != .light { _half(dark: true) }
		}
		.clipShape(RoundedRectangle(cornerRadius: 9))
		.overlay {
			RoundedRectangle(cornerRadius: 9).strokeBorder(BS.controlStroke, lineWidth: 1)
		}
	}

	private func _half(dark: Bool) -> some View {
		VStack(alignment: .leading, spacing: 7) {
			Capsule().fill(dark ? Color.white : Color.black).frame(width: 18, height: 4)
			RoundedRectangle(cornerRadius: 4)
				.fill(dark ? Color(bsHex: BSAppearancePalette.darkCardHex) : Color.white)
				.frame(height: 24)
			Capsule().fill(dark ? Color(white: 0.65) : Color(white: 0.35)).frame(height: 4)
			Capsule().fill(BS.accent).frame(width: 20, height: 7)
			Spacer(minLength: 0)
		}
		.padding(10)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(dark ? Color.black : Color.white)
	}
}

private struct BSGlassLevelRow: View {
	let level: BSGlassLevel
	@Binding var selected: BSGlassLevel

	private var isSelected: Bool { selected == level }

	var body: some View {
		Button {
			guard !isSelected else { return }
			BSHaptics.tap()
			selected = level
		} label: {
			HStack(spacing: 12) {
				_preview.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) {
					Text(level.label)
						.font(.body.weight(.semibold))
						.foregroundStyle(.primary)
					Text(level.detail)
						.font(.footnote)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 4)
				if isSelected {
					Image(systemName: "checkmark")
						.font(.body.weight(.semibold))
						.foregroundStyle(BS.accentText)
				}
			}
			.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(level.label)
		.accessibilityValue(isSelected ? String.localized("Selected") : String.localized("Not selected"))
		.accessibilityHint(level.detail)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
		.accessibilityIdentifier("appearance.glass.\(level.rawValue)")
	}

	private var _preview: some View {
		ZStack {
			LinearGradient(colors: [.blue, .purple, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
			Capsule()
				.fill(BSSurface.glassFill(at: level))
				.padding(4)
		}
		.frame(width: 44, height: 30)
		.clipShape(Capsule())
		.overlay(Capsule().strokeBorder(BS.controlStroke, lineWidth: 1))
	}
}
