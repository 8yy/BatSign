//
//  SigningOptionsSharedView.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import NimbleViews
import SwiftUI

// MARK: - View

/// The shared signing-options experience. Rendered inside SigningView's
/// "Properties" push (with `temporaryOptions` for the changed-from-default
/// diff affordance) and usable standalone as the global defaults.
///
/// Storage is untouched: every control binds a field on `Options` exactly as
/// the NimbleViews build did, and persistence still happens through
/// `OptionsManager` (`signing_options` blob).
struct SigningOptionsView: View {
	@Binding var options: Options

	/// The snapshot the working copy is measured against — the saved defaults
	/// on the Properties push, `nil` in the rare standalone-defaults case.
	var temporaryOptions: Options?

	@State private var _isResettingAllPresenting = false
	@State private var _isApplyingPresenting = false

	/// Global-defaults mode (settings) vs signing-time mode (properties push).
	private var _isGlobal: Bool { temporaryOptions == nil }
	private var _baseline: Options { temporaryOptions ?? .defaultOptions }

	// MARK: Body
	var body: some View {
		ScrollView {
			SigningOptionsContent(
				options: $options,
				baseline: _baseline,
				isGlobalDefaults: _isGlobal
			)
			.padding(16)
		}
		.bsScreen()
		.scrollDismissesKeyboard(.interactively)
		.safeAreaInset(edge: .bottom) { _actionBar() }
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				SigningOptionsDirtyDot(
					fields: SigningOptionsContent.dirtyFields(
						baseline: _baseline,
						options: options,
						isGlobalDefaults: _isGlobal
					)
				)
			}
		}
		.alert(
			.localized("Reset All Changes?"),
			isPresented: $_isResettingAllPresenting
		) {
			Button(.localized("Reset"), role: .destructive) {
				BSHaptics.tap()
				options = _baseline
			}
			Button(.localized("Cancel"), role: .cancel) { }
		} message: {
			Text(.localized(_isGlobal
				? "Every signing option returns to its default value."
				: "Every setting on this screen returns to your saved defaults."))
		}
		.alert(
			.localized("Apply to Defaults?"),
			isPresented: $_isApplyingPresenting
		) {
			Button(.localized("Apply")) {
				OptionsManager.shared.options = options
				OptionsManager.shared.saveOptions()
				BSHaptics.success()
			}
			Button(.localized("Cancel"), role: .cancel) { }
		} message: {
			Text(.localized("These settings replace your saved signing defaults for every future signing. Name, Version and Bundle Identifier overrides come along."))
		}
	}

	// MARK: Action bar

	@ViewBuilder
	private func _actionBar() -> some View {
		SigningOptionsActionBar {
			Button {
				_isResettingAllPresenting = true
			} label: {
				Text(.localized("Reset All"))
			}
			.buttonStyle(BSGlassButtonStyle())
			.accessibilityHint(.localized("Returns every setting on this screen to the baseline values."))
		} primary: {
			if _isGlobal {
				Button {
					OptionsManager.shared.saveOptions()
					BSHaptics.success()
				} label: {
					Text(.localized("Save"))
				}
				.buttonStyle(BSPrimaryButtonStyle())
			} else {
				Button {
					_isApplyingPresenting = true
				} label: {
					Text(.localized("Apply to Defaults"))
				}
				.buttonStyle(BSPrimaryButtonStyle())
			}
		}
	}
}

// MARK: - Shared bar chrome

/// The two-button bar both options screens pin to their bottom edge: the
/// glass secondary on the leading side, the accent primary on the trailing
/// side, over one hairline on the bar's own material.
struct SigningOptionsActionBar<Secondary: View, Primary: View>: View {
	@ViewBuilder var secondary: Secondary
	@ViewBuilder var primary: Primary

	init(
		@ViewBuilder secondary: () -> Secondary,
		@ViewBuilder primary: () -> Primary
	) {
		self.secondary = secondary()
		self.primary = primary()
	}

	var body: some View {
		VStack(spacing: 0) {
			Rectangle()
				.fill(BS.strokeSoft.opacity(0.5))
				.frame(height: 0.5)

			HStack(spacing: 12) {
				secondary
				primary
			}
			.padding(.horizontal, WSSpacing.lg)
			.padding(.vertical, 10)
			.background(.bar)
		}
	}
}

/// The nav-bar mark: one accent dot while a screen carries fields that
/// differ from its baseline. Empty set draws nothing.
struct SigningOptionsDirtyDot: View {
	let fields: Set<SigningFieldID>

	var body: some View {
		if !fields.isEmpty {
			Circle()
				.fill(BS.accent)
				.frame(width: 8, height: 8)
				.accessibilityLabel(Text(.localized("Changed from the baseline values")))
		}
	}
}

// MARK: - Content

/// The grouped cards themselves, without the ScrollView — so ConfigurationView
/// can embed the same content in its own scroll surface.
///
/// `baseline` is what dirtiness and section resets measure against: the saved
/// defaults on the Properties push, `Options.defaultOptions` in the settings
/// embed. `isGlobalDefaults` additionally keeps `ppqString` out of the dirty
/// set there — its default is a fresh per-launch random, so against
/// `defaultOptions` it would read as permanently changed.
struct SigningOptionsContent: View {
	@Binding var options: Options
	var baseline: Options
	var isGlobalDefaults: Bool = false

	@State private var _query = ""
	@State private var _isPPQEditorPresenting = false

	// MARK: Body
	var body: some View {
		VStack(alignment: .leading, spacing: 20) {
			BSSearchField(placeholder: .localized("Search options"), text: $_query)

			if _visibleSections.isEmpty {
				WSEmptyState(
					icon: "magnifyingglass",
					title: .localized("No Matches"),
					message: String.localized("Nothing on this screen matches “%@”.", arguments: _query)
				)
			} else {
				ForEach(_visibleSections) { section in
					_sectionView(section)
				}
			}
		}
		.sheet(isPresented: $_isPPQEditorPresenting) {
			SigningOptionsPPQEditor(value: $options.ppqString)
					.bsLiquidGlassSheet()
		}
	}

	// MARK: Dirty

