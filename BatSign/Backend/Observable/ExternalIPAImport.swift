import Foundation
import SwiftUI
import OSLog

/// Owns each hand-off before asynchronous extraction. The per-delivery ledger is
/// replayed by UUID; it is not an atomic transaction with Core Data or UserDefaults.
@MainActor
final class ExternalIPAImport: ObservableObject {
	static let shared = ExternalIPAImport()
	private nonisolated static let log = Logger(subsystem: "app.batsign.ios", category: "external-import")
	@Published private(set) var importingCount = 0
	@Published private(set) var completedImportID: String?
	private var activeURLs: Set<URL> = []
	private var activeIDs: Set<UUID> = []
	private init() {}

	/// Called by the existing root/scene activation hooks. Staged deliveries must
	/// be recovered even when the original provider URL and Inbox are both gone.
	func recoverInboxImports() {
		var claimedSources: Set<URL> = []
		do {
			for delivery in try Self.deliveries() {
				let source = URL(fileURLWithPath: delivery.sourcePath)
				if let expected = delivery.sourceIdentity, expected == Self.identity(of: source) {
					claimedSources.insert(source.standardizedFileURL)
				}
				if !activeURLs.contains(source.standardizedFileURL) { resume(delivery) }
			}
		} catch { report(error, name: "Saved imports") }
		guard let inbox = Self.inboxDirectory() else { return }
		let urls = (try? FileManager.default.contentsOfDirectory(
			at: inbox, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
			options: [.skipsHiddenFiles]
		)) ?? []
		let files = urls.filter {
			!claimedSources.contains($0.standardizedFileURL)
				&& ((try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false)
		}.sorted {
			((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
				< ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
		}
		for file in files { _ = receive(file) }
	}

	@discardableResult
	func receive(_ input: URL) -> Bool {
		guard input.isFileURL else { return false }
		let source = input.standardizedFileURL
		guard activeURLs.insert(source).inserted else { return true }
		importingCount += 1
		let scoped = source.startAccessingSecurityScopedResource()
		Task {
			do {
				let delivery = try await Task.detached(priority: .userInitiated) {
					defer { if scoped { source.stopAccessingSecurityScopedResource() } }
					return try Self.stage(source)
				}.value
				activeURLs.remove(source)
				importingCount = max(0, importingCount - 1)
				resume(delivery)
			} catch {
				activeURLs.remove(source)
				importingCount = max(0, importingCount - 1)
				report(error, name: source.lastPathComponent)
			}
		}
		return true
	}

	private func resume(_ delivery: Delivery) {
		guard activeIDs.insert(delivery.id).inserted else { return }
		importingCount += 1
		do {
			try Storage.shared.requireDurableStore()
			if try Storage.shared.committedImportedAppExists(uuid: delivery.id.uuidString) {
				try complete(delivery)
				finish(delivery, error: nil)
				return
			}
			let archive = try Self.archive(for: delivery)
			if !FileManager.default.fileExists(atPath: archive.path) {
				let source = URL(fileURLWithPath: delivery.sourcePath)
				guard let expected = delivery.sourceIdentity, Self.identity(of: source) == expected else {
					throw ExternalImportError.unreadable(delivery.name)
				}
				// Only retry an exact app-owned Inbox input. Provider grants are not
				// retained across launches; never guess a same-named replacement.
				guard source.deletingLastPathComponent().standardizedFileURL == Self.inboxDirectory()?.standardizedFileURL,
					Self.probe(source, originalExtension: source.pathExtension) else {
					throw ExternalImportError.unreadable(delivery.name)
				}
				let partial = archive.deletingLastPathComponent().appendingPathComponent("copy.partial")
				try Self.copyWithRetries(source, to: partial, fileManager: .default)
				try FileManager.default.moveItem(at: partial, to: archive)
			}
			BSCore.handlePackageFile(archive, deferSigningForChoice: true, importID: delivery.id) { error in
				Task { @MainActor in
					do {
						if let error { throw error }
						try self.complete(delivery)
						self.finish(delivery, error: nil)
					} catch { self.finish(delivery, error: error) }
				}
			}
		} catch { finish(delivery, error: error) }
	}

	private func complete(_ delivery: Delivery) throws {
		// Re-check after the save as well: a successful in-memory save is not a
		// durable import. A fresh reader also excludes failed, unsaved inserts.
		guard try Storage.shared.committedImportedAppExists(uuid: delivery.id.uuidString) else {
			throw ExternalImportError.notCommitted
		}
		// The choice queue acknowledges its own atomic persistence before this
		// delivery's replay record can be retired. Failure keeps both owned files.
		guard BSTabSelection.shared.requestImportChoice(delivery.id.uuidString) else {
			throw ExternalImportError.choiceNotSaved
		}
		Self.discardInboxCopy(for: delivery)
		try FileManager.default.removeItem(at: Self.directory(for: delivery.id))
		completedImportID = delivery.id.uuidString
	}

	private func finish(_ delivery: Delivery, error: Error?) {
		activeIDs.remove(delivery.id)
		importingCount = max(0, importingCount - 1)
		if let error { report(error, name: delivery.name); return }
		// The queued options sheet is the success confirmation. A UIKit alert
		// here can occupy its presenter and prevent that sheet from appearing.
		BSHaptics.success()
	}

	private func report(_ error: Error, name: String) {
		Self.log.error("import failed: \(error.localizedDescription, privacy: .public)")
		AutoSignManager.shared.reportInstallOutcome(
			title: "Import failed", message: "\(name): \(error.localizedDescription) The original or owned archive has not been deleted.", isFailure: true
		)
	}

	// MARK: - Bounded, app-owned ledger

	private struct SourceIdentity: Codable, Equatable {
		let device: UInt64
		let inode: UInt64
		let size: UInt64
		let modified: Date
		let created: Date
	}

	private struct Delivery: Codable {
		let id: UUID
		let name: String
		let sourcePath: String
		let sourceIdentity: SourceIdentity?
		let archiveName: String
	}

	private nonisolated static func identity(of url: URL) -> SourceIdentity? {
		guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
			let device = attrs[.systemNumber] as? NSNumber,
			let inode = attrs[.systemFileNumber] as? NSNumber,
			let size = attrs[.size] as? NSNumber,
			let modified = attrs[.modificationDate] as? Date,
			let created = attrs[.creationDate] as? Date,
			attrs[.type] as? FileAttributeType == .typeRegular
		else { return nil }
		return SourceIdentity(device: device.uint64Value, inode: inode.uint64Value,
			size: size.uint64Value, modified: modified, created: created)
	}

	private nonisolated static func root() throws -> URL {
		try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
			appropriateFor: nil, create: true).appendingPathComponent("ExternalImports", isDirectory: true)
	}

	private nonisolated static func directory(for id: UUID) throws -> URL {
		try root().appendingPathComponent(id.uuidString, isDirectory: true)
	}

	private nonisolated static func archive(for delivery: Delivery) throws -> URL {
		guard ["package.ipa", "package.tipa"].contains(delivery.archiveName) else {
			throw ExternalImportError.invalidLedger
		}
		return try directory(for: delivery.id).appendingPathComponent(delivery.archiveName)
	}

	private nonisolated static func deliveries() throws -> [Delivery] {
		let fm = FileManager.default, base = try root()
		guard fm.fileExists(atPath: base.path) else { return [] }
		let entries = try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
		guard entries.count <= 1024 else { throw ExternalImportError.ledgerFull }
		var result: [Delivery] = []
		for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
			guard let id = UUID(uuidString: entry.lastPathComponent) else { continue }
			let ledger = entry.appendingPathComponent("delivery.json")
			do {
			if fm.fileExists(atPath: ledger.path) {
				let size = (try fm.attributesOfItem(atPath: ledger.path)[.size] as? NSNumber)?.intValue ?? 0
				guard size > 0, size <= 64 * 1024 else { throw ExternalImportError.invalidLedger }
				let delivery = try JSONDecoder().decode(Delivery.self, from: Data(contentsOf: ledger))
				guard delivery.id == id else { throw ExternalImportError.invalidLedger }
				_ = try archive(for: delivery)
				result.append(delivery)
			} else {
				// Upgrade old completed staging folders and the copy->ledger crash
				// window. Partial copies have a different name and are never imported.
				for name in ["package.ipa", "package.tipa"] where fm.fileExists(atPath: entry.appendingPathComponent(name).path) {
					let delivery = Delivery(id: id, name: name, sourcePath: "", sourceIdentity: nil, archiveName: name)
					try save(delivery)
					result.append(delivery)
					break
				}
			}
			} catch {
				// One corrupt record must not block other deliveries. Preserve its
				// bytes outside the replay root; never delete it as stale staging.
				try? quarantine(entry)
				log.error("preserved unreadable delivery: \(error.localizedDescription, privacy: .public)")
			}
		}
		return result
	}

	private nonisolated static func quarantine(_ directory: URL) throws {
		let destination = try root().deletingLastPathComponent()
			.appendingPathComponent("ExternalImportsPreserved", isDirectory: true)
		try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
		try FileManager.default.moveItem(at: directory, to: destination.appendingPathComponent(UUID().uuidString, isDirectory: true))
	}

	private nonisolated static func save(_ delivery: Delivery) throws {
		let bytes = try JSONEncoder().encode(delivery)
		guard bytes.count <= 64 * 1024 else { throw ExternalImportError.invalidLedger }
		try bytes.write(to: directory(for: delivery.id).appendingPathComponent("delivery.json"), options: .atomic)
	}

	private nonisolated static func stage(_ source: URL) throws -> Delivery {
		let fm = FileManager.default
		let existing = try deliveries()
		if let identity = identity(of: source), let saved = existing.first(where: {
			$0.sourcePath == source.path && $0.sourceIdentity == identity
		}) { return saved }
		guard existing.count < 1024 else { throw ExternalImportError.ledgerFull }
		let id = UUID(), folder = try directory(for: id)
		try fm.createDirectory(at: folder, withIntermediateDirectories: true)
		let ext = source.pathExtension.lowercased() == "tipa" ? "tipa" : "ipa"
		let delivery = Delivery(id: id, name: source.lastPathComponent, sourcePath: source.path,
			sourceIdentity: identity(of: source), archiveName: "package." + ext)
		// Record source ownership before publishing the archive, closing the
		// rename->ledger crash window (Inbox must not become a second delivery).
		try save(delivery)
		let partial = folder.appendingPathComponent("copy.partial")
		// Probe only the coordinated, owned copy, while the provider grant is held.
		try copyWithRetries(source, to: partial, fileManager: fm)
		guard probe(partial, originalExtension: source.pathExtension) else {
			// Terminal rejection is preserved, not an eternally retrying delivery.
			try quarantine(folder)
			_ = preserveRejectedInboxCopy(of: source)
			throw ExternalImportError.notAPackage
		}
		try Task.checkCancellation()
		let ready = try archive(for: delivery)
		try fm.moveItem(at: partial, to: ready)
		let saved = Delivery(id: id, name: delivery.name, sourcePath: source.path,
			sourceIdentity: delivery.sourceIdentity, archiveName: delivery.archiveName)
		// Once ready exists it is recoverable even if the atomic ledger write fails.
		try save(saved)
		return saved
	}

	private nonisolated static func probe(_ url: URL, originalExtension: String) -> Bool {
		if ["ipa", "tipa"].contains(originalExtension.lowercased()) { return true }
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let bytes = try? handle.read(upToCount: 4) else { return false }
		return [Data([0x50, 0x4b, 0x03, 0x04]), Data([0x50, 0x4b, 0x05, 0x06]), Data([0x50, 0x4b, 0x07, 0x08])].contains(bytes)
	}

	private nonisolated static func copyWithRetries(_ source: URL, to destination: URL, fileManager fm: FileManager) throws {
		for attempt in 0..<5 {
			try Task.checkCancellation()
			if attempt > 0 { Thread.sleep(forTimeInterval: 0.5) }
			do { try coordinatedCopy(source, to: destination, fileManager: fm); return }
			catch { if attempt == 4 { throw ExternalImportError.unreadable(source.lastPathComponent) } }
		}
	}

	private nonisolated static func coordinatedCopy(_ source: URL, to destination: URL, fileManager fm: FileManager) throws {
		var coordinationError: NSError?, copyError: Error?
		var copied = false
		NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
			do {
				try? fm.removeItem(at: destination)
				try fm.copyItem(at: readable, to: destination)
				copied = true
			} catch { copyError = error }
		}
		if let coordinationError { throw coordinationError }
		if let copyError { throw copyError }
		guard copied else { throw CocoaError(.fileReadUnknown) }
	}

