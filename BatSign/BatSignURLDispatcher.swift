//
//  BatSignURLDispatcher.swift
//  BatSign
//
//  Created by samara on 10.04.2025.
//

import Foundation
import UIKit

/// The one place a URL aimed at BatSign is interpreted. Both the SwiftUI path
/// (`.onOpenURL` in `RootView`) and the UIKit path (`SceneDelegate`'s
/// `scene(_:willConnectTo:options:)` and `scene(_:openURLContexts:)`) call in
/// here, so scheme links and document handoffs behave identically no matter
/// which entry point iOS used — including a cold launch, where the scene
/// delegate is the only path that ever sees the URL.
enum BatSignURLDispatcher {
	@MainActor
	static func handle(_ url: URL) {
		if url.scheme == "batsign" || url.scheme == "signos" {
			/// batsign://import-certificate?p12=<base64>&mobileprovision=<base64>&password=<base64>
			if url.host == "activity" {
				BSTabSelection.shared.selection = .activity
				return
			}
			if url.host == "server-selftest" {
				let compatibility = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "transport" && $0.value == "compatibility" } == true
				ServerSelfTest.run(compatibility: compatibility)
				return
			}

			if url.host == "import-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
					let queryItems = components.queryItems
				else {
					return
				}

				func queryValue(_ name: String) -> String? {
					// `URLComponents` already percent-decodes `value`; decoding
					// a second time corrupts any payload whose decoded form
					// legitimately contains a "%" sequence.
					queryItems.first(where: { $0.name == name })?.value
				}

				guard
					let p12Base64 = queryValue("p12"),
					let provisionBase64 = queryValue("mobileprovision"),
					let passwordBase64 = queryValue("password"),
					let passwordData = Data(base64Encoded: passwordBase64),
					let password = String(data: passwordData, encoding: .utf8)
				else {
					UIAlertController.showAlertWithOk(
						title: .localized("Error"),
						message: .localized("The import link is incomplete or malformed — it must carry the certificate, the provisioning profile, and the password.")
					)
					return
				}

				let generator = UINotificationFeedbackGenerator()
				generator.prepare()

				guard
					let p12URL = FileManager.default.decodeAndWrite(base64: p12Base64, pathComponent: ".p12"),
					let provisionURL = FileManager.default.decodeAndWrite(base64: provisionBase64, pathComponent: ".mobileprovision"),
					BSCore.checkPasswordForCertificate(for: p12URL, with: password, using: provisionURL)
				else {
					generator.notificationOccurred(.error)
					UIAlertController.showAlertWithOk(
						title: .localized("Error"),
						message: .localized("The certificate could not be imported. Check the password and that the link is intact.")
					)
					return
				}

				BSCore.handleCertificateFiles(
					p12URL: p12URL,
					provisionURL: provisionURL,
					p12Password: password
				) { error in
					if let error = error {
						UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
					} else {
						generator.notificationOccurred(.success)
					}
				}

				return
			}
			/// batsign://export-certificate?callback_template=<template>
			/// ?callback_template=: This is how we callback to the application requesting the certificate, this will be a url scheme
			/// 	example: livecontainer%3A%2F%2Fcertificate%3Fcert%3D%24%28BASE64_CERT%29%26password%3D%24%28PASSWORD%29
			/// 	decoded: livecontainer://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)
			/// $(BASE64_CERT) and $(PASSWORD) must be presenting in the callback template so we can replace them with the proper content
			if url.host == "export-certificate" {
				guard
					let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
				else {
					return
				}

				let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
				guard let callbackTemplate = queryItems["callback_template"]?.removingPercentEncoding else { return }

				BSCore.exportCertificateAndOpenUrl(using: callbackTemplate)
			}
			/// batsign://source/<url>
			if let fullPath = url.validatedScheme(after: "/source/") {
				BSCore.handleSource(fullPath) { error in
					// A link the user tapped owes them an answer. The
					// scheme handler used to swallow every failure —
					// bad URL, unreachable host, undecodable repository —
					// and the tap did nothing, ever, with no word said.
					if let error {
						DispatchQueue.main.async {
							UIAlertController.showAlertWithOk(
								title: .localized("Error"),
								message: error.localizedDescription
							)
						}
					}
				}
			}
			/// batsign://install/<url.ipa>
			if
				let fullPath = url.validatedScheme(after: "/install/"),
				let downloadURL = URL(string: fullPath)
			{
				_ = DownloadManager.shared.startDownload(from: downloadURL)
			}
		} else {
			// Share / Open In may launch BatSign while the provider is still
			// materializing the URL. ExternalIPAImport holds access through a
			// coordinated copy, then hands the app-owned staged file to BSCore.
			_ = ExternalIPAImport.shared.receive(url)
		}
	}
}