	/// The changed-field set the screens show and reset against.
	static func dirtyFields(
		baseline: Options,
		options: Options,
		isGlobalDefaults: Bool
	) -> Set<SigningFieldID> {
		var fields = SigningFieldID.diff(from: baseline, to: options)
		if isGlobalDefaults {
			fields.remove(.ppqString)
		}
		return fields
	}

	private var _dirty: Set<SigningFieldID> {
		Self.dirtyFields(baseline: baseline, options: options, isGlobalDefaults: isGlobalDefaults)
	}

	private func _isDirty(_ row: SigningOptionsRow) -> Bool {
		row.fieldIDs.contains { _dirty.contains($0) }
	}
}

// MARK: - Screen sections

/// The six groups this screen renders. Not `SigningOptionsSection` (the
/// backend's four documented groups): these are the display groups, and every
/// stored field maps into exactly one of them through its row.
fileprivate enum SigningOptionsScreenSection: String, CaseIterable, Identifiable {
	case identity
	case modification
	case injection
	case capabilities
	case experiments
	case postSign

	var id: String { rawValue }

	var title: String {
		switch self {
		case .identity: .localized("App Identity")
		case .modification: .localized("Modifications")
		case .injection: .localized("Injection")
		case .capabilities: .localized("App Capabilities")
		case .experiments: .localized("Experiments")
		case .postSign: .localized("After Signing")
		}
	}

	var footer: String? {
		switch self {
		case .identity, .injection:
			nil
		case .modification:
			.localized("Enabling any protection will append a random string to the bundleidentifiers of the apps you sign, this is to ensure your Apple ID does not get flagged by Apple. However, when using a signing service you can ignore this.")
		case .capabilities:
			.localized("Removing the provisioning file will exclude the mobileprovision file from being embedded inside of the application when signing, to help prevent any detection.")
		case .experiments:
			.localized("This option force converts apps to try to use the new liquid glass redesign iOS 26 introduced, this may not work for all applications due to differing frameworks.")
		case .postSign:
			.localized("This will delete your imported application after signing, to save on using unneeded space.")
		}
	}

	var rows: [SigningOptionsRow] {
		var rows = SigningOptionsRow.allCases.filter { $0.section == self }
		#if !(NIGHTLY || DEBUG)
			rows.removeAll { $0 == .appEntitlementsFile }
		#endif
		return rows
	}

	var fields: Set<SigningFieldID> {
		Set(rows.flatMap(\.fieldIDs))
	}
}

// MARK: - Rows

/// One entry per control on the screen: its group, its localized title, the
/// field IDs it edits, and the search aliases a user might type instead.
fileprivate enum SigningOptionsRow: Hashable, CaseIterable {

	// MARK: Identity
	case signingType
	case appName
	case appVersion
	case appIdentifier
	case appAppearance
	case appMinimumRequirement
	case appEntitlementsFile

	// MARK: Modification
	case injectPath
	case injectFolder
	case ppqString
	case ppqProtection
	case dynamicProtection
	case identifiers
	case displayNames

	// MARK: Injection
	case injectionFiles
	case disInjectionFiles
	case removeFiles
	case injectIntoExtensions

	// MARK: Capabilities
	case fileSharing
	case itunesFileSharing
	case proMotion
	case gameMode
	case ipadFullscreen
	case removeURLScheme
	case removeProvisioning
	case forceLocalize

	// MARK: Experiments
	case experimentEllekit
	case experimentDisableGlass
	case experimentSupportGlass

	// MARK: Post-sign
	case postInstall
	case postDelete

	var section: SigningOptionsScreenSection {
		switch self {
		case .signingType, .appName, .appVersion, .appIdentifier, .appAppearance,
			 .appMinimumRequirement, .appEntitlementsFile:
			.identity
		case .injectPath, .injectFolder, .ppqString, .ppqProtection, .dynamicProtection,
			 .identifiers, .displayNames:
			.modification
		case .injectionFiles, .disInjectionFiles, .removeFiles, .injectIntoExtensions:
			.injection
		case .fileSharing, .itunesFileSharing, .proMotion, .gameMode, .ipadFullscreen,
			 .removeURLScheme, .removeProvisioning, .forceLocalize:
			.capabilities
		case .experimentEllekit, .experimentDisableGlass, .experimentSupportGlass:
			.experiments
		case .postInstall, .postDelete:
			.postSign
		}
	}

	var title: String {
		switch self {
		case .signingType: .localized("Signing Type")
		case .appName: .localized("Name")
		case .appVersion: .localized("Version")
		case .appIdentifier: .localized("Identifier")
		case .appAppearance: .localized("Appearance")
		case .appMinimumRequirement: .localized("Minimum Requirement")
		case .appEntitlementsFile: String.localized("Entitlements") + " (BETA)"
		case .injectPath: .localized("Injection Path")
		case .injectFolder: .localized("Injection Folder")
		case .ppqString: .localized("PPQ Check String")
		case .ppqProtection: .localized("PPQ Protection")
		case .dynamicProtection: .localized("Dynamic Protection")
		case .identifiers: .localized("Identifiers")
		case .displayNames: .localized("Display Names")
		case .injectionFiles: .localized("Tweak Files")
		case .disInjectionFiles: .localized("Excluded Load Paths")
		case .removeFiles: .localized("Files to Remove")
		case .injectIntoExtensions: .localized("Inject into Extensions")
		case .fileSharing: .localized("File Sharing")
		case .itunesFileSharing: .localized("iTunes File Sharing")
		case .proMotion: .localized("Pro Motion")
		case .gameMode: .localized("Game Mode")
		case .ipadFullscreen: .localized("iPad Fullscreen")
		case .removeURLScheme: .localized("Remove URL Scheme")
		case .removeProvisioning: .localized("Remove Provisioning")
		case .forceLocalize: .localized("Force Localize")
		case .experimentEllekit: .localized("Replace Substrate with ElleKit")
		case .experimentDisableGlass: .localized("Disable Liquid Glass")
		case .experimentSupportGlass: .localized("Enable Liquid Glass")
		case .postInstall: .localized("Install After Signing")
		case .postDelete: .localized("Delete After Signing")
		}
	}

	var aliases: [String] {
		switch self {
		case .signingType:
			["sign normally", "ad-hoc", "adhoc", "force install", "signing mode"]
		case .appIdentifier:
			["bundle id", "bundle id", "package name"]
		case .appMinimumRequirement:
			["ios version", "deployment target"]
		case .ppqString:
			["ppq", "check string", "random string"]
		case .ppqProtection:
			["ppq", "protection"]
		case .dynamicProtection:
			["ppq", "protection"]
		case .identifiers:
			["bundle id", "replacement", "replace"]
		case .displayNames:
			["app name", "replacement", "replace"]
		case .injectionFiles:
			["tweaks", "dylib", "deb", "framework"]
		case .disInjectionFiles:
			["dylib", "load path", "rpath"]
		case .removeFiles:
			["frameworks", "plugins", "strip"]
		case .injectIntoExtensions:
			["extensions", "plug-ins"]
		case .forceLocalize:
			["localize", "language", "display name"]
		case .experimentEllekit:
			["substrate", "ellekit", "cydia"]
		case .experimentDisableGlass:
			["liquid glass", "ios 26"]
		case .experimentSupportGlass:
			["liquid glass", "ios 26"]
		case .postInstall:
			["install"]
		case .postDelete:
			["delete", "cleanup", "space"]
		default:
			[]
		}
	}

	var fieldIDs: [SigningFieldID] {
		switch self {
		case .signingType: [.signingOption]
		case .appName: [.appName]
		case .appVersion: [.appVersion]
		case .appIdentifier: [.appIdentifier]
		case .appAppearance: [.appAppearance]
		case .appMinimumRequirement: [.minimumAppRequirement]
		case .appEntitlementsFile: [.appEntitlementsFile]
		case .injectPath: [.injectPath]
		case .injectFolder: [.injectFolder]
		case .ppqString: [.ppqString]
		case .ppqProtection: [.ppqProtection]
		case .dynamicProtection: [.dynamicProtection]
		case .identifiers: [.identifiers]
		case .displayNames: [.displayNames]
		case .injectionFiles: [.injectionFiles, .injectionFileConfigurations]
		case .disInjectionFiles: [.disInjectionFiles]
		case .removeFiles: [.removeFiles]
		case .injectIntoExtensions: [.injectIntoExtensions]
		case .fileSharing: [.fileSharing]
		case .itunesFileSharing: [.itunesFileSharing]
		case .proMotion: [.proMotion]
		case .gameMode: [.gameMode]
		case .ipadFullscreen: [.ipadFullscreen]
		case .removeURLScheme: [.removeURLScheme]
		case .removeProvisioning: [.removeProvisioning]
		case .forceLocalize: [.changeLanguageFilesForCustomDisplayName]
		case .experimentEllekit: [.experiment_replaceSubstrateWithEllekit]
		case .experimentDisableGlass: [.experiment_disableLiquidGlass]
		case .experimentSupportGlass: [.experiment_supportLiquidGlass]
		case .postInstall: [.post_installAppAfterSigned]
		case .postDelete: [.post_deleteAppAfterSigned]
		}
	}
}

