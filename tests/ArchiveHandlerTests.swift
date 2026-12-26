import Foundation
import SwiftUI

// App-only dependencies. Keep SwiftUI's actual @ObservedObject so its inferred
// MainActor isolation is tested, rather than adding @MainActor to the handler.
@MainActor final class InstallerStatusViewModel: ObservableObject {
    @Published var packageProgress: Double = 0
}
protocol AppInfoPresentable {
    var name: String? { get }
    var version: String? { get }
}
struct TestApp: AppInfoPresentable {
    var name: String? = "Fixture"
    var version: String? = "1.0"
}
@MainActor final class Storage {
    static let shared = Storage()
    var appURL: URL?
    func getAppDirectory(for app: AppInfoPresentable) -> URL? { appURL }
}
enum SigningFileHandlerError: Error { case appNotFound }
enum ZipCompression: Sendable { case BestCompression, BestSpeed }
enum CompressionMode {
    case speed, turbo
    static var stored: Self { .turbo }
    var zip: ZipCompression { self == .speed ? .BestSpeed : .BestCompression }
}
enum FixtureError: Error { case zipFailed, workerTimedOut }

// The production directory helper's implementation, plus a test-only probe to
// hold the detached copy at a deterministic boundary (no large/slow fixtures).
extension FileManager {
    func createDirectoryIfNeeded(at url: URL) throws {
        if url.lastPathComponent == "Payload" { try CopyProbe.shared.enter() }
        if !fileExists(atPath: url.path) {
            try createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        }
    }
    var archives: URL {
        URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Archives")
    }
}
final class WorkerProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let release = DispatchSemaphore(value: 0)
    private var started = false
    private let blocking: Bool
    init(blocking: Bool = false) { self.blocking = blocking }
    var hasStarted: Bool { lock.withLock { started } }
    func enter() throws {
        dispatchPrecondition(condition: .notOnQueue(.main))
        lock.withLock { started = true }
        if blocking, release.wait(timeout: .now() + 5) != .success {
            throw FixtureError.workerTimedOut
        }
    }
    func resume() { release.signal() }
}
enum CopyProbe {
    // Tests install/reset the probe only while no copy worker is running.
    nonisolated(unsafe) static var shared = WorkerProbe()
}

// Match the cached Zip.zipFiles synchronous API. This test double exercises the
// handler's orchestration and failure paths; it does not implement ZIP encoding.
enum Zip {
    enum Behavior { case success, fail, renameConflict }
    nonisolated(unsafe) static var behavior: Behavior = .success
    nonisolated(unsafe) static var probe = WorkerProbe()
    nonisolated(unsafe) static var lastCompression: ZipCompression?
    static func zipFiles(paths: [URL], zipFilePath: URL, password: String?,
                         compression: ZipCompression,
                         progress: ((Double) -> Void)?) throws {
        try probe.enter()
        lastCompression = compression
        precondition(paths.count == 1 && paths[0].lastPathComponent == "Payload")
        precondition(FileManager.default.fileExists(atPath: paths[0].path))
        progress?(0.25)
        try Data("fixture package".utf8).write(to: zipFilePath)
        if behavior == .fail { throw FixtureError.zipFailed }
        if behavior == .renameConflict {
            try Data("existing".utf8).write(to: zipFilePath.deletingPathExtension().appendingPathExtension("ipa"))
        }
        progress?(1)
    }
}

