import Foundation

@main
struct CertificateDirectoryQuarantineTests {
	static func main() throws {
		try testStageAndPurge()
		try testRestoreAfterPersistenceFailure()
		try testTransactionCommitsThenPurges()
		try testTransactionCommitFailureRestores()
		try testTransactionPurgeFailureReportsRecoveryPath()
		try testStageFailureLeavesOriginal()
		try testRestoreFailureKeepsQuarantine()
		try testPurgeFailureKeepsQuarantine()
		try testRejectsNonUUIDAndSymlink()
		print("PASS: certificate directory quarantine transaction and injected failures")
	}

	private static func testStageAndPurge() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let quarantine = CertificateDirectoryQuarantine()
		let staged = try quarantine.stage(uuid: fixture.uuid, under: fixture.root)
		try expect(!FileManager.default.fileExists(atPath: staged.original.path), "staging must remove the live directory name")
		try expect(FileManager.default.fileExists(atPath: staged.quarantine.appendingPathComponent("identity.p12").path), "staging must preserve private material in quarantine")
		try quarantine.purge(staged)
		try expect(!FileManager.default.fileExists(atPath: staged.quarantine.path), "purge must remove the staged directory")
	}

	private static func testRestoreAfterPersistenceFailure() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let quarantine = CertificateDirectoryQuarantine()
		let staged = try quarantine.stage(uuid: fixture.uuid, under: fixture.root)
		// Simulates a Core Data save error before commit.
		try quarantine.restore(staged)
		try expect(FileManager.default.fileExists(atPath: staged.original.appendingPathComponent("identity.p12").path), "save failure rollback must restore private material")
		try expect(!FileManager.default.fileExists(atPath: staged.quarantine.path), "successful restore must consume the quarantine")
	}

	private static func testTransactionCommitsThenPurges() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		var committed = false
		try CertificateDirectoryQuarantine().transact(uuid: fixture.uuid, under: fixture.root) {
			committed = true
		}
		try expect(committed, "persistence closure must run while the directory is staged")
		try expect(!FileManager.default.fileExists(atPath: fixture.original.path), "successful transaction must leave no live directory")
		let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
		try expect(leftovers.isEmpty, "successful commit must purge quarantine")
	}

	private static func testTransactionCommitFailureRestores() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		do {
			try CertificateDirectoryQuarantine().transact(uuid: fixture.uuid, under: fixture.root) {
				throw InjectedFailure.expected
			}
			throw TestFailure(description: "persistence error must propagate")
		} catch InjectedFailure.expected { }
		try expect(FileManager.default.fileExists(atPath: fixture.original.appendingPathComponent("identity.p12").path), "commit failure must restore original certificate files")
		let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
		try expect(leftovers == [fixture.uuid], "successful rollback must leave no quarantine directory")
	}

	private static func testTransactionPurgeFailureReportsRecoveryPath() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let transaction = CertificateDirectoryQuarantine(beforeOperation: { operation, _ in
			if operation == .purge { throw InjectedFailure.expected }
		})
		var committed = false
		do {
			try transaction.transact(uuid: fixture.uuid, under: fixture.root) { committed = true }
			throw TestFailure(description: "cleanup error after commit must propagate")
		} catch let error as CertificateDirectoryQuarantine.TransactionError {
			guard case let .cleanupFailed(commitSucceeded, _, recoveryPath) = error else {
				throw TestFailure(description: "post-commit cleanup must return cleanupFailed")
			}
			try expect(commitSucceeded && committed, "cleanup error must indicate persistence already committed")
			try expect(FileManager.default.fileExists(atPath: recoveryPath.appendingPathComponent("identity.p12").path), "cleanup error must preserve quarantined files")
		} catch {
			throw TestFailure(description: "unexpected error: \(error)")
		}
	}

	private static func testStageFailureLeavesOriginal() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let quarantine = CertificateDirectoryQuarantine(beforeOperation: { operation, _ in
			if operation == .stage { throw InjectedFailure.expected }
		})
		do {
			_ = try quarantine.stage(uuid: fixture.uuid, under: fixture.root)
			throw TestFailure(description: "injected stage error must propagate")
		} catch InjectedFailure.expected { }
		try expect(FileManager.default.fileExists(atPath: fixture.original.appendingPathComponent("identity.p12").path), "stage failure must leave the original untouched")
	}

	private static func testRestoreFailureKeepsQuarantine() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let base = CertificateDirectoryQuarantine()
		let staged = try base.stage(uuid: fixture.uuid, under: fixture.root)
		let failing = CertificateDirectoryQuarantine(beforeOperation: { operation, _ in
			if operation == .restore { throw InjectedFailure.expected }
		})
		do {
			try failing.restore(staged)
			throw TestFailure(description: "injected restore error must propagate")
		} catch InjectedFailure.expected { }
		try expect(FileManager.default.fileExists(atPath: staged.quarantine.appendingPathComponent("identity.p12").path), "failed rollback must preserve quarantined private material for recovery")
		try expect(!FileManager.default.fileExists(atPath: staged.original.path), "failed rollback must not fabricate a live directory")
	}

	private static func testPurgeFailureKeepsQuarantine() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let base = CertificateDirectoryQuarantine()
		let staged = try base.stage(uuid: fixture.uuid, under: fixture.root)
		let failing = CertificateDirectoryQuarantine(beforeOperation: { operation, _ in
			if operation == .purge { throw InjectedFailure.expected }
		})
		do {
			try failing.purge(staged)
			throw TestFailure(description: "injected purge error must propagate")
		} catch InjectedFailure.expected { }
		try expect(FileManager.default.fileExists(atPath: staged.quarantine.appendingPathComponent("identity.p12").path), "failed cleanup must retain quarantined files for recovery")
	}

	private static func testRejectsNonUUIDAndSymlink() throws {
		let fixture = try Fixture()
		defer { fixture.clean() }
		let quarantine = CertificateDirectoryQuarantine()
		do {
			_ = try quarantine.stage(uuid: "../outside", under: fixture.root)
			throw TestFailure(description: "non-UUID directory name must be rejected")
		} catch let error as NSError where error.code == CocoaError.fileReadInvalidFileName.rawValue { }

		let link = fixture.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.original)
		do {
			_ = try quarantine.stage(uuid: link.lastPathComponent, under: fixture.root)
			throw TestFailure(description: "symlinked certificate directory must be rejected")
		} catch let error as NSError where error.code == CocoaError.fileReadNoPermission.rawValue { }
	}

	private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
		guard condition() else { throw TestFailure(description: message) }
	}

	private struct Fixture {
		let root: URL
		let uuid = UUID().uuidString
		var original: URL { root.appendingPathComponent(uuid, isDirectory: true) }

		init() throws {
			root = FileManager.default.temporaryDirectory.appendingPathComponent("cert-quarantine-\(UUID().uuidString)", isDirectory: true)
			try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
			try Data("fixture-private-key".utf8).write(to: original.appendingPathComponent("identity.p12"))
		}

		func clean() { try? FileManager.default.removeItem(at: root) }
	}

	private enum InjectedFailure: Error { case expected }
}

private struct TestFailure: Error, CustomStringConvertible {
	let description: String
	init(description: String) { self.description = description }
}
