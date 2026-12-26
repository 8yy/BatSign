//
//  BSSigner.swift
//  BatSign
//
//  The sealer. `SigningHandler` rewrites the bundle; this is the step that
//  makes it real — the engine's CMS signature over every file in it, the
//  provisioning profile and the entitlements embedded, the bundle made
//  install-ready. One type owns that step so the rest of the app never
//  speaks to the engine directly.
//

import Foundation
import BatSignEngineKit
import UIKit

final class BSSigner {
	var hadError: Error?
	
	private var _appUrl: URL
	private var _options: Options
	// A value copy of the certificate, taken on the main actor: this handler runs
	// off it, and the `CertificatePair` it comes from is a viewContext object.
	private var _certificate: SigningCertificate?
	
	init(
		appUrl: URL,
		options: Options = OptionsManager.shared.options,
		certificate: SigningCertificate? = nil
	) {
		self._appUrl = appUrl
		self._options = options
		self._certificate = certificate
	}
	
	func disinject() async throws {
		guard !_options.disInjectionFiles.isEmpty else {
			return
		}
		
		let bundle = Bundle(url: _appUrl)
		let execPath = _appUrl.appendingPathComponent(bundle?.exec ?? "").relativePath
		
		if !BatSignEngine.removeDylibs(appExecutable: execPath, using: _options.disInjectionFiles) {
			throw SigningFileHandlerError.disinjectFailed
		}
	}
	
	func sign() async throws {
		guard let certificate = _certificate else {
			throw SigningFileHandlerError.missingCertifcate
		}
		try _validateEntitlementsFile()

		// The return value is read, not discarded.
		//
		// The engine reports in two places and one of them is silent: a failure while
		// sealing the bundle calls the completion block with an error, but a bail
		// out *before* that — an unusable app path, a certificate or provisioning
		// profile that will not load — returns non-zero and never calls the block
		// at all. Reading only `hadError` therefore reads nil for those, and the
		// caller went on to move the bundle into `Signed/` and write a Library row
		// for an app that had never been sealed. `BatSignEngine.seal` collapses both
		// into its return value, which is why it is the one that decides.
		let signed = BatSignEngine.seal(
			appPath: _appUrl.relativePath,
			provisionPath: certificate.provisionPath,
			p12Path: certificate.certificatePath,
			p12Password: certificate.password,
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			removeProvision: !_options.removeProvisioning,
			completion: { _, error in
				self.hadError = error
			}
		)

		try _confirm(signed)
	}

	func adhocSign() async throws {
		try _validateEntitlementsFile()
		let signed = BatSignEngine.seal(
			appPath: _appUrl.relativePath,
			entitlementsPath: _options.appEntitlementsFile?.path ?? "",
			adhoc: true,
			removeProvision: !_options.removeProvisioning,
			completion: { _, error in
				self.hadError = error
			}
		)

		try _confirm(signed)
	}

	private func _validateEntitlementsFile() throws {
		guard let url = _options.appEntitlementsFile else { return }
		guard
			url.isFileURL,
			FileManager.default.fileExists(atPath: url.path),
			let data = try? Data(contentsOf: url),
			let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
			let dictionary = value as? [String: Any] ?? (value as? NSDictionary as? [String: Any]),
			DEREntitlementTypeValidator.supports(dictionary)
		else {
			throw SigningFileHandlerError.invalidEntitlementsFile(url.lastPathComponent)
		}
	}

	/// One error out of the engine's two ways of failing.
	///
	/// The block's error is the more specific one and is preferred when it is
	/// there; the return value is the one that is always there.
	private func _confirm(_ signed: Bool) throws {
		if let hadError { throw hadError }
		guard signed else { throw SigningFileHandlerError.signFailed }
	}
}
