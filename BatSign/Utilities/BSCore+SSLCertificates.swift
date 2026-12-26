//
//  BSCore+SSLCertificates.swift
//  BatSign
//
//  The install server's TLS identity is issued on device.
//
//  This file used to pull certificate packs from backloop.dev and
//  127-0-0-1.dev. Both are gone, and the model they belonged to cannot come
//  back: a certificate whose private key is published is a compromised
//  certificate, and CA/B §4.9.1.1 forces its revocation within 24 hours. The
//  durable answer is a key that never leaves the device, which is what
//  LocalTLSIdentity issues.
//

import Foundation
import UIKit
import OSLog

extension BSCore {
	private static let _sslCertificateInstallQueue = DispatchQueue(
		label: "app.batsign.ssl-certificate-install"
	)

	/// Makes sure `Documents/App/Server` holds a certificate for the current
	/// network shape and that the server can start behind it.
	///
	/// Cheap when nothing changed: the issuer compares the leaf against the
	/// requested addresses and returns the existing files untouched, so no write
	/// happens on a normal launch. A new address, a missing file, or a leaf
	/// inside its renewal window produces a fresh leaf signed by the same root.
	static func ensureLocalSSLCertificate(
		forceRenewal: Bool = false,
		completion: ((Result<Void, Error>) -> Void)? = nil
	) {
		_sslCertificateInstallQueue.async {
			let issued = LocalTLSIdentity.ensure(forceRenewal: forceRenewal)
			let result: Result<Void, Error> = issued
				? .success(())
				: .failure(LocalTLSIdentityError.issuanceFailed)

			DispatchQueue.main.async {
				switch result {
				case .success:
					UINotificationFeedbackGenerator().notificationOccurred(.success)
				case .failure(let error):
					Logger.misc.error(
						"Local SSL certificate update failed: \(error.localizedDescription, privacy: .public)"
					)
				}
				completion?(result)
			}
		}
	}

	/// Password validation straight from memory — the same check as the
	/// file-based one, for callers that already hold the bytes and have no
	/// file to read.
	static func checkPasswordForCertificateData(
		p12Data: Data,
		provisionData: Data,
		password: String
	) -> Bool {
		let tempDir = FileManager.default.temporaryDirectory
		let tempP12 = tempDir.appendingPathComponent("temp_cert.p12")
		let tempProvision = tempDir.appendingPathComponent("temp_provision.mobileprovision")

		defer {
			try? FileManager.default.removeItem(at: tempP12)
			try? FileManager.default.removeItem(at: tempProvision)
		}

		do {
			try p12Data.write(to: tempP12)
			try provisionData.write(to: tempProvision)

			return checkPasswordForCertificate(for: tempP12, with: password, using: tempProvision)
		} catch {
			return false
		}
	}
}