// MARK: - Field restore

extension SigningOptions {
	/// Puts one field back to `baseline`.
	///
	/// `SigningFieldID` can read every field but cannot write one, so a
	/// section reset needs this switch — exhaustive against the field ID, so
	/// a newly added option is a compile error here rather than a field a
	/// reset silently leaves behind.
	fileprivate mutating func _restore(_ field: SigningFieldID, from baseline: SigningOptions) {
		switch field {
		case .appName: appName = baseline.appName
		case .appVersion: appVersion = baseline.appVersion
		case .appIdentifier: appIdentifier = baseline.appIdentifier
		case .appEntitlementsFile: appEntitlementsFile = baseline.appEntitlementsFile
		case .appAppearance: appAppearance = baseline.appAppearance
		case .minimumAppRequirement: minimumAppRequirement = baseline.minimumAppRequirement
		case .signingOption: signingOption = baseline.signingOption
		case .injectPath: injectPath = baseline.injectPath
		case .injectFolder: injectFolder = baseline.injectFolder
		case .ppqString: ppqString = baseline.ppqString
		case .ppqProtection: ppqProtection = baseline.ppqProtection
		case .dynamicProtection: dynamicProtection = baseline.dynamicProtection
		case .identifiers: identifiers = baseline.identifiers
		case .displayNames: displayNames = baseline.displayNames
		case .injectionFiles: injectionFiles = baseline.injectionFiles
		case .injectionFileConfigurations: injectionFileConfigurations = baseline.injectionFileConfigurations
		case .disInjectionFiles: disInjectionFiles = baseline.disInjectionFiles
		case .removeFiles: removeFiles = baseline.removeFiles
		case .fileSharing: fileSharing = baseline.fileSharing
		case .itunesFileSharing: itunesFileSharing = baseline.itunesFileSharing
		case .proMotion: proMotion = baseline.proMotion
		case .gameMode: gameMode = baseline.gameMode
		case .ipadFullscreen: ipadFullscreen = baseline.ipadFullscreen
		case .removeURLScheme: removeURLScheme = baseline.removeURLScheme
		case .removeProvisioning: removeProvisioning = baseline.removeProvisioning
		case .changeLanguageFilesForCustomDisplayName: changeLanguageFilesForCustomDisplayName = baseline.changeLanguageFilesForCustomDisplayName
		case .injectIntoExtensions: injectIntoExtensions = baseline.injectIntoExtensions
		case .experiment_supportLiquidGlass: experiment_supportLiquidGlass = baseline.experiment_supportLiquidGlass
		case .experiment_disableLiquidGlass: experiment_disableLiquidGlass = baseline.experiment_disableLiquidGlass
		case .experiment_replaceSubstrateWithEllekit: experiment_replaceSubstrateWithEllekit = baseline.experiment_replaceSubstrateWithEllekit
		case .post_installAppAfterSigned: post_installAppAfterSigned = baseline.post_installAppAfterSigned
		case .post_deleteAppAfterSigned: post_deleteAppAfterSigned = baseline.post_deleteAppAfterSigned
		}
	}
}

// MARK: - Section rendering

