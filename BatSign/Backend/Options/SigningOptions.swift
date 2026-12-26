//
//  SigningOptions.swift
//  BatSign
//
//  Created by samara on 14.10.2026.
//

import Foundation

// MARK: - SigningOptions

/// The value type behind every signing option in the app.
///
/// This type exists to make one guarantee the old flat `Options` blob could
/// not: a decode failure on a *single* field must never discard the other 31.
/// The previous implementation decoded the whole struct with one `try?` — one
/// missing key reset every option to defaults, including the user's injection
/// configuration, identifier replacements and PPQ string. Here every field is
/// read through `decodeIfPresent` and falls back to that field's own default,
/// so a blob written by any known schema version decodes to "everything this
/// build understands, defaults for the rest".
///
/// Property names and raw values are a **persistence contract**: they travel
/// through `UserDefaults` across app updates and are the wire format of the
/// stored envelope. They are never renamed in place — renames happen only in
/// the `SigningOptionsMigrator` step table, which rewrites raw JSON keys
/// before this type ever sees them.
struct SigningOptions: Codable, Equatable {

	// MARK: Pre Modifications

	/// App name
	var appName: String?
	/// App version
	var appVersion: String?
	/// App bundle identifer
	var appIdentifier: String?
	/// App entitlements
	var appEntitlementsFile: URL?
	/// App apparence (i.e. Light/Dark/Default)
	var appAppearance: AppAppearance
	/// App minimum iOS requirement (i.e. iOS 11.0)
	var minimumAppRequirement: MinimumAppRequirement
	/// Signing options
	var signingOption: SigningOption

	// MARK: Options

	/// Inject path (i.e. `@rpath`)
	var injectPath: InjectPath
	/// Inject folder (i.e. `Frameworks/`)
	var injectFolder: InjectFolder
	/// Random string appended to the app identifier
	var ppqString: String
	/// Basic protection against PPQ
	var ppqProtection: Bool
	/// (Better) protection against PPQ
	var dynamicProtection: Bool
	/// App identifiers list which matches and replaces
	var identifiers: [String: String]
	/// App name list which matches and replaces
	var displayNames: [String: String]
	/// Array of files (`.dylib`, `.deb` ) to extract and inject
	var injectionFiles: [URL]
	/// Optional overrides for individual selected files. Missing keys retain the
	/// historical global injection settings and old saved Options decode as nil.
	var injectionFileConfigurations: [String: TweakInjectionConfiguration]?
	/// Mach-o load paths to remove (i.e. `@executable_path/demo1.dylib`)
	var disInjectionFiles: [String]
	/// App files to remove from (i.e. `Frameworks/CydiaSubstrate.framework`)
	var removeFiles: [String]
	/// If app should have filesharing forcefully enabled
	var fileSharing: Bool
	/// If app should have iTunes filesharing forcefully enabled
	var itunesFileSharing: Bool
	/// If app should have Pro Motion enabled (may not be needed)
	var proMotion: Bool
	/// If app should have Game Mode enabled
	var gameMode: Bool
	/// If app should use fullscreen (iPad mainly)
	var ipadFullscreen: Bool
	/// If app shouldn't have URL Schemes
	var removeURLScheme: Bool
	/// If app should not include a `embedded.mobileprovision` (useful for JB detection)
	var removeProvisioning: Bool
	/// Forcefully rename string files for App name
	var changeLanguageFilesForCustomDisplayName: Bool
	/// If tweaks should be injected into all app extensions (PlugIns and Extensions)
	var injectIntoExtensions: Bool

	// MARK: Experiments

	/// Modifies app to support liquid glass
	var experiment_supportLiquidGlass: Bool
	/// Modifies app to disable liquid glass
	var experiment_disableLiquidGlass: Bool
	/// Modifies application to use ElleKit instead of CydiaSubstrate
	var experiment_replaceSubstrateWithEllekit: Bool

	// MARK: Post Modifications

	var post_installAppAfterSigned: Bool
	/// This will delete your imported application after signing, to save on using unneeded space.
	var post_deleteAppAfterSigned: Bool

	// MARK: Schema

	/// The schema version this build writes.
	///
	/// A stored envelope whose version is *higher* than this value was written
	/// by a newer build: this build reads it (tolerantly) but must not write it
	/// back, or it would silently strip fields it does not know about.
	/// Version history:
	/// - 1: the legacy flat blob written directly under `signing_options`
	/// - 2: the versioned envelope under `signing_options.envelope`
	static let currentSchemaVersion = 2

	// MARK: Defaults

	/// Field-by-field defaults, and the value `resetToDefaults()` returns.
	///
	/// Held in a `static let` so the random PPQ string is generated once per
	/// process rather than once per reset — two resets inside one launch must
	/// not produce two different identifiers.
	static let defaultOptions = SigningOptions()

