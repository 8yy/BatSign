//
//  SigningAppPropertiesView.swift
//  BatSign
//
//  Created by samara on 17.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// One value, one field, one Save — the editor behind Name, Identifier and
/// Version.
///
/// Same contract as before: `text` starts at `initialValue`, the Save item is
/// disabled while the text still equals it, and committing writes through
/// `bindingValue` and dismisses. Only the chrome moved — the list form is now
/// a card on the Bat ground, and the toolbar action is a plain confirmation
/// item.
struct SigningPropertiesView: View {
	@Environment(\.dismiss) var dismiss

	@State private var text: String = ""

	var saveButtonDisabled: Bool {
		text == initialValue
	}

	var title: String
	var initialValue: String
	@Binding var bindingValue: String?

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(spacing: 0) {
					HStack(spacing: 12) {
						Image(systemName: _icon)
							.font(.system(size: 17, weight: .semibold))
							.foregroundStyle(BS.accent)
							.frame(width: 42, height: 42)
							.background(
								BS.accent.opacity(0.12),
								in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
							)
							.accessibilityHidden(true)

						TextField(initialValue, text: $text)
							.textInputAutocapitalization(.none)
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(.primary)
							.accessibilityLabel(title)
					}
					.padding(.horizontal, 16)
					.padding(.vertical, 12)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.bsCard(cornerRadius: BS.radiusCard)
			}
			.padding(.horizontal, 16)
			.padding(.top, 14)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.scrollDismissesKeyboard(.interactively)
		.bsScreen()
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .confirmationAction) {
				Button {
					guard !saveButtonDisabled else { return }
					BSHaptics.success()
					bindingValue = text
					dismiss()
				} label: {
					Text(.localized("Save"))
						.font(.subheadline.weight(.semibold))
				}
				.disabled(saveButtonDisabled)
				.accessibilityLabel(.localized("Save"))
			}
		}
		.onAppear {
			text = initialValue
		}
	}

	/// The icon well that matches the value being edited — the same three the
	/// signing sheet's identity rows wear, so the push and its editor agree.
	private var _icon: String {
		switch title {
		case .localized("Name"): return "character.cursor.ibeam"
		case .localized("Identifier"): return "person.text.rectangle"
		case .localized("Version"): return "number"
		default: return "pencil"
		}
	}
}