private extension SigningOptionsContent {
	var _visibleSections: [SigningOptionsScreenSection] {
		SigningOptionsScreenSection.allCases.filter { section in
			section.rows.contains { _isVisible($0) }
		}
	}

	func _isVisible(_ row: SigningOptionsRow) -> Bool {
		let query = _query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		guard !query.isEmpty else { return true }
		if row.section.title.lowercased().contains(query) { return true }
		if row.title.lowercased().contains(query) { return true }
		return row.aliases.contains { $0.lowercased().contains(query) }
	}

	/// Eyebrow + reset + card + optional footer. One shape for every section.
	@ViewBuilder
	func _sectionView(_ section: SigningOptionsScreenSection) -> some View {
		let rows = section.rows.filter { _isVisible($0) }
		let sectionDirty = !section.fields.isDisjoint(with: _dirty)

		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .firstTextBaseline) {
				BSSectionHeader(title: section.title)
					.accessibilityAddTraits(.isHeader)

				Spacer(minLength: 8)

				if sectionDirty {
					Button {
						BSHaptics.tap()
						for field in section.fields {
							// Global mode measures against a baseline whose ppq is a
							// fresh per-launch random — restoring it would silently
							// change a string the screen calls out as change-sensitive.
							if isGlobalDefaults, field == .ppqString { continue }
							options._restore(field, from: baseline)
						}
					} label: {
						Text(.localized("Reset"))
							.font(.footnote.weight(.semibold))
							.textCase(.uppercase)
							.kerning(0.6)
							.foregroundStyle(BS.accent)
					}
					.accessibilityLabel(Text(.localized("Reset")))
					.accessibilityHint(Text(.localized("Returns this group to the baseline values.")))
				}
			}

			VStack(spacing: 0) {
				ForEach(rows, id: \.self) { row in
					if row != rows.first {
						_bsHairline()
					}
					_rowView(row)
				}
			}
			.bsCard()

				if let footer = section.footer, !isGlobalDefaults {
				Text(footer)
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, 4)
					.accessibilityLabel(footer)
			}
		}
	}
}

// MARK: - Row dispatch