	// MARK: Coding Keys

	/// The persistence contract, spelled out.
	///
	/// Explicit because the tolerant `init(from:)` below must name every key,
	/// and because a synthesized `CodingKeys` silently renames itself the day a
	/// property is renamed — taking the stored data with it. Adding a field
	/// means adding a case here; `SigningFieldID.assertFieldCount()` fails the
	/// debug build if the two ever drift apart.
	enum CodingKeys: String, CodingKey {
		case appName
		case appVersion
		case appIdentifier
		case appEntitlementsFile
		case appAppearance
		case minimumAppRequirement
		case signingOption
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
		case experiment_supportLiquidGlass
		case experiment_disableLiquidGlass
		case experiment_replaceSubstrateWithEllekit
		case post_installAppAfterSigned
		case post_deleteAppAfterSigned
	}

	// MARK: - Defaults (Raw Values)

	/// Default random value for `ppqString`
	static func randomString() -> String {
		String((0..<6).compactMap { _ in UUID().uuidString.randomElement() })
	}

	// MARK: - Enums

	// duplicate values are not recommended!

	enum AppAppearance: String, Codable, CaseIterable, Hashable, Sendable, LocalizedDescribable {
		case `default`
		case light = "Light"
		case dark = "Dark"

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .light: .localized("Light")
			case .dark: .localized("Dark")
			}
		}
	}

	enum MinimumAppRequirement: String, Codable, CaseIterable, Hashable, Sendable, LocalizedDescribable {
		case `default`
		case v16 = "16.0"
		case v15 = "15.0"
		case v14 = "14.0"
		case v13 = "13.0"
		case v12 = "12.0"

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .v16: "16.0"
			case .v15: "15.0"
			case .v14: "14.0"
			case .v13: "13.0"
			case .v12: "12.0"
			}
		}
	}

	enum SigningOption: String, Codable, CaseIterable, Hashable, Sendable, LocalizedDescribable {
		case `default`
		case onlyModify
		case adhoc

		var localizedDescription: String {
			switch self {
			case .default: .localized("Default")
			case .onlyModify: .localized("Modify")
			case .adhoc: .localized("Ad-hoc")
			}
		}
	}

	enum InjectPath: String, Codable, CaseIterable, Hashable, Sendable, LocalizedDescribable {
		case executable_path = "@executable_path"
		case rpath = "@rpath"
	}

	enum InjectFolder: String, Codable, CaseIterable, Hashable, Sendable, LocalizedDescribable {
		case root = "/"
		case frameworks = "/Frameworks/"
	}
}

// MARK: - SigningOptions (Initialization)

extension SigningOptions {

	/// Every field at its default, PPQ string freshly randomized.
	///
	/// Lives in an extension so the memberwise initializer keeps working for
	/// callers that set fields positionally by label.
	init() {
		self.appName = nil
		self.appVersion = nil
		self.appIdentifier = nil
		self.appEntitlementsFile = nil
		self.appAppearance = .default
		self.minimumAppRequirement = .default
		self.signingOption = .default
		self.injectPath = .executable_path
		self.injectFolder = .frameworks
		self.ppqString = SigningOptions.randomString()
		self.ppqProtection = false
		self.dynamicProtection = false
		self.identifiers = [:]
		self.displayNames = [:]
		self.injectionFiles = []
		self.injectionFileConfigurations = nil
		self.disInjectionFiles = []
		self.removeFiles = []
		self.fileSharing = false
		self.itunesFileSharing = false
		self.proMotion = false
		self.gameMode = false
		self.ipadFullscreen = false
		self.removeURLScheme = false
		self.removeProvisioning = false
		self.changeLanguageFilesForCustomDisplayName = false
		self.injectIntoExtensions = false
		self.experiment_supportLiquidGlass = false
		self.experiment_disableLiquidGlass = false
		self.experiment_replaceSubstrateWithEllekit = false
		self.post_installAppAfterSigned = false
		self.post_deleteAppAfterSigned = false
	}

	/// Field-tolerant decode.
	///
	/// Every key is read through `try? decodeIfPresent`: absent keys, keys of
	/// the wrong shape, and raw values this build does not know (a future enum
	/// case) all collapse to that single field's default instead of failing the
	/// whole struct. `encode(to:)` stays synthesized — the encoder already
	/// skips nils, so the stored payload never grows dead keys.
	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let defaults = SigningOptions.defaultOptions

