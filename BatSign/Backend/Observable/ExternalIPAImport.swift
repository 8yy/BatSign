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
	private var sessionFailures: [UUID: DeliveryFailure] = [:]
	private var reportedErrors: Set<String> = []
	struct FailedDelivery: Identifiable {
		let id: UUID
		let name: String
		let reason: String
		let canRetry: Bool
	}
	@Published private(set) var failedDeliveries: [FailedDelivery] = []
	private init() {}

	/// User-requested retry only. Provider grants cannot be resurrected from a
	/// stored path; an unavailable provider input must be shared again instead.
	func retry(id: UUID) {
		do {
			guard var delivery = try Self.deliveries().first(where: { $0.id == id }),
				!activeIDs.contains(id), !activeURLs.contains(URL(fileURLWithPath: delivery.sourcePath).standardizedFileURL),
				Self.canRetry(delivery) else { return }
			delivery.failure = nil
			try Self.save(delivery)
			sessionFailures.removeValue(forKey: id)
			reportedErrors.remove(id.uuidString)
			resume(delivery)
			refreshFailures()
		} catch { report(error, name: "Saved imports") }
	}

	/// Hides a history card, not its archive or its durable failed state.
	func dismissFailure(id: UUID) {
		do {
			guard var delivery = try Self.deliveries().first(where: { $0.id == id }),
				var failure = delivery.failure ?? sessionFailures[id] else { return }
			failure.dismissed = true
			delivery.failure = failure
			try Self.save(delivery)
			sessionFailures[id] = failure
			refreshFailures()
		} catch { report(error, name: "Saved imports") }
	}

	private func refreshFailures() {
		do {
			failedDeliveries = try Self.deliveries().compactMap { delivery in
				guard let failure = delivery.failure ?? sessionFailures[delivery.id], !failure.dismissed else { return nil }
				return FailedDelivery(id: delivery.id, name: delivery.name, reason: failure.reason,
					canRetry: Self.canRetry(delivery))
			}
		} catch { report(error, name: "Saved imports") }
	}

	private nonisolated static func canRetry(_ delivery: Delivery) -> Bool {
		guard delivery.failure?.retryAllowed != false else { return false }
		if let archive = try? archive(for: delivery), FileManager.default.isReadableFile(atPath: archive.path) { return true }
		let source = URL(fileURLWithPath: delivery.sourcePath)
		return source.deletingLastPathComponent().standardizedFileURL == inboxDirectory()?.standardizedFileURL
			&& delivery.sourceIdentity != nil && delivery.sourceIdentity == identity(of: source)
			&& FileManager.default.isReadableFile(atPath: source.path)
	}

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
				if delivery.failure == nil, sessionFailures[delivery.id] == nil,
					!activeURLs.contains(source.standardizedFileURL) { resume(delivery) }
			}
		} catch { report(error, name: "Saved imports") }
		refreshFailures()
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
				if delivery.failure == nil {
					sessionFailures.removeValue(forKey: delivery.id)
					resume(delivery)
				}
				refreshFailures()
			} catch {
				activeURLs.remove(source)
				importingCount = max(0, importingCount - 1)
				if let staged = error as? StagingFailure {
					recordFailure(staged.underlying, delivery: staged.delivery)
				} else { report(error, name: source.lastPathComponent) }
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
		if let error { recordFailure(error, delivery: delivery); return }
		sessionFailures.removeValue(forKey: delivery.id)
		refreshFailures()
		// The queued options sheet is the success confirmation. A UIKit alert
		// here can occupy its presenter and prevent that sheet from appearing.
		BSHaptics.success()
	}

	private func recordFailure(_ error: Error, delivery: Delivery) {
		guard sessionFailures[delivery.id] == nil, delivery.failure == nil else { return }
		var saved = delivery
		let reason = "\(error.localizedDescription) The original or owned archive has not been deleted. Retry from Activity when available, or share the file again from Telegram or Files."
		let retryAllowed: Bool
		if case ExternalImportError.notAPackage = error { retryAllowed = false } else { retryAllowed = true }
		let failure = DeliveryFailure(reason: reason, dismissed: false, retryAllowed: retryAllowed)
		saved.failure = failure
		sessionFailures[delivery.id] = failure
		do { try Self.save(saved) }
		catch { Self.log.error("could not persist import failure: \(error.localizedDescription, privacy: .private)") }
		report(error, name: delivery.name, key: delivery.id.uuidString, detail: reason)
		refreshFailures()
	}

	private func report(_ error: Error, name: String, key: String? = nil, detail: String? = nil) {
		Self.log.error("import failed: \(error.localizedDescription, privacy: .private)")
		if let key = key ?? (name == "Saved imports" ? "\(name):\(error.localizedDescription)" : nil),
			!reportedErrors.insert(key).inserted { return }
		// Import errors belong in recoverable Activity history, never the launch
		// modal queue. A failed delivery is not a successful or discarded import.
		ActivityLog.shared.log(.failed, app: name, detail: detail ?? "\(error.localizedDescription) The original or owned archive has not been deleted. Share the file again from Telegram or Files.")
	}

	// MARK: - Bounded, app-owned ledger

	private struct SourceIdentity: Codable, Equatable {
		let device: UInt64
		let inode: UInt64
		let size: UInt64
		let modified: Date
		let created: Date
	}

	private struct DeliveryFailure: Codable {
		let reason: String
		var dismissed: Bool
		let retryAllowed: Bool?
	}

	private struct Delivery: Codable {
		let id: UUID
		let name: String
		let sourcePath: String
		var sourceIdentity: SourceIdentity?
		let archiveName: String
		// Optional for ledgers written before failed deliveries were explicit.
		var failure: DeliveryFailure? = nil
	}

	private struct StagingFailure: Error {
		let delivery: Delivery
		let underlying: Error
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
				log.error("preserved unreadable delivery: \(error.localizedDescription, privacy: .private)")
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
		let sourceIdentity = identity(of: source)
		let saved = existing.first { $0.sourcePath == source.path && $0.sourceIdentity == sourceIdentity }
		if let saved {
			if saved.failure?.retryAllowed == false { return saved }
			// Duplicate cold/warm URL callbacks are acknowledgements of the same
			// delivery, including a missing provider URL with no file identity.
			if saved.failure == nil || sourceIdentity == nil { return saved }
			if let ready = try? archive(for: saved), fm.isReadableFile(atPath: ready.path) {
				var retry = saved
				retry.failure = nil
				try save(retry)
				return retry
			}
		}
		guard saved != nil || existing.count < 1024 else { throw ExternalImportError.ledgerFull }
		let id = saved?.id ?? UUID(), folder = try directory(for: id)
		try fm.createDirectory(at: folder, withIntermediateDirectories: true)
		let ext = source.pathExtension.lowercased() == "tipa" ? "tipa" : "ipa"
		var delivery = Delivery(id: id, name: source.lastPathComponent, sourcePath: source.path,
			sourceIdentity: sourceIdentity, archiveName: "package." + ext)
		// Record source ownership before publishing the archive, closing the
		// rename->ledger crash window (Inbox must not become a second delivery).
		try save(delivery)
		let partial = folder.appendingPathComponent("copy.partial")
		// Probe only the coordinated, owned copy, while the provider grant is held.
		do {
			let copiedIdentity = try copyWithRetries(source, to: partial, fileManager: fm)
			// A cold provider/Inbox URL may not exist before coordination. Claim
			// only the exact identity observed on BOTH sides of the successful
			// coordinated copy, never a later replacement at the original path.
			if delivery.sourceIdentity == nil { delivery.sourceIdentity = copiedIdentity }
			try save(delivery)
		} catch { throw StagingFailure(delivery: delivery, underlying: error) }
		guard probe(partial, originalExtension: source.pathExtension) else {
			// Keep the unpublished partial and failed ledger together. The ledger
			// claims an unchanged Inbox original even if preserving its rejected
			// copy elsewhere fails, so activation never re-stages rejected bytes.
			_ = preserveRejectedInboxCopy(of: source)
			throw StagingFailure(delivery: delivery, underlying: ExternalImportError.notAPackage)
		}
		do {
			try Task.checkCancellation()
			let ready = try archive(for: delivery)
			try fm.moveItem(at: partial, to: ready)
			// Once ready exists it is recoverable even if this write fails.
			try save(delivery)
			return delivery
		} catch { throw StagingFailure(delivery: delivery, underlying: error) }
	}

	private nonisolated static func probe(_ url: URL, originalExtension: String) -> Bool {
		if ["ipa", "tipa"].contains(originalExtension.lowercased()) { return true }
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let bytes = try? handle.read(upToCount: 4) else { return false }
		return [Data([0x50, 0x4b, 0x03, 0x04]), Data([0x50, 0x4b, 0x05, 0x06]), Data([0x50, 0x4b, 0x07, 0x08])].contains(bytes)
	}

	@discardableResult
	private nonisolated static func copyWithRetries(_ source: URL, to destination: URL, fileManager fm: FileManager) throws -> SourceIdentity? {
		for attempt in 0..<5 {
			try Task.checkCancellation()
			if attempt > 0 { Thread.sleep(forTimeInterval: 0.5) }
			do { return try coordinatedCopy(source, to: destination, fileManager: fm) }
			catch {
				if attempt == 4 {
					let cause = error as NSError
					throw ExternalImportError.copyFailed(source.lastPathComponent, cause.domain, cause.code, cause.localizedDescription)
				}
			}
		}
		throw ExternalImportError.unreadable(source.lastPathComponent)
	}

	private nonisolated static func coordinatedCopy(_ source: URL, to destination: URL, fileManager fm: FileManager) throws -> SourceIdentity? {
		var coordinationError: NSError?, copyError: Error?
		var copied = false
		var copiedIdentity: SourceIdentity?
		NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
			do {
				let before = identity(of: readable)
				try? fm.removeItem(at: destination)
				try fm.copyItem(at: readable, to: destination)
				if let before, identity(of: readable) == before, identity(of: source) == before {
					copiedIdentity = before
				}
				copied = true
			} catch { copyError = error }
		}
		if let coordinationError { throw coordinationError }
		if let copyError { throw copyError }
		guard copied else { throw CocoaError(.fileReadUnknown) }
		return copiedIdentity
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
	case unreadable(String), copyFailed(String, String, Int, String), notAPackage, notCommitted, choiceNotSaved, invalidLedger, ledgerFull
	var errorDescription: String? {
		switch self {
		case .unreadable(let name): "BatSign could not read ‘\(name)’. Share it again, or save it to Files first."
		case .copyFailed(let name, let domain, let code, let detail): "BatSign could not copy ‘\(name)’. \(detail) (\(domain) \(code)). Share it again, or save it to Files first."
		case .notAPackage: "This file is not an app package (.ipa). Rejected Inbox data is preserved in Documents/RejectedImports when possible."
		case .notCommitted: "The imported app has not been saved to the persistent Library."
		case .choiceNotSaved: "The import choice could not be saved. Reopen BatSign to retry."
		case .invalidLedger: "A saved import delivery record could not be read. Its files are preserved."
		case .ledgerFull: "Too many pending import deliveries. Existing archives are preserved."
		}
	}
}
