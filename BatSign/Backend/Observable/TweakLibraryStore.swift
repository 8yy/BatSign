import Foundation
import Combine

/// BatSign-owned persistent catalogue of reusable tweak files and settings.
/// This store is deliberately independent of `OptionsManager` until an explicit
/// signing integration translates a selected tweak into per-session options.
@MainActor
final class TweakLibraryStore: ObservableObject {
	static let shared = TweakLibraryStore()

	@Published private(set) var tweaks: [ManagedTweak] = []
	@Published private(set) var folders: [TweakLibraryFolder] = []
	@Published private(set) var lastPersistenceError: String?

	private let _defaults: UserDefaults
	private let _key = "BatSign.tweakLibrary.v1"
	private let _fileManager = FileManager.default
	private static let maximumImportedBytes: Int64 = 1024 * 1024 * 1024
	private static let maximumImportedEntries = 10_000

	var libraryRoot: URL {
		URL.documentsDirectory.appendingPathComponent("ManagedTweaks", isDirectory: true)
	}

	private var canonicalLibraryRoot: URL {
		libraryRoot.resolvingSymlinksInPath().standardizedFileURL
	}

	private struct Snapshot: Codable {
		var tweaks: [ManagedTweak]
		var folders: [TweakLibraryFolder]
	}

	init(defaults: UserDefaults = .standard) {
		_defaults = defaults
		guard let data = defaults.data(forKey: _key),
			let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
		else { return }
		tweaks = snapshot.tweaks
		folders = snapshot.folders
		repairReferences()
	}

	@discardableResult
	func addTweak(_ tweak: ManagedTweak) -> UUID {
		guard !tweaks.contains(where: { $0.id == tweak.id }) else { return tweak.id }
		tweaks.append(tweak)
		persist()
		return tweak.id
	}

	/// Imports picked files into a managed tweak and stores bytes under
	/// ManagedTweaks/<tweak-id>/<version-id>/. Directory bundles are copied whole.
	/// Returns nil on failure; partial copies and their parent are cleaned up.
	func importTweak(name: String, from urls: [URL], versionLabel: String = "1.0") -> UUID? {
		let sources = urls
		guard !sources.isEmpty else { return nil }

		let tweakID = UUID()
		let versionID = UUID()
		let destinationDirectory = libraryRoot
			.appendingPathComponent(tweakID.uuidString, isDirectory: true)
			.appendingPathComponent(versionID.uuidString, isDirectory: true)
		var importedComponents: [TweakLibraryComponent] = []
		do {
			try ensureManagedDirectory(libraryRoot)
			try ensureManagedDirectory(libraryRoot.appendingPathComponent(tweakID.uuidString, isDirectory: true))
			try _fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
			guard Self.isContained(destinationDirectory, in: libraryRoot, resolvingSymlinks: true) else {
				throw CocoaError(.fileWriteNoPermission)
			}
			var usedNames = Set<String>()
					for source in sources {
						let accessing = source.startAccessingSecurityScopedResource()
						defer { if accessing { source.stopAccessingSecurityScopedResource() } }
						let ext = source.pathExtension.lowercased()
						guard TweakFileKind(fileExtension: ext) != .other else { throw CocoaError(.fileReadUnsupportedScheme) }
						let isDirectoryKind = ["framework", "bundle", "appex"].contains(ext)
						guard let sourceValues = try? source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
							sourceValues.isSymbolicLink != true,
							(isDirectoryKind == (sourceValues.isDirectory == true)) else { throw CocoaError(.fileReadNoPermission) }
						_ = try Self.preflightImport(at: source)
				var destinationName = source.lastPathComponent
				var counter = 2
				while usedNames.contains(destinationName.lowercased()) ||
					_fileManager.fileExists(atPath: destinationDirectory.appendingPathComponent(destinationName).path) {
					let ext = source.pathExtension
					let base = source.deletingPathExtension().lastPathComponent
					destinationName = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
					counter += 1
				}
					let destination = try managedComponentURL(tweakID: tweakID, versionID: versionID, fileName: destinationName, mustExist: false)
					try _fileManager.copyItem(at: source, to: destination)
					guard Self.isContained(destination, in: destinationDirectory, resolvingSymlinks: true) else {
						throw CocoaError(.fileWriteNoPermission)
					}
					_ = try Self.preflightImport(at: destination)
				usedNames.insert(destinationName.lowercased())
				let values = try destination.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
				let size = values.isDirectory == true ? Self.recursiveSize(at: destination) : Int64(values.fileSize ?? 0)
				importedComponents.append(TweakLibraryComponent(
					fileName: destinationName,
					relativePath: "\(tweakID.uuidString)/\(versionID.uuidString)/\(destinationName)",
					kind: TweakFileKind(fileExtension: URL(fileURLWithPath: destinationName).pathExtension),
					fileSize: size
				))
			}
			guard !importedComponents.isEmpty else { throw CocoaError(.fileReadUnknown) }
			let version = TweakLibraryVersion(id: versionID, label: versionLabel, components: importedComponents)
			let firstName = sources[0].deletingPathExtension().lastPathComponent
			let tweak = ManagedTweak(id: tweakID, name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? firstName : name, versions: [version], selectedVersionID: versionID)
			tweaks.insert(tweak, at: 0)
			persist()
			if lastPersistenceError != nil { throw CocoaError(.fileWriteUnknown) }
			return tweakID
		} catch {
			try? removeManagedDirectory(tweakID: tweakID)
			tweaks.removeAll { $0.id == tweakID }
			lastPersistenceError = error.localizedDescription
			return nil
		}
	}

