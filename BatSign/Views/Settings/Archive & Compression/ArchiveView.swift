//
//  ArchiveView.swift
//  BatSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import Zip
import NimbleViews

// MARK: - View
struct ArchiveView: View {
	@AppStorage(CompressionMode.storageKey) private var _mode: Int = CompressionMode.stored.rawValue
	@AppStorage("BatSign.useShareSheetForArchiving") private var _useShareSheet: Bool = false

	private var _selected: CompressionMode {
		CompressionMode(rawValue: _mode) ?? .turbo
	}

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_compressionCard()
				_shareSheetCard()
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Archive & Compression"))
	}
}

// MARK: - Cards
private extension ArchiveView {
	/// The four presets and the trade-off of the one selected. The detail line
	/// sits under the card rather than in it — it is the picker's explanation,
	/// not a row of its own, and it changes the moment the selection does.
	@ViewBuilder
	func _compressionCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Archiving"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				Menu {
					Picker(selection: $_mode) {
						ForEach(CompressionMode.pickerOrder) { mode in
							Text(mode.label).tag(mode.rawValue)
						}
					} label: {
						Text(.localized("Compression"))
					}
				} label: {
					HStack(spacing: 12) {
						Image(systemName: "archivebox")
							.font(.system(size: 17, weight: .semibold))
							.foregroundStyle(BS.accent)
							.frame(width: 42, height: 42)
							.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
							.accessibilityHidden(true)

						Text(.localized("Compression"))
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(.primary)

						Spacer(minLength: 8)

						HStack(spacing: 5) {
							Text(_selected.label)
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
				.accessibilityLabel(.localized("Compression"))
				.accessibilityValue(_selected.label)
			}
			.bsCard()

			Text(_selected.detail)
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}

	@ViewBuilder
	func _shareSheetCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Exporting"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				HStack(spacing: 12) {
					Image(systemName: "square.and.arrow.up")
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(BS.accent)
						.frame(width: 42, height: 42)
						.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
						.accessibilityHidden(true)

					Text(.localized("Show Sheet when Exporting"))
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)

					Spacer(minLength: 8)

					Toggle(.localized("Show Sheet when Exporting"), isOn: $_useShareSheet)
						.labelsHidden()
						.tint(BS.accent)
						.accessibilityValue(_useShareSheet ? .localized("On") : .localized("Off"))
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.accessibilityElement(children: .contain)
			}
			.bsCard()

			Text(.localized("Toggling show sheet will present a share sheet after exporting to your files."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}
}
