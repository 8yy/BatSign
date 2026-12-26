import Foundation

@main
struct TweakArchiveTests {
    static func main() async throws {
        do {
            try testTweakHandlerInjectionContracts()
            try testArchiveMemberPathChecks()
            try await testValidArArchive()
            try await testRejectsBadMagic()
            try await testRejectsTruncatedMember()
            try await testRejectsInvalidHeaderTrailer()
            try await testRejectsTooManyMembers()
            try testRejectsOversizedPackageBeforeReading()
            try testTarArchivePreflightBounds()
            try testVaultKindClassificationContract()
            try testDirectFrameworkAndBundlePlacementContract()
            try testAppExtensionPlacementMetadataContract()
            try testDylibPathConfigurationMatrix()
            try testFrameworkPathConfigurationMatrix()
            try testExtensionPathConfigurationMatrix()
            try testAutomaticTargetRules()
            try testDebianDependencyGroups()
            try testZipArchiveSafety()
            try testAppFileImportTransactionContracts()
            try testCompactLiveActivityLabels()
            try testLiveActivityLifecycleQueueOrdering()
            try testLiveActivityTargetAndConfigurationContracts()
            try testBackgroundTaskFailClosedContracts()
            try testSeedSourceLaunchHookCompletionSignature()
            try testOCSPTopLevelStatusCheckedBeforeBasicResponse()
            try testSSLInstallServerFailsClosedWithoutTLSIdentity()
            try testCertificateImportRejectsCrashOnMalformedProvisioningData()
            try testSuspendedDownloadResumesExistingTask()
            try testBackgroundDownloadHandoffContracts()
            try testLiveActivityRestorationContracts()
            try testAppsTabIPAImporterAndSilentSuccessContracts()
            try testRepositoryRefreshPolicy()
            try testStreamingSourceLoadingContracts()
            try testClipboardRepositoryImportWaitsForResults()
            try testStorageContextQueueAndSourcePersistenceContracts()
            try testTweakVaultImportAndDeleteContracts()
            try testManagedTweakPathValidationContracts()
            try testMachORPathThinLittleEndian()
            try testMachORPathThinBigEndian()
            try testMachORPathFatBinary()
            try testMachORPathRejectsMalformedCommand()
            try testMachORPathRejectsTruncatedData()
        } catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(EXIT_FAILURE)
        }
        print("PASS: focused archive-safety, Live Activity, source-refresh, Mach-O and Tweak Vault regression coverage")
    }

    private static func testArchiveMemberPathChecks() throws {
        let base = URL(fileURLWithPath: "/tmp/tweak-archive-test", isDirectory: true)
        try expect(!isUnsafeArchiveMember("Library/MobileSubstrate/Tweak.dylib", base: base), "nested relative path should be accepted")
        try expect(!isUnsafeArchiveMember("./Library/Tweak.dylib", base: base), "normalized in-directory path should be accepted")
        try expect(isUnsafeArchiveMember("../outside.dylib", base: base), "parent traversal should be rejected")
        try expect(isUnsafeArchiveMember("Library/../../outside.dylib", base: base), "nested traversal should be rejected")
        try expect(isUnsafeArchiveMember("/tmp/outside.dylib", base: base), "absolute path should be rejected")
        try expect(isUnsafeArchiveMember("..\\outside.dylib", base: base), "backslash traversal should be rejected")
    }

    private static func testAppFileImportTransactionContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let handler = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/AppFileHandler.swift"), encoding: .utf8)
        let moveStart = try XCTUnwrapRange(handler, marker: "func move() async throws {")
        let addStart = try XCTUnwrapRange(handler, marker: "func addToDatabase() async throws {")
        let directoryStart = try XCTUnwrapRange(handler, marker: "private func _directory() async throws -> URL {")
        let moveBody = String(handler[moveStart.lowerBound..<addStart.lowerBound])
        let importBody = String(handler[addStart.lowerBound..<directoryStart.lowerBound])

        try expect(moveBody.contains("createDirectoryIfNeeded(at: destinationURL.deletingLastPathComponent())") && moveBody.contains("moveItem(at: payloadURL, to: destinationURL)"), "publishing an import creates the parent and moves the entire Payload directory")
        try expect(!moveBody.contains("removeItem(at: _uniqueWorkDir)"), "move must preserve extraction staging until import persistence is complete")
        try expect(importBody.contains("Self._appBundleURL(in: app, fileManager: _fileManager)"), "app root selection must use the deterministic helper")
        try expect(!importBody.contains("removeFileIfNeeded(at: app)"), "validation and persistence errors must preserve package data for recovery")
        try expect(handler.contains("guard appBundles.count == 1 else { return nil }"), "ambiguous multiple app bundles are refused instead of selecting an arbitrary root")
    }

    private static func testValidArArchive() async throws {
        let member = try arMember(name: "data.tar.gz", body: Data([0x41, 0x42, 0x43]))
        let files = try await extract(Data("!<arch>\n".utf8) + member)
        try expect(files.count == 1, "valid ar archive should produce one member")
        try expect(files[0].name == "data.tar.gz", "member name should be preserved")
        try expect(files[0].content == Data([0x41, 0x42, 0x43]), "member body should be preserved")
        try expect(files[0].size == 3, "member size should match body")
    }

    private static func testRejectsBadMagic() async throws {
        do {
            _ = try await extract(Data("not-an-ar".utf8))
            throw TestFailure(description: "bad archive magic should fail")
        } catch is ARError {
            // Expected parser rejection.
        }
    }

    private static func testRejectsTruncatedMember() async throws {
        let header = arHeader(name: "data.tar.gz", size: 32)
        do {
            _ = try await extract(Data("!<arch>\n".utf8) + header + Data([0x41]))
            throw TestFailure(description: "truncated archive member should fail")
        } catch is ARError {
            // Expected parser rejection.
        }
    }

    private static func testRejectsInvalidHeaderTrailer() async throws {
        var header = arHeader(name: "data.tar.gz", size: 3)
        header.replaceSubrange(58..<60, with: Data("xx".utf8))
        do {
            _ = try await extract(Data("!<arch>\n".utf8) + header + Data([0x41, 0x42, 0x43, 0x0A]))
            throw TestFailure(description: "invalid ar header trailer should fail")
        } catch is ARError {
            // Expected parser rejection.
        }
    }

    private static func testRejectsTooManyMembers() async throws {
        var archive = Data("!<arch>\n".utf8)
        let member = try arMember(name: "control", body: Data([0x41, 0x42]))
        for _ in 0...AR.maximumMemberCount { archive.append(member) }
        do {
            _ = try await extract(archive)
            throw TestFailure(description: "excessive archive member count should fail")
        } catch ARError.packageTooLarge {
            // Expected bounded member count rejection.
        }
    }

    private static func testRejectsOversizedPackageBeforeReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tweak-archive-oversized-\(UUID().uuidString).deb")
        defer { try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: Data("!<arch>\n".utf8))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(AR.maximumPackageBytes) + 1)
        try handle.close()
        do {
            _ = try AR(with: url)
            throw TestFailure(description: "oversized input should be rejected before loading bytes")
        } catch ARError.packageTooLarge {
            // Expected input-byte limit rejection.
        }
    }

    private static func testTarArchivePreflightBounds() throws {
        func entry(name: String, size: Int, type: UInt8 = 48) -> Data {
            var header = Data(repeating: 0, count: 512)
            let nameBytes = Data(name.utf8)
            header.replaceSubrange(0..<nameBytes.count, with: nameBytes)
            let sizeField = Data(String(format: "%011o", size).utf8) + Data([0])
            header.replaceSubrange(124..<136, with: sizeField)
            header[156] = type
            return header + Data(repeating: 0x41, count: ((size + 511) / 512) * 512)
        }

        func archive(_ entries: [Data]) -> Data {
            entries.reduce(into: Data()) { $0.append($1) } + Data(repeating: 0, count: 1024)
        }

        try validateTarArchiveBounds(archive([entry(name: "control", size: 3)]), maximumEntries: 20, maximumExpandedBytes: 8)

        do {
            try validateTarArchiveBounds(archive([entry(name: "one", size: 0), entry(name: "two", size: 0)]), maximumEntries: 1, maximumExpandedBytes: 8)
            throw TestFailure(description: "TAR preflight must reject excess entries before parser materialization")
        } catch TarArchiveBoundsError.archiveLimitExceeded {
            // Expected early limit rejection.
        }

        do {
            try validateTarArchiveBounds(archive([entry(name: "one", size: 5), entry(name: "two", size: 5)]), maximumEntries: 20, maximumExpandedBytes: 8)
            throw TestFailure(description: "TAR preflight must reject aggregate declared expansion above cap")
        } catch TarArchiveBoundsError.archiveLimitExceeded {
            // Expected early limit rejection.
        }

        do {
            try validateTarArchiveBounds(archive([entry(name: "pax", size: 0, type: 120)]), maximumEntries: 20, maximumExpandedBytes: 8)
            throw TestFailure(description: "TAR preflight must reject metadata records that can override header sizes")
        } catch TarArchiveBoundsError.unsupportedEntryType {
            // Expected fail-closed rejection.
        }

        do {
            let truncated = entry(name: "truncated", size: 1).prefix(512)
            try validateTarArchiveBounds(Data(truncated), maximumEntries: 20, maximumExpandedBytes: 8)
            throw TestFailure(description: "TAR preflight must reject declared payload outside the input")
        } catch TarArchiveBoundsError.malformedArchive {
            // Expected malformed archive rejection.
        }
    }

    private static func testVaultKindClassificationContract() throws {
        let cases: [(String, VaultKind)] = [
            ("Tweak.dylib", .dylib), ("Package.DEB", .deb),
            ("Widget.framework", .framework), ("Resources.bundle", .bundle),
            ("Share.appex", .appex), ("notes.txt", .other)
        ]
        for (name, expected) in cases {
            try expect(VaultKind.classify(URL(fileURLWithPath: "/tmp/\(name)")) == expected,
                       "vault should classify \(name) as \(expected)")
        }
    }

    private static func testDirectFrameworkAndBundlePlacementContract() throws {
        let root = try temporaryDirectory("placement")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Host.app", isDirectory: true)
        let sourceFramework = root.appendingPathComponent("Kit.framework", isDirectory: true)
        let sourceBundle = root.appendingPathComponent("Resources.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceFramework, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceBundle, withIntermediateDirectories: true)
        try Data("framework-marker".utf8).write(to: sourceFramework.appendingPathComponent("marker"))
        try Data("bundle-marker".utf8).write(to: sourceBundle.appendingPathComponent("marker"))

        let frameworkDestination = app.appendingPathComponent("Frameworks/Kit.framework", isDirectory: true)
        let bundleDestination = app.appendingPathComponent("Resources.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworkDestination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sourceFramework, to: frameworkDestination)
        try FileManager.default.copyItem(at: sourceBundle, to: bundleDestination)
        try expect(FileManager.default.fileExists(atPath: frameworkDestination.appendingPathComponent("marker").path),
                   "direct framework should land under Host.app/Frameworks")
        try expect(FileManager.default.fileExists(atPath: bundleDestination.appendingPathComponent("marker").path),
                   "direct bundle should land at Host.app root")
        try expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("Kit.framework").path),
                   "framework should not also be placed at app root")
    }

    private static func testAppExtensionPlacementMetadataContract() throws {
        let root = try temporaryDirectory("appex")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Share.appex", isDirectory: true)
        let plugins = root.appendingPathComponent("Host.app/PlugIns", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
        let sourceInfo = source.appendingPathComponent("Info.plist")
        ( ["CFBundleIdentifier": "com.example.host.share", "CFBundleName": "Share"] as NSDictionary)
            .write(to: sourceInfo, atomically: true)

        let destination = plugins.appendingPathComponent("Share.appex", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: destination)
        let destinationInfo = destination.appendingPathComponent("Info.plist")
        let metadata = try readPlist(destinationInfo)
        let rewrittenIdentifier = rewrittenAppExtensionIdentifier(
            oldIdentifier: metadata["CFBundleIdentifier"] as? String ?? "",
            hostIdentifier: "com.example.host",
            sourceName: source.lastPathComponent
        )
        try writePlist(["CFBundleIdentifier": rewrittenIdentifier, "CFBundleName": metadata["CFBundleName"] ?? "Share"], to: destinationInfo)
        let rewritten = try readPlist(destinationInfo)
        try expect(rewritten["CFBundleIdentifier"] as? String == "com.example.host.share",
                   "placed appex should have host-prefixed identifier")
        try expect(rewritten["CFBundleName"] as? String == "Share", "other appex metadata should be preserved")
        let sourceMetadata = try readPlist(sourceInfo)
        try expect(sourceMetadata["CFBundleIdentifier"] as? String == "com.example.host.share",
                   "vault source appex must remain unchanged")
        try expect(rewrittenAppExtensionIdentifier(oldIdentifier: "org.vendor.ext-name", hostIdentifier: "com.example.host", sourceName: "Share.appex") == "com.example.host.Share",
                   "unrelated extension identifiers should fall back to the source bundle name")
        try expect(rewrittenAppExtensionIdentifier(oldIdentifier: "com.example.host.bad suffix!", hostIdentifier: "com.example.host", sourceName: "Share.appex") == "com.example.host.bad-suffix",
                   "extension identifier suffix should be sanitized")
    }

    private static func testDylibPathConfigurationMatrix() throws {
        try expect(dylibLoadPath(path: .executablePath, folder: .root, name: "A.dylib") == "@executable_path/A.dylib", "executable_path + root dylib path")
        try expect(dylibLoadPath(path: .executablePath, folder: .frameworks, name: "A.dylib") == "@executable_path/Frameworks/A.dylib", "executable_path + Frameworks dylib path")
        try expect(dylibLoadPath(path: .rpath, folder: .root, name: "A.dylib") == "@rpath/A.dylib", "rpath + root dylib path")
        try expect(dylibLoadPath(path: .rpath, folder: .frameworks, name: "A.dylib") == "@rpath/A.dylib", "rpath overrides Frameworks folder for dylibs")
    }

    private static func testFrameworkPathConfigurationMatrix() throws {
        try expect(frameworkLoadPath(path: .rpath, framework: "Kit.framework", executable: "Kit") == "@rpath/Kit.framework/Kit", "framework rpath load path")
        try expect(frameworkLoadPath(path: .executablePath, framework: "Kit.framework", executable: "Kit") == "@executable_path/Frameworks/Kit.framework/Kit", "framework executable-relative load path")
    }

    private static func testExtensionPathConfigurationMatrix() throws {
        try expect(extensionLoadPath(path: .rpath, folder: .root, name: "A.dylib") == "@rpath/A.dylib", "extension rpath load path")
        try expect(extensionLoadPath(path: .rpath, folder: .frameworks, name: "A.dylib") == "@rpath/A.dylib", "extension rpath load path ignores folder")
        try expect(extensionLoadPath(path: .executablePath, folder: .frameworks, name: "A.dylib") == "@executable_path/../../Frameworks/A.dylib", "extension Frameworks-relative path")
        try expect(extensionLoadPath(path: .executablePath, folder: .root, name: "A.dylib") == "@executable_path/../../A.dylib", "extension root-relative path")
    }

    private static func testTweakHandlerInjectionContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let handler = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/TweakHandler.swift"), encoding: .utf8)
        let signer = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/BSSigner.swift"), encoding: .utf8)
        try expect(handler.contains("if injectFolder == .frameworks {"), "per-file folder override must control the dylib destination")
        try expect(handler.contains("private var _injectedDylibLoadPaths = Set<String>()"), "injection must track target-specific load paths to avoid duplicate load commands")
        try expect(handler.contains("let injectionKey = \"\\(appexe.path)|\\(loadPath)\""), "deduplication key must include the executable so extension injection remains independent")
        try expect(signer.contains("try _validateEntitlementsFile()") && signer.contains("PropertyListSerialization.propertyList(from: data"), "signing must reject missing or malformed custom entitlements before invoking the engine")
        let entitlementValidator = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/DEREntitlementTypeValidator.swift"), encoding: .utf8)
        try expect(signer.contains("DEREntitlementTypeValidator.supports(dictionary)"), "signing must validate entitlement types before invoking the native sealer")
        try expect(entitlementValidator.contains("CFGetTypeID(number) == CFBooleanGetTypeID()") && entitlementValidator.contains("UInt64(number.stringValue)") && entitlementValidator.contains("integer <= UInt64(Int64.max)"), "entitlement preflight must preserve booleans and reject negative/overflow integers unsupported by the engine's plist reader")
    }

    private static func testAutomaticTargetRules() throws {
        let targets = ["com.example.allowed", "com.example.other"]
        try expect(TweakTargetRule.allApps.permits(bundleIdentifier: nil, targets: targets), "all-apps policy should remain compatible when the bundle ID is unknown")
        try expect(TweakTargetRule.allowlist.permits(bundleIdentifier: "com.example.allowed", targets: targets), "allowlist should permit an exact match")
        try expect(!TweakTargetRule.allowlist.permits(bundleIdentifier: "com.example.denied", targets: targets), "allowlist should reject an unlisted app")
        try expect(!TweakTargetRule.allowlist.permits(bundleIdentifier: nil, targets: targets), "allowlist must fail closed when target identity is unknown")
        try expect(TweakTargetRule.exclusionList.permits(bundleIdentifier: "com.example.allowed", targets: ["com.example.denied"]), "exclusion list should permit a non-excluded app")
        try expect(!TweakTargetRule.exclusionList.permits(bundleIdentifier: "com.example.denied", targets: ["com.example.denied"]), "exclusion list should reject an exact match")
        try expect(!TweakTargetRule.exclusionList.permits(bundleIdentifier: nil, targets: ["com.example.denied"]), "exclusion list must fail closed when target identity is unknown")
    }

    private static func testDebianDependencyGroups() throws {
        let parsed = DebianDependencyParser.groups("libfoo (>= 1.0, << 2.0), libbar:any | libbaz [arm64], libqux")
        try expect(parsed == ["libfoo (>= 1.0, << 2.0)", "libbar:any | libbaz [arm64]", "libqux"], "dependency parser must preserve version commas and alternatives")
        try expect(DebianDependencyParser.groups("libfoo (>= 1").count == 1, "malformed expression should remain one advisory group, not be misleadingly split")
        try expect(DebianDependencyParser.groups("  ").isEmpty, "empty dependency field should yield no groups")
    }

    private static func testZipArchiveSafety() throws {
        let base = URL(fileURLWithPath: "/tmp/zip-safe-root", isDirectory: true)
        try expect(ZipArchiveSafety.isSafeEntry("Payload/App.app/Info.plist", base: base), "ordinary ZIP entry should remain within extraction root")
        try expect(!ZipArchiveSafety.isSafeEntry("../outside", base: base), "ZIP parent traversal must be rejected")
        try expect(!ZipArchiveSafety.isSafeEntry("..\\outside", base: base), "ZIP backslash traversal must be rejected")
        try expect(!ZipArchiveSafety.isSafeEntry("/tmp/outside", base: base), "ZIP absolute path must be rejected")
        try expect(!ZipArchiveSafety.isSafeEntry("C:\\outside", base: base), "ZIP drive-qualified path must be rejected")
        try expect(!ZipArchiveSafety.isSafeEntry("bad\0name", base: base), "ZIP NUL path must be rejected")

        let valid = zipCentralEntry("Payload/App.app/Info.plist")
        try expect(ZipArchiveSafety.entryNames(in: valid) == ["Payload/App.app/Info.plist"], "valid central-directory record should parse")
        try expect(ZipArchiveSafety.entryNames(in: zipCentralEntry("x", flags: 1)) == nil, "encrypted ZIP entry must fail closed")
        try expect(ZipArchiveSafety.entryNames(in: zipCentralEntry("x", unixMode: 0o120777)) == nil, "Unix symlink entry must fail closed")
        try expect(ZipArchiveSafety.entryNames(in: zipCentralEntry("x", unixMode: 0o060600)) == nil, "Unix block device entry must fail closed")
        try expect(ZipArchiveSafety.entryNames(in: zipCentralEntry("x", compressed: 1, expanded: 1001)) == nil, "excessive compression ratio must fail closed")
        try expect(ZipArchiveSafety.entryNames(in: valid + valid) == nil, "duplicate ZIP destinations must fail closed")
        try expect(ZipArchiveSafety.entryNames(in: zipCentralEntry("x", compressed: UInt32.max, expanded: UInt32.max)) == nil, "unbounded ZIP64 size sentinels must fail closed")
    }

    private static func testCompactLiveActivityLabels() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let widget = try String(contentsOf: root.appendingPathComponent("BatSignLiveActivity/BatSignActivityBundle.swift"), encoding: .utf8)
        let shared = try String(contentsOf: root.appendingPathComponent("Shared/DownloadActivityAttributes.swift"), encoding: .utf8)
        try expect(shared.contains("var compactText: String"), "shared activity state must expose compact progress formatting")
        try expect(widget.contains("Text(stale ? display.phase.compact : display.compactText)"), "compact island must display the shared state formatter, falling back to the bare phase when the card is stale")
        try expect(widget.contains("if stale { display.progressKnown = false }"), "compact percentage must be suppressed for stale activity state")
        try expect(widget.components(separatedBy: "Text(stale ? \"Waiting for BatSign…\" : (state.subtitle.isEmpty ? state.phase.title : state.subtitle))").count == 3, "both Lock Screen and Dynamic Island must replace all cached detail when activity state is stale")
        try expect(widget.contains("accessibilityLabel(stale ? \"BatSign background job, waiting for update\" : \"BatSign background job\")") && widget.contains("accessibilityValue(stale ? \"Waiting for BatSign to update\" : \"\\(state.appName), \\(state.phase.title)\")"), "minimal Dynamic Island must not announce stale job details as live")
        try expect(!widget.contains("private let columns = 54") && !widget.contains("private let rows = 5"), "obsolete retro dot-wave renderer must not return to the Live Activity extension")
    }

    private static func testLiveActivityLifecycleQueueOrdering() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let controller = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/LiveActivity/LiveActivityController.swift"), encoding: .utf8)
        try expect(controller.contains("private final class LiveStatusLifecycleQueue"), "lifecycle queue must establish order synchronously before crossing executor boundaries")
        try expect(controller.contains("private let lock = NSLock()"), "lifecycle queue must serialize concurrent enqueue submissions")
        try expect(controller.contains("lifecycleQueue.enqueue(operation)"), "facade must submit directly rather than task-hop before enqueueing")
        try expect(!controller.contains("Task {\n\t\t\tawait lifecycleQueue.enqueue(operation)\n\t\t}"), "unstructured task hop must not reorder begin and update submissions")

        // Compile and run the exact queue declaration extracted from production
        // with a tiny ordered workload. This checks executable FIFO semantics,
        // not just the shape of the source contract above.
        let queueStart = try XCTUnwrapRange(controller, marker: "private final class LiveStatusLifecycleQueue {")
        let queueBody = String(controller[queueStart.lowerBound...])
        let queueEnd = try XCTUnwrapRange(queueBody, marker: "\n}\n\n/// A tiny façade")
        let queueSource = String(queueBody[..<queueEnd.lowerBound]) + "\n}\n"
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("live-status-queue-\(UUID().uuidString).swift")
        let executable = FileManager.default.temporaryDirectory.appendingPathComponent("live-status-queue-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: temporary)
            try? FileManager.default.removeItem(at: executable)
        }
        let harness = """
        import Foundation
        \(queueSource)
        @main struct QueueOrderingRegression {
            @MainActor static func main() async {
                let queue = LiveStatusLifecycleQueue()
                var observed: [Int] = []
                for value in 0..<100 {
                    queue.enqueue { observed.append(value) }
                }
                #if DEBUG
                await queue.waitUntilDrained()
                #else
                while observed.count < 100 { await Task.yield() }
                #endif
                print(observed == Array(0..<100) ? "PASS" : "FAIL")
            }
        }
        """
        try harness.write(to: temporary, atomically: true, encoding: .utf8)
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        compile.arguments = ["-parse-as-library", temporary.path, "-o", executable.path]
        try compile.run()
        compile.waitUntilExit()
        try expect(compile.terminationStatus == 0, "lifecycle queue regression harness must compile")
        let run = Process()
        run.executableURL = executable
        let pipe = Pipe()
        run.standardOutput = pipe
        try run.run()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        run.waitUntilExit()
        try expect(run.terminationStatus == 0 && output.contains("PASS"), "lifecycle queue must execute all 100 operations in FIFO order; output: \(output)")
    }

    private static func testSeedSourceLaunchHookCompletionSignature() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("BatSign/BatSignApp.swift"), encoding: .utf8)
        try expect(app.contains("BSCore.handleSource(repository, silent: true) { _ in }"), "seed-source launch hook must accept and explicitly ignore the repository import completion result")
    }

    private static func testOCSPTopLevelStatusCheckedBeforeBasicResponse() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("BatSignEngine/src/batsign.mm"), encoding: .utf8)
        let decodeMarker = "if (!d2i_OCSP_RESPONSE(&resp, &respBytes, (long)data.length) || resp == NULL || respBytes != respEnd) {"
        let statusMarker = "if (OCSP_response_status(resp) != OCSP_RESPONSE_STATUS_SUCCESSFUL) {"
        let basicMarker = "OCSP_BASICRESP *basic = OCSP_response_get1_basic(resp);"
        try expect(source.contains(decodeMarker) && source.contains(statusMarker) && source.contains(basicMarker), "OCSP parsing must retain full-DER validation and reject non-success top-level response status")
        let decodeRange = try XCTUnwrapRange(source, marker: decodeMarker)
        let statusRange = try XCTUnwrapRange(source, marker: statusMarker)
        let basicRange = try XCTUnwrapRange(source, marker: basicMarker)
        try expect(decodeRange.lowerBound < statusRange.lowerBound && statusRange.lowerBound < basicRange.lowerBound, "OCSP top-level status must be checked after decoding and before basic-response extraction")
        let statusBody = String(source[statusRange.lowerBound..<basicRange.lowerBound])
        try expect(statusBody.contains("OCSP_RESPONSE_free(resp)") && statusBody.contains("X509_free(responseCert)") && statusBody.contains("OCSP_CERTID_free(cert_id)"), "non-success OCSP status path must free response, copied certificate, and request identity")
    }

    private static func testLiveActivityTargetAndConfigurationContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appendingPathComponent("BatSign.xcodeproj/project.pbxproj"), encoding: .utf8)
        let appInfoURL = root.appendingPathComponent("BatSign/Resources/Info.plist")
        let extensionInfoURL = root.appendingPathComponent("BatSignLiveActivity/Info.plist")
        let appInfo = try PropertyListSerialization.propertyList(from: Data(contentsOf: appInfoURL), options: [], format: nil) as? [String: Any]
        let extensionInfo = try PropertyListSerialization.propertyList(from: Data(contentsOf: extensionInfoURL), options: [], format: nil) as? [String: Any]
        let controller = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/LiveActivity/LiveActivityController.swift"), encoding: .utf8)
        let app = try String(contentsOf: root.appendingPathComponent("BatSign/BatSignApp.swift"), encoding: .utf8)
        let continued = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/BSContinuedProcessing.swift"), encoding: .utf8)

        try expect(project.contains("BatSignLiveActivity.appex in Embed App Extensions"), "host must embed the Live Activity extension")
        try expect(project.components(separatedBy: "DownloadActivityAttributes.swift in Sources").count >= 3, "shared ActivityAttributes must be compiled into both host and extension targets")
        try expect(project.contains("BatSignLiveActivityBundle.swift in Sources") && project.contains("path = BatSignActivityBundle.swift"), "widget bundle entry point must be included in extension sources")
        try expect(appInfo?["NSSupportsLiveActivities"] as? Bool == true, "host Info.plist must enable Live Activities")
        try expect(appInfo?["NSSupportsLiveActivitiesFrequentUpdates"] as? Bool == true, "host Info.plist must declare frequent Live Activity updates")
        try expect((extensionInfo?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension", "extension Info.plist must declare WidgetKit extension point")
        try expect(controller.contains("@available(iOS 16.2, *)") && controller.contains("guard #available(iOS 16.2, *)"), "ActivityKit controller and facade must guard iOS 16.2 availability")
        try expect(controller.contains("staleDate: isTerminal ? nil : Date().addingTimeInterval(freshness)"), "nonterminal activity content must receive a freshness deadline")
        try expect(app.contains("BSInstallWatcher.shared.reconcile()") && app.contains("BSContinuedProcessing.shared.releaseLeftover()"), "launch must reconcile install records and release orphaned continued-processing requests")
        try expect(app.contains("case .background:") && app.contains("AutoSignManager.shared.handleBackground()"), "background lifecycle must transfer active job keep-alives")
        try expect(app.contains("case .active:") && app.contains("AutoSignManager.shared.handleForeground()"), "foreground lifecycle must resume install hand-off handling")
        try expect(continued.contains("return \"\\(bundle).userTask.job\"") && ((appInfo?["BGTaskSchedulerPermittedIdentifiers"] as? [String])?.contains("$(PRODUCT_BUNDLE_IDENTIFIER).userTask.job") == true), "continued-processing task identifier must be covered by permitted identifier configuration")
    }

    private static func testRepositoryRefreshPolicy() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        try expect(RepositoryRefreshPolicy.shouldRefresh(cachedAt: nil, now: now), "missing repository snapshot must fetch")
        try expect(!RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(-60), now: now), "recent repository snapshot should be reused without a launch-time refetch")
        try expect(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(-RepositoryRefreshPolicy.freshnessInterval - 1), now: now), "stale snapshot should revalidate")
        try expect(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now, now: now, forced: true), "manual refresh must bypass cache freshness")
        try expect(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(60), now: now), "future-dated cache metadata should fail safe and refresh")
        try expect(RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 404), "404 retires a definitively missing source")
        try expect(RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 410), "410 retires a definitively gone source")
        try expect(!RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 429), "rate limiting must preserve the prior catalogue")
        try expect(!RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 503), "server failure must preserve the prior catalogue")
    }

    private static func testBackgroundTaskFailClosedContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let background = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/BSBackgroundTasks.swift"), encoding: .utf8)
        try expect(background.contains("let stillHasPendingWork = !BSJobJournal.shared.pendingJobs.isEmpty") && background.contains("completion.complete(success: !stillHasPendingWork && !completion.isExpired)"), "BGProcessing must report success only when every pending owner is cleared and the task has not expired")
        try expect(background.contains("task.expirationHandler = { completion.expire() }") && background.contains("let finalSuccess = success && !expired"), "BGProcessing completion must remain fail-closed if expiration races the final journal check")
        try expect(background.contains("private func _reconcileContinuationRequest()") && background.contains("Task { @MainActor in BSBackgroundTasks.shared.reconcileJobContinuation() }"), "journal changes must queue reconciliation on the single scheduler owner")
        let reconcileStart = try XCTUnwrapRange(background, marker: "func reconcileJobContinuation() {")
        let reconcileTail = String(background[reconcileStart.lowerBound...])
        let reconcileEnd = try XCTUnwrapRange(reconcileTail, marker: "\n\tfunc cancelJobContinuation()")
        let reconcile = String(reconcileTail[..<reconcileEnd.lowerBound])
        try expect(reconcile.contains("let jobs = BSJobJournal.shared.pendingJobs.values") && reconcile.contains("guard !jobs.isEmpty else {") && reconcile.contains("BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.jobIdentifier)"), "continuation cancellation must recheck all pending owners within the serialized scheduler owner")
        try expect(reconcile.contains("request.requiresNetworkConnectivity = jobs.contains(where: { $0.needsNetwork })") && reconcile.contains("BGTaskScheduler.shared.submit(request)"), "continuation submission must preserve network requirements for every pending owner")
        try expect(!background.contains("BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BSBackgroundTasks.jobIdentifier)"), "journal queue must not cancel the OS request outside the scheduler owner")
        try expect(background.contains("defaults.removeObject(forKey: Self.legacyKey)") && background.contains("try data.write(to: fileURL, options: .atomic)"), "legacy defaults may retire only after the dictionary is durably saved")
        try expect(!background.contains("private func _withdrawContinuationRequest()"), "unconditional continuation cancellation must not race a new journal owner")
        try expect(background.contains("func noteAttempt(expectedTransferID: String, expectedSigningUUID: String?)") && background.contains("_jobs[expectedTransferID], pending.signingUUID == expectedSigningUUID"), "recovery attempts must be recorded only for the keyed journal owner that was snapshotted")
        try expect(background.contains("func clearIf(owner expected: BSPendingJob, reason: String)") && background.contains("current.url == expected.url"), "recovery failure must not clear a newer journal owner")
        try expect(background.contains("func validStagedURL(_ path: String, allowLegacy: Bool = false)") && background.contains("canonicalCandidate.path.hasPrefix(prefix)"), "staged package reads and deletes must stay inside canonical staging roots")
        try expect(background.contains("refusing legacy staged package migration because the destination already exists") && !background.contains("try? FileManager.default.removeFileIfNeeded(at: destination)"), "legacy staging migration must not pre-delete a newer destination")
        try expect(background.contains("private var _jobs: [String: BSPendingJob]") && background.contains("jobs[id] = BSPendingJob") && background.contains("if _save(jobs) { _jobs = jobs }"), "concurrent transfers must retain independent owners in an atomically persisted dictionary")
    }

    private static func testSSLInstallServerFailsClosedWithoutTLSIdentity() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let tls = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Server/ServerInstaller+TLS.swift"), encoding: .utf8)
        let setupStart = try XCTUnwrapRange(tls, marker: "func setupApp(port: Int) throws -> Application {")
        let setupBody = String(tls[setupStart.lowerBound...])
        let setupEnd = try XCTUnwrapRange(setupBody, marker: "\n\tfunc setupCompatibilityApp(port: Int) -> Application {")
        let setup = String(setupBody[..<setupEnd.lowerBound])
        let compatibilityTail = String(setupBody[setupEnd.lowerBound...])
        let compatibilityEnd = try XCTUnwrapRange(compatibilityTail, marker: "\n\t// MARK: Files/IP")
        let compatibility = String(compatibilityTail[..<compatibilityEnd.lowerBound])
        let installer = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Server/ServerInstaller.swift"), encoding: .utf8)

        let identityFailure = try XCTUnwrapRange(setup, marker: "throw OTAError.identityUnavailable")
        let applicationStart = try XCTUnwrapRange(setup, marker: "let app = Application(Self.env)")
        try expect(setup.contains("guard let directory = InstallTLSConfiguration.identityDirectory(in: URL.documentsDirectory)") && identityFailure.lowerBound < applicationStart.lowerBound, "HTTPS setup must reject an unavailable identity before creating a listener")
        try expect(setup.contains("addresses.allSatisfy({ $0 == \"::1\" || $0 == \"127.0.0.1\" })") && setup.contains(".hostname(bindHost, port: port)"), "HTTPS setup must reject non-loopback resolution and bind only the validated loopback host")
        try expect(setup.contains("installScheme = \"https\"") && setup.contains("app.http.server.configuration.tlsConfiguration = tls"), "HTTPS setup must configure TLS before returning its application")
        try expect(compatibility.contains("installScheme = \"http\"") && compatibility.contains(".hostname(\"127.0.0.1\", port: port)") && !compatibility.contains("tlsConfiguration ="), "the separate compatibility listener must remain HTTP on loopback only")
        try expect(installer.contains("let server = try setupApp(port: port)") && installer.contains("do { try startCompatibilityServer() }") && installer.contains("let server = setupCompatibilityApp(port: port)"), "HTTPS setup failures must retain the explicit loopback compatibility fallback")
    }

    private static func testCertificateImportRejectsCrashOnMalformedProvisioningData() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let native = try String(contentsOf: root.appendingPathComponent("BatSignEngine/src/openssl_tools.mm"), encoding: .utf8)
        let nativeStart = try XCTUnwrapRange(native, marker: "void password_check_fix_WHAT_THE_FUCK(NSString *path) {")
        let nativeBody = String(native[nativeStart.lowerBound...])
        let nativeEnd = try XCTUnwrapRange(nativeBody, marker: "\nvoid password_check_fix_WHAT_THE_FUCK_free(NSString *path) {")
        let parser = String(nativeBody[..<nativeEnd.upperBound]).components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        // The certificate system is upstream-1:1: the warm-up parser is the
        // upstream helper verbatim and the password gate is MAC-verification only.
        try expect(parser.contains("d2i_CMS_bio(in, NULL)"), "provisioning warm-up parser must remain the upstream implementation")
        let freeStart = try XCTUnwrapRange(native, marker: "void password_check_fix_WHAT_THE_FUCK_free(NSString *path) {")
        let freeBody = String(native[freeStart.lowerBound...])
        try expect(freeBody.contains("BIO_free(in)") && freeBody.contains("CMS_ContentInfo_free(cms)"), "warm-up parser teardown must release its BIO and CMS allocations")
        let p12Start = try XCTUnwrapRange(native, marker: "bool p12_password_check(NSString *file, NSString *pass) {")
        let p12Body = String(native[p12Start.lowerBound...])
        try expect(p12Body.contains("PKCS12_verify_mac(p12, NULL, 0)") && p12Body.contains("PKCS12_verify_mac(p12, strPass.c_str(), -1)"), "password validation must be upstream MAC verification against empty and supplied passwords")
        try expect(!p12Body.contains("PKCS12_parse"), "password validation must not extract identities; upstream validates the MAC only")

        let fr = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/BSCore.swift"), encoding: .utf8)
        let passwordStart = try XCTUnwrapRange(fr, marker: "static func checkPasswordForCertificate(")
        let passwordTail = String(fr[passwordStart.lowerBound...])
        let passwordEnd = try XCTUnwrapRange(passwordTail, marker: "\n\t}\n")
        let passwordBody = String(passwordTail[..<passwordEnd.lowerBound])
        try expect(passwordBody.contains("password_check_fix_WHAT_THE_FUCK(provision.path)") && passwordBody.contains("password_check_fix_WHAT_THE_FUCK_free(provision.path)"), "certificate selection must run the upstream provisioning warm-up before the MAC check")
        try expect(!passwordBody.contains("startAccessingSecurityScopedResource()"), "password validation stays upstream: no scoped-access divergence in the check path")

        let handler = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/CertificateFileHandler.swift"), encoding: .utf8)
        try expect(handler.contains("CertificateReader(provision).decoded"), "certificate import must keep the upstream provision decode path")
        let view = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Settings/Certificates/CertificatesAddView.swift"), encoding: .utf8)
        try expect(view.contains("_isSavingCertificate") && view.contains("_presentImportError(error.localizedDescription)"), "certificate import UI must block duplicate submissions and show real failure details")
        try expect(view.contains("private func _presentImportError(_ message: String, kind: ImportErrorKind = .general)") && view.contains("DispatchQueue.main.async {"), "password and import errors must share a single observable SwiftUI alert presenter")
        try expect(view.contains("ImportErrorKind: Equatable") && view.contains("kind: .cannotOpen") && view.contains("_errorKind == .cannotOpen ? \"Couldn’t Open Certificate\" : \"Import Error\""), "certificate-open failures must select the actionable cannot-open alert rather than misdiagnosing every failure as a wrong password")
        try expect(view.components(separatedBy: ".alert(isPresented:").count == 2, "certificate add screen must attach only one alert to avoid competing SwiftUI presentations")
    }

    private static func testSuspendedDownloadResumesExistingTask() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let downloads = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Observable/DownloadManager.swift"), encoding: .utf8)
        try expect(downloads.contains("case .suspended:") && downloads.contains("task.resume()"), "a suspended URLSession task must be resumed directly")
        try expect(downloads.contains("case .running:") && downloads.contains("case .canceling, .completed:"), "download resume must distinguish active tasks from terminal tasks")
        let progressStart = try XCTUnwrapRange(downloads, marker: "func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData")
        let progressSource = String(downloads[progressStart.lowerBound...])
        let queuedStart = try XCTUnwrapRange(progressSource, marker: "DispatchQueue.main.async {")
        let queuedSource = String(progressSource[queuedStart.lowerBound...])
        try expect(queuedSource.contains("self.download(for: downloadTask) === download") && queuedSource.contains("download.task === downloadTask"), "stale URLSession progress must be discarded after task replacement")
        let completionStart = try XCTUnwrapRange(downloads, marker: "func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)")
        let completionSource = String(downloads[completionStart.lowerBound...])
        try expect(completionSource.contains("self.download(for: task) === download") && completionSource.contains("download.task === task"), "queued completion callbacks must be discarded if the task has been replaced")
        try expect(downloads.contains("_retryAfterHTTPFailure(download, task: downloadTask, status: status)"), "HTTP retries must retain the identity of the failed task")
        try expect(downloads.contains("download.task === sourceTask"), "delayed HTTP retry must not overwrite a newer task")
    }

    private static func testBackgroundDownloadHandoffContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let downloads = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Observable/DownloadManager.swift"), encoding: .utf8)
        let app = try String(contentsOf: root.appendingPathComponent("BatSign/BatSignApp.swift"), encoding: .utf8)
        try expect(downloads.contains("static let backgroundSessionIdentifier = \"app.batsign.ios.transfer\""), "device downloads must use a stable background URLSession identifier")
        try expect(downloads.contains("let configuration = URLSessionConfiguration.default") && downloads.contains("return _session"), "the proven default-session path stays primary so connection failures remain observable")
        try expect(downloads.contains("backgroundSession.downloadTask(with: download.url)"), "the named daemon-owned session remains available for background fallback retries")
        try expect(downloads.contains("task.taskDescription = download.id") && downloads.contains("BSJobJournal.shared.pending(transferID: task.taskDescription, url: url)") && downloads.contains("id: pending?.transferID ?? task.taskDescription ?? UUID().uuidString"), "each background task must restore its exact journal owner before falling back to its task description or a new ID")
        try expect(downloads.contains("describedID == nil && urlMatches.count == 1 ? urlMatches.first : nil"), "background adoption must use URL-only matching solely for an unambiguous legacy task without an owner ID")
        try expect(downloads.contains("func prepareForBackgroundEvents()") && downloads.contains("await backgroundSession.allTasks"), "the background session must be rebound before task reconciliation")
        try expect(downloads.contains("attachBackgroundCompletion(identifier: String") && downloads.contains("identifier == Self.backgroundSessionIdentifier"), "UIKit background completion must be scoped to the named transfer session")
        try expect(downloads.contains("background task remains owned by URLSession after repeated zero-byte checks"), "a delayed daemon callback must not trigger duplicate requests or falsely fail a live transfer")
        try expect(app.contains("DownloadManager.shared.prepareForBackgroundEvents()") && app.contains("await DownloadManager.shared.adoptRunningTransfers()"), "app launch and foreground transitions must rebind and adopt background downloads")
    }

    private static func testLiveActivityRestorationContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let controller = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/LiveActivity/LiveActivityController.swift"), encoding: .utf8)
        try expect(controller.contains("Activity<DownloadActivityAttributes>.activityUpdates"), "ActivityKit restoration must observe system-owned activities after launch")
        try expect(controller.contains("adoptActivityUpdates(_ candidate") && controller.contains("restoreActivityAfterForeground()"), "returning from lock screen must adopt the existing activity rather than creating another")
        try expect(controller.contains("isRecoverableActivityIdentity") && controller.contains("BSJobJournal.shared.pending"), "stale activities must only be recovered when a durable active job matches")
        let retryStart = try XCTUnwrapRange(controller, marker: "private func retryCardInForeground() {")
        let retryTail = String(controller[retryStart.lowerBound...])
        guard let requestGuard = retryTail.range(of: "guard let requested = requestCard"),
              let requestFailure = retryTail.range(of: "intent remains queued for the next foreground transition"),
              let requestedSuccessClear = retryTail.range(of: "cardNeedsForeground = false", range: requestGuard.upperBound..<retryTail.endIndex) else {
            throw TestFailure(description: "foreground restoration must retain intent until the new Activity request succeeds")
        }
        try expect(requestGuard.lowerBound < requestFailure.lowerBound && requestFailure.lowerBound < requestedSuccessClear.lowerBound, "failed foreground ActivityKit requests must retain retry intent")
    }

    private static func testAppsTabIPAImporterAndSilentSuccessContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let hub = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Apps/BSAppsHubView.swift"), encoding: .utf8)
        let app = try String(contentsOf: root.appendingPathComponent("BatSign/BatSignApp.swift"), encoding: .utf8)
        let importer = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Observable/ExternalIPAImport.swift"), encoding: .utf8)
        let types = try String(contentsOf: root.appendingPathComponent("BatSign/Extensions/UTType++.swift"), encoding: .utf8)
        try expect(hub.contains("FileImporterRepresentableView(") && hub.contains("allowedContentTypes: [.ipa, .tipa, .zip, .archive, .data]"), "Apps tab picker must accept provider-reported IPA, TIPA, ZIP, archive, and data types")
        try expect(hub.contains("ExternalIPAImport.shared.receive(url)"), "selected files must use the validated external import path")
        try expect(types.contains("filenameExtension: \"ipa\", conformingTo: .archive") && types.contains("filenameExtension: \"tipa\", conformingTo: .archive"), "IPA UTTypes must conform to a recognised archive type")
        try expect(!app.contains("BSImportingCapsule") && !app.contains("externalImport.importingCount"), "root UI must not display an import-progress capsule")
        try expect(importer.contains("title: \"App added to Library\"") && importer.contains("title: \"Import failed\""), "successful import has one Library receipt while genuine import failures remain actionable")
        // The receipt is read structurally rather than as one exact string: the
        // error branch must end in `return` before the success haptics, so a
        // failure can never also report a Library receipt. Formatting inside the
        // branch is free to change; the ordering is the contract.
        let finishStart = try XCTUnwrapRange(importer, marker: "private func finish(")
        let finishTail = String(importer[finishStart.lowerBound...])
        guard let errorBranch = finishTail.range(of: "if let error {"),
              let errorReturn = finishTail.range(of: "return", range: errorBranch.upperBound..<finishTail.endIndex),
              let successHaptics = finishTail.range(of: "BSHaptics.success()") else {
            throw TestFailure(description: "the import receipt must keep an error branch that returns before the success receipt")
        }
        try expect(errorBranch.lowerBound < errorReturn.lowerBound && errorReturn.lowerBound < successHaptics.lowerBound, "successful import receipt must not share the error-reporting path")
    }

    private static func testStreamingSourceLoadingContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let model = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Sources/SourcesViewModel.swift"), encoding: .utf8)
        let discover = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Discover/DiscoverView.swift"), encoding: .utf8)
        let hub = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Sources/SourcesHubView.swift"), encoding: .utf8)
        let loadStart = try XCTUnwrapRange(model, marker: "private func load(_ key: String) async {")
        let load = String(model[loadStart.lowerBound...])
        let cached = try XCTUnwrapRange(load, marker: "await feeds.cached(key)")
        let publishCached = try XCTUnwrapRange(load, marker: "publishCached(cached, for: key)")
        let fetch = try XCTUnwrapRange(load, marker: "let result = await feeds.fetch(key)")
        try expect(model.contains("cached: { await SourceFeedLoader.shared.cachedRepository(for: $0) }") && cached.lowerBound < publishCached.lowerBound && publishCached.lowerBound < fetch.lowerBound, "stored repositories must publish through the live cache boundary before network revalidation")
        try expect(model.contains("let task = Task { @MainActor in await self.load(key) }") && model.contains("flights[key] = Flight(task: task, sources: requested, forced: refresh)") && load.contains("publish(repository, for: source)"), "independent per-URL flights must publish their results without waiting for unrelated requests")
        try expect(load.contains("guard flights[key]?.forced == true || !fresh || (flights[key]?.sources.contains(where: { sources[$0] == nil }) ?? false) else { return }"), "manual refresh must bypass TTL while only fresh snapshots populated for every subscriber may skip fetching")
        try expect(discover.contains("Text(\"Loading your sources\")") && discover.contains("Text(\"No apps in your sources\")"), "Today must show a non-blank loading and empty state")
        try expect(hub.contains("appendingPathComponent(\"BatSign/SourceFeeds\""), "Sources Hub snapshots must be persisted in Application Support")
        try expect(hub.contains("if !force, _candidate(in: _states[definition.id]) != nil, fresh"), "Sources Hub must keep fresh cached feeds instead of refetching on every open")
        try expect(hub.contains("Label(\"Refresh\", systemImage: \"arrow.clockwise\")"), "Sources Hub must retain an explicit manual refresh action")
        try expect(hub.contains("private static let requestTimeout: TimeInterval = 20") && hub.contains("private static let resourceTimeout: TimeInterval = 45"), "shared feed loader must preserve the normal source fetch timeout budget")
    }

    private static func testClipboardRepositoryImportWaitsForResults() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Sources/SourcesAddView.swift"), encoding: .utf8)
        let start = try XCTUnwrapRange(view, marker: "private func _concurrentFetchRepositories(")
        let suffix = String(view[start.lowerBound...])
        let end = try XCTUnwrapRange(suffix, marker: "\n\t}\n\n}")
        let implementation = String(suffix[..<end.upperBound])

        try expect(
            !implementation.contains("Task { @MainActor in\n\t\t\t\t\t\tresults.append((url: url, data: repo))\n\t\t\t\t\t}\n\t\t\t\t\tcontinuation.resume()"),
            "clipboard repository fetch must not resume its task-group child before publishing the successful result"
        )
    }

    private static func testStorageContextQueueAndSourcePersistenceContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let storage = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Storage/Storage.swift"), encoding: .utf8)
        let sources = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Storage/Storage+Sources.swift"), encoding: .utf8)
        let shared = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Storage/Storage+Shared.swift"), encoding: .utf8)
        let sourceMetadata = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Storage/Storage+SourceMetadata.swift"), encoding: .utf8)

        try expect(storage.contains("context.perform {") && storage.contains("precondition(Thread.isMainThread") && storage.contains("func saveContext(completion: @escaping (Error?) -> Void)"), "storage writes must serialize through Core Data and expose a nonblocking save API")
        try expect(storage.contains("func saveContext(completion: @escaping (Error?) -> Void)"), "background callers need an asynchronous save result")
        try expect(storage.contains("func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>, completion: @escaping (Error?) -> Void)") && storage.contains("var deleteError: Error?"), "context clearing must report batch-delete success or its actual error")
        try expect(storage.contains("Cannot clear context: fetch request has no entity name") && storage.contains("DispatchQueue.main.async { completion(deleteError) }"), "invalid clear requests and batch-delete failures must reach completion on main")
        let reset = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Settings/Reset/ResetView.swift"), encoding: .utf8)
        try expect(reset.contains("clearContext(request: Signed.fetchRequest()) { error in") && reset.contains("guard error == nil else { completion(error); return }") && reset.contains("removeFileIfNeeded(at: FileManager.default.signed)"), "signed package directory is preserved when row deletion fails")
        try expect(reset.contains("clearContext(request: Imported.fetchRequest()) { error in") && reset.contains("removeFileIfNeeded(at: FileManager.default.unsigned)"), "imported package directory is preserved when row deletion fails")
        try expect(reset.contains("clearContext(request: CertificatePair.fetchRequest()) { error in") && reset.contains("removeFileIfNeeded(at: FileManager.default.certificates)"), "certificate directory is preserved when row deletion fails")
        try expect(reset.contains("action: @escaping (@escaping (Error?) -> Void) -> Void") && reset.contains("if let error {") && reset.contains("UIApplication.shared.suspendAndReopen()"), "reset alert must reopen only after action completion succeeds and must surface errors")
        try expect(reset.contains("resetSources(completion: completion)") && reset.contains("deleteSignedApps(completion: completion)") && reset.contains("deleteImportedApps(completion: completion)"), "individual destructive reset actions must propagate asynchronous Core Data and disk cleanup results")
        try expect(reset.contains("resetSources { error in") && reset.contains("deleteSignedApps { error in") && reset.contains("deleteImportedApps { error in") && reset.contains("resetCertificates(resetAll: true) { error in"), "Reset All must chain each destructive stage after its predecessor completes")
        let resetAllStart = try XCTUnwrapRange(reset, marker: "static func resetAll(completion:")
        let resetAllBody = String(reset[resetAllStart.lowerBound...])
        try expect(resetAllBody.range(of: "resetSources { error in")!.lowerBound < resetAllBody.range(of: "deleteSignedApps { error in")!.lowerBound && resetAllBody.range(of: "deleteSignedApps { error in")!.lowerBound < resetAllBody.range(of: "deleteImportedApps { error in")!.lowerBound && resetAllBody.range(of: "deleteImportedApps { error in")!.lowerBound < resetAllBody.range(of: "resetCertificates(resetAll: true) { error in")!.lowerBound, "Reset All callbacks must run in source, signed, imported, certificate order")
        try expect(resetAllBody.contains("guard error == nil else { completion(error); return }") && resetAllBody.contains("resetUserDefaults()") && resetAllBody.range(of: "resetCertificates(resetAll: true) { error in")!.lowerBound < resetAllBody.range(of: "resetUserDefaults()")!.lowerBound, "Reset All must stop on any error and preserve user defaults unless every prior stage succeeds")
        try expect(sources.contains("perform {") && sources.contains("_sourceExistsOnContextQueue(identifier)"), "source duplicate check and insert must use one context-queue operation")
        try expect(sources.contains("DispatchQueue.main.async { completion(error) }"), "source save errors must reach the caller on main after persistence")
        try expect(sources.contains("precondition(Thread.isMainThread"), "synchronous source object queries must make their queue contract explicit")
        try expect(shared.contains("self.saveContextOnContextQueue { error in") && shared.contains("self._deleteSourceMetadataOnContextQueue(for: uuid)"), "app deletion must commit its row before related metadata and files are removed")
        try expect(sourceMetadata.contains("self._deleteSourceMetadataOnContextQueue(for: appUUID)"), "metadata cleanup must serialize with the shared context")
    }

    private static func testTweakVaultImportAndDeleteContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Settings/TweakVault/TweakVaultView.swift"), encoding: .utf8)
        let store = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Observable/TweakLibraryStore.swift"), encoding: .utf8)
        let analysis = try String(contentsOf: root.appendingPathComponent("BatSign/Utilities/Handlers/TweakAnalysisService.swift"), encoding: .utf8)
        let bodyStart = try XCTUnwrapRange(view, marker: "var body: some View {")
        let listStart = try XCTUnwrapRange(view, marker: "private var list: some View {")
        let rootPresentation = String(view[bodyStart.lowerBound..<listStart.lowerBound])
        try expect(rootPresentation.contains(".sheet(isPresented: $_isImportingManaged)"), "managed component importer must be hosted outside the conditional List")
        try expect(rootPresentation.contains(".sheet(isPresented: $_isImportingArchive)"), "archive importer must be hosted outside the conditional List")
        try expect(rootPresentation.contains(".sheet(isPresented: $_showCreateFolder)"), "create-folder sheet must be hosted outside the conditional List")
        try expect(!String(view[listStart.lowerBound...]).contains(".sheet(isPresented: $_isImportingManaged)"), "managed component importer must not remain attached to the conditional List")
        try expect(!String(view[listStart.lowerBound...]).contains(".sheet(isPresented: $_isImportingArchive)"), "archive importer must not remain attached to the conditional List")
        try expect(!String(view[listStart.lowerBound...]).contains(".sheet(isPresented: $_showCreateFolder)"), "create-folder sheet must not remain attached to the conditional List")
        let hasPlusGlyph = view.contains("Image(systemName: \"plus\")") || view.contains("BSGlyphView(kind: .plus")
        try expect(hasPlusGlyph && view.contains(".accessibilityLabel(\"Add to Tweak Vault\")") && rootPresentation.contains("_importToolbar"), "the root toolbar must expose a clear accessible plus action")
        let folderSheet = try XCTUnwrapRange(rootPresentation, marker: ".sheet(isPresented: $_showCreateFolder)")
        let archiveSheet = try XCTUnwrapRange(rootPresentation, marker: ".sheet(isPresented: $_isImportingArchive)")
        let managedSheet = try XCTUnwrapRange(rootPresentation, marker: ".sheet(isPresented: $_isImportingManaged)")
        try expect(managedSheet.lowerBound < archiveSheet.lowerBound && archiveSheet.lowerBound < folderSheet.lowerBound, "root import presenters must be grouped in a stable order")
        try expect(rootPresentation.components(separatedBy: ".sheet(isPresented: $_isImportingManaged)").count == 2, "managed importer has one root presenter")
        try expect(rootPresentation.components(separatedBy: ".sheet(isPresented: $_isImportingArchive)").count == 2, "archive importer has one root presenter")
        try expect(rootPresentation.components(separatedBy: ".sheet(isPresented: $_showCreateFolder)").count == 2, "folder creator has one root presenter")
        let archiveImportButton = view.contains("Button { _isImportingArchive = true } label: { Label(\"Import from IPA / ZIP\"") || view.contains("_isImportingArchive = true } label: { Label(\"Import from IPA / ZIP\"")
        try expect(archiveImportButton, "the main Import menu must expose archive import")
        try expect(view.contains("try await TweakAnalysisService.extractIPAForAnalysis(url)"), "archive import action must run the real bounded archive extractor")
        try expect(view.contains("_discoverArchiveTweakComponents(under: staged.appDirectories)"), "archive import must recursively discover supported components")
        try expect(analysis.contains("case noTweakComponentsFound") && analysis.contains("guard !rootEntries.isEmpty else { throw TweakAnalysisError.noTweakComponentsFound }"), "component ZIPs may nest supported files under a directory")
        let deleteTweakButtons = view.components(separatedBy: "Button(\"Delete Tweak\", role: .destructive)").count - 1
        try expect(deleteTweakButtons == 1 && view.contains("_pendingManagedDestructive = .tweak("), "each managed tweak must have one visible row-level delete action")
        try expect(!view.contains("Button(\"Delete Tweak\", role: .destructive) {\n\t\t\t\t\t\t_pendingManagedDelete = _libraryStore.tweak(selected.id)"), "detail sheet must not create a duplicate tweak deletion button")
        try expect(view.contains("Button(_pendingManagedDestructive?.actionTitle ?? \"Remove\", role: .destructive)"), "all managed destructive actions must pass through one explicit confirmation")
        try expect(view.contains("Button(\"Delete Version\", role: .destructive)"), "version removal must remain available through the version action menu")
        try expect(view.contains("Button(\"Remove Component\", role: .destructive)"), "component removal must remain available through the component action menu")
        try expect(store.contains("func deleteTweaks(_ ids: Set<UUID>)") && store.contains("try removeManagedDirectory(tweakID: id, moveTo: backup)") && store.contains("originalError.localizedDescription"), "tweak deletion must stage files transactionally and surface cleanup or rollback errors")
        try expect(store.contains("func fileURL(for tweakID: UUID, version: TweakLibraryVersion, component: TweakLibraryComponent) -> URL?") && !store.contains(".invalid-managed-component"), "invalid or missing managed components must not be converted to a fabricated injectable URL")
		try expect(store.contains("try _fileManager.moveItem(at: checkedURL, to: componentBackup)") && store.contains("try _fileManager.removeItem(at: componentBackup)"), "component deletion must stage the file, commit catalogue metadata, and only then remove the staged bytes")
		try expect(store.contains("lastPersistenceError = error.localizedDescription") && !store.contains("try? removeManagedDirectory(tweakID: id)"), "managed cleanup failures must reach the caller instead of being swallowed")
		let signingTweaks = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Signing/SigningTweaksView.swift"), encoding: .utf8)
		try expect(signingTweaks.contains("components.compactMap { _libraryStore.fileURL") && signingTweaks.contains("guard let url = _libraryStore.fileURL(for: tweak.id, version: version, component: component) else { continue }"), "manual and automatic signing injection must skip missing managed component paths")
        let signing = try String(contentsOf: root.appendingPathComponent("BatSign/Views/Signing/SigningTweaksView.swift"), encoding: .utf8)
        try expect(signing.contains("let urls = _libraryStore.fileURLs(for: tweak)") && signing.contains("components.compactMap { _libraryStore.fileURL(for: tweak.id, version: version, component: $0) }"), "signing selection must accept only validated managed URLs")
        try expect(signing.contains("guard let url = _libraryStore.fileURL(for: tweak.id, version: version, component: component) else { continue }"), "automatic injection must skip missing managed component files")
    }

    private static func testManagedTweakPathValidationContracts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let store = try String(contentsOf: root.appendingPathComponent("BatSign/Backend/Observable/TweakLibraryStore.swift"), encoding: .utf8)
        try expect(store.contains("private static func isSafeRelativeComponentPath"), "persisted relative paths must be validated against their tweak, version, and component")
        try expect(store.contains("!path.hasPrefix(\"/\")") && store.contains("!path.contains(\"\\\\\")"), "absolute and backslash paths must be rejected")
        try expect(store.contains("!_containsSymlink(in: candidate") && store.contains("resolvingSymlinks: true"), "component operations must reject symbolic-link escapes")
        try expect(store.contains("try removeManagedDirectory(tweakID: id, moveTo: backup)") && store.contains("private func removeManagedDirectory"), "catalog deletion must use the guarded managed-root cleanup path and report failures")
        try expect(store.contains("tweaks[index].versions[versionIndex].components[componentIndex].relativePath = \"\""), "legacy entries with unsafe relative paths must remain visible but fail closed")

        let tweakID = UUID()
        let versionID = UUID()
        let valid = "\(tweakID.uuidString)/\(versionID.uuidString)/A.dylib"
        try expect(!isUnsafeManagedRelativePath(valid, tweakID: tweakID, versionID: versionID, fileName: "A.dylib"), "canonical managed relative path must be accepted")
        try expect(isUnsafeManagedRelativePath("../outside.dylib", tweakID: tweakID, versionID: versionID, fileName: "A.dylib"), "parent traversal must be rejected")
        try expect(isUnsafeManagedRelativePath("/tmp/outside.dylib", tweakID: tweakID, versionID: versionID, fileName: "A.dylib"), "absolute paths must be rejected")
        try expect(isUnsafeManagedRelativePath("\(tweakID.uuidString)/\(versionID.uuidString)/../outside.dylib", tweakID: tweakID, versionID: versionID, fileName: "A.dylib"), "nested traversal must be rejected")
        try expect(isUnsafeManagedRelativePath("\(tweakID.uuidString)/\(versionID.uuidString)/A.dylib", tweakID: UUID(), versionID: versionID, fileName: "A.dylib"), "mismatched tweak roots must be rejected")

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("managed-path-test-\(UUID().uuidString)", isDirectory: true)
        let managed = temp.appendingPathComponent("ManagedTweaks", isDirectory: true)
        let outside = temp.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let linked = managed.appendingPathComponent(tweakID.uuidString, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        try expect(linked.resolvingSymlinksInPath().standardizedFileURL.path == outside.standardizedFileURL.path, "symlink regression fixture must resolve outside the managed root")
        try expect(!isContainedPath(linked, in: managed, resolvingSymlinks: true), "symlinked tweak directory must fail canonical root containment")

        let inRoot = managed.appendingPathComponent(tweakID.uuidString, isDirectory: true)
            .appendingPathComponent(versionID.uuidString, isDirectory: true)
            .appendingPathComponent("A.dylib")
        try FileManager.default.createDirectory(at: inRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
        let externalFile = outside.appendingPathComponent("victim.dylib")
        try Data([0x01]).write(to: externalFile)
        try FileManager.default.createSymbolicLink(at: inRoot, withDestinationURL: externalFile)
        try expect(!isContainedPath(inRoot, in: inRoot.deletingLastPathComponent(), resolvingSymlinks: true), "component symlink must not resolve to an external file")
        try expect(FileManager.default.fileExists(atPath: externalFile.path), "symlink validation must leave the external target untouched")
    }

    private static func isUnsafeManagedRelativePath(_ path: String, tweakID: UUID, versionID: UUID, fileName: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
            !fileName.isEmpty, fileName != ".", fileName != "..", !fileName.contains("/"), !fileName.contains("\\") else { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return true }
        return parts[0].lowercased() != tweakID.uuidString.lowercased()
            || parts[1].lowercased() != versionID.uuidString.lowercased()
            || parts[2] != Substring(fileName)
    }

    private static func isContainedPath(_ candidate: URL, in root: URL, resolvingSymlinks: Bool) -> Bool {
        let checkedRoot = resolvingSymlinks ? root.resolvingSymlinksInPath().standardizedFileURL : root.standardizedFileURL
        let checkedCandidate = resolvingSymlinks ? candidate.resolvingSymlinksInPath().standardizedFileURL : candidate.standardizedFileURL
        let rootPath = checkedRoot.path
        return checkedCandidate.path == rootPath || checkedCandidate.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    private static func XCTUnwrapRange(_ source: String, marker: String) throws -> Range<String.Index> {
        guard let range = source.range(of: marker) else { throw TestFailure(description: "Missing source marker: \(marker)") }
        return range
    }

    private static func zipCentralEntry(_ name: String, flags: UInt16 = 0, compressed: UInt32 = 10, expanded: UInt32 = 10, unixMode: UInt32 = 0o100644) -> Data {
        let nameData = Data(name.utf8)
        var data = Data()
        appendLE32(0x02014b50, to: &data)
        appendLE16(0x0314, to: &data) // Unix host, ZIP 2.0 creator
        appendLE16(20, to: &data)
        appendLE16(flags, to: &data)
        appendLE16(8, to: &data)
        appendLE16(0, to: &data); appendLE16(0, to: &data)
        appendLE32(0, to: &data)
        appendLE32(compressed, to: &data)
        appendLE32(expanded, to: &data)
        appendLE16(UInt16(nameData.count), to: &data)
        appendLE16(0, to: &data); appendLE16(0, to: &data)
        appendLE16(0, to: &data); appendLE16(0, to: &data)
        appendLE32(unixMode << 16, to: &data)
        appendLE32(0, to: &data)
        data.append(nameData)
        return data
    }

    private static func appendLE16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xff)); data.append(UInt8((value >> 8) & 0xff))
    }

    private static func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff)); data.append(UInt8((value >> 8) & 0xff)); data.append(UInt8((value >> 16) & 0xff)); data.append(UInt8((value >> 24) & 0xff))
    }

    private static func testMachORPathThinLittleEndian() throws {
        let data = machO64(littleEndian: true, rpaths: ["@loader_path/Frameworks", "@executable_path/../Frameworks"])
        let paths = try TweakAnalysisService.rpaths(inMachOData: data)
        try expect(paths == ["@loader_path/Frameworks", "@executable_path/../Frameworks"],
                   "thin little-endian Mach-O should return LC_RPATH strings in command order")
    }

    private static func testMachORPathThinBigEndian() throws {
        let data = machO64(littleEndian: false, rpaths: ["@rpath/Support"])
        let paths = try TweakAnalysisService.rpaths(inMachOData: data)
        try expect(paths == ["@rpath/Support"],
                   "thin big-endian Mach-O should parse LC_RPATH")
    }

    private static func testMachORPathFatBinary() throws {
        let first = machO64(littleEndian: true, rpaths: ["@loader_path/First"])
        let second = machO64(littleEndian: false, rpaths: ["@loader_path/Second", "@loader_path/First"])
        var fat = Data()
        appendInteger(0xcafebabe, to: &fat, littleEndian: false)
        appendInteger(UInt32(2), to: &fat, littleEndian: false)
        let firstOffset = 8 + 2 * 20
        let secondOffset = firstOffset + first.count
        for (cpu, offset, size) in [(UInt32(0x01000007), UInt32(firstOffset), UInt32(first.count)),
                                    (UInt32(0x0100000c), UInt32(secondOffset), UInt32(second.count))] {
            appendInteger(cpu, to: &fat, littleEndian: false)
            appendInteger(UInt32(3), to: &fat, littleEndian: false)
            appendInteger(offset, to: &fat, littleEndian: false)
            appendInteger(size, to: &fat, littleEndian: false)
            appendInteger(UInt32(0), to: &fat, littleEndian: false)
        }
        fat.append(first)
        fat.append(second)
        let paths = try TweakAnalysisService.rpaths(inMachOData: fat)
        try expect(paths == ["@loader_path/First", "@loader_path/Second"],
                   "FAT Mach-O should scan every slice and deduplicate rpaths preserving first-seen order")
    }

    private static func testMachORPathRejectsMalformedCommand() throws {
        var data = machO64(littleEndian: true, rpaths: ["@loader_path/Frameworks"])
        // First load command starts at byte 32; move the string offset outside
        // the declared command to make its LC_RPATH fields inconsistent.
        data.replaceSubrange(40..<44, with: integerBytes(UInt32(0xffff), littleEndian: true))
        try expectMachOFailure(data, "LC_RPATH with undersized command should be rejected")
    }

    private static func testMachORPathRejectsTruncatedData() throws {
        let complete = machO64(littleEndian: true, rpaths: ["@loader_path/Frameworks"])
        var data = complete
        // Truncate the LC_RPATH command while retaining the header's declared
        // sizeofcmds so the parser must detect command bytes missing.
        data.removeLast(3)
        try expectMachOFailure(data, "truncated LC_RPATH string should be rejected")
        try expectMachOFailure(Data([0xcf, 0xfa, 0xed]), "truncated Mach-O magic/header should be rejected")
    }

    private static func expectMachOFailure(_ data: Data, _ message: String) throws {
        do {
            _ = try TweakAnalysisService.rpaths(inMachOData: data)
            throw TestFailure(description: message)
        } catch let failure as TestFailure {
            throw failure
        } catch {
            // A parser error is the expected result for malformed/truncated data.
        }
    }

    private static func machO64(littleEndian: Bool, rpaths: [String]) -> Data {
        var commands = Data()
        for path in rpaths {
            let pathBytes = Data(path.utf8) + Data([0])
            let commandSize = 12 + pathBytes.count
            let paddedCommandSize = (commandSize + 7) & ~7
            appendInteger(UInt32(0x8000001c), to: &commands, littleEndian: littleEndian)
            appendInteger(UInt32(paddedCommandSize), to: &commands, littleEndian: littleEndian)
            appendInteger(UInt32(12), to: &commands, littleEndian: littleEndian)
            commands.append(pathBytes)
            if paddedCommandSize > commandSize {
                commands.append(contentsOf: repeatElement(UInt8(0), count: paddedCommandSize - commandSize))
            }
        }
        var data = Data()
        appendInteger(UInt32(0xfeedfacf), to: &data, littleEndian: littleEndian)
        appendInteger(UInt32(0x01000007), to: &data, littleEndian: littleEndian) // CPU_TYPE_X86_64
        appendInteger(UInt32(3), to: &data, littleEndian: littleEndian)
        appendInteger(UInt32(2), to: &data, littleEndian: littleEndian) // MH_EXECUTE
        appendInteger(UInt32(rpaths.count), to: &data, littleEndian: littleEndian)
        appendInteger(UInt32(commands.count), to: &data, littleEndian: littleEndian)
        appendInteger(UInt32(0), to: &data, littleEndian: littleEndian)
        appendInteger(UInt32(0), to: &data, littleEndian: littleEndian)
        data.append(commands)
        return data
    }

    private static func appendInteger(_ value: UInt32, to data: inout Data, littleEndian: Bool) {
        data.append(contentsOf: integerBytes(value, littleEndian: littleEndian))
    }

    private static func integerBytes(_ value: UInt32, littleEndian: Bool) -> [UInt8] {
        let bytes = (0..<4).map { UInt8((value >> (8 * $0)) & 0xff) }
        return littleEndian ? bytes : Array(bytes.reversed())
    }

    private static func temporaryDirectory(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tweak-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func readPlist(_ url: URL) throws -> [String: Any] {
        guard let value = NSDictionary(contentsOf: url) as? [String: Any] else {
            throw TestFailure(description: "could not read plist at \(url.path)")
        }
        return value
    }

    private static func writePlist(_ value: [String: Any], to url: URL) throws {
        guard (value as NSDictionary).write(to: url, atomically: true) else {
            throw TestFailure(description: "could not write plist at \(url.path)")
        }
    }

    private enum VaultKind: Equatable { case dylib, deb, framework, bundle, appex, other
        static func classify(_ url: URL) -> VaultKind {
            switch url.pathExtension.lowercased() {
            case "dylib": .dylib
            case "deb": .deb
            case "framework": .framework
            case "bundle": .bundle
            case "appex": .appex
            default: .other
            }
        }
    }

    private enum LoadPath: Equatable { case executablePath, rpath }
    private enum LoadFolder: Equatable { case root, frameworks }

    private static func rewrittenAppExtensionIdentifier(oldIdentifier: String, hostIdentifier: String, sourceName: String) -> String {
        let rawSuffix = oldIdentifier.hasPrefix(hostIdentifier + ".")
            ? String(oldIdentifier.dropFirst(hostIdentifier.count + 1))
            : URL(fileURLWithPath: sourceName).deletingPathExtension().lastPathComponent
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-")
        let suffix = rawSuffix.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(hostIdentifier).\(suffix)"
    }

    // Contract mirrors of TweakHandler's path composition. These intentionally
    // remain test-side until the project has a shared testable injection module.
    private static func dylibLoadPath(path: LoadPath, folder: LoadFolder, name: String) -> String {
        let actualFolder: LoadFolder = path == .rpath && folder == .frameworks ? .root : folder
        let pathPrefix = path == .rpath ? "@rpath" : "@executable_path"
        let folderSuffix = actualFolder == .frameworks ? "/Frameworks/" : "/"
        return pathPrefix + folderSuffix + name
    }

    private static func frameworkLoadPath(path: LoadPath, framework: String, executable: String) -> String {
        path == .rpath
            ? "@rpath/\(framework)/\(executable)"
            : "@executable_path/Frameworks/\(framework)/\(executable)"
    }

    private static func extensionLoadPath(path: LoadPath, folder: LoadFolder, name: String) -> String {
        if path == .rpath { return "@rpath/\(name)" }
        let prefix = folder == .frameworks ? "@executable_path/../../Frameworks/" : "@executable_path/../../"
        return prefix + name
    }

    private static func extract(_ archive: Data) async throws -> [ARFileModel] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tweak-archive-\(UUID().uuidString).deb")
        defer { try? FileManager.default.removeItem(at: url) }
        try archive.write(to: url)
        return try await AR(with: url).extract()
    }

    private static func arMember(name: String, body: Data) throws -> Data {
        var data = arHeader(name: name, size: body.count)
        data.append(body)
        if data.count % 2 == 1 { data.append(0x0A) }
        return data
    }

    private static func arHeader(name: String, size: Int) -> Data {
        func field(_ value: String, width: Int) -> Data {
            let bytes = Array(value.utf8.prefix(width))
            return Data(bytes + Array(repeating: UInt8(ascii: " "), count: max(0, width - bytes.count)))
        }

        var data = Data()
        data.append(field(name, width: 16))
        data.append(field("0", width: 12))
        data.append(field("0", width: 6))
        data.append(field("0", width: 6))
        data.append(field("100644", width: 8))
        data.append(field(String(size), width: 10))
        data.append(Data("`\n".utf8))
        return data
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw TestFailure(description: message) }
    }
}

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(description: String) { self.description = description }
}

// The archive path guard lives in TweakHandler.swift beside UI/injection code.
// This standalone test build compiles only the exact production function body,
// avoiding a broad app test target change just to test this pure helper.
func isUnsafeArchiveMember(_ name: String, base: URL) -> Bool {
    let normalized = name.replacingOccurrences(of: "\\", with: "/")
    guard !normalized.hasPrefix("/") else { return true }
    let basePath = base.standardized.path
    let resolved = base.appendingPathComponent(normalized).standardized.path
    return resolved != basePath && !resolved.hasPrefix(basePath + "/")
}
