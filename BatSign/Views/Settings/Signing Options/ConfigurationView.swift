//
//  ConfigurationView.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI

// MARK: - View
/// Global signing defaults, plus the option profiles that snapshot them.
///
/// The controls themselves come from `SigningOptionsContent` — the same
/// searchable card set SigningView's Properties push renders — embedded in
/// this screen's own scroll surface with the settings-mode affordances: the
/// saved-profiles card on top, and the Reset All / Save bar pinned to the
/// bottom edge. Storage is untouched: every edit lands on
/// `OptionsManager.options` and `onChange` flushes the store, exactly as the
/// old screen did.
struct ConfigurationView: View {
	@StateObject private var _optionsManager = OptionsManager.shared

	@State private var _isResettingPresenting = false
	@State private var _isCreatingPresenting = false
	@State private var _newProfileName = ""

	@State private var _profileToApply: SigningOptionsProfile?
	@State private var _isApplyingPresenting = false
	@State private var _profileToRename: SigningOptionsProfile?
	@State private var _isRenamingPresenting = false
	@State private var _renameDraft = ""
	@State private var _profileToDelete: SigningOptionsProfile?
	@State private var _isDeletingPresenting = false

	@State private var _notice: String?

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				if let notice = _notice {
					BSAlertRow(notice, tone: .success) {
						_notice = nil
					}
					.task(id: notice) {
						try? await Task.sleep(nanoseconds: 3_000_000_000)
						if _notice == notice { _notice = nil }
					}
				}

				_profilesSection()

				SigningOptionsContent(
					options: $_optionsManager.options,
					baseline: .defaultOptions,
					isGlobalDefaults: true
				)
			}
			.padding(16)
		}
		.bsScreen()
		.scrollDismissesKeyboard(.interactively)
		.safeAreaInset(edge: .bottom) { _actionBar() }
		.navigationTitle(.localized("Signing Options"))
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				SigningOptionsDirtyDot(
					fields: SigningOptionsContent.dirtyFields(
						baseline: .defaultOptions,
						options: _optionsManager.options,
						isGlobalDefaults: true
					)
				)
			}
			ToolbarItem(placement: .topBarTrailing) {
				BSCornerButton(glyph: .plus, label: .localized("New Profile")) {
					_newProfileName = ""
					_isCreatingPresenting = true
				}
			}
		}
		.onChange(of: _optionsManager.options) { _ in
			_optionsManager.saveOptions()
		}
		.alert(
			.localized("Reset All Settings?"),
			isPresented: $_isResettingPresenting
		) {
			Button(.localized("Reset"), role: .destructive) {
				BSHaptics.tap()
				_optionsManager.resetToDefaults()
				_notice = .localized("Settings reset to defaults.")
			}
			Button(.localized("Cancel"), role: .cancel) { }
		} message: {
			Text(.localized("Every signing option returns to its default value. Saved profiles are kept."))
		}
		.alert(
			.localized("New Profile"),
			isPresented: $_isCreatingPresenting
		) {
			TextField(.localized("Name"), text: $_newProfileName)
			Button(.localized("Save")) {
				_createProfile()
			}
			.disabled(_newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			Button(.localized("Cancel"), role: .cancel) {
				_newProfileName = ""
			}
		} message: {
			Text(.localized("Profiles snapshot the current signing settings so you can switch back later."))
		}
	}

	// MARK: Action bar

	@ViewBuilder
	private func _actionBar() -> some View {
		SigningOptionsActionBar {
			Button {
				_isResettingPresenting = true
			} label: {
				Text(.localized("Reset All"))
			}
			.buttonStyle(BSGlassButtonStyle())
			.accessibilityHint(.localized("Returns every signing option to its default value."))
		} primary: {
			Button {
				_optionsManager.saveOptions()
				BSHaptics.success()
				_notice = .localized("Settings saved.")
			} label: {
				Text(.localized("Save"))
			}
			.buttonStyle(BSPrimaryButtonStyle())
		}
	}
}

// MARK: - Profiles

private extension ConfigurationView {
	/// Eyebrow + rows (or the empty card) + footer. The card is where the
	/// three profile alerts live, next to the context menus that raise them.
	@ViewBuilder
	func _profilesSection() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Profiles"))
				.accessibilityAddTraits(.isHeader)

			if _optionsManager.profiles.isEmpty {
				_emptyProfilesCard()
			} else {
				VStack(spacing: 0) {
					ForEach(_optionsManager.profiles) { profile in
						if profile.id != _optionsManager.profiles.first?.id {
							_hairline()
						}
						_profileRow(profile)
					}
				}
				.bsCard()
			}

