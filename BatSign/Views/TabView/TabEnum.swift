//
//  TabEnum.swift
//  BatSign
//
//  Activity, Apps, and Settings form the main navigation.
//  Apps and Library share the Apps hub.
//

import SwiftUI
import NimbleViews

enum TabEnum: String, CaseIterable, Hashable {
	case activity
	case sources
	case apps
	case settings
	case updates

	/// Older saved launch values migrate to the three tabs that still exist.
	static func migrating(_ raw: String) -> TabEnum {
		switch raw {
		case "sources", "today", "library", "search": return .apps
		case "updates": return .apps
		default: return TabEnum(rawValue: raw).flatMap { defaultTabs.contains($0) ? $0 : nil } ?? .apps
		}
	}

	var title: String {
		switch self {
		case .activity: return .localized("Activity")
		case .sources: 	return .localized("Sources")
		case .apps: 	return .localized("Apps")
		case .settings: 	return .localized("Settings")
		case .updates: 	return .localized("Updates")
		}
	}

	var icon: String {
		switch self {
		case .activity: return "clock.arrow.circlepath"
		case .sources: 	return "externaldrive.fill"
		case .apps: 	return "square.grid.2x2.fill"
		case .settings: 	return "gearshape.fill"
		case .updates: 	return "arrow.clockwise"
		}
	}

	@ViewBuilder
	static func view(for tab: TabEnum) -> some View {
		Group {
			switch tab {
			case .activity: BSActivityView()
			case .sources: BSSourcesView()
			case .apps: BSAppsHubView()
			case .settings: SettingsView()
			case .updates: UpdatesView()
			}
		}
		.tint(BS.accentText)
		.foregroundStyle(BS.primary, BS.secondary, BS.tertiary)
	}

	/// Exactly the three destinations in the reference design, in its tab order.
	static var defaultTabs: [TabEnum] {
		return [.activity, .apps, .settings]
	}

	static var customizableTabs: [TabEnum] {
		return []
	}
}

/// The Apps hub and external routes share the same destination selection.
enum BSAppsHubDestination: String, CaseIterable, Identifiable {
    case apps = "Apps"
    case library = "Library"

    var id: String { rawValue }
}

/// Shared selection so incoming IPA imports explicitly open Library.
@MainActor
final class BSTabSelection: ObservableObject {
    static let shared = BSTabSelection()
    @Published var selection: TabEnum
    @Published var appsDestination: BSAppsHubDestination = .apps
    /// Ephemeral root presentation permission, never restored from defaults.
    /// Root appeared + UIKit active + unlocked + protected data + lock cover dismissed.
    @Published var isImportPresentationReady = false
    /// Files owns a modal presenter until its dismissal completes, not merely
    /// until the document callback supplies URLs. Never restore this UI state.
    @Published var isImportFilePickerPresented = false
    @Published private(set) var activityLibraryScope: String?
    @Published private(set) var activityLibraryRequest = UUID()
    /// A fresh request must also pop a detail when Library is already selected.
    @Published private(set) var libraryNavigationRequest = UUID()
    @Published private(set) var pendingSignedInstallIDs: [String] = []
    @Published private(set) var pendingImportChoiceIDs: [String] = []
    @Published private(set) var pendingSigningEditIDs: [String] =
        UserDefaults.standard.stringArray(forKey: "BatSign.pendingSigningEditIDs") ?? []
    @Published private(set) var isSigningEditorPresented =
        !(UserDefaults.standard.stringArray(forKey: "BatSign.pendingSigningEditIDs") ?? []).isEmpty

    private let importChoiceFileURL: URL
    private var importChoiceStorageReady = false
    private static let importChoiceDefaultsKey = "BatSign.pendingImportChoiceIDs"
    private static let importChoiceByteLimit = 1024 * 1024
    private static let importChoiceCountLimit = 4096

