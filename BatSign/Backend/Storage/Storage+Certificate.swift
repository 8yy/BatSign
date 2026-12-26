//
//  Storage+Certificate.swift
//  BatSign
//
//  Created by samara on 16.04.2025.
//

import CoreData
import UIKit.UIImpactFeedbackGenerator
import BatSignEngineKit

// MARK: - Class extension: certificate
extension Storage {
	func addCertificate(
		uuid: String,
		password: String? = nil,
		nickname: String? = nil,
		ppq: Bool = false,
		expiration: Date,
		isDefault: Bool = false,
		completion: @escaping (Error?) -> Void
		) {
		var saveError: Error?
		perform {
			let previous: [CertificatePair]
			do { previous = try self._fetchCertificates() }
			catch {
				saveError = error
				return
			}
			let selection = CertificateSelectionSnapshot(
				identities: previous.map(\.uuid),
				selectedIndex: UserDefaults.standard.integer(forKey: "BatSign.selectedCert")
			)
			let new = CertificatePair(context: self.context)
			new.uuid = uuid
			new.date = Date()
			new.password = password
			new.ppQCheck = ppq
			new.expiration = expiration
			new.nickname = nickname
			new.isDefault = isDefault
			saveError = self.saveContext()
			if saveError != nil {
				self.context.delete(new)
			} else {
				let updated = (try? self._fetchCertificates())?.map(\.uuid)
				UserDefaults.standard.set(
					updated.map { selection.index(in: $0, initialIdentity: uuid) } ?? -1,
					forKey: "BatSign.selectedCert"
				)
				// Only start async work for a certificate that actually exists in
				// the store. Otherwise the callback can retain a deleted object and
				// later try to save it after the insert failed.
				self.revokagedCertificate(for: new)
			}
		} then: {
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
			completion(saveError)
		}
	}

	/// Commit the row before removing its private material. A failed save leaves
	/// both selections and files untouched; a removed selection becomes -1.
	@discardableResult
	func deleteCertificate(for cert: CertificatePair) -> Error? {
		let previous: [CertificatePair]
		do { previous = try _fetchCertificates() }
		catch { return error }
		let selection = CertificateSelectionSnapshot(
			identities: previous.map(\.uuid),
			selectedIndex: UserDefaults.standard.integer(forKey: "BatSign.selectedCert")
		)
		let directory = getUuidDirectory(for: cert)
		let pendingChanges = cert.changedValues()
		context.delete(cert)
		if let error = saveContext() {
			// Undo only this deletion, then restore this object's unsaved edits.
			// A context-wide rollback would discard unrelated user changes.
			context.refresh(cert, mergeChanges: false)
			for (key, value) in pendingChanges {
				cert.setValue(value is NSNull ? nil : value, forKey: key)
			}
			return error
		}
		let updated = (try? _fetchCertificates())?.map(\.uuid)
		UserDefaults.standard.set(
			updated.map { selection.index(in: $0) } ?? -1,
			forKey: "BatSign.selectedCert"
		)
		if let directory {
			try? FileManager.default.removeItem(at: directory)
		}
		return nil
	}
	
	func getCertificate(for index: Int) -> CertificatePair? {
		guard let results = try? _fetchCertificates(), results.indices.contains(index) else { return nil }
		return results[index]
	}
	
	func revokagedCertificate(for cert: CertificatePair) {
		guard !cert.revoked else { return }
		
		BatSignEngine.checkRevokage(
			provisionPath: Storage.shared.getFile(.provision, from: cert)?.path ?? "",
			p12Path: Storage.shared.getFile(.certificate, from: cert)?.path ?? "",
			p12Password: cert.password ?? ""
		) { (status, _, _) in
			if status == 1 {
				DispatchQueue.main.async {
					cert.revoked = true
					self.saveContext()
				}
			}
		}
	}
	
	enum FileRequest: String {
		case certificate = "p12"
		case provision = "mobileprovision"
	}
	
	func getFile(_ type: FileRequest, from cert: CertificatePair) -> URL? {
		guard let url = getUuidDirectory(for: cert) else {
			return nil
		}
		
		return FileManager.default.getPath(in: url, for: type.rawValue)
	}
	
	func getProvisionFileDecoded(for cert: CertificatePair) -> Certificate? {
		guard let url = getFile(.provision, from: cert) else {
			return nil
		}
		
		let read = CertificateReader(url)
		return read.decoded
	}
	
	func getUuidDirectory(for cert: CertificatePair) -> URL? {
		guard let uuid = cert.uuid else {
			return nil
		}
		
		return FileManager.default.certificates(uuid)
	}
	
	func getAllCertificates() -> [CertificatePair] {
		(try? _fetchCertificates()) ?? []
	}

	private func _fetchCertificates() throws -> [CertificatePair] {
		let fetchRequest: NSFetchRequest<CertificatePair> = CertificatePair.fetchRequest()
		fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)]
		return try context.fetch(fetchRequest)
	}
}
