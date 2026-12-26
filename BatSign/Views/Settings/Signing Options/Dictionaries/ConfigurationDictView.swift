//
//  ConfigurationDictView.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI

// MARK: - View
/// One replacement-rule dictionary (Display Names or Identifiers).
///
/// Full CRUD on one surface: each entry is an editable card — the key and its
/// replacement as text fields with local drafts — so a rule can be retargeted
/// without delete-and-retype, and the trash (on the row and in its context
/// menu) replaces the swipe-to-delete the old `List` row carried, because a
/// card surface has no swipe. "+" in the toolbar still adds through the add
/// sheet, and every mutation flushes through `OptionsManager.saveOptions()`.
struct ConfigurationDictView: View {
	@State private var _isAddingPresenting = false
	@State private var _error: (key: String, message: String)?

	var title: String
	@Binding var dataDict: [String: String]

	private var _entries: [(key: String, value: String)] {
		dataDict.sorted(by: { $0.key < $1.key })
	}

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 12) {
				if _entries.isEmpty {
					_emptyCard()
				} else {
					VStack(spacing: 10) {
						ForEach(_entries, id: \.key) { entry in
							_entryCard(
								originalKey: entry.key,
								originalValue: entry.value,
								errorMessage: _error?.key == entry.key ? _error?.message : nil
							)
						}
					}
				}
			}
			.padding(16)
		}
		.bsScreen()
		.navigationTitle(title)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				BSCornerButton(glyph: .plus, label: .localized("Add Rule")) {
					_error = nil
					_isAddingPresenting = true
				}
			}
		}
		.navigationDestination(isPresented: $_isAddingPresenting) {
			ConfigurationDictAddView(dataDict: $dataDict)
		}
	}
}

// MARK: - Entry card

/// One rule, editable in place. The drafts are view state keyed to the
/// original key's identity — a rename swaps the key inside `dataDict`, which
/// gives ForEach a new id, which rebuilds this card on the saved values.
private struct _DictEntryCard: View {
	let originalKey: String
	let originalValue: String
	let errorMessage: String?
	let onSave: (_DictEntryDraft) -> Void
	let onDelete: () -> Void
	let onDismissError: () -> Void

	@State private var key: String
	@State private var value: String

	init(
		originalKey: String,
		originalValue: String,
		errorMessage: String?,
		onSave: @escaping (_DictEntryDraft) -> Void,
		onDelete: @escaping () -> Void,
		onDismissError: @escaping () -> Void
	) {
		self.originalKey = originalKey
		self.originalValue = originalValue
		self.errorMessage = errorMessage
		self.onSave = onSave
		self.onDelete = onDelete
		self.onDismissError = onDismissError
		_key = State(initialValue: originalKey)
		_value = State(initialValue: originalValue)
	}

	private var _isDirty: Bool {
		key != originalKey || value != originalValue
	}

	private var _canSave: Bool {
		_isDirty
			&& !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			&& !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			_field(
				.localized("Value"),
				.localized("e.g. com.example.app"),
				text: $key
			)

			_hairline()

			_field(
				.localized("Replacement"),
				.localized("e.g. com.example.app.modified"),
				text: $value
			)

			if let errorMessage {
				BSAlertRow(errorMessage, onDismiss: onDismissError)
			}

			HStack(spacing: 10) {
				Spacer(minLength: 8)

				if _isDirty {
					Button {
						onSave(_DictEntryDraft(key: key, value: value))
					} label: {
						Text(.localized("Save"))
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(BS.accent)
							.padding(.horizontal, 14)
							.padding(.vertical, 8)
							.background(BS.accent.opacity(0.12), in: Capsule())
					}
					.buttonStyle(.plain)
					.disabled(!_canSave)
					.opacity(_canSave ? 1 : 0.4)
					.accessibilityHint(.localized("Writes this rule to the dictionary."))
				}

				Button(role: .destructive) {
					onDelete()
				} label: {
					Image(systemName: "trash")
						.font(.system(size: 15, weight: .semibold))
						.foregroundStyle(BS.danger)
						.frame(width: 34, height: 34)
						.background(BS.danger.opacity(0.12), in: Circle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(.localized("Delete"))
				.accessibilityValue(originalKey)
			}
		}
		.padding(14)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.bsCard(cornerRadius: BS.radiusControl)
		.contextMenu {
			if _canSave {
				Button {
					onSave(_DictEntryDraft(key: key, value: value))
				} label: {
					Label(.localized("Save"), systemImage: "checkmark")
				}
			}
			Button(role: .destructive) {
				onDelete()
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
		.accessibilityElement(children: .contain)
	}
}

// MARK: - Card pieces

private extension _DictEntryCard {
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

// MARK: - Editing

private extension ConfigurationDictView {
	@ViewBuilder
	func _entryCard(originalKey: String, originalValue: String, errorMessage: String?) -> some View {
		_DictEntryCard(
			originalKey: originalKey,
			originalValue: originalValue,
			errorMessage: errorMessage,
			onSave: { draft in
				_save(originalKey: originalKey, draft: draft)
			},
			onDelete: {
				_delete(originalKey)
			},
			onDismissError: {
				_error = nil
			}
		)
	}

	/// Validates and writes one edited rule. A key change is a remove-and-set
	/// against a copy, so an unchanged dictionary never churns the binding.
	func _save(originalKey: String, draft: _DictEntryDraft) {
		let key = draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
		let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)

		if key.count > 128 {
			_error = (key: originalKey, message: String.localized("Keep the value under 128 characters."))
			BSHaptics.error()
			return
		}
		if value.count > 512 {
			_error = (key: originalKey, message: String.localized("Keep the replacement under 512 characters."))
			BSHaptics.error()
			return
		}
		if key != originalKey, dataDict[key] != nil {
			_error = (key: originalKey, message: String.localized("A rule for “%@” already exists.", arguments: key))
			BSHaptics.error()
			return
		}

		var updated = dataDict
		updated.removeValue(forKey: originalKey)
		updated[key] = value
		dataDict = updated
		OptionsManager.shared.saveOptions()
		BSHaptics.success()
		_error = nil
	}

	func _delete(_ key: String) {
		dataDict.removeValue(forKey: key)
		OptionsManager.shared.saveOptions()
		BSHaptics.error()
		if _error?.key == key { _error = nil }
	}

	@ViewBuilder
	func _emptyCard() -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(.localized("No rules yet"))
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)
			Text(.localized("Tap + to add a replacement rule."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard()
	}
}

// MARK: - Draft

/// The unsaved pair one entry card edits against its original key.
private struct _DictEntryDraft: Equatable {
	var key: String
	var value: String
}
