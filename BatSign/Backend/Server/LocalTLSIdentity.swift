//
//  LocalTLSIdentity.swift
//  BatSign
//
//  App-facing view of the on-device authority. The issuance lives in
//  `LocalCertificate`; this keeps the call sites that only care about "is
//  there an identity, and does iOS trust it" from knowing about X.509.
//

import Foundation
import OSLog

enum LocalTLSIdentity {
	private static let log = Logger(subsystem: "app.batsign.ios", category: "local-tls")

	/// The host `installd` dials, and the only name the leaf is issued for.
	static var host: String { LocalCertificate.host }

	static var hasIdentity: Bool { LocalCertificate.hasIdentity }

	/// The install screen checks this before it hands iOS a manifest it cannot
	/// fetch. Both halves matter: no material means the server never came up
	/// with TLS, untrusted material means `installd` will refuse the manifest.
	static var requiresTrustStep: Bool {
		LocalCertificate.hasIdentity && !LocalCertificate.isTrusted
	}

	@discardableResult
	static func ensure(forceRenewal: Bool = false) -> Bool {
		do {
			let issued = try LocalCertificate.prepare(forceRenewal: forceRenewal)
			if issued {
				log.info("Local TLS identity issued for \(LocalCertificate.host, privacy: .public)")
			}
			return LocalCertificate.hasIdentity
		} catch {
			log.error("Local TLS identity failed: \(error.localizedDescription, privacy: .public)")
			return false
		}
	}

	static func isRootSystemTrusted() -> Bool { LocalCertificate.isTrusted }

	static func rootDER() -> Data? { LocalCertificate.rootDER() }

	static func mobileConfigData() -> Data {
		(try? LocalCertificate.profile()) ?? Data()
	}
}

enum LocalTLSIdentityError: LocalizedError {
	case issuanceFailed

	var errorDescription: String? {
		"BatSign could not issue a local TLS certificate for this device."
	}
}
