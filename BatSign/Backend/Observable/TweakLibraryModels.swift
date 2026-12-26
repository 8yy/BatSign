import Foundation

enum TweakFileKind: String, Codable, CaseIterable, Identifiable {
	case dylib
	case deb
	case framework
	case bundle
	case appExtension
	case other

	var id: String { rawValue }

	init(fileExtension: String) {
		switch fileExtension.lowercased() {
		case "dylib": self = .dylib
		case "deb": self = .deb
		case "framework": self = .framework
		case "bundle": self = .bundle
		case "appex": self = .appExtension
		default: self = .other
		}
	}

	var isInjectable: Bool { [.dylib, .deb, .framework, .bundle].contains(self) }
}

struct TweakInjectionConfiguration: Codable, Equatable, Hashable, Sendable {
	var useCustomSettings: Bool
	var injectPath: Options.InjectPath?
	var injectFolder: Options.InjectFolder?
	var injectIntoExtensions: Bool
	/// Nil preserves the legacy behavior of targeting every discovered extension.
	var extensionTargetBundleIdentifiers: [String]? = nil

	static let `default` = TweakInjectionConfiguration(
		useCustomSettings: false,
		injectPath: nil,
		injectFolder: nil,
		injectIntoExtensions: false,
		extensionTargetBundleIdentifiers: nil
	)

	var resolvedPath: Options.InjectPath { injectPath ?? .executable_path }
	var resolvedFolder: Options.InjectFolder { injectFolder ?? .frameworks }
}

struct TweakLibraryComponent: Codable, Identifiable, Equatable {
	var id: UUID
	var fileName: String
	var relativePath: String
	var kind: TweakFileKind
	var fileSize: Int64
	var isEnabled: Bool
	var configuration: TweakInjectionConfiguration?

	init(
		id: UUID = UUID(),
		fileName: String,
		relativePath: String? = nil,
		kind: TweakFileKind? = nil,
		fileSize: Int64 = 0,
		isEnabled: Bool = true,
		configuration: TweakInjectionConfiguration? = nil
	) {
		self.id = id
		self.fileName = fileName
		self.relativePath = relativePath ?? fileName
		self.kind = kind ?? TweakFileKind(fileExtension: URL(fileURLWithPath: fileName).pathExtension)
		self.fileSize = max(0, fileSize)
		self.isEnabled = isEnabled
		self.configuration = configuration
	}
}

struct TweakLibraryVersion: Codable, Identifiable, Equatable {
	var id: UUID
	var label: String
	var createdAt: Date
	var components: [TweakLibraryComponent]

	init(id: UUID = UUID(), label: String, createdAt: Date = Date(), components: [TweakLibraryComponent]) {
		self.id = id
		self.label = label
		self.createdAt = createdAt
		self.components = components
	}

	var totalSize: Int64 { components.reduce(0) { $0 + $1.fileSize } }
	var enabledComponents: [TweakLibraryComponent] { components.filter(\.isEnabled) }
}

struct TweakLibraryFolder: Codable, Identifiable, Equatable {
	var id: UUID
	var name: String
	var createdAt: Date

	init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
		self.id = id
		self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
		self.createdAt = createdAt
	}
}

struct ManagedTweak: Codable, Identifiable, Equatable {
	var id: UUID
	var name: String
	var notes: String?
	var createdAt: Date
	var isEnabled: Bool
	var versions: [TweakLibraryVersion]
	var selectedVersionID: UUID?
	var folderID: UUID?
		var injectByDefault: Bool
		var targetBundleIdentifiers: [String]
	/// Optional so previously persisted v1 library snapshots continue to decode.
	var targetRule: TweakTargetRule? = nil
		var configuration: TweakInjectionConfiguration

	init(
		id: UUID = UUID(),
		name: String,
		notes: String? = nil,
		createdAt: Date = Date(),
		isEnabled: Bool = true,
		versions: [TweakLibraryVersion] = [],
		selectedVersionID: UUID? = nil,
		folderID: UUID? = nil,
		injectByDefault: Bool = false,
		targetBundleIdentifiers: [String] = [],
		targetRule: TweakTargetRule? = nil,
		configuration: TweakInjectionConfiguration = .default
	) {
		self.id = id
		self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
		self.notes = notes
		self.createdAt = createdAt
		self.isEnabled = isEnabled
		self.versions = versions
		self.selectedVersionID = selectedVersionID
		self.folderID = folderID
		self.injectByDefault = injectByDefault
		self.targetBundleIdentifiers = Array(Set(targetBundleIdentifiers.filter { !$0.isEmpty })).sorted()
		self.targetRule = targetRule
		self.configuration = configuration
	}

	var selectedVersion: TweakLibraryVersion? {
		if let selectedVersionID, let version = versions.first(where: { $0.id == selectedVersionID }) {
			return version
		}
		return versions.max(by: { $0.createdAt < $1.createdAt })
	}

	var enabledComponents: [TweakLibraryComponent] {
		guard isEnabled else { return [] }
		return selectedVersion?.enabledComponents ?? []
	}

	var resolvedTargetRule: TweakTargetRule { targetRule ?? .allApps }

	func permitsAutomaticInjection(for bundleIdentifier: String?) -> Bool {
		resolvedTargetRule.permits(bundleIdentifier: bundleIdentifier, targets: targetBundleIdentifiers)
	}
}