@main struct ArchiveHandlerTests {
    static func report(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
    @MainActor static func waitUntil(file: StaticString = #file, line: UInt = #line,
                                     _ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        preconditionFailure("Timed out waiting for worker/progress", file: file, line: line)
    }
    @MainActor static func expectFailure(_ action: () async throws -> Void) async {
        do { try await action(); preconditionFailure("Expected failure") }
        catch { }
    }
    @MainActor static func reset() {
        CopyProbe.shared = WorkerProbe()
        Zip.probe = WorkerProbe()
        Zip.behavior = .success
        Zip.lastCompression = nil
        ArchiveHandler.fastestCompressionOverride = false
    }
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let app = root.appendingPathComponent("Original.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let original = app.appendingPathComponent("Info.plist")
        try Data("original bundle".utf8).write(to: original)
        Storage.shared.appURL = app
        defer { reset() }

        // Neither missing source lookup nor archive-before-copy publishes state.
        reset()
        let missing = ArchiveHandler(app: TestApp(), viewModel: InstallerStatusViewModel())
        Storage.shared.appURL = nil
        await expectFailure { try await missing.move() }
        await expectFailure { _ = try await missing.archive() }
        precondition(missing.stagedBundle == nil)
        missing.clean()
        missing.clean()
        Storage.shared.appURL = app
        report("PASS missing app / archive before move / idempotent clean")

        // Real filesystem copy; state appears only after the worker succeeds.
        reset()
        let progress = InstallerStatusViewModel()
        let handler = ArchiveHandler(app: TestApp(), viewModel: progress)
        let copyGate = WorkerProbe(blocking: true)
        CopyProbe.shared = copyGate
        let copy = Task { @MainActor in try await handler.move() }
        try await waitUntil { copyGate.hasStarted }
        precondition(handler.stagedBundle == nil)
        copyGate.resume()
        try await copy.value
        let staged = handler.stagedBundle!
        let workDir = staged.deletingLastPathComponent().deletingLastPathComponent()
        let stagedData = try Data(contentsOf: staged.appendingPathComponent("Info.plist"))
        let originalData = try Data(contentsOf: original)
        precondition(stagedData == originalData)
        CopyProbe.shared = WorkerProbe()
        await expectFailure { try await handler.move() }
        precondition(handler.stagedBundle == staged)
        report("PASS detached copy / post-await state / repeated-copy failure")

        let package = try await handler.archive()
        precondition(package == workDir.appendingPathComponent("Archive.ipa"))
        precondition(fm.fileExists(atPath: package.path))
        precondition(!fm.fileExists(atPath: workDir.appendingPathComponent("Archive.zip").path))
        try await waitUntil { progress.packageProgress == 1 }
        let saved = try await handler.moveToArchive(package)
        precondition(fm.fileExists(atPath: saved.path))
        handler.clean()
        handler.clean()
        precondition(!fm.fileExists(atPath: workDir.path))
        precondition(fm.fileExists(atPath: original.path) && fm.fileExists(atPath: saved.path))
        report("PASS IPA rename / MainActor progress / archive handoff / scoped cleanup")

        // A failed filesystem copy must not make a later archive look staged.
        reset()
        Storage.shared.appURL = root.appendingPathComponent("Absent.app")
        let failedCopy = ArchiveHandler(app: TestApp(), viewModel: InstallerStatusViewModel())
        await expectFailure { try await failedCopy.move() }
        precondition(failedCopy.stagedBundle == nil)
        await expectFailure { _ = try await failedCopy.archive() }
        failedCopy.clean()
        Storage.shared.appURL = app
        report("PASS copy error propagation / no payload publication on failure")

        // Errors leave partial products for caller-owned clean(), as before.
        for behavior in [Zip.Behavior.fail, .renameConflict] {
            reset()
            let failed = ArchiveHandler(app: TestApp(), viewModel: InstallerStatusViewModel())
            try await failed.move()
            let work = failed.stagedBundle!.deletingLastPathComponent().deletingLastPathComponent()
            Zip.behavior = behavior
            await expectFailure { _ = try await failed.archive() }
            precondition(fm.fileExists(atPath: work.appendingPathComponent("Archive.zip").path))
            failed.clean()
            precondition(!fm.fileExists(atPath: work.path))
        }
        report("PASS ZIP failure / rename failure / partial-product cleanup")

        // Cancellation deliberately stays caller-owned: detached work completes,
        // then the caller's existing checkCancellation()/catch may safely clean.
        reset()
        let cancelled = ArchiveHandler(app: TestApp(), viewModel: InstallerStatusViewModel())
        let cancelCopyGate = WorkerProbe(blocking: true)
        CopyProbe.shared = cancelCopyGate
        let cancelledCopy = Task { @MainActor in try await cancelled.move() }
        try await waitUntil { cancelCopyGate.hasStarted }
        cancelledCopy.cancel()
        precondition(cancelled.stagedBundle == nil)
        cancelCopyGate.resume()
        try await cancelledCopy.value
        precondition(cancelled.stagedBundle != nil)
        CopyProbe.shared = WorkerProbe()
        let cancelledWork = cancelled.stagedBundle!.deletingLastPathComponent().deletingLastPathComponent()
        let archiveGate = WorkerProbe(blocking: true)
        Zip.probe = archiveGate
        ArchiveHandler.fastestCompressionOverride = true
        let originalProgress = cancelled.viewModel
        let replacementProgress = InstallerStatusViewModel()
        let cancelledArchive = Task { @MainActor in
            let result = try await cancelled.archive()
            do { try Task.checkCancellation(); preconditionFailure("Cancellation lost") }
            catch is CancellationError { }
            return result
        }
        try await waitUntil { archiveGate.hasStarted }
        cancelledArchive.cancel()
        ArchiveHandler.fastestCompressionOverride = false
        cancelled.viewModel = replacementProgress
        archiveGate.resume()
        let cancelledPackage = try await cancelledArchive.value
        precondition(fm.fileExists(atPath: cancelledPackage.path))
        precondition(Zip.lastCompression == .BestSpeed)
        try await waitUntil { originalProgress.packageProgress == 1 }
        precondition(replacementProgress.packageProgress == 0)
        cancelled.clean()
        precondition(!fm.fileExists(atPath: cancelledWork.path))
        precondition(fm.fileExists(atPath: original.path))
        report("PASS caller cancellation / compression and progress snapshots / cleanup after await")
        report("ArchiveHandler focused tests passed (ZIP is a synchronous test double).")
    }
}
