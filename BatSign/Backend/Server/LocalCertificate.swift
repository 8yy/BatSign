//
//  LocalCertificate.swift
//  BatSign
//
//  On-device X.509 authority, ported from RyukSign. The root is minted here,
//  name-constrained to loopback, and never leaves the device.
//

import Foundation
import Crypto
import SwiftASN1
import X509
import Security
import OSLog

enum LocalCertificate {
	/// The name iOS shows in the install prompt. `.localhost` is resolved to
	/// loopback by mDNSResponder, so the branded name never leaves the phone.
	static let host = "batsign.localhost"

	static let enabledKey = "BatSign.useLocalCertificate"

	static var isEnabled: Bool {
		UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
	}

	private static let log = Logger(subsystem: "app.batsign.ios", category: "local-certificate")

	static var chainURL: URL { _directory.appendingPathComponent("server.crt") }
	static var keyURL: URL { _directory.appendingPathComponent("server.pem") }

	private static var _directory: URL {
		URL.applicationSupportDirectory.appendingPathComponent("LocalCertificate", isDirectory: true)
	}
	private static var _authorityURL: URL { _directory.appendingPathComponent("ca.crt") }
	private static var _authorityKeyURL: URL { _directory.appendingPathComponent("ca.pem") }

	static var hasIdentity: Bool {
		FileManager.default.fileExists(atPath: chainURL.path)
			&& FileManager.default.fileExists(atPath: keyURL.path)
	}

	// MARK: Issuing

	private static let _leafLifetime: TimeInterval = 800 * 86_400
	private static let _leafRenewalWindow: TimeInterval = 30 * 86_400

	// The authority is kept for good so the trust the user granted survives server certificate renewals.
	@discardableResult
	static func prepare(forceRenewal: Bool = false) throws -> Bool {
		try _createDirectory()

		let (authority, authorityKey) = try _loadAuthority() ?? _createAuthority()

		if forceRenewal {
			try? FileManager.default.removeItem(at: chainURL)
			try? FileManager.default.removeItem(at: keyURL)
		}

		if
			let server = try? _load(chainURL),
			server.subject == (try _serverName()),
			FileManager.default.fileExists(atPath: keyURL.path),
			server.notValidAfter > Date().addingTimeInterval(_leafRenewalWindow),
			(try? server.extensions.authorityKeyIdentifier?.keyIdentifier)
				== (try? authority.extensions.subjectKeyIdentifier?.keyIdentifier)
		{
			return false
		}

		try _issueServerCertificate(authority: authority, authorityKey: authorityKey)
		return true
	}

	/// Removes the leaf only. The authority, and the trust placed in it, stay.
	static func resetLeaf() {
		try? FileManager.default.removeItem(at: chainURL)
		try? FileManager.default.removeItem(at: keyURL)
	}

	// The authority key must not travel to another device through a backup.
	private static func _createDirectory() throws {
		var values = URLResourceValues()
		values.isExcludedFromBackup = true

		try FileManager.default.createDirectory(at: _directory, withIntermediateDirectories: true)
		var target = _directory
		try target.setResourceValues(values)
	}

	// An unconstrained authority from an older build is replaced, so the user re-trusts a scoped one.
	private static func _loadAuthority() -> (X509.Certificate, P256.Signing.PrivateKey)? {
		guard
			let certificate = try? _load(_authorityURL),
			(try? certificate.extensions.nameConstraints) != nil,
			let pem = try? String(contentsOf: _authorityKeyURL, encoding: .utf8),
			let key = try? P256.Signing.PrivateKey(pemRepresentation: pem)
		else {
			return nil
		}
		return (certificate, key)
	}

	private static func _createAuthority() throws -> (X509.Certificate, P256.Signing.PrivateKey) {
		let key = P256.Signing.PrivateKey()
		let name = try DistinguishedName {
			CommonName("BatSign Local Authority")
			OrganizationName("BatSign")
		}

		let certificate = try X509.Certificate(
			version: .v3,
			serialNumber: .init(),
			publicKey: .init(key.publicKey),
			notValidBefore: Date().addingTimeInterval(-86_400),
			notValidAfter: Date().addingTimeInterval(10 * 365 * 86_400),
			issuer: name,
			subject: name,
			signatureAlgorithm: .ecdsaWithSHA256,
			extensions: try X509.Certificate.Extensions {
				Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
				Critical(KeyUsage(keyCertSign: true, cRLSign: true))
				// Trusting this must never let it vouch for real websites.
				Critical(NameConstraints(
					permittedDNSDomains: ["localhost"],
					permittedIPRanges: [ASN1OctetString(contentBytes: [127, 0, 0, 1, 255, 255, 255, 255])]
				))
				SubjectKeyIdentifier(hash: .init(key.publicKey))
			},
			issuerPrivateKey: .init(key)
		)

		try _write(certificate.serializeAsPEM().pemString, to: _authorityURL)
		try _write(key.pemRepresentation, to: _authorityKeyURL)
		return (certificate, key)
	}

