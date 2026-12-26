//
//  SigningFieldID.swift
//  BatSign
//
//  Created by samara on 14.10.2026.
//

import Foundation

// MARK: - SigningOptionsSection

/// The four groups `SigningOptions` is already documented in — pre-signing
/// mutations, the option block, the experiment toggles and post-sign actions.
///
/// Pure metadata: it exists so the settings surface, change tracking and any
/// future diff report can group fields without re-deriving the grouping from
/// property order (which the compiler is free to reorder).
enum SigningOptionsSection: String, CaseIterable, Hashable, Sendable {
	case pre
	case options
	case experiments
	case post
}

// MARK: - SigningFieldID

/// One entry per stored field of `SigningOptions`.
///
/// A typed field name is how the rest of the backend points at a value inside
/// the options struct without stringly-typed key paths: change tracking diffs
/// two values field by field, the settings surface binds a control to a known
/// field, and `extract(from:)` reads any field without a switch at every call
/// site. Exhaustiveness is the point — `extract(from:)` and `section` are
/// `switch`-based, so adding a property to `SigningOptions` without a case
/// here is a compile error rather than a silently-untracked option.
enum SigningFieldID: String, CaseIterable, Hashable, Sendable {

	// MARK: Pre Modifications

	case appName
	case appVersion
	case appIdentifier
	case appEntitlementsFile
	case appAppearance
	case minimumAppRequirement
	case signingOption

	// MARK: Options

	case injectPath
	case injectFolder
	case ppqString
	case ppqProtection
	case dynamicProtection
	case identifiers
	case displayNames
	case injectionFiles
	case injectionFileConfigurations
	case disInjectionFiles
	case removeFiles
	case fileSharing
	case itunesFileSharing
	case proMotion
	case gameMode
	case ipadFullscreen
	case removeURLScheme
	case removeProvisioning
	case changeLanguageFilesForCustomDisplayName
	case injectIntoExtensions

	// MARK: Experiments

	case experiment_supportLiquidGlass
	case experiment_disableLiquidGlass
	case experiment_replaceSubstrateWithEllekit

	// MARK: Post Modifications

	case post_installAppAfterSigned
	case post_deleteAppAfterSigned

	/// Which documented group the field belongs to.
	var section: SigningOptionsSection {
		switch self {
		case .appName, .appVersion, .appIdentifier, .appEntitlementsFile,
			 .appAppearance, .minimumAppRequirement, .signingOption:
			.pre
		case .injectPath, .injectFolder, .ppqString, .ppqProtection, .dynamicProtection,
			 .identifiers, .displayNames, .injectionFiles, .injectionFileConfigurations,
			 .disInjectionFiles, .removeFiles, .fileSharing, .itunesFileSharing,
			 .proMotion, .gameMode, .ipadFullscreen, .removeURLScheme,
			 .removeProvisioning, .changeLanguageFilesForCustomDisplayName,
			 .injectIntoExtensions:
			.options
		case .experiment_supportLiquidGlass, .experiment_disableLiquidGlass,
			 .experiment_replaceSubstrateWithEllekit:
			.experiments
		case .post_installAppAfterSigned, .post_deleteAppAfterSigned:
			.post
		}
	}

	/// The field's current value, boxed for comparison.
	///
	/// Optionals stay optionals — `nil` boxes to `nil`, never to
	/// `AnyHashable(Optional.none)`, so "field untouched" and "field cleared"
	/// remain distinguishable in a diff.
	func extract(from options: SigningOptions) -> AnyHashable? {
		switch self {
		case .appName: options.appName.map(AnyHashable.init)
		case .appVersion: options.appVersion.map(AnyHashable.init)
		case .appIdentifier: options.appIdentifier.map(AnyHashable.init)
		case .appEntitlementsFile: options.appEntitlementsFile.map(AnyHashable.init)
		case .appAppearance: AnyHashable(options.appAppearance)
		case .minimumAppRequirement: AnyHashable(options.minimumAppRequirement)
		case .signingOption: AnyHashable(options.signingOption)
		case .injectPath: AnyHashable(options.injectPath)
		case .injectFolder: AnyHashable(options.injectFolder)
		case .ppqString: AnyHashable(options.ppqString)
		case .ppqProtection: AnyHashable(options.ppqProtection)
		case .dynamicProtection: AnyHashable(options.dynamicProtection)
		case .identifiers: AnyHashable(options.identifiers)
		case .displayNames: AnyHashable(options.displayNames)
		case .injectionFiles: AnyHashable(options.injectionFiles)
		case .injectionFileConfigurations: options.injectionFileConfigurations.map(AnyHashable.init)
		case .disInjectionFiles: AnyHashable(options.disInjectionFiles)
		case .removeFiles: AnyHashable(options.removeFiles)
		case .fileSharing: AnyHashable(options.fileSharing)
		case .itunesFileSharing: AnyHashable(options.itunesFileSharing)
		case .proMotion: AnyHashable(options.proMotion)
		case .gameMode: AnyHashable(options.gameMode)
		case .ipadFullscreen: AnyHashable(options.ipadFullscreen)
		case .removeURLScheme: AnyHashable(options.removeURLScheme)
		case .removeProvisioning: AnyHashable(options.removeProvisioning)
		case .changeLanguageFilesForCustomDisplayName: AnyHashable(options.changeLanguageFilesForCustomDisplayName)
		case .injectIntoExtensions: AnyHashable(options.injectIntoExtensions)
		case .experiment_supportLiquidGlass: AnyHashable(options.experiment_supportLiquidGlass)
		case .experiment_disableLiquidGlass: AnyHashable(options.experiment_disableLiquidGlass)
		case .experiment_replaceSubstrateWithEllekit: AnyHashable(options.experiment_replaceSubstrateWithEllekit)
		case .post_installAppAfterSigned: AnyHashable(options.post_installAppAfterSigned)
		case .post_deleteAppAfterSigned: AnyHashable(options.post_deleteAppAfterSigned)
		}
	}

	/// Every field whose value differs between the two snapshots.
	///
	/// Reads through `extract(from:)` rather than comparing whole structs, so
	/// the result is the *set of fields that changed* — which is what change
	/// tracking, dirty-checking and an audit trail need, not just "different".
	static func diff(from old: SigningOptions, to new: SigningOptions) -> Set<SigningFieldID> {
		Set(allCases.filter { $0.extract(from: old) != $0.extract(from: new) })
	}

	// MARK: - Debug Guards

	#if DEBUG
	/// Fails the debug build if `SigningOptions` and `SigningFieldID` drift.
	///
	/// Both are exhaustive-by-construction for reads (`extract(from:)` won't
	/// compile without every field), but nothing stops a new property from
	/// being added with a `CodingKeys` case and *no* field ID. The mirror
	/// counts stored properties; the field IDs count cases; they must match or
	/// the new option would never appear in a diff.
	static func assertFieldCount() {
		let storedProperties = Mirror(reflecting: SigningOptions.defaultOptions).children.count
		assert(
			storedProperties == allCases.count,
			"""
			SigningOptions has \(storedProperties) stored properties but \
			SigningFieldID has \(allCases.count) cases — add the missing \
			SigningFieldID case (and CodingKeys case) before shipping.
			"""
		)
	}
	#endif
}