	func importVersion(for tweakID: UUID, from urls: [URL], label: String) -> UUID? {
		guard let tweakIndex = tweaks.firstIndex(where: { $0.id == tweakID }), !urls.isEmpty else { return nil }
		let previousTweak = tweaks[tweakIndex]
		let versionID = UUID()
		let directory = libraryRoot.appendingPathComponent(tweakID.uuidString, isDirectory: true)
			.appendingPathComponent(versionID.uuidString, isDirectory: true)
			var components: [TweakLibraryComponent] = []
			do {
				try ensureManagedDirectory(libraryRoot)
				try ensureManagedDirectory(libraryRoot.appendingPathComponent(tweakID.uuidString, isDirectory: true))
				try _fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
				guard Self.isContained(directory, in: libraryRoot, resolvingSymlinks: true) else {
					throw CocoaError(.fileWriteNoPermission)
				}
				var names = Set<String>()
					for source in urls {
						let accessing = source.startAccessingSecurityScopedResource()
						defer { if accessing { source.stopAccessingSecurityScopedResource() } }
						let ext = source.pathExtension.lowercased()
					guard TweakFileKind(fileExtension: ext) != .other else { throw CocoaError(.fileReadUnsupportedScheme) }
					let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
					guard values.isSymbolicLink != true,
						(["framework", "bundle", "appex"].contains(ext) == (values.isDirectory == true)) else { throw CocoaError(.fileReadNoPermission) }
						_ = try Self.preflightImport(at: source)
				var fileName = source.lastPathComponent
				var suffix = 2
				while names.contains(fileName.lowercased()) || _fileManager.fileExists(atPath: directory.appendingPathComponent(fileName).path) {
					let base = source.deletingPathExtension().lastPathComponent
					fileName = source.pathExtension.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(source.pathExtension)"
					suffix += 1
				}
					let destination = try managedComponentURL(tweakID: tweakID, versionID: versionID, fileName: fileName, mustExist: false)
					try _fileManager.copyItem(at: source, to: destination)
					guard Self.isContained(destination, in: directory, resolvingSymlinks: true) else {
						throw CocoaError(.fileWriteNoPermission)
					}
					_ = try Self.preflightImport(at: destination)
				names.insert(fileName.lowercased())
				let copiedValues = try destination.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
				let size = copiedValues.isDirectory == true ? Self.recursiveSize(at: destination) : Int64(copiedValues.fileSize ?? 0)
				components.append(TweakLibraryComponent(fileName: fileName, relativePath: "\(tweakID.uuidString)/\(versionID.uuidString)/\(fileName)", kind: TweakFileKind(fileExtension: URL(fileURLWithPath: fileName).pathExtension), fileSize: size))
			}
			guard !components.isEmpty else { throw CocoaError(.fileReadUnknown) }
			tweaks[tweakIndex].versions.append(TweakLibraryVersion(id: versionID, label: label, components: components))
				tweaks[tweakIndex].selectedVersionID = versionID
				persist()
				if lastPersistenceError != nil { throw CocoaError(.fileWriteUnknown) }
				return versionID
			} catch {
				try? removeManagedDirectory(tweakID: tweakID, versionID: versionID)
				if let currentIndex = tweaks.firstIndex(where: { $0.id == tweakID }) { tweaks[currentIndex] = previousTweak }
				let importError = error.localizedDescription
				persist()
				lastPersistenceError = importError
				return nil
		}
	}

