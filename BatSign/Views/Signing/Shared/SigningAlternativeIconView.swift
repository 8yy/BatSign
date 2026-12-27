//
//  SigningAppAlternativeIconView.swift
//  BatSign
//
//  Created by samara on 18.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// The alternate-icon chooser, as a sheet from the signing header and as a
/// push from the Library info sheet.
///
/// Behaviour is untouched: `_loadAlternateIcons` still reads
/// `CFBundleAlternateIcons` out of the bundle's Info.plist, tapping a row
/// assigns that icon to `appIcon` and dismisses, and the rows are inert while
/// `isModifing` is false — which is how the Library's read-only push calls it.
/// The `List` behind them is now a card of rows on the Bat ground, and the
/// row that is currently picked carries the accent checkmark.
struct SigningAlternativeIconView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _alternateIcons: [(name: String, path: String)] = []

	var app: AppInfoPresentable
	@Binding var appIcon: UIImage?
	@Binding var isModifing: Bool

	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					VStack(spacing: 0) {
						if _alternateIcons.isEmpty {
							_emptyBlock(
								icon: "app.dashed",
								message: .localized("No Icons Found.")
							)
						} else {
							ForEach(Array(_alternateIcons.enumerated()), id: \.element.name) { index, icon in
								if index > 0 {
									_hairline()
								}
								_iconRow(icon)
							}
						}
					}
					.bsCard(cornerRadius: BS.radiusCard)
					.disabled(!isModifing)
				}
				.padding(.horizontal, 16)
				.padding(.top, 14)
				.padding(.bottom, 20)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.bsScreen()
			.onAppear(perform: _loadAlternateIcons)
			.navigationTitle(.localized("Alternative Icons"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				if isModifing {
					ToolbarItem(placement: .topBarTrailing) {
						Button {
							BSHaptics.tap()
							dismiss()
						} label: {
							Image(systemName: "xmark")
						}
						.accessibilityLabel(.localized("Close"))
					}
				}
			}
		}
	}
}

// MARK: - Extension: View
extension SigningAlternativeIconView {
	/// One icon: artwork, name, and the checkmark when it is the one already
	/// assigned to this signing job.
	@ViewBuilder
	private func _iconRow(_ icon: (name: String, path: String)) -> some View {
		let image = _iconUrl(icon.path)

		Button {
			BSHaptics.tap()
			appIcon = image
			dismiss()
		} label: {
			HStack(spacing: 12) {
				if let image {
					Image(uiImage: image)
						.appIconStyle(size: 32)
				}

				Text(icon.name)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)

				Spacer(minLength: 8)

				if _isSelected(image) {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(BS.accentText)
						.accessibilityHidden(true)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(!isModifing)
		.accessibilityLabel(icon.name)
		.accessibilityValue(_isSelected(image) ? .localized("Selected") : .localized("Not selected"))
	}

	/// Whether this row's artwork is what `appIcon` currently holds. The
	/// lists here are a handful of entries, so the comparison is a plain
	/// PNG-equality check rather than a cache.
	private func _isSelected(_ image: UIImage?) -> Bool {
		guard let current = appIcon, let image else { return false }
		return current.pngData() == image.pngData()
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

	/// Half-point hairline between rows — not a `Divider`.
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}

	private func _iconUrl(_ path: String) -> UIImage? {
		guard let app = Storage.shared.getAppDirectory(for: app) else {
			return nil
		}
		return UIImage(contentsOfFile: app.appendingPathComponent(path).relativePath)?.resizeToSquare()
	}

	private func _loadAlternateIcons() {
		guard let appDirectory = Storage.shared.getAppDirectory(for: app) else { return }

		let infoPlistPath = appDirectory.appendingPathComponent("Info.plist")
		guard
			let infoPlist = NSDictionary(contentsOf: infoPlistPath),
			let iconDict = infoPlist["CFBundleIcons"] as? [String: Any],
			let alternateIconsDict = iconDict["CFBundleAlternateIcons"] as? [String: [String: Any]]
		else {
			return
		}

		_alternateIcons = alternateIconsDict.compactMap { (name, details) in
			if let files = details["CFBundleIconFiles"] as? [String], let path = files.first {
				return (name, path)
			}
			return nil
		}
	}
}
