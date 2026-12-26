//
//  InstallationView.swift
//  BatSign
//
//  Created by samara on 3.06.2025.
//

import SwiftUI

// MARK: - View
struct InstallationView: View {
	@AppStorage("BatSign.installationMethod") private var _installationMethod: Int = 0

	private let _installationMethods: [String] = [
		.localized("Fully Local")
	]

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_methodCard()

				Text("The manifest and IPA stay on this iPhone. Fully Local uses an existing TLS identity that iOS already trusts.")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Installation"))
		.onAppear {
			// Older installs may have persisted the removed idevice option.
			// Normalize them to the only supported choice so the settings do not
			// open with an unmatched Picker selection or an empty content area.
			if _installationMethod != 0 {
				_installationMethod = 0
			}
		}
		.animation(.smooth, value: _installationMethod)
	}
}

// MARK: - Cards
private extension InstallationView {
	/// The one method this build still supports. A `Menu` wrapping a `Picker`
	/// rather than `.pickerStyle(.menu)`: the card row needs the icon well and
	/// the trailing value+chevron, and a styled picker will not take a custom
	/// label cleanly. Same construction as `SigningOptionsContent._pickerRow`.
	@ViewBuilder
	func _methodCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Method"))
				.accessibilityAddTraits(.isHeader)

			Menu {
				Picker(selection: $_installationMethod) {
					ForEach(_installationMethods.indices, id: \.description) { index in
						Text(_installationMethods[index]).tag(index)
					}
				} label: {
					Text(.localized("Installation Type"))
				}
			} label: {
				HStack(spacing: 12) {
					Image(systemName: "arrow.down.app")
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(BS.accent)
						.frame(width: 42, height: 42)
						.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
						.accessibilityHidden(true)

					Text(.localized("Installation Type"))
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)

					Spacer(minLength: 8)

					HStack(spacing: 5) {
						Text(_currentMethod)
							.font(.subheadline)
							.foregroundStyle(.secondary)
						Image(systemName: "chevron.up.chevron.down")
							.font(.system(size: 11, weight: .bold))
							.foregroundStyle(.secondary)
					}
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
			}
			.accessibilityLabel(.localized("Installation Type"))
			.accessibilityValue(_currentMethod)
			.bsCard()
		}
	}

	var _currentMethod: String {
		_installationMethods.indices.contains(_installationMethod)
			? _installationMethods[_installationMethod]
			: ""
	}
}
