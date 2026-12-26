//
//  Server+Compute.swift
//  BatSign
//
//  Ported 1:1 from RyukSign's working server install.
//  Created by samara on 22.08.2024. Copyright © 2024 Lakr Aream.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR BATSIGN
//

import Foundation

extension ServerInstaller {
	var payloadEndpoint: URL { endpoint("ipa") }
	var manifestEndpoint: URL { endpoint("plist") }

	private func endpoint(_ suffix: String) -> URL {
		var components = URLComponents()
		components.scheme = installScheme
		components.host = sni()
		components.port = port
		components.path = "/\(id).\(suffix)"
		return components.url!
	}

	@MainActor
	func validatedOTAInstallURL(stagedBundle: URL?) async throws -> URL {
		guard isAvailable, packageUrl != nil else {
			throw startupError ?? OTAError.payloadUnavailable
		}
		let generation = lifecycleGeneration
		func requireActiveServer() throws {
			try Task.checkCancellation()
			guard generation == lifecycleGeneration, isAvailable, packageUrl != nil else { throw OTAError.payloadUnavailable }
		}
		let failure = await selfCheck()
		try requireActiveServer()
		if let failure {
			guard installScheme == "https" else { throw failure }
			try startCompatibilityServer()
			let compatibilityFailure = await selfCheck()
			try requireActiveServer()
			if let compatibilityFailure { throw compatibilityFailure }
		}
		guard let stagedBundle,
		      let data = try? Data(contentsOf: stagedBundle.appendingPathComponent("Info.plist")),
		      let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
		      let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty,
		      let version = (info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]) as? String, !version.isEmpty else {
			throw OTAError.invalidMetadata
		}
		let name = [info["CFBundleDisplayName"], info["CFBundleName"]]
			.compactMap { $0 as? String }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? bundleID
		try Task.checkCancellation()
		guard isAvailable, packageUrl != nil else { throw OTAError.payloadUnavailable }
		if installScheme == "http" {
			let url = try await WorkerManifest.installURL(
				endpoint: InstallTLSConfiguration.manifestEndpoint,
				bundleID: bundleID, name: name, version: version, payload: payloadEndpoint
			)
			try requireActiveServer()
			return url
		}
		let manifest: [String: Any] = ["items": [[
			"assets": [["kind": "software-package", "url": payloadEndpoint.absoluteString]],
			"metadata": ["bundle-identifier": bundleID, "bundle-version": version, "kind": "software", "title": name],
		]]]
		localManifest = try PropertyListSerialization.data(fromPropertyList: manifest, format: .xml, options: 0)
		var handoff = URLComponents()
		handoff.scheme = "itms-services"
		handoff.host = ""
		handoff.queryItems = [URLQueryItem(name: "action", value: "download-manifest"), URLQueryItem(name: "url", value: manifestEndpoint.absoluteString)]
		guard let url = handoff.url else { throw OTAError.handoffRejected }
		return url
	}

	enum OTAError: LocalizedError {
		case payloadUnavailable, identityUnavailable, invalidMetadata, handoffRejected

		var errorDescription: String? {
			switch self {
			case .payloadUnavailable: "The local IPA server could not start. Close the install sheet and try again."
			case .identityUnavailable: "Fully Local requires install.0xx.si to resolve to loopback and a matching, publicly trusted TLS identity in Documents/InstallTLS. DNS activation alone is not enough; provision the certificate and private key before installing."
			case .invalidMetadata: "The signed app is missing its bundle identifier or version. Sign it again and retry."
			case .handoffRejected: "iOS did not accept the install request. Try again."
			}
		}
	}
}