    static func defaultImportChoiceFileURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BatSign", isDirectory: true)
            .appendingPathComponent("pending-import-choices.json")
    }

    private convenience init() {
        self.init(defaults: UserDefaults.standard, importChoiceFileURL: Self.defaultImportChoiceFileURL())
    }

    init(defaults: UserDefaults, importChoiceFileURL: URL) {
        self.importChoiceFileURL = importChoiceFileURL
        let stored = defaults.string(forKey: "BatSign.defaultTab") ?? TabEnum.apps.rawValue
        let restoredEdits = defaults.stringArray(forKey: "BatSign.pendingSigningEditIDs") ?? []
        selection = restoredEdits.isEmpty ? TabEnum.migrating(stored) : .activity
        pendingSigningEditIDs = restoredEdits
        isSigningEditorPresented = !restoredEdits.isEmpty
        restoreImportChoices(defaults: defaults)
    }

    private static func validImportChoiceID(_ id: String) -> Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && id.count <= 255
    }

    private static func encodedImportChoices(_ ids: [String]) -> Data? {
        guard ids.count <= importChoiceCountLimit,
              ids.allSatisfy({ validImportChoiceID($0) }),
              Set(ids).count == ids.count,
              let data = try? JSONEncoder().encode(ids),
              data.count <= importChoiceByteLimit else { return nil }
        return data
    }

    private func restoreImportChoices(defaults: UserDefaults) {
        do {
            // Only a positively missing file permits legacy migration. Unreadable,
            // malformed and oversized stores retain their bytes and block writes.
            let handle = try FileHandle(forReadingFrom: importChoiceFileURL)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: Self.importChoiceByteLimit + 1) ?? Data()
            guard data.count <= Self.importChoiceByteLimit,
                  let ids = try? JSONDecoder().decode([String].self, from: data),
                  Self.encodedImportChoices(ids) != nil else { return }
            importChoiceStorageReady = true
            pendingImportChoiceIDs = ids
        } catch {
            guard (error as NSError).domain == NSCocoaErrorDomain,
                  [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains((error as NSError).code) else { return }
            let legacyValue = defaults.object(forKey: Self.importChoiceDefaultsKey)
            guard legacyValue == nil || legacyValue is [String] else { return }
            let legacy = legacyValue as? [String] ?? []
            guard legacy.count <= Self.importChoiceCountLimit,
                  legacy.allSatisfy({ Self.validImportChoiceID($0) }) else { return }
            var seen = Set<String>()
            let ids = legacy.filter { seen.insert($0).inserted }
            guard Self.encodedImportChoices(ids) != nil else { return }
            importChoiceStorageReady = true
            guard saveImportChoices(ids) else {
                importChoiceStorageReady = false
                return
            }
            pendingImportChoiceIDs = ids
        }
    }

    private func saveImportChoices(_ ids: [String]) -> Bool {
        guard importChoiceStorageReady, let data = Self.encodedImportChoices(ids) else { return false }
        do {
            try FileManager.default.createDirectory(at: importChoiceFileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: importChoiceFileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// External imports and signed-install handoffs land on the single Activity
    /// surface, where the live job and the real Signed/Imports Library coexist.
    func openLibrary() {
        appsDestination = .apps
        libraryNavigationRequest = UUID()
        selection = .activity
    }

    func openActivityLibrary(scope: String) {
        activityLibraryScope = scope
        activityLibraryRequest = UUID()
        selection = .activity
    }

    func requestSignedInstall(_ id: String) {
        guard !id.isEmpty else { return }
        if !pendingSignedInstallIDs.contains(id) { pendingSignedInstallIDs.append(id) }
        openLibrary()
    }

    func consumeSignedInstall(_ id: String) {
        pendingSignedInstallIDs.removeAll { $0 == id }
    }

    @discardableResult
    func requestImportChoice(_ id: String) -> Bool {
        guard Self.validImportChoiceID(id) else { return false }
        var next = pendingImportChoiceIDs
        if !next.contains(id) { next.append(id) }
        guard saveImportChoices(next) else { return false }
        pendingImportChoiceIDs = next
        return true
    }

    @discardableResult
    func consumeImportChoice(_ id: String) -> Bool {
        guard Self.validImportChoiceID(id) else { return false }
        let next = pendingImportChoiceIDs.filter { $0 != id }
        guard saveImportChoices(next) else { return false }
        pendingImportChoiceIDs = next
        return true
    }

    func requestSigningEdit(_ id: String) {
        guard !id.isEmpty else { return }
        if !pendingSigningEditIDs.contains(id) { pendingSigningEditIDs.append(id) }
        UserDefaults.standard.set(pendingSigningEditIDs, forKey: "BatSign.pendingSigningEditIDs")
        isSigningEditorPresented = true
        appsDestination = .apps
        selection = .activity
    }

    func finishSigningEdit(_ id: String) {
        pendingSigningEditIDs.removeAll { $0 == id }
        UserDefaults.standard.set(pendingSigningEditIDs, forKey: "BatSign.pendingSigningEditIDs")
        isSigningEditorPresented = !pendingSigningEditIDs.isEmpty
    }
}
