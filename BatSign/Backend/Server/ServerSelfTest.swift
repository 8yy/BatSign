//
//  ServerSelfTest.swift
//  BatSign
//
//  On-device proof that the local install server is reachable at the exact URL
//  iOS will be handed: certificate issued, dual-stack listener up, chain
//  validated by URLSession, manifest served. Reached from batsign://server-selftest.
//

import Foundation
import UIKit

@MainActor
enum ServerSelfTest {
	private struct StubApp: AppInfoPresentable {
		var name: String? { "BatSign Self Test" }
		var version: String? { "1.0" }
		var identifier: String? { "app.batsign.selftest" }
		var date: Date? { Date() }
		var icon: String? { nil }
		var uuid: String? { UUID().uuidString }
		var source: URL? { nil }
		var isSigned: Bool { false }
	}

	static func run(compatibility: Bool = false) {
		Task { @MainActor in
			var lines: [String] = []

			let viewModel = InstallerStatusViewModel()
			let installer = ServerInstaller(app: StubApp(), viewModel: viewModel)
			if compatibility {
				do { try installer.startCompatibilityServer() }
				catch { lines.append("compatibility startup: FAILED \(error.localizedDescription)") }
			}

			let package = FileManager.default.temporaryDirectory.appendingPathComponent("selftest.ipa")
			try? Data(repeating: 0x41, count: 4096).write(to: package)
			installer.packageUrl = package

			lines.append("server: \(installer.isAvailable ? "up" : "DOWN") \(installer.sni()):\(installer.port)")

			if let failure = await installer.selfCheck() {
				lines.append("selfcheck: FAILED \(failure.localizedDescription)")
			} else {
				lines.append("selfcheck: OK")
			}

			lines.append("resolves: \(ServerInstaller.resolve(installer.sni()).joined(separator: ", "))")
			let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("server-selftest-\(UUID().uuidString)", isDirectory: true)
			do {
				try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
				defer { try? FileManager.default.removeItem(at: bundle) }
				let metadata = ["CFBundleIdentifier": "app.batsign.selftest", "CFBundleShortVersionString": "1.0", "CFBundleName": "BatSign Self Test"]
				let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
				try data.write(to: bundle.appendingPathComponent("Info.plist"))
				_ = try await installer.validatedOTAInstallURL(stagedBundle: bundle)
				if installer.installScheme == "https" {
					let (manifest, response) = try await URLSession.shared.data(for: URLRequest(url: installer.manifestEndpoint, timeoutInterval: 10))
					guard (response as? HTTPURLResponse)?.statusCode == 200, manifest == installer.localManifest else { throw ServerInstaller.OTAError.payloadUnavailable }
				}
				lines.append("manifest transport: OK (\(installer.installScheme == "http" ? "public HTTPS" : "local HTTPS"))")
				let (payload, response) = try await URLSession.shared.data(for: URLRequest(url: installer.payloadEndpoint, timeoutInterval: 10))
				guard (response as? HTTPURLResponse)?.statusCode == 200, payload == Data(repeating: 0x41, count: 4096) else { throw ServerInstaller.OTAError.payloadUnavailable }
				lines.append("payload transport: OK (\(installer.installScheme), 4096 bytes)")
			} catch {
				lines.append("manifest: FAILED \(error.localizedDescription)")
			}

			let report = lines.joined(separator: "\n")
			FileLogger.log(report.replacingOccurrences(of: "\n", with: " | "), category: "selftest")

			let url = URL.documentsDirectory.appendingPathComponent("server-selftest.txt")
			try? report.write(to: url, atomically: true, encoding: .utf8)

			installer.stop()
		}
	}
}