		self.appName = Self._read(String.self, .appName, from: container)
		self.appVersion = Self._read(String.self, .appVersion, from: container)
		self.appIdentifier = Self._read(String.self, .appIdentifier, from: container)
		self.appEntitlementsFile = Self._read(URL.self, .appEntitlementsFile, from: container)
		self.appAppearance = Self._read(AppAppearance.self, .appAppearance, from: container) ?? defaults.appAppearance
		self.minimumAppRequirement = Self._read(MinimumAppRequirement.self, .minimumAppRequirement, from: container) ?? defaults.minimumAppRequirement
		self.signingOption = Self._read(SigningOption.self, .signingOption, from: container) ?? defaults.signingOption
		self.injectPath = Self._read(InjectPath.self, .injectPath, from: container) ?? defaults.injectPath
		self.injectFolder = Self._read(InjectFolder.self, .injectFolder, from: container) ?? defaults.injectFolder
		self.ppqString = Self._read(String.self, .ppqString, from: container) ?? defaults.ppqString
		self.ppqProtection = Self._read(Bool.self, .ppqProtection, from: container) ?? defaults.ppqProtection
		self.dynamicProtection = Self._read(Bool.self, .dynamicProtection, from: container) ?? defaults.dynamicProtection
		self.identifiers = Self._read([String: String].self, .identifiers, from: container) ?? defaults.identifiers
		self.displayNames = Self._read([String: String].self, .displayNames, from: container) ?? defaults.displayNames
		self.injectionFiles = Self._read([URL].self, .injectionFiles, from: container) ?? defaults.injectionFiles
		self.injectionFileConfigurations = Self._read(
			[String: TweakInjectionConfiguration].self,
			.injectionFileConfigurations,
			from: container
		)
		self.disInjectionFiles = Self._read([String].self, .disInjectionFiles, from: container) ?? defaults.disInjectionFiles
		self.removeFiles = Self._read([String].self, .removeFiles, from: container) ?? defaults.removeFiles
		self.fileSharing = Self._read(Bool.self, .fileSharing, from: container) ?? defaults.fileSharing
		self.itunesFileSharing = Self._read(Bool.self, .itunesFileSharing, from: container) ?? defaults.itunesFileSharing
		self.proMotion = Self._read(Bool.self, .proMotion, from: container) ?? defaults.proMotion
		self.gameMode = Self._read(Bool.self, .gameMode, from: container) ?? defaults.gameMode
		self.ipadFullscreen = Self._read(Bool.self, .ipadFullscreen, from: container) ?? defaults.ipadFullscreen
		self.removeURLScheme = Self._read(Bool.self, .removeURLScheme, from: container) ?? defaults.removeURLScheme
		self.removeProvisioning = Self._read(Bool.self, .removeProvisioning, from: container) ?? defaults.removeProvisioning
		self.changeLanguageFilesForCustomDisplayName = Self._read(
			Bool.self, .changeLanguageFilesForCustomDisplayName, from: container
		) ?? defaults.changeLanguageFilesForCustomDisplayName
		self.injectIntoExtensions = Self._read(Bool.self, .injectIntoExtensions, from: container) ?? defaults.injectIntoExtensions
		self.experiment_supportLiquidGlass = Self._read(
			Bool.self, .experiment_supportLiquidGlass, from: container
		) ?? defaults.experiment_supportLiquidGlass
		self.experiment_disableLiquidGlass = Self._read(
			Bool.self, .experiment_disableLiquidGlass, from: container
		) ?? defaults.experiment_disableLiquidGlass
		self.experiment_replaceSubstrateWithEllekit = Self._read(
			Bool.self, .experiment_replaceSubstrateWithEllekit, from: container
		) ?? defaults.experiment_replaceSubstrateWithEllekit
		self.post_installAppAfterSigned = Self._read(
			Bool.self, .post_installAppAfterSigned, from: container
		) ?? defaults.post_installAppAfterSigned
		self.post_deleteAppAfterSigned = Self._read(
			Bool.self, .post_deleteAppAfterSigned, from: container
		) ?? defaults.post_deleteAppAfterSigned
	}

	/// One unreadable key must cost one field, not the file.
	private static func _read<Value: Decodable>(
		_ type: Value.Type,
		_ key: CodingKeys,
		from container: KeyedDecodingContainer<CodingKeys>
	) -> Value? {
		try? container.decodeIfPresent(type, forKey: key)
	}
}

// MARK: - LocalizedDescribable

protocol LocalizedDescribable {
	var localizedDescription: String { get }
}

extension LocalizedDescribable where Self: RawRepresentable, RawValue == String {
	var localizedDescription: String {
		let localized = NSLocalizedString(self.rawValue, comment: "")
		return localized == self.rawValue ? self.rawValue : localized
	}
}

// MARK: - Options

/// Every call site in the app spells the options type `Options`.
///
/// The type now lives in `SigningOptions.swift` (so the storage layer owns its
/// own value type), and this alias keeps the existing surface —
/// `Options.InjectPath`, `options: Options = OptionsManager.shared.options`,
/// `Options.defaultOptions` — compiling without touching a single view.
typealias Options = SigningOptions