	func fileURL(for tweakID: UUID, version: TweakLibraryVersion, component: TweakLibraryComponent) -> URL? {
		guard let url = try? managedComponentURL(tweakID: tweakID, versionID: version.id, component: component, mustExist: true) else {
			return nil
		}
		return url
	}

	func fileURLs(for tweak: ManagedTweak) -> [URL] {
		guard let version = tweak.selectedVersion else { return [] }
		return version.enabledComponents.compactMap { fileURL(for: tweak.id, version: version, component: $0) }
	}

	/// Export preserves the full version, independent of injection toggles.
	func exportFileURLs(for tweak: ManagedTweak) -> [URL] {
		guard let version = tweak.selectedVersion else { return [] }
		return version.components.compactMap { fileURL(for: tweak.id, version: version, component: $0) }
	}

	@discardableResult
	func addFolder(name: String) -> UUID? {
		let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !cleanName.isEmpty,
			!folders.contains(where: { $0.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame })
		else { return nil }
		let folder = TweakLibraryFolder(name: cleanName)
		folders.append(folder)
		persist()
		return folder.id
	}

	func updateTweak(_ id: UUID, mutation: (inout ManagedTweak) -> Void) {
		guard let index = tweaks.firstIndex(where: { $0.id == id }) else { return }
		mutation(&tweaks[index])
		persist()
	}

	func addVersion(_ version: TweakLibraryVersion, to tweakID: UUID, select: Bool = true) {
		updateTweak(tweakID) { tweak in
			guard !tweak.versions.contains(where: { $0.id == version.id }) else { return }
			tweak.versions.append(version)
			if select { tweak.selectedVersionID = version.id }
		}
	}

	func selectVersion(_ versionID: UUID, for tweakID: UUID) {
		updateTweak(tweakID) { tweak in
			guard tweak.versions.contains(where: { $0.id == versionID }) else { return }
			tweak.selectedVersionID = versionID
		}
	}

	func moveTweaks(_ ids: Set<UUID>, to folderID: UUID?) {
		guard folderID == nil || folders.contains(where: { $0.id == folderID }) else { return }
		for index in tweaks.indices where ids.contains(tweaks[index].id) {
			tweaks[index].folderID = folderID
		}
		persist()
	}

