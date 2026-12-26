//
//  SigningOptionsDylibSharedView.swift
//  BatSign
//
//  Created by samara on 19.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// The dylibs inside the app bundle, each one keepable-or-strippable through
/// `SigningToggleCellView` and the `disInjectionFiles` list.
///
/// Read-only: `_loadDylibs` uses the bounded Foundation `MachOReader`
/// for the bundle's load commands and splits them
/// into the `@rpath` / `@executable_path` rows this screen shows and the
/// required system dylibs it counts but hides. With `options == nil` — the
/// read-only push from the Library info sheet — the card is disabled, exactly
/// as the old `Section.disabled` made it.
struct SigningDylibView: View {
	@State private var _dylibs: [String] = []
	@State private var _hiddenDylibCount: Int = 0

	var app: AppInfoPresentable
	@Binding var options: Options?

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(spacing: 0) {
					if _dylibs.isEmpty {
						_emptyBlock(
							icon: "cpu",
							message: .localized("No injectable dylibs found in this app.")
						)
					} else {
						ForEach(Array(_dylibs.enumerated()), id: \.element) { index, dylib in
							if index > 0 {
								_hairline()
							}
							SigningToggleCellView(
								title: dylib,
								options: $options,
								arrayKeyPath: \.disInjectionFiles
							)
						}
					}
				}
				.bsCard(cornerRadius: BS.radiusCard)
				.disabled(options == nil)

				VStack(alignment: .leading, spacing: 8) {
					BSSectionHeader(title: .localized("Hidden"))
						.accessibilityAddTraits(.isHeader)

					Text(verbatim: .localized("%lld required system dylibs not shown.", arguments: _hiddenDylibCount))
						.font(.caption)
						.foregroundStyle(BSStore.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.horizontal, 4)
				}
			}
			.padding(.horizontal, 16)
			.padding(.top, 14)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.bsScreen()
		.navigationTitle(.localized("Dylibs"))
		.onAppear(perform: _loadDylibs)
	}
}

// MARK: - Extension: View
extension SigningDylibView {
	private func _loadDylibs() {
		_dylibs = []
		_hiddenDylibCount = 0
		guard let path = Storage.shared.getAppDirectory(for: app),
			let bundle = Bundle(url: path), !bundle.exec.isEmpty else { return }

		let allDylibs = MachOReader.dylibs(forExecutableAt: path.appendingPathComponent(bundle.exec))

		_dylibs = allDylibs.filter { $0.hasPrefix("@rpath") || $0.hasPrefix("@executable_path") }
		_hiddenDylibCount = allDylibs.count - _dylibs.count
	}

	/// The editorial empty block — on the card, never a system placeholder.
	@ViewBuilder
	private func _emptyBlock(icon: String, message: String) -> some View {
		VStack(spacing: 8) {
			Image(systemName: icon)
				.font(.system(size: 22, weight: .regular))
				.foregroundStyle(BSStore.tertiary)
				.accessibilityHidden(true)
			Text(verbatim: message)
				.font(.caption)
				.foregroundStyle(BSStore.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 18)
		.padding(.horizontal, 16)
		.accessibilityElement(children: .combine)
	}

	/// Half-point hairline between toggle rows — not a `Divider`.
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}
}