private extension SigningOptionsContent {
	@ViewBuilder
	func _rowView(_ row: SigningOptionsRow) -> some View {
		switch row {
		case .signingType:
			_signingTypeRow()

		case .appName:
			_textRow(
				row,
				icon: "character.cursor.ibeam",
				keyPath: \.appName,
				placeholder: .localized("None")
			)

		case .appVersion:
			_textRow(
				row,
				icon: "number",
				keyPath: \.appVersion,
				placeholder: .localized("None")
			)

		case .appIdentifier:
			_textRow(
				row,
				icon: "person.text.rectangle",
				keyPath: \.appIdentifier,
				placeholder: .localized("None")
			)

		case .appAppearance:
			_bsPickerRow(
				row.title,
				systemImage: "paintpalette",
				selection: $options.appAppearance,
				values: Options.AppAppearance.allCases,
				changed: _isDirty(row)
			)

		case .appMinimumRequirement:
			_bsPickerRow(
				row.title,
				systemImage: "ruler",
				selection: $options.minimumAppRequirement,
				values: Options.MinimumAppRequirement.allCases,
				changed: _isDirty(row)
			)

		case .appEntitlementsFile:
			#if NIGHTLY || DEBUG
				NavigationLink {
					SigningEntitlementsView(bindingValue: $options.appEntitlementsFile)
				} label: {
					_bsRow(
						icon: "checklist",
						title: row.title,
						changed: _isDirty(row),
						accessibilityHint: .localized("Opens the entitlements file picker.")
					) {
						HStack(spacing: 6) {
							Text(options.appEntitlementsFile?.lastPathComponent ?? .localized("None"))
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.lineLimit(1)
							_bsChevron()
						}
					}
				}
				.buttonStyle(.plain)
			#else
				EmptyView()
			#endif

		case .injectPath:
			_bsPickerRow(
				row.title,
				systemImage: "doc.badge.gearshape",
				selection: $options.injectPath,
				values: Options.InjectPath.allCases,
				changed: _isDirty(row)
			)

		case .injectFolder:
			_bsPickerRow(
				row.title,
				systemImage: "folder.badge.gearshape",
				selection: $options.injectFolder,
				values: Options.InjectFolder.allCases,
				changed: _isDirty(row)
			)

		case .ppqString:
			Button {
				_isPPQEditorPresenting = true
			} label: {
				_bsRow(
					icon: "character.textbox",
					title: row.title,
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the PPQ check string editor.")
				) {
					HStack(spacing: 6) {
						Text(options.ppqString)
							.font(.system(.caption, design: .monospaced))
							.foregroundStyle(.secondary)
							.lineLimit(1)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .ppqProtection:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Prevents apps from reading other apps' data."),
				systemImage: "shield",
				isOn: $options.ppqProtection,
				changed: _isDirty(row)
			)

		case .dynamicProtection:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Not applied during signing in this build."),
				systemImage: "shield.lefthalf.filled",
				isOn: $options.dynamicProtection,
				changed: _isDirty(row)
			)

		case .identifiers:
			NavigationLink {
				ConfigurationDictView(
					title: row.title,
					dataDict: $options.identifiers
				)
			} label: {
				_bsRow(
					icon: "person.text.rectangle",
					title: row.title,
					subtitle: .localized("Replace bundle identifiers automatically when signing."),
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the identifier replacement rules.")
				) {
					HStack(spacing: 6) {
						Text(_countLabel(options.identifiers.count, unit: .localized("rules")))
							.font(.subheadline)
							.foregroundStyle(.secondary)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .displayNames:
			NavigationLink {
				ConfigurationDictView(
					title: row.title,
					dataDict: $options.displayNames
				)
			} label: {
				_bsRow(
					icon: "character.cursor.ibeam",
					title: row.title,
					subtitle: .localized("Replace app names automatically when signing."),
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the display name replacement rules.")
				) {
					HStack(spacing: 6) {
						Text(_countLabel(options.displayNames.count, unit: .localized("rules")))
							.font(.subheadline)
							.foregroundStyle(.secondary)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .injectionFiles:
			NavigationLink {
				SigningInjectionFilesEditor(options: $options)
			} label: {
				_bsRow(
					icon: "shippingbox",
					title: row.title,
					subtitle: .localized("Files extracted and injected when signing."),
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the chosen tweak files.")
				) {
					HStack(spacing: 6) {
						Text(_countLabel(options.injectionFiles.count, unit: .localized("files")))
							.font(.subheadline)
							.foregroundStyle(.secondary)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .disInjectionFiles:
			NavigationLink {
				SigningStringListEditor(
					title: row.title,
					footer: .localized("Mach-o load paths listed here are skipped when tweaks are injected."),
					items: $options.disInjectionFiles
				)
			} label: {
				_bsRow(
					icon: "nosign",
					title: row.title,
					subtitle: .localized("Mach-o load paths skipped during injection."),
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the excluded load paths.")
				) {
					HStack(spacing: 6) {
						Text(_countLabel(options.disInjectionFiles.count, unit: .localized("paths")))
							.font(.subheadline)
							.foregroundStyle(.secondary)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .removeFiles:
			NavigationLink {
				SigningStringListEditor(
					title: row.title,
					footer: .localized("Paths listed here are stripped from the app bundle before signing."),
					items: $options.removeFiles
				)
			} label: {
				_bsRow(
					icon: "scissors",
					title: row.title,
					subtitle: .localized("Paths stripped from the app bundle when signing."),
					changed: _isDirty(row),
					accessibilityHint: .localized("Opens the files to remove.")
				) {
					HStack(spacing: 6) {
						Text(_countLabel(options.removeFiles.count, unit: .localized("paths")))
							.font(.subheadline)
							.foregroundStyle(.secondary)
						_bsChevron()
					}
				}
			}
			.buttonStyle(.plain)

		case .injectIntoExtensions:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Injects tweaks into app extensions and plug-ins."),
				systemImage: "syringe",
				isOn: $options.injectIntoExtensions,
				changed: _isDirty(row)
			)

		case .fileSharing:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Shares the app’s documents with the Files app."),
				systemImage: "folder.badge.person.crop",
				isOn: $options.fileSharing,
				changed: _isDirty(row)
			)

		case .itunesFileSharing:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Exposes app documents to iTunes or Finder file sharing."),
				systemImage: "music.note.list",
				isOn: $options.itunesFileSharing,
				changed: _isDirty(row)
			)

		case .proMotion:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Enables 120 Hz rendering on supported displays."),
				systemImage: "speedometer",
				isOn: $options.proMotion,
				changed: _isDirty(row)
			)

		case .gameMode:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Marks the app as supporting Game Mode."),
				systemImage: "gamecontroller",
				isOn: $options.gameMode,
				changed: _isDirty(row)
			)

		case .ipadFullscreen:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Forces full-screen layout on iPad."),
				systemImage: "ipad.landscape",
				isOn: $options.ipadFullscreen,
				changed: _isDirty(row)
			)

		case .removeURLScheme:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Strips custom URL schemes from the app."),
				systemImage: "ellipsis.curlybraces",
				isOn: $options.removeURLScheme,
				changed: _isDirty(row)
			)

		case .removeProvisioning:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Excludes the embedded mobileprovision when signing."),
				systemImage: "doc.badge.gearshape",
				isOn: $options.removeProvisioning,
				changed: _isDirty(row)
			)

		case .forceLocalize:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Overrides localized titles with the custom display name."),
				systemImage: "character.bubble",
				isOn: $options.changeLanguageFilesForCustomDisplayName,
				changed: _isDirty(row)
			)

		case .experimentEllekit:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Uses ElleKit instead of CydiaSubstrate."),
				systemImage: "pencil",
				tint: BS.warning,
				isOn: $options.experiment_replaceSubstrateWithEllekit,
				changed: _isDirty(row)
			)

		case .experimentDisableGlass:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Force-disables the Liquid Glass redesign."),
				systemImage: "18.circle",
				tint: BS.warning,
				isOn: $options.experiment_disableLiquidGlass,
				changed: _isDirty(row)
			)
			.disabled(options.experiment_supportLiquidGlass)

		case .experimentSupportGlass:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Force-enables Liquid Glass on supported apps."),
				systemImage: "26.circle",
				tint: BS.warning,
				isOn: $options.experiment_supportLiquidGlass,
				changed: _isDirty(row)
			)
			.disabled(options.experiment_disableLiquidGlass)

		case .postInstall:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Installs the app automatically once signing completes."),
				systemImage: "arrow.down.circle",
				isOn: $options.post_installAppAfterSigned,
				changed: _isDirty(row)
			)

		case .postDelete:
			_bsToggleRow(
				row.title,
				subtitle: .localized("Deletes the imported app after signing to save space."),
				systemImage: "trash",
				isOn: $options.post_deleteAppAfterSigned,
				changed: _isDirty(row)
			)
		}
	}

	/// "3 rules" / "None" — the trailing value every count row carries.
	func _countLabel(_ count: Int, unit: String) -> String {
		guard count > 0 else { return .localized("None") }
		return String.localized("%d %@", arguments: count, unit)
	}

	// MARK: Signing type

	/// The three selectable cards, as the first row of the Identity card.
	@ViewBuilder
	func _signingTypeRow() -> some View {
		HStack(spacing: 8) {
			ForEach(_signingTypeChoices, id: \.0) { option, title, subtitle, icon in
				_signingTypeCell(
					option: option,
					title: title,
					subtitle: subtitle,
					icon: icon
				)
			}
		}
			.frame(minHeight: 88)
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
	}

	var _signingTypeChoices: [(Options.SigningOption, String, String, String)] {
		[
			(.default, .localized("Sign Normally"), .localized("Re-sign the app with your certificate."), "signature"),
			(.adhoc, .localized("Ad-hoc"), .localized("Sign with dylibs only, no certificate."), "shippingbox"),
			(.onlyModify, .localized("Force Install"), .localized("Only modifies the app, no signing."), "arrow.down.circle.dashed")
		]
	}