	func renameFolder(_ id: UUID, to name: String) {
		let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !cleanName.isEmpty,
			!folders.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame }),
			let index = folders.firstIndex(where: { $0.id == id })
		else { return }
		folders[index].name = cleanName
		persist()
	}

	func deleteFolder(_ id: UUID) {
		folders.removeAll { $0.id == id }
		for index in tweaks.indices where tweaks[index].folderID == id {
			tweaks[index].folderID = nil
		}
		persist()
	}

	func deleteTweaks(_ ids: Set<UUID>) {
		lastPersistenceError = nil
		guard !ids.isEmpty else { return }
		let existingIDs = Set(tweaks.filter { ids.contains($0.id) }.map(\.id))
		guard !existingIDs.isEmpty else { return }
		let previous = tweaks
		var staged: [(original: URL, backup: URL)] = []
		do {
			for id in existingIDs {
				let original = libraryRoot.appendingPathComponent(id.uuidString, isDirectory: true)
				guard FileManager.default.fileExists(atPath: original.path) else { continue }
				let backup = libraryRoot.appendingPathComponent(".delete-tweak-\(UUID().uuidString)", isDirectory: true)
				guard Self.isContained(original, in: libraryRoot, resolvingSymlinks: false),
					Self.isContained(backup, in: libraryRoot, resolvingSymlinks: false),
					!_containsSymlink(in: original, through: libraryRoot.deletingLastPathComponent()),
					!_containsSymlink(in: backup, through: libraryRoot.deletingLastPathComponent()) else { throw CocoaError(.fileWriteNoPermission) }
				try removeManagedDirectory(tweakID: id, moveTo: backup)
				staged.append((original, backup))
			}
		} catch {
			let originalError = error
			var restoreErrors: [String] = []
			for item in staged.reversed() {
				do { try _fileManager.moveItem(at: item.backup, to: item.original) }
				catch { restoreErrors.append(error.localizedDescription) }
			}
			lastPersistenceError = ([originalError.localizedDescription] + restoreErrors).joined(separator: "; ")
			return
		}
		tweaks.removeAll { existingIDs.contains($0.id) }
		persist()
		if let persistenceError = lastPersistenceError {
			tweaks = previous
			var restoreErrors: [String] = []
			for item in staged.reversed() {
				do { try _fileManager.moveItem(at: item.backup, to: item.original) }
				catch { restoreErrors.append(error.localizedDescription) }
			}
			lastPersistenceError = (["Catalogue save failed: \(persistenceError)"] + restoreErrors).joined(separator: "; ")
			return
		}
		for item in staged {
			do { try _fileManager.removeItem(at: item.backup) }
			catch {
				lastPersistenceError = "Tweak was removed from the catalogue, but staged files remain for cleanup: \(error.localizedDescription)"
				break
			}
		}
	}

	func deleteVersion(_ versionID: UUID, from tweakID: UUID) {
		lastPersistenceError = nil
		guard let before = tweak(tweakID), before.versions.contains(where: { $0.id == versionID }) else { return }
		let versionDirectory = libraryRoot.appendingPathComponent(tweakID.uuidString, isDirectory: true).appendingPathComponent(versionID.uuidString, isDirectory: true)
		let stagedDirectory = libraryRoot.appendingPathComponent(".delete-version-\(UUID().uuidString)", isDirectory: true)
		let hadDirectory = _pathExistsIncludingSymlinks(versionDirectory)
		if hadDirectory {
			guard Self.isContained(stagedDirectory, in: libraryRoot, resolvingSymlinks: false),
				!_containsSymlink(in: stagedDirectory, through: libraryRoot.deletingLastPathComponent()),
				(try? managedVersionDirectoryURL(tweakID: tweakID, versionID: versionID, mustExist: true)) != nil else {
				lastPersistenceError = CocoaError(.fileWriteNoPermission).localizedDescription
				return
			}
			do { try _fileManager.moveItem(at: versionDirectory, to: stagedDirectory) }
			catch { lastPersistenceError = error.localizedDescription; return }
		}
		updateTweak(tweakID) { tweak in
			tweak.versions.removeAll { $0.id == versionID }
			if tweak.selectedVersionID == versionID {
				tweak.selectedVersionID = tweak.versions.max(by: { $0.createdAt < $1.createdAt })?.id
			}
		}
		if let persistenceError = lastPersistenceError {
			tweaks = replacingTweak(tweakID, with: before, in: tweaks)
			if hadDirectory {
				do { try _fileManager.moveItem(at: stagedDirectory, to: versionDirectory) }
				catch { lastPersistenceError = "Catalogue save failed (\(persistenceError)); version files could not be restored (\(error.localizedDescription))."; return }
			}
			lastPersistenceError = "Catalogue save failed; version remains stored: \(persistenceError)"
		} else if hadDirectory {
			do { try _fileManager.removeItem(at: stagedDirectory) }
			catch { lastPersistenceError = "Version was removed from the catalogue, but staged files remain for cleanup: \(error.localizedDescription)" }
		}
	}

	func deleteComponent(_ componentID: UUID, from versionID: UUID, in tweakID: UUID) {
		lastPersistenceError = nil
		guard let before = tweak(tweakID),
			let version = before.versions.first(where: { $0.id == versionID }),
			let component = version.components.first(where: { $0.id == componentID }),
			let checkedURL = try? managedComponentURL(tweakID: tweakID, versionID: versionID, component: component, mustExist: true),
			Self.isContained(checkedURL, in: libraryRoot, resolvingSymlinks: true) else { return }
		let componentBackup = checkedURL.deletingLastPathComponent().appendingPathComponent(".delete-\(UUID().uuidString)-\(checkedURL.lastPathComponent)")
		do { try _fileManager.moveItem(at: checkedURL, to: componentBackup) }
		catch { lastPersistenceError = error.localizedDescription; return }
		updateTweak(tweakID) { tweak in
			guard let versionIndex = tweak.versions.firstIndex(where: { $0.id == versionID }) else { return }
			tweak.versions[versionIndex].components.removeAll { $0.id == componentID }
		}
		if let persistenceError = lastPersistenceError {
			tweaks = replacingTweak(tweakID, with: before, in: tweaks)
			do { try _fileManager.moveItem(at: componentBackup, to: checkedURL) }
			catch { lastPersistenceError = "Catalogue save failed (\(persistenceError)); component restore failed (\(error.localizedDescription))."; return }
			lastPersistenceError = "Catalogue save failed; component remains stored: \(persistenceError)"
		} else {
			do { try _fileManager.removeItem(at: componentBackup) }
			catch {
				lastPersistenceError = "Component was removed from the catalogue but its cleanup file remains: \(error.localizedDescription)"
			}
		}
	}

	func tweak(_ id: UUID) -> ManagedTweak? { tweaks.first { $0.id == id } }

	func tweaks(in folderID: UUID?) -> [ManagedTweak] {
		tweaks.filter { $0.folderID == folderID }
	}

	func folder(_ id: UUID) -> TweakLibraryFolder? { folders.first { $0.id == id } }

	func tweakCount(inFolder id: UUID) -> Int { tweaks.filter { $0.folderID == id }.count }

	private func repairReferences() {
		let validFolders = Set(folders.map(\.id))
		for index in tweaks.indices {
			if let folderID = tweaks[index].folderID, !validFolders.contains(folderID) {
				tweaks[index].folderID = nil
			}
			if let versionID = tweaks[index].selectedVersionID,
				!tweaks[index].versions.contains(where: { $0.id == versionID }) {
				tweaks[index].selectedVersionID = nil
			}
			for versionIndex in tweaks[index].versions.indices {
				let versionID = tweaks[index].versions[versionIndex].id
				for componentIndex in tweaks[index].versions[versionIndex].components.indices {
					let component = tweaks[index].versions[versionIndex].components[componentIndex]
					guard Self.isSafeRelativeComponentPath(component.relativePath,
							tweakID: tweaks[index].id, versionID: versionID, fileName: component.fileName) else {
						// Legacy entries remain visible for recovery, but cannot resolve to any managed file.
						tweaks[index].versions[versionIndex].components[componentIndex].relativePath = ""
						continue
					}
				}
			}
		}
	}

	private func replacingTweak(_ id: UUID, with value: ManagedTweak, in values: [ManagedTweak]) -> [ManagedTweak] {
		var result = values
		if let index = result.firstIndex(where: { $0.id == id }) { result[index] = value }
		return result
	}

	private func persist() {
		do {
			let data = try JSONEncoder().encode(Snapshot(tweaks: tweaks, folders: folders))
			_defaults.set(data, forKey: _key)
			lastPersistenceError = nil
		} catch {
			lastPersistenceError = error.localizedDescription
		}
	}

	private static func recursiveSize(at directory: URL) -> Int64 {
			let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey], options: [])
		var total: Int64 = 0
		var count = 0
		while let item = enumerator?.nextObject() as? URL {
			count += 1
			guard count <= maximumImportedEntries,
				let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey]),
				values.isSymbolicLink != true else { continue }
			let size = Int64(values.fileSize ?? 0)
			guard size >= 0, total <= maximumImportedBytes - size else { return maximumImportedBytes + 1 }
			total += size
		}
		return total
	}

	private static func isSafeComponentName(_ name: String) -> Bool {
		!name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
	}

	private static func isSafeRelativeComponentPath(_ path: String, tweakID: UUID, versionID: UUID, fileName: String) -> Bool {
		guard isSafeComponentName(fileName), !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
		let parts = path.split(separator: "/", omittingEmptySubsequences: false)
		guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return false }
		return parts[0].lowercased() == tweakID.uuidString.lowercased()
			&& parts[1].lowercased() == versionID.uuidString.lowercased()
			&& parts[2] == Substring(fileName)
	}

	private static func isContained(_ candidate: URL, in root: URL, resolvingSymlinks: Bool) -> Bool {
		let checkedRoot = resolvingSymlinks ? root.resolvingSymlinksInPath().standardizedFileURL : root.standardizedFileURL
		let checkedCandidate = resolvingSymlinks ? candidate.resolvingSymlinksInPath().standardizedFileURL : candidate.standardizedFileURL
		let rootPath = checkedRoot.path
		let candidatePath = checkedCandidate.path
		return candidatePath == rootPath || candidatePath.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
	}

	private func ensureManagedDirectory(_ directory: URL) throws {
		if !_pathExistsIncludingSymlinks(directory) {
			try _fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
		}
		guard !_containsSymlink(in: directory, through: libraryRoot.deletingLastPathComponent()),
			Self.isContained(directory, in: canonicalLibraryRoot, resolvingSymlinks: true) else {
			throw CocoaError(.fileWriteNoPermission)
		}
	}

	private func managedComponentURL(tweakID: UUID, versionID: UUID, component: TweakLibraryComponent? = nil, fileName: String? = nil, mustExist: Bool) throws -> URL {
		let name = component?.fileName ?? fileName ?? ""
		guard Self.isSafeComponentName(name) else { throw CocoaError(.fileReadNoPermission) }
		if let component,
			!Self.isSafeRelativeComponentPath(component.relativePath, tweakID: tweakID, versionID: versionID, fileName: name) {
			throw CocoaError(.fileReadNoPermission)
		}
		let root = libraryRoot
		guard Self.isContained(root, in: root.deletingLastPathComponent(), resolvingSymlinks: false),
			!_containsSymlink(in: root, through: root.deletingLastPathComponent()) else {
			throw CocoaError(.fileReadNoPermission)
		}
		let tweakDirectory = root.appendingPathComponent(tweakID.uuidString, isDirectory: true)
		let versionDirectory = tweakDirectory.appendingPathComponent(versionID.uuidString, isDirectory: true)
		let candidate = versionDirectory.appendingPathComponent(name)
		guard Self.isContained(root, in: root.deletingLastPathComponent(), resolvingSymlinks: false),
			!_containsSymlink(in: tweakDirectory, through: root.deletingLastPathComponent()),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: false),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: true),
			!_containsSymlink(in: versionDirectory, through: root.deletingLastPathComponent()),
			Self.isContained(versionDirectory, in: tweakDirectory, resolvingSymlinks: false),
			Self.isContained(versionDirectory, in: tweakDirectory, resolvingSymlinks: true),
			!_containsSymlink(in: candidate, through: root.deletingLastPathComponent()),
			Self.isContained(candidate, in: versionDirectory, resolvingSymlinks: false),
			Self.isContained(candidate, in: versionDirectory, resolvingSymlinks: true) else {
			throw CocoaError(.fileReadNoPermission)
		}
		if mustExist {
			guard _fileManager.fileExists(atPath: candidate.path),
				Self.isContained(candidate, in: versionDirectory, resolvingSymlinks: true) else {
				throw CocoaError(.fileReadNoSuchFile)
			}
		} else if _fileManager.fileExists(atPath: candidate.path) {
			guard Self.isContained(candidate, in: versionDirectory, resolvingSymlinks: true) else {
				throw CocoaError(.fileWriteNoPermission)
			}
		}
		return candidate
	}

	private func managedVersionDirectoryURL(tweakID: UUID, versionID: UUID, mustExist: Bool) throws -> URL {
		let root = libraryRoot
		let tweakDirectory = root.appendingPathComponent(tweakID.uuidString, isDirectory: true)
		let versionDirectory = tweakDirectory.appendingPathComponent(versionID.uuidString, isDirectory: true)
		guard !_containsSymlink(in: root, through: root.deletingLastPathComponent()),
			!_containsSymlink(in: tweakDirectory, through: root.deletingLastPathComponent()),
			!_containsSymlink(in: versionDirectory, through: root.deletingLastPathComponent()),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: false),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: true),
			Self.isContained(versionDirectory, in: tweakDirectory, resolvingSymlinks: false),
			Self.isContained(versionDirectory, in: tweakDirectory, resolvingSymlinks: true) else {
			throw CocoaError(.fileReadNoPermission)
		}
		if mustExist && !_fileManager.fileExists(atPath: versionDirectory.path) {
			throw CocoaError(.fileReadNoSuchFile)
		}
		return versionDirectory
	}

	private func removeManagedDirectory(tweakID: UUID, versionID: UUID? = nil, moveTo destination: URL? = nil) throws {
		let root = libraryRoot
		let tweakDirectory = root.appendingPathComponent(tweakID.uuidString, isDirectory: true)
		let candidate = versionID.map { tweakDirectory.appendingPathComponent($0.uuidString, isDirectory: true) } ?? tweakDirectory
		guard Self.isContained(root, in: root.deletingLastPathComponent(), resolvingSymlinks: false),
			!_containsSymlink(in: root, through: root.deletingLastPathComponent()),
			!_containsSymlink(in: tweakDirectory, through: root.deletingLastPathComponent()),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: false),
			Self.isContained(tweakDirectory, in: root, resolvingSymlinks: true),
			!_containsSymlink(in: candidate, through: root.deletingLastPathComponent()),
			Self.isContained(candidate, in: tweakDirectory, resolvingSymlinks: false),
			Self.isContained(candidate, in: tweakDirectory, resolvingSymlinks: true) else {
			throw CocoaError(.fileWriteNoPermission)
		}
		guard _fileManager.fileExists(atPath: candidate.path) else { return }
		if let destination {
			guard Self.isContained(destination, in: root, resolvingSymlinks: false),
				!_containsSymlink(in: destination, through: root.deletingLastPathComponent()),
				!_fileManager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteNoPermission) }
			try _fileManager.moveItem(at: candidate, to: destination)
		} else {
			try _fileManager.removeItem(at: candidate)
		}
	}

	private func _pathExistsIncludingSymlinks(_ url: URL) -> Bool {
		var isDirectory: ObjCBool = false
		if _fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) { return true }
		return (try? _fileManager.attributesOfItem(atPath: url.path)) != nil
	}

	private func _containsSymlink(in candidate: URL, through boundary: URL) -> Bool {
		let path = candidate.standardizedFileURL.pathComponents
		let boundaryPath = boundary.standardizedFileURL.pathComponents
		guard path.starts(with: boundaryPath) else { return true }
		var current = URL(fileURLWithPath: "/", isDirectory: true)
		for component in path.dropFirst() {
			current.appendPathComponent(component)
			let attributes = try? _fileManager.attributesOfItem(atPath: current.path)
			if let type = attributes?[.type] as? FileAttributeType, type == .typeSymbolicLink { return true }
			if current.standardizedFileURL == candidate.standardizedFileURL { break }
		}
		return false
	}

	/// Preflight the complete source tree before copying it into persistent storage.
	/// Rejects links and special files rather than allowing a copy to escape its root.
	private static func preflightImport(at source: URL) throws -> Int64 {
		let manager = FileManager.default
		let rootValues = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
		guard rootValues.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
		let rootAttributes = try manager.attributesOfItem(atPath: source.path)
		guard let rootType = rootAttributes[.type] as? FileAttributeType else { throw CocoaError(.fileReadNoPermission) }
		if rootValues.isDirectory != true {
			guard rootType == .typeRegular else { throw CocoaError(.fileReadNoPermission) }
			guard let rawSize = rootValues.fileSize else { throw CocoaError(.fileReadUnknown) }
			let size = Int64(rawSize)
			guard size >= 0, size <= maximumImportedBytes else { throw CocoaError(.fileReadTooLarge) }
			return size
		}
		guard rootType == .typeDirectory else { throw CocoaError(.fileReadNoPermission) }
		guard let enumerator = manager.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey], options: []) else {
			throw CocoaError(.fileReadUnknown)
		}
		var total: Int64 = 0
		var count = 0
		while let item = enumerator.nextObject() as? URL {
			count += 1
			guard count <= maximumImportedEntries else { throw CocoaError(.fileReadTooLarge) }
			let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
			guard values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
			let attributes = try manager.attributesOfItem(atPath: item.path)
			guard let type = attributes[.type] as? FileAttributeType,
				type == .typeDirectory || type == .typeRegular else { throw CocoaError(.fileReadNoPermission) }
			if type == .typeRegular {
				guard let rawSize = values.fileSize else { throw CocoaError(.fileReadUnknown) }
				let size = Int64(rawSize)
				guard size >= 0, size <= maximumImportedBytes, total <= maximumImportedBytes - size else { throw CocoaError(.fileReadTooLarge) }
				total += size
			}
		}
		return total
	}
}