			Text(.localized("Applying a profile replaces the current signing settings."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
		.alert(
			.localized("Apply Profile?"),
			isPresented: $_isApplyingPresenting,
			presenting: _profileToApply
		) { profile in
			Button(.localized("Apply")) {
				_apply(profile)
			}
			Button(.localized("Cancel"), role: .cancel) { }
		} message: { profile in
			Text(String.localized("This replaces the current signing settings with “%@”.", arguments: profile.name))
		}
		.alert(
			.localized("Rename Profile"),
			isPresented: $_isRenamingPresenting,
			presenting: _profileToRename
		) { profile in
			TextField(.localized("Name"), text: $_renameDraft)
			Button(.localized("OK")) {
				_rename(profile, to: _renameDraft)
			}
			.disabled(_renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
			Button(.localized("Cancel"), role: .cancel) { }
		}
		.alert(
			.localized("Delete Profile?"),
			isPresented: $_isDeletingPresenting,
			presenting: _profileToDelete
		) { profile in
			Button(.localized("Delete"), role: .destructive) {
				_delete(profile)
			}
			Button(.localized("Cancel"), role: .cancel) { }
		} message: { profile in
			Text(String.localized("“%@” will be removed.", arguments: profile.name))
		}
	}

	/// One saved snapshot: name, when it was taken, how far it sits from the
	/// defaults, and — when it is the live configuration — the checkmark.
	/// Tapping the row applies it, same as the context menu's first action.
	@ViewBuilder
	func _profileRow(_ profile: SigningOptionsProfile) -> some View {
		let changes = SigningOptionsContent.dirtyFields(
			baseline: .defaultOptions,
			options: profile.options,
			isGlobalDefaults: true
		).count
		let isCurrent = profile.options == _optionsManager.options
		let value = isCurrent ? String.localized("Current settings") : _changesLabel(changes)

		Button {
			BSHaptics.tap()
			_profileToApply = profile
			_isApplyingPresenting = true
		} label: {
			HStack(spacing: 12) {
				_iconWell("bookmark")

				VStack(alignment: .leading, spacing: 2) {
					Text(profile.name)
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)
						.lineLimit(1)
					Text(String.localized("Created %@", arguments: profile.createdAt.formatted(date: .abbreviated, time: .omitted)))
						.font(.caption)
						.foregroundStyle(.secondary)
				}

				Spacer(minLength: 8)

				if isCurrent {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 18, weight: .semibold))
						.foregroundStyle(BS.accentText)
						.accessibilityHidden(true)
				} else {
					Text(_changesLabel(changes))
						.font(.caption.weight(.semibold))
						.foregroundStyle(.secondary)
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
						.background(BS.chipFill, in: Capsule())
						.accessibilityHidden(true)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.contextMenu {
			Button {
				_profileToApply = profile
				_isApplyingPresenting = true
			} label: {
				Label(.localized("Apply"), systemImage: "checkmark.circle")
			}
			Button {
				_renameDraft = profile.name
				_profileToRename = profile
				_isRenamingPresenting = true
			} label: {
				Label(.localized("Rename"), systemImage: "pencil")
			}
			Button {
				_duplicate(profile)
			} label: {
				Label(.localized("Duplicate"), systemImage: "plus.square.on.square")
			}
			Button(role: .destructive) {
				_profileToDelete = profile
				_isDeletingPresenting = true
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(profile.name)
		.accessibilityValue(value)
		.accessibilityHint(.localized("Double tap to apply this profile."))
	}

	@ViewBuilder
	func _emptyProfilesCard() -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(.localized("No profiles yet"))
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)
			Text(.localized("Save the current signing settings as a profile to switch configurations in one tap."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			Button {
				BSHaptics.tap()
				_newProfileName = ""
				_isCreatingPresenting = true
			} label: {
				Text(.localized("Save Current Settings"))
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(BS.accentText)
			}
			.buttonStyle(.plain)
			.accessibilityHint(.localized("Snapshots the current settings as a new profile."))
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard()
	}
}

// MARK: - Profile actions

private extension ConfigurationView {
	func _createProfile() {
		let name = _newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !name.isEmpty else { return }
		_optionsManager.addProfile(named: name)
		BSHaptics.success()
		_notice = String.localized("Saved “%@”.", arguments: name)
		_newProfileName = ""
	}

	func _apply(_ profile: SigningOptionsProfile) {
		_optionsManager.options = profile.options
		_optionsManager.saveOptions()
		BSHaptics.success()
		_notice = String.localized("Applied “%@”.", arguments: profile.name)
	}

	func _rename(_ profile: SigningOptionsProfile, to name: String) {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return }
		var profiles = _optionsManager.profiles
		guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
		profiles[index].name = trimmed
		_optionsManager.saveProfiles(profiles)
		BSHaptics.tap()
		_notice = String.localized("Renamed to “%@”.", arguments: trimmed)
	}

	func _duplicate(_ profile: SigningOptionsProfile) {
		_optionsManager.addProfile(
			named: String.localized("Copy of %@", arguments: profile.name),
			options: profile.options
		)
		BSHaptics.success()
		_notice = .localized("Profile duplicated.")
	}

	func _delete(_ profile: SigningOptionsProfile) {
		_optionsManager.deleteProfile(id: profile.id)
		BSHaptics.error()
		_notice = String.localized("Deleted “%@”.", arguments: profile.name)
	}

	func _changesLabel(_ count: Int) -> String {
		count == 0 ? String.localized("Default") : String.localized("%d changes", arguments: count)
	}

	func _iconWell(_ systemName: String) -> some View {
		Image(systemName: systemName)
			.font(.system(size: 17, weight: .semibold))
			.foregroundStyle(BS.accentText)
			.frame(width: 42, height: 42)
			.background(
				BS.chipFill,
				in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
			)
			.accessibilityHidden(true)
	}

	/// Rows inside a card are separated by a half-point hairline, not by the
	/// system's full-weight `Divider`.
	func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}
}