	@ViewBuilder
	func _signingTypeCell(
		option: Options.SigningOption,
		title: String,
		subtitle: String,
		icon: String
	) -> some View {
		let selected = options.signingOption == option

		Button {
			BSHaptics.tap()
			options.signingOption = option
		} label: {
			VStack(alignment: .leading, spacing: 6) {
				HStack(spacing: 0) {
					Image(systemName: icon)
						.font(.system(size: 15, weight: .semibold))
						.foregroundStyle(selected ? BS.accent : .secondary)
					Spacer(minLength: 0)
					if selected {
						Image(systemName: "checkmark.circle.fill")
							.font(.system(size: 15, weight: .semibold))
							.foregroundStyle(BS.accent)
					}
				}
				Text(title)
					.font(.footnote.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(2)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
				Text(subtitle)
					.font(.caption2)
					.foregroundStyle(.secondary)
					.lineLimit(2)
					.multilineTextAlignment(.leading)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 0)
			}
			.padding(10)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.background(
				RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					.fill(selected ? BS.accent.opacity(0.12) : BS.chipFill)
			)
			.overlay(
				RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					.strokeBorder(
						selected ? BS.accent.opacity(0.45) : BS.strokeSoft.opacity(0.5),
						lineWidth: 0.5
					)
			)
		}
		.buttonStyle(.plain)
		.accessibilityLabel(title)
		.accessibilityValue(selected ? .localized("Selected") : .localized("Not selected"))
	}

	// MARK: Optional text fields

	/// Icon well + title + one bordered field: Name, Version, Identifier.
	/// Empty text reads back as `nil`, the "not overridden" value.
	@ViewBuilder
	func _textRow(
		_ row: SigningOptionsRow,
		icon: String,
		keyPath: WritableKeyPath<Options, String?>,
		placeholder: String
	) -> some View {
		let binding = _textBinding(keyPath)

		HStack(alignment: .top, spacing: 12) {
			_bsIconWell(icon)

			VStack(alignment: .leading, spacing: 6) {
				Text(row.title)
					.font(.subheadline.weight(_isDirty(row) ? .bold : .semibold))
					.foregroundStyle(.primary)

				TextField(placeholder, text: binding)
					.font(.subheadline)
					.foregroundStyle(.primary)
					.textInputAutocapitalization(.none)
					.autocorrectionDisabled()
					.submitLabel(.done)
					.padding(10)
					.background(
						BS.chipFill,
						in: RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
					)
					.overlay(
						RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
							.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
					)
					.accessibilityLabel(row.title)
			}
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .contain)
	}

	func _textBinding(_ keyPath: WritableKeyPath<Options, String?>) -> Binding<String> {
		Binding(
			get: { options[keyPath: keyPath] ?? "" },
			set: { options[keyPath: keyPath] = $0.isEmpty ? nil : $0 }
		)
	}
}

// MARK: - Shared row builders

/// The card row: icon well, title (+ bold when the field is changed),
/// subtitle, trailing control. The same object SigningTweaksView builds its
/// rows from — kept at file scope so the editors below draw identically.
@ViewBuilder
fileprivate func _bsRow(
	icon: String,
	tint: Color = BS.accent,
	title: String,
	subtitle: String? = nil,
	changed: Bool = false,
	accessibilityHint hint: String? = nil,
	@ViewBuilder trailing: () -> some View
) -> some View {
	HStack(spacing: 12) {
		_bsIconWell(icon, tint: tint)

		VStack(alignment: .leading, spacing: 2) {
			Text(title)
				.font(.subheadline.weight(changed ? .bold : .semibold))
				.foregroundStyle(.primary)
				.fixedSize(horizontal: false, vertical: true)
			if let subtitle {
				Text(subtitle)
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.layoutPriority(1)

		Spacer(minLength: 8)

		trailing()
	}
	.padding(.horizontal, 14)
	.padding(.vertical, 8)
	.frame(maxWidth: .infinity, alignment: .leading)
	.contentShape(Rectangle())
	.accessibilityElement(children: .contain)
	.accessibilityHint(hint ?? "")
}

@ViewBuilder
fileprivate func _bsToggleRow(
	_ title: String,
	subtitle: String,
	systemImage: String,
	tint: Color = BS.accent,
	isOn: Binding<Bool>,
	changed: Bool = false
) -> some View {
	_bsRow(
		icon: systemImage,
		tint: tint,
		title: title,
		subtitle: subtitle,
		changed: changed
	) {
		Toggle(title, isOn: isOn)
			.labelsHidden()
			.tint(BS.accent)
			.fixedSize()
			.layoutPriority(2)
			.offset(x: -8)
			.accessibilityValue(isOn.wrappedValue ? .localized("On") : .localized("Off"))
	}
}

/// Menu-based picker with the current value as the label, iOS-settings-grade.
/// Never a stock `Picker` style; the screens draw their own menu rows.
@ViewBuilder
fileprivate func _bsPickerRow<SelectionValue: Hashable, T: Hashable & LocalizedDescribable>(
	_ title: String,
	systemImage: String,
	selection: Binding<SelectionValue>,
	values: [T],
	changed: Bool = false
) -> some View {
	let selected = values.first(where: { ($0 as? SelectionValue) == selection.wrappedValue })

	_bsRow(
		icon: systemImage,
		title: title,
		changed: changed,
		accessibilityHint: String.localized("Changes %@.", arguments: title)
	) {
		Menu {
			Picker(selection: selection) {
				ForEach(values, id: \.self) { value in
					Text(value.localizedDescription).tag(value)
				}
			} label: {
				Text(title)
			}
		} label: {
			HStack(spacing: 5) {
				Text(selected?.localizedDescription ?? "")
					.font(.subheadline)
					.foregroundStyle(.secondary)
				Image(systemName: "chevron.up.chevron.down")
					.font(.system(size: 11, weight: .bold))
					.foregroundStyle(.secondary)
			}
		}
		.accessibilityLabel(title)
		.accessibilityValue(selected?.localizedDescription ?? "")
	}
}

fileprivate func _bsIconWell(_ systemName: String, tint: Color = BS.accent) -> some View {
	Image(systemName: systemName)
		.font(.system(size: 17, weight: .semibold))
		.foregroundStyle(tint)
		.frame(width: 42, height: 42)
		.background(
			tint.opacity(0.12),
			in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
		)
		.accessibilityHidden(true)
}

fileprivate func _bsChevron() -> some View {
	Image(systemName: "chevron.right")
		.font(.system(size: 13, weight: .semibold))
		.foregroundStyle(.tertiary)
		.accessibilityHidden(true)
}

/// Rows inside a card are separated by a half-point hairline, not by the
/// system's full-weight `Divider`.
fileprivate func _bsHairline() -> some View {
	Rectangle()
		.fill(BS.strokeSoft.opacity(0.5))
		.frame(height: 0.5)
		.padding(.leading, 70)
		.padding(.trailing, 16)
}

/// The editorial empty block: straight on the card, no pane, no system
/// placeholder.
@ViewBuilder
fileprivate func _bsEmptyBlock(icon: String, message: String) -> some View {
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

// MARK: - PPQ editor sheet

/// One value, one field, Save — the check string behind the Modification
/// row's tap. Same content ConfigurationView used to carry inline.
struct SigningOptionsPPQEditor: View {
	@Environment(\.dismiss) var dismiss

	@Binding var value: String
	@State private var draft: String

	init(value: Binding<String>) {
		self._value = value
		self._draft = State(initialValue: value.wrappedValue)
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					Text(.localized("The PPQ check string is appended to the bundle identifiers of signed apps so one app cannot read another’s data."))
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)

					TextField(.localized("String"), text: $draft)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.padding(12)
						.background(BS.chipFill, in: RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous))
						.overlay(
							RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
								.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
						)

					Button {
						UIPasteboard.general.string = value
					} label: {
						HStack(spacing: 6) {
							Image(systemName: "doc.on.doc")
								.font(.caption.weight(.semibold))
							Text(.localized("Copy current string"))
								.font(.subheadline.weight(.medium))
						}
						.foregroundStyle(BS.accent)
					}
					.buttonStyle(.plain)
					.accessibilityHint(.localized("Copies the current PPQ check string."))
				}
				.padding(16)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.bsScreen()
			.navigationTitle(.localized("PPQ Check String"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) {
						dismiss()
					}
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) {
						value = draft
						dismiss()
					}
					.disabled(draft.isEmpty)
				}
			}
		}
	}
}

