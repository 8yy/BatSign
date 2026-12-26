//
//  Storage+Shared.swift
//  BatSign
//
//  Created by samara on 17.04.2025.
//

import CoreData
import OSLog

// MARK: - Class extension: Apps (Shared)
extension Storage {
	func getUuidDirectory(for app: AppInfoPresentable) -> URL? {
		guard let uuid = app.uuid else { return nil }
		return app.isSigned
			? FileManager.default.signed(uuid)
			: FileManager.default.unsigned(uuid)
	}
	
	func getAppDirectory(for app: AppInfoPresentable) -> URL? {
		guard let url = getUuidDirectory(for: app) else { return nil }
		return FileManager.default.getPath(in: url, for: "app")
	}
	
	func deleteApp(for app: AppInfoPresentable) {
		guard Thread.isMainThread, let uuid = app.uuid else { return }
		let signed = app.isSigned
		perform {
			if let object = app as? NSManagedObject, object.managedObjectContext === self.context {
				self.context.delete(object)
			} else {
				if signed {
					let request: NSFetchRequest<Signed> = Signed.fetchRequest()
					request.predicate = NSPredicate(format: "uuid == %@", uuid)
					if let object = try? self.context.fetch(request).first { self.context.delete(object) }
				} else {
					let request: NSFetchRequest<Imported> = Imported.fetchRequest()
					request.predicate = NSPredicate(format: "uuid == %@", uuid)
					if let object = try? self.context.fetch(request).first { self.context.delete(object) }
				}
			}
					self.saveContextOnContextQueue { error in
						if let error {
						Logger.storage.error("store: failed to delete app record — \(error.localizedDescription, privacy: .public)")
						return
						}
						self.perform {
							self._deleteSourceMetadataOnContextQueue(for: uuid)
							let directory = signed ? FileManager.default.signed(uuid) : FileManager.default.unsigned(uuid)
							try? FileManager.default.removeItem(at: directory)
						}
					}
			}
	}

	private func _deleteSourceMetadataOnContextQueue(for appUUID: String) {
		let request: NSFetchRequest<AppSourceMetadata> = AppSourceMetadata.fetchRequest()
		request.predicate = NSPredicate(format: "appUUID == %@", appUUID)
		guard let metadata = try? context.fetch(request) else { return }
		metadata.forEach(context.delete)
		saveContextOnContextQueue { error in
			if let error { Logger.storage.error("store: failed to delete source metadata — \(error.localizedDescription, privacy: .public)") }
		}
	}
	
	func getCertificate(from app: AppInfoPresentable) -> CertificatePair? {
		if let signed = app as? Signed {
			return signed.certificate
		}
		return nil
	}
}

// MARK: - Helpers
struct AnyApp: Identifiable {
	let base: AppInfoPresentable
	var archive: Bool = false
	
	var id: String {
		base.uuid ?? UUID().uuidString
	}
}

protocol AppInfoPresentable {
	var name: String? { get }
	var version: String? { get }
	var identifier: String? { get }
	var date: Date? { get }
	var icon: String? { get }
	var uuid: String? { get }
	var source: URL? { get }
	var isSigned: Bool { get }
	
}

extension Signed: AppInfoPresentable {
	var isSigned: Bool { true }
}

extension Imported: AppInfoPresentable {
	var isSigned: Bool { false }
}
