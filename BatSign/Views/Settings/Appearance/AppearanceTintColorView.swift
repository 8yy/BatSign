//
//  AppearanceTintColorView.swift
//  BatSign
//
//  Created by samara on 14.06.2025.
//

import SwiftUI
import UIKit

// MARK: - View
struct AppearanceTintColorView: View {
	@AppStorage("BatSign.userTintColor") private var _selectedColorHex: String = "#848ef9"
	private let _tintOptions: [(name: String, hex: String)] = [
		("Default", 		"#848ef9"),
		("V2", 				"#B496DC"),
		("Berry",   		"#ff7a83"),
		("Cool Blue", 		"#4161F1"),
		("Fuchsia", 		"#FF00FF"),
		("Protokolle", 		"#4CD964"),
		("Aidoku", 			"#FF2D55"),
		("Clock", 			"#FF9500"),
		("Peculiar", 		"#4860e8"),
		("Very Peculiar", 	"#5394F7"),
		("Emily",			"#e18aab")
	]

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				VStack(alignment: .leading, spacing: WSSpacing.sm) {
					BSSectionHeader(title: .localized("Presets"))
						.accessibilityAddTraits(.isHeader)

					ScrollView(.horizontal, showsIndicators: false) {
						LazyHGrid(rows: [GridItem(.fixed(100))], spacing: 12) {
							ForEach(_tintOptions, id: \.hex) { option in
								_option(option)
							}
						}
						.padding(.trailing, WSSpacing.screenPadding)
					}
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Accent Color"))
		.onChange(of: _selectedColorHex) { value in
			UIApplication.topViewController()?.view.window?.tintColor = UIColor(Color(hex: value))
		}
	}
}

// MARK: - Rows
private extension AppearanceTintColorView {
	/// One preset: the swatch it applies, its name, and the mark that says it
	/// is the one in use. The selected stroke is drawn from the option's own
	/// colour so the frame reads as the tint arriving, not as a generic focus.
	@ViewBuilder
	func _option(_ option: (name: String, hex: String)) -> some View {
		let color = Color(hex: option.hex)
		let isSelected = _selectedColorHex == option.hex

		Button {
			withAnimation(.easeInOut(duration: 0.18)) {
				_selectedColorHex = option.hex
			}
		} label: {
			VStack(spacing: 8) {
				Circle()
					.fill(color)
					.frame(width: 30, height: 30)
					.overlay(
						Circle()
							.strokeBorder(BS.stroke, lineWidth: 2)
					)

				Text(option.name)
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
			.frame(width: 120, height: 100)
			.background(BS.cardFill)
			.clipShape(RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous))
			.overlay(
				RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous)
					.strokeBorder(isSelected ? color : .clear, lineWidth: 2)
			)
			.overlay(alignment: .topTrailing) {
				if isSelected {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 18, weight: .semibold))
						.foregroundStyle(color)
						.padding(8)
						.accessibilityHidden(true)
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text(option.name))
			.accessibilityValue(isSelected ? Text("Selected") : Text("Not selected"))
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}
