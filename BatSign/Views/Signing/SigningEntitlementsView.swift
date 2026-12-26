//
//  SigningEntitlementsView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// The entitlements-file picker for one signing job.
///
/// Either there is a stored file, shown by name and removable, or there is a
/// row that opens the importer and stores what comes back under
/// `BatSignEntitlement`. The removal used to live behind
/// a `swipeActions` on a `List` row — in a card there is no swipe, so the
/// trash is on the row itself and in its context menu, and the delete still
/// goes through `FileManager.deleteStored` and clears the binding exactly as
/// before.
struct SigningEntitlementsView: View {
	@State private var _isAddingPresenting = false

	@Binding var bindingValue: URL?

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(spacing: 0) {
					if let ent = bindingValue {
						_fileRow(ent)
					} else {
						_selectRow()
					}
				}
				.bsCard(cornerRadius: BS.radiusCard)
			}
			.padding(.horizontal, 16)
			.padding(.top, 14)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.bsScreen()
		.navigationTitle(.localized("Entitlements"))
		.navigationBarTitleDisplayMode(.inline)
		.sheet(isPresented: $_isAddingPresenting) {
			FileImporterRepresentableView(
				allowedContentTypes:  [.xmlPropertyList, .propertyList, .entitlements],
				onDocumentsPicked: { urls in
					guard let selectedFileURL = urls.first else { return }

					FileManager.default.moveAndStore(selectedFileURL, with: "BatSignEntitlement") { url in
						bindingValue = url
					}
				}
			)
			.ignoresSafeArea()
		}
	}
}

// MARK: - Extension: View
extension SigningEntitlementsView {
	/// The stored file: name, and the one action the row carries.
	@ViewBuilder
	private func _fileRow(_ ent: URL) -> some View {
		HStack(spacing: 12) {
			Image(systemName: "checklist")
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			Text(ent.lastPathComponent)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(1)

			Spacer(minLength: 8)

			Button(role: .destructive) {
				BSHaptics.error()
				_delete(ent)
			} label: {
				Image(systemName: "trash")
					.font(.system(size: 15, weight: .semibold))
					.foregroundStyle(BS.danger)
					.frame(width: 34, height: 34)
					.background(BS.danger.opacity(0.12), in: Circle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(.localized("Delete"))
			.accessibilityValue(ent.lastPathComponent)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.contextMenu {
			Button(role: .destructive) {
				_delete(ent)
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
		.accessibilityElement(children: .contain)
	}

	/// The empty row: the one way in.
	@ViewBuilder
	private func _selectRow() -> some View {
		Button {
			BSHaptics.tap()
			_isAddingPresenting = true
		} label: {
			HStack(spacing: 12) {
				Image(systemName: "plus")
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(BS.accent)
					.frame(width: 42, height: 42)
					.background(
						BS.accent.opacity(0.12),
						in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					)
					.accessibilityHidden(true)

				Text(.localized("Select entitlements file"))
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)

				Spacer(minLength: 8)

				Image(systemName: "chevron.right")
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(.tertiary)
					.accessibilityHidden(true)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 14)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(.localized("Select entitlements file"))
		.accessibilityHint(.localized("Opens Files to choose an entitlements file."))
	}

	/// Removal, unchanged: the stored copy goes, the binding clears.
	private func _delete(_ ent: URL) {
		FileManager.default.deleteStored(ent) { _ in
			bindingValue = nil
		}
	}
}
