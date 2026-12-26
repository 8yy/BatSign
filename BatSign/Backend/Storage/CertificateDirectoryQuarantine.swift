import Foundation

/// Same-volume staging for a certificate directory while its Core Data row is
/// committed. The caller owns persistence and must restore on save failure.
struct CertificateDirectoryQuarantine {
	struct StagedDirectory {
		let original: URL
		let quarantine: URL
		let token: String
	}

	private let fileManager: FileManager
	private let beforeOperation: (Operation, URL) throws -> Void

	enum Operation: Equatable {
		case stage
		case restore
		case purge
	}

	enum TransactionError: LocalizedError {
		case restoreFailed(commitError: Error, restoreError: Error, recoveryPath: URL)
		case cleanupFailed(commitSucceeded: Bool, cleanupError: Error, recoveryPath: URL)

		var errorDescription: String? {
			switch self {
			case let .restoreFailed(commitError, restoreError, recoveryPath):
				return "Persistence failed (\(commitError.localizedDescription)); restoring certificate files also failed (\(restoreError.localizedDescription)). Recovery files remain at \(recoveryPath.path)."
			case let .cleanupFailed(_, cleanupError, recoveryPath):
				return "Certificate record was deleted, but quarantined files could not be purged (\(cleanupError.localizedDescription)). Recovery files remain at \(recoveryPath.path)."
			}
		}
	}

	init(
		fileManager: FileManager = .default,
		beforeOperation: @escaping (Operation, URL) throws -> Void = { _, _ in }
	) {
		self.fileManager = fileManager
		self.beforeOperation = beforeOperation
	}

	func stage(uuid: String, under root: URL) throws -> StagedDirectory {
		guard Self.isUUID(uuid) else { throw CocoaError(.fileReadInvalidFileName) }
		let root = root.standardizedFileURL
		let original = root.appendingPathComponent(uuid, isDirectory: true).standardizedFileURL
		guard original.deletingLastPathComponent() == root else { throw CocoaError(.fileReadNoPermission) }
		guard fileManager.fileExists(atPath: original.path) else { throw CocoaError(.fileNoSuchFile) }
		let values = try original.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
		guard values.isDirectory == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }

		var quarantine: URL
		var token: String
		repeat {
			token = UUID().uuidString
			quarantine = root.appendingPathComponent(".deleting-\(uuid)-\(token)", isDirectory: true)
		} while fileManager.fileExists(atPath: quarantine.path)

		try beforeOperation(.stage, original)
		try fileManager.moveItem(at: original, to: quarantine)
		return StagedDirectory(original: original, quarantine: quarantine, token: token)
	}

	/// Coordinates filesystem staging with a caller-owned persistence commit.
	/// A throwing commit restores the directory before the original error escapes.
	func transact(uuid: String, under root: URL, commit: () throws -> Void) throws {
		let staged = try stage(uuid: uuid, under: root)
		do {
			try commit()
		} catch {
			let commitError = error
			do { try restore(staged) }
			catch { throw TransactionError.restoreFailed(commitError: commitError, restoreError: error, recoveryPath: staged.quarantine) }
			throw commitError
		}
		do { try purge(staged) }
		catch { throw TransactionError.cleanupFailed(commitSucceeded: true, cleanupError: error, recoveryPath: staged.quarantine) }
	}

	func restore(_ staged: StagedDirectory) throws {
		guard staged.original.deletingLastPathComponent() == staged.quarantine.deletingLastPathComponent(),
			staged.quarantine.lastPathComponent == ".deleting-\(staged.original.lastPathComponent)-\(staged.token)",
			UUID(uuidString: staged.token) != nil else {
			throw CocoaError(.fileReadNoPermission)
		}
		guard fileManager.fileExists(atPath: staged.quarantine.path),
			!fileManager.fileExists(atPath: staged.original.path) else { throw CocoaError(.fileWriteFileExists) }
		try beforeOperation(.restore, staged.original)
		try fileManager.moveItem(at: staged.quarantine, to: staged.original)
	}

	func purge(_ staged: StagedDirectory) throws {
		guard staged.original.deletingLastPathComponent() == staged.quarantine.deletingLastPathComponent() else {
			throw CocoaError(.fileReadNoPermission)
		}
		guard staged.quarantine.lastPathComponent == ".deleting-\(staged.original.lastPathComponent)-\(staged.token)",
			UUID(uuidString: staged.token) != nil else { throw CocoaError(.fileReadNoPermission) }
		guard fileManager.fileExists(atPath: staged.quarantine.path) else { return }
		try beforeOperation(.purge, staged.quarantine)
		try fileManager.removeItem(at: staged.quarantine)
	}

	private static func isUUID(_ value: String) -> Bool {
		UUID(uuidString: value)?.uuidString.caseInsensitiveCompare(value) == .orderedSame
	}
}