// MARK: - String list editor

/// One `[String]` option — `disInjectionFiles`, `removeFiles` — as a card of
/// monospaced entries with an inline add row. No swipe: the trash sits on the
/// row and in its context menu, the way every card list in the app deletes.
struct SigningStringListEditor: View {
	var title: String
	var footer: String?
	@Binding var items: [String]

	@State private var _draft = ""

	private var _trimmed: String {
		_draft.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var _canAdd: Bool {
		!_trimmed.isEmpty && !items.contains(_trimmed)
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				VStack(alignment: .leading, spacing: 8) {
					BSSectionHeader(
						title: title,
						trailing: items.isEmpty ? nil : String(items.count)
					)
					.accessibilityAddTraits(.isHeader)

					VStack(spacing: 0) {
						if items.isEmpty {
							_bsEmptyBlock(
								icon: "list.bullet",
								message: .localized("No entries yet.")
							)
						} else {
							ForEach(items, id: \.self) { item in
								if item != items.first {
									_bsHairline()
								}
								_itemRow(item)
							}
						}

						_bsHairline()

						_addRow()
					}
					.bsCard()

					if let footer {
						Text(footer)
							.font(.caption)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
							.padding(.horizontal, 4)
					}
				}
			}
			.padding(16)
		}
		.bsScreen()
		.scrollDismissesKeyboard(.interactively)
		.navigationTitle(title)
	}

	@ViewBuilder
	private func _itemRow(_ item: String) -> some View {
		HStack(spacing: 12) {
			Text(item)
				.font(.system(.subheadline, design: .monospaced))
				.foregroundStyle(.primary)
				.lineLimit(2)
				.multilineTextAlignment(.leading)

			Spacer(minLength: 8)

			Button(role: .destructive) {
				BSHaptics.error()
				items.removeAll { $0 == item }
			} label: {
				Image(systemName: "trash")
					.font(.system(size: 15, weight: .semibold))
					.foregroundStyle(BS.danger)
					.frame(width: 34, height: 34)
					.background(BS.danger.opacity(0.12), in: Circle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(.localized("Delete"))
			.accessibilityValue(item)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.contextMenu {
			Button(role: .destructive) {
				items.removeAll { $0 == item }
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private func _addRow() -> some View {
		HStack(spacing: 12) {
			_bsIconWell("plus")

			TextField(.localized("Add value"), text: $_draft)
				.font(.system(.subheadline, design: .monospaced))
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.submitLabel(.done)
				.onSubmit { _add() }
				.accessibilityLabel(.localized("Add value"))

			Spacer(minLength: 8)

			Button {
				BSHaptics.tap()
				_add()
			} label: {
				Text(.localized("Add"))
					.font(.subheadline.weight(.semibold))
			}
			.foregroundStyle(BS.accent)
			.disabled(!_canAdd)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}

	private func _add() {
		guard _canAdd else { return }
		items.append(_trimmed)
		_draft = ""
	}
}

// MARK: - Injection files editor

/// The chosen tweak files: importer on the corner button, trash and a
/// per-file configuration push on each row. Writes through the same
/// `injectionFiles` array SigningTweaksView does — same store path, same
/// `moveAndStore`/`deleteStored` calls.
struct SigningInjectionFilesEditor: View {
	@Binding var options: Options

	@State private var _isImportingPresenting = false

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(alignment: .leading, spacing: 8) {
					BSSectionHeader(
						title: .localized("Files"),
						trailing: options.injectionFiles.isEmpty
							? nil
							: String(options.injectionFiles.count)
					)
					.accessibilityAddTraits(.isHeader)

					VStack(spacing: 0) {
						if options.injectionFiles.isEmpty {
							_bsEmptyBlock(
								icon: "shippingbox",
								message: .localized("No files chosen.")
							)
						} else {
							ForEach(options.injectionFiles, id: \.absoluteString) { file in
								if file != options.injectionFiles.first {
									_bsHairline()
								}
								_fileRow(file)
							}
						}
					}
					.bsCard()

					Text(.localized("Each file can carry its own injection path, folder and extension settings."))
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.horizontal, 4)
				}
			}
			.padding(16)
		}
		.bsScreen()
		.navigationTitle(.localized("Tweak Files"))
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				BSCornerButton(glyph: .plus, label: .localized("Add Tweak File")) {
					_isImportingPresenting = true
				}
			}
		}
		.sheet(isPresented: $_isImportingPresenting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.dylib, .deb, .framework, .tweakBundle, .appExtension],
				allowsMultipleSelection: true,
				onDocumentsPicked: { urls in
					guard !urls.isEmpty else { return }

					for url in urls {
						FileManager.default.moveAndStore(url, with: "BatSignTweak") { url in
							options.injectionFiles.append(url)
						}
					}
				}
			)
			.ignoresSafeArea()
		}
	}

	@ViewBuilder
	private func _fileRow(_ file: URL) -> some View {
		let isCustom = (options.injectionFileConfigurations ?? [:])[
			file.standardizedFileURL.absoluteString
		]?.useCustomSettings == true

		NavigationLink {
			SigningInjectionFileConfigEditor(
				fileName: file.lastPathComponent,
				configuration: _configBinding(for: file)
			)
		} label: {
			HStack(spacing: 12) {
				Image(systemName: _symbol(for: file))
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(BS.accent)
					.frame(width: 42, height: 42)
					.background(
						BS.accent.opacity(0.12),
						in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					)
					.accessibilityHidden(true)

				Text(file.lastPathComponent)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(2)
					.multilineTextAlignment(.leading)

				Spacer(minLength: 8)

				if isCustom {
					Text(.localized("Custom"))
						.font(.caption.weight(.semibold))
						.foregroundStyle(BS.accent)
				}

				_bsChevron()
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(file.lastPathComponent)
		.accessibilityValue(isCustom ? .localized("Custom settings") : .localized("Global settings"))
		.contextMenu {
			Button(role: .destructive) {
				_delete(file)
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
	}

	private func _configBinding(for file: URL) -> Binding<TweakInjectionConfiguration> {
		let key = file.standardizedFileURL.absoluteString

		return Binding(
			get: { (options.injectionFileConfigurations ?? [:])[key] ?? .default },
			set: { newValue in
				var configurations = options.injectionFileConfigurations ?? [:]
				configurations[key] = newValue
				options.injectionFileConfigurations = configurations
			}
		)
	}

	private func _symbol(for file: URL) -> String {
		switch file.pathExtension.lowercased() {
		case "deb": "shippingbox"
		case "dylib": "cpu"
		case "framework": "shippingbox.and.arrow.backward"
		case "bundle": "folder.badge.gearshape"
		case "appex": "app.badge"
		default: "doc"
		}
	}

	private func _delete(_ file: URL) {
		FileManager.default.deleteStored(file) { url in
			if let index = options.injectionFiles.firstIndex(where: { $0 == url }) {
				options.injectionFiles.remove(at: index)
			}
		}
	}
}

// MARK: - Per-file injection configuration

/// One file's `TweakInjectionConfiguration`: off means the global path,
/// folder and extension rules apply; on means this file carries its own.
struct SigningInjectionFileConfigEditor: View {
	var fileName: String
	@Binding var configuration: TweakInjectionConfiguration

	private var _targetsBinding: Binding<[String]> {
		Binding(
			get: { configuration.extensionTargetBundleIdentifiers ?? [] },
			set: { configuration.extensionTargetBundleIdentifiers = $0 }
		)
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(spacing: 0) {
					_bsToggleRow(
						.localized("Custom Settings"),
						subtitle: .localized("Override the global injection settings for this file."),
						systemImage: "slider.horizontal.3",
						isOn: $configuration.useCustomSettings
					)
				}
				.bsCard()

				Text(fileName)
					.font(.system(.caption, design: .monospaced))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.padding(.horizontal, 4)

				if configuration.useCustomSettings {
					VStack(spacing: 0) {
						_bsPickerRow(
							.localized("Injection Path"),
							systemImage: "doc.badge.gearshape",
							selection: Binding(
								get: { configuration.injectPath ?? .executable_path },
								set: { configuration.injectPath = $0 }
							),
							values: Options.InjectPath.allCases
						)

						_bsHairline()

						_bsPickerRow(
							.localized("Injection Folder"),
							systemImage: "folder.badge.gearshape",
							selection: Binding(
								get: { configuration.injectFolder ?? .frameworks },
								set: { configuration.injectFolder = $0 }
							),
							values: Options.InjectFolder.allCases
						)

						_bsHairline()

						_bsToggleRow(
							.localized("Inject into Extensions"),
							subtitle: .localized("Injects tweaks into app extensions and plug-ins."),
							systemImage: "syringe",
							isOn: $configuration.injectIntoExtensions
						)

						_bsHairline()

						_bsToggleRow(
							.localized("Limit to Extensions"),
							subtitle: .localized("Targets only the bundle identifiers you list."),
							systemImage: "ellipsis.circle",
							isOn: Binding(
								get: { configuration.extensionTargetBundleIdentifiers != nil },
								set: { configuration.extensionTargetBundleIdentifiers = $0 ? [] : nil }
							)
						)

						if configuration.extensionTargetBundleIdentifiers != nil {
							_bsHairline()

							NavigationLink {
								SigningStringListEditor(
									title: .localized("Extension Targets"),
									footer: .localized("Bundle identifiers of the extensions this file injects into. An empty list keeps every extension."),
									items: _targetsBinding
								)
							} label: {
								_bsRow(
									icon: "app.badge",
									title: .localized("Extension Targets"),
									subtitle: .localized("Bundle identifiers this file injects into.")
								) {
									HStack(spacing: 6) {
										Text(String.localized("%d", arguments: _targetsBinding.wrappedValue.count))
											.font(.subheadline)
											.foregroundStyle(.secondary)
										_bsChevron()
									}
								}
							}
							.buttonStyle(.plain)
						}
					}
					.bsCard()
				} else {
					Text(.localized("The global injection settings apply to this file."))
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.horizontal, 4)
				}
			}
			.padding(16)
		}
		.bsScreen()
		.navigationTitle(fileName)
		.navigationBarTitleDisplayMode(.inline)
	}
}
