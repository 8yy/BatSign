//
//  ConfigurationDictAddView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI

// MARK: - View
/// Add one replacement-rule entry. Writes through the same dictionary binding
/// and persists through `OptionsManager.saveOptions()` — but before it writes,
/// it validates: both sides trimmed, key length capped, and no silent
/// overwrite of an existing rule — the collision surfaces as an inline
/// `BSAlertRow` instead of clobbering what was already there.
struct ConfigurationDictAddView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _newKey = ""
	@State private var _newValue = ""
	@State private var _error: String?

	var saveButtonDisabled: Bool {
		_newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			|| _newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	@Binding var dataDict: [String: String]

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(alignment: .leading, spacing: 12) {
					BSSectionHeader(title: .localized("Rule"))

					VStack(alignment: .leading, spacing: 14) {
						if let error = _error {
							BSAlertRow(error, onDismiss: { _error = nil })
						}

						_field(
							.localized("Value"),
							.localized("e.g. com.example.app"),
							text: $_newKey
						)

						_hairline()

						_field(
							.localized("Replacement"),
							.localized("e.g. com.example.app.modified"),
							text: $_newValue
						)
					}
					.padding(16)
					.bsCard()
				}
			}
			.padding(16)
		}
		.bsScreen()
		.navigationTitle(.localized("New"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .confirmationAction) {
				Button(.localized("Save")) {
					_save()
				}
				.disabled(saveButtonDisabled)
			}
		}
		.onChange(of: _newKey) { _ in
			_error = nil
		}
		.onChange(of: _newValue) { _ in
			_error = nil
		}
	}

	// MARK: Save

	private func _save() {
		let key = _newKey.trimmingCharacters(in: .whitespacesAndNewlines)
		let value = _newValue.trimmingCharacters(in: .whitespacesAndNewlines)

		if key.count > 128 {
			_error = String.localized("Keep the value under 128 characters.")
			BSHaptics.error()
			return
		}
		if value.count > 512 {
			_error = String.localized("Keep the replacement under 512 characters.")
			BSHaptics.error()
			return
		}
		if dataDict[key] != nil {
			_error = String.localized("A rule for “%@” already exists.", arguments: key)
			BSHaptics.error()
			return
		}

		dataDict[key] = value
		OptionsManager.shared.saveOptions()
		BSHaptics.success()
		dismiss()
	}
}

// MARK: - Field
private extension ConfigurationDictAddView {
	@ViewBuilder
	func _field(_ title: String, _ placeholder: String, text: Binding<String>) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(title)
				.font(.subheadline.weight(.medium))
			TextField(placeholder, text: text)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.padding(12)
				.background(BS.chipFill, in: RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous))
				.overlay(
					RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
						.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
				)
		}
	}

	/// Rows inside a card are separated by a half-point hairline, not by the
	/// system's full-weight `Divider`.
	func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.horizontal, 4)
	}
}