	private nonisolated static func inboxDirectory() -> URL? {
		(try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
			appropriateFor: nil, create: false))?.appendingPathComponent("Inbox", isDirectory: true)
	}

	private nonisolated static func preserveRejectedInboxCopy(of source: URL) -> Bool {
		guard let inbox = inboxDirectory(), source.deletingLastPathComponent().standardizedFileURL == inbox.standardizedFileURL else { return false }
		let directory = inbox.deletingLastPathComponent().appendingPathComponent("RejectedImports", isDirectory: true)
			.appendingPathComponent(UUID().uuidString, isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
			try FileManager.default.moveItem(at: source, to: directory.appendingPathComponent(source.lastPathComponent))
			return true
		} catch { return false }
	}

	private nonisolated static func discardInboxCopy(for delivery: Delivery) {
		let source = URL(fileURLWithPath: delivery.sourcePath)
		guard let inbox = inboxDirectory(),
			source.deletingLastPathComponent().standardizedFileURL == inbox.standardizedFileURL,
			let expected = delivery.sourceIdentity, identity(of: source) == expected
		else { return }
		try? FileManager.default.removeItem(at: source)
	}
}

private enum ExternalImportError: Error, LocalizedError {
	case unreadable(String), notAPackage, notCommitted, choiceNotSaved, invalidLedger, ledgerFull
	var errorDescription: String? {
		switch self {
		case .unreadable(let name): "BatSign could not read ‘\(name)’. Share it again, or save it to Files first."
		case .notAPackage: "This file is not an app package (.ipa). Rejected Inbox data is preserved in Documents/RejectedImports when possible."
		case .notCommitted: "The imported app has not been saved to the persistent Library."
		case .choiceNotSaved: "The import choice could not be saved. Reopen BatSign to retry."
		case .invalidLedger: "A saved import delivery record could not be read. Its files are preserved."
		case .ledgerFull: "Too many pending import deliveries. Existing archives are preserved."
		}
	}
}