	// iOS rejects TLS server certificates valid for more than 825 days.
	private static func _issueServerCertificate(
		authority: X509.Certificate,
		authorityKey: P256.Signing.PrivateKey
	) throws {
		let key = P256.Signing.PrivateKey()

		guard let authorityIdentifier = try? authority.extensions.subjectKeyIdentifier?.keyIdentifier else {
			throw LocalCertificateError.profileFailed
		}

		let certificate = try X509.Certificate(
			version: .v3,
			serialNumber: .init(),
			publicKey: .init(key.publicKey),
			notValidBefore: Date().addingTimeInterval(-86_400),
			notValidAfter: Date().addingTimeInterval(_leafLifetime),
			issuer: authority.subject,
			subject: try _serverName(),
			signatureAlgorithm: .ecdsaWithSHA256,
			extensions: try X509.Certificate.Extensions {
				Critical(BasicConstraints.notCertificateAuthority)
				Critical(KeyUsage(digitalSignature: true))
				try ExtendedKeyUsage([.serverAuth])
				SubjectAlternativeNames([
					.dnsName(host),
					.dnsName("localhost"),
					.ipAddress(ASN1OctetString(contentBytes: [127, 0, 0, 1])),
				])
				SubjectKeyIdentifier(hash: .init(key.publicKey))
				AuthorityKeyIdentifier(keyIdentifier: authorityIdentifier)
			},
			issuerPrivateKey: .init(authorityKey)
		)

		let chain = try [certificate, authority]
			.map { try $0.serializeAsPEM().pemString }
			.joined(separator: "\n")

		try _write(chain, to: chainURL)
		try _write(key.pemRepresentation, to: keyURL)
		log.info("Issued local TLS leaf for \(host, privacy: .public)")
	}

	private static func _serverName() throws -> DistinguishedName {
		try DistinguishedName { CommonName(host) }
	}

	private static func _write(_ contents: String, to url: URL) throws {
		try contents.write(to: url, atomically: true, encoding: .utf8)
		let permissions = url == keyURL || url == _authorityKeyURL ? 0o600 : 0o644
		try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
	}

	private static func _load(_ url: URL) throws -> X509.Certificate {
		let documents = try PEMDocument.parseMultiple(pemString: String(contentsOf: url, encoding: .utf8))
		guard let first = documents.first else { throw CocoaError(.fileReadCorruptFile) }
		return try X509.Certificate(pemDocument: first)
	}

	// MARK: Trust

	/// True once the profile is installed and its certificate enabled in
	/// Certificate Trust Settings. Evaluated against the system anchors, so
	/// this is the only check that predicts what `installd` will do.
	static var isTrusted: Bool {
		guard
			let server = try? _load(chainURL),
			let authority = try? _load(_authorityURL),
			let serverReference = _secCertificate(server),
			let authorityReference = _secCertificate(authority)
		else {
			return false
		}

		var trust: SecTrust?
		let policy = SecPolicyCreateSSL(true, host as CFString)
		guard
			SecTrustCreateWithCertificates([serverReference, authorityReference] as CFArray, policy, &trust) == errSecSuccess,
			let trust
		else {
			return false
		}

		return SecTrustEvaluateWithError(trust, nil)
	}

	static func rootDER() -> Data? {
		guard let authority = try? _load(_authorityURL) else { return nil }
		guard let der = try? authority.serializeAsPEM().derBytes else { return nil }
		return Data(der)
	}

	static func rootPEM() -> String? {
		guard let authority = try? _load(_authorityURL) else { return nil }
		return try? authority.serializeAsPEM().pemString
	}

	private static func _secCertificate(_ certificate: X509.Certificate) -> SecCertificate? {
		guard let der = try? certificate.serializeAsPEM().derBytes else { return nil }
		return SecCertificateCreateWithData(nil, Data(der) as CFData)
	}

	// MARK: Profile

	/// The one manual step iOS owns: a root installed from a `.mobileconfig`
	/// and then enabled in Certificate Trust Settings.
	static func profile() throws -> Data {
		try prepare()

		guard let authority = try? _load(_authorityURL) else {
			throw LocalCertificateError.profileFailed
		}

		let der = try authority.serializeAsPEM().derBytes

		let payload: [String: Any] = [
			"PayloadType": "com.apple.security.root",
			"PayloadVersion": 1,
			"PayloadIdentifier": "app.batsign.local-authority.root",
			"PayloadUUID": "6E1B0F30-6E0B-4C8B-9A5F-0B47A1C2D3E4",
			"PayloadDisplayName": "BatSign Local Authority",
			"PayloadDescription": "Trusts the certificate BatSign issues for its own install server. It can only vouch for localhost.",
			"PayloadCertificateFileName": "BatSign.cer",
			"PayloadContent": Data(der),
		]

		let profile: [String: Any] = [
			"PayloadType": "Configuration",
			"PayloadVersion": 1,
			"PayloadIdentifier": "app.batsign.local-authority",
			"PayloadUUID": "A1C2D3E4-5F60-4718-9A0B-1C2D3E4F5A6B",
			"PayloadDisplayName": "BatSign Local Install",
			"PayloadDescription": "Lets BatSign install apps through its own server on this device.",
			"PayloadOrganization": "BatSign",
			"PayloadContent": [payload],
		]

		return try PropertyListSerialization.data(
			fromPropertyList: profile,
			format: .xml,
			options: 0
		)
	}
}

enum LocalCertificateError: LocalizedError {
	case profileFailed

	var errorDescription: String? {
		"BatSign could not build the certificate profile iOS needs."
	}
}
