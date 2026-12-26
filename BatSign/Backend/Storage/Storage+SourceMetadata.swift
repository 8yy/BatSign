//
//  Storage+SourceMetadata.swift
//  BatSign
//
//  Created by Dominic on 26.05.2026.
//

import AltSourceKit
import CoreData
import Foundation
import OSLog

struct SourceAppProvenance: Equatable {
	let sourceRepositoryURL: URL
	let sourceRepositoryIdentifier: String?
	let sourceRepositoryName: String?
	let sourceAppIdentifier: String
	let sourceAppName: String?
	let sourceAppVersion: String?
	let sourceAppVersionDate: Date?
	let sourceAppDownloadURL: URL?
	
	var sourceVersionID: String {
		[
			sourceRepositoryIdentifier ?? sourceRepositoryURL.absoluteString,
			sourceAppIdentifier,
			sourceAppVersion ?? "",
			sourceAppDownloadURL?.absoluteString ?? ""
		].joined(separator: "|")
	}
}

enum SourceLinkedAppKind: String {
	case imported
	case signed
}

extension SourceAppProvenance {
	init?(
		sourceURL: URL?,
		repository: ASRepository,
		app: ASRepository.App,
		version: ASRepository.App.Version? = nil
	) {
		guard
			let sourceURL,
			let appIdentifier = app.id
		else {
			return nil
		}
		
		self.sourceRepositoryURL = sourceURL
		self.sourceRepositoryIdentifier = repository.id
		self.sourceRepositoryName = repository.name
		self.sourceAppIdentifier = appIdentifier
		self.sourceAppName = app.currentName
		let appVersion = version?.version ?? app.currentVersion
		let appVersionDate = version?.date?.date ?? app.currentDate?.date
		let appDownloadURL = version?.downloadURL ?? app.currentDownloadUrl
		self.sourceAppVersion = appVersion
		self.sourceAppVersionDate = appVersionDate
		self.sourceAppDownloadURL = appDownloadURL
	}
}

	extension Storage {
	func sourceMetadata(for appUUID: String) -> AppSourceMetadata? {
		precondition(Thread.isMainThread, "sourceMetadata(for:) returns viewContext objects and must run on main")
		return _sourceMetadataOnContextQueue(for: appUUID)
	}
	
	func sourceMetadata(for app: AppInfoPresentable) -> AppSourceMetadata? {
		guard let uuid = app.uuid else { return nil }
		return sourceMetadata(for: uuid)
	}
	
	func getSourceMetadata() -> [AppSourceMetadata] {
		precondition(Thread.isMainThread, "getSourceMetadata() returns viewContext objects and must run on main")
		let request: NSFetchRequest<AppSourceMetadata> = AppSourceMetadata.fetchRequest()
		request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: true)]
		do {
			return try context.fetch(request)
		} catch {
			return []
		}
	}
	
	func addSourceMetadata(
		for appUUID: String,
		kind: SourceLinkedAppKind,
		provenance: SourceAppProvenance
	) {
		// Reached from the import and signing pipelines, which run detached. The
		// fetch and the insert both belong to the context's own queue — see
		// `Storage.perform`.
		perform({
			let metadata = self._sourceMetadataOnContextQueue(for: appUUID)
				?? AppSourceMetadata(context: self.context)
			let now = Date()

			if metadata.createdAt == nil {
				metadata.createdAt = now
			}

			metadata.appUUID = appUUID
			metadata.appKind = kind.rawValue
			metadata.sourceRepositoryURL = provenance.sourceRepositoryURL
			metadata.sourceRepositoryIdentifier = provenance.sourceRepositoryIdentifier
			metadata.sourceRepositoryName = provenance.sourceRepositoryName
			metadata.sourceAppIdentifier = provenance.sourceAppIdentifier
			metadata.sourceAppName = provenance.sourceAppName
			metadata.sourceAppVersion = provenance.sourceAppVersion
			metadata.sourceAppVersionDate = provenance.sourceAppVersionDate
			metadata.sourceAppDownloadURL = provenance.sourceAppDownloadURL
			metadata.sourceVersionID = provenance.sourceVersionID
			metadata.updatedAt = now

				self.saveContextOnContextQueue { error in
					if let error { Logger.storage.error("store: failed to save source metadata — \(error.localizedDescription, privacy: .public)") }
				}
		})
	}
	
	func copySourceMetadata(
		from sourceAppUUID: String?,
		to destinationAppUUID: String,
		kind: SourceLinkedAppKind
	) {
		guard let sourceAppUUID else {
			return
		}

		// Same as `addSourceMetadata`: this is called from the signing pipeline's
		// detached task, so the read and the write both move to the context's
		// queue together.
		perform({
			guard let source = self._sourceMetadataOnContextQueue(for: sourceAppUUID) else {
				return
			}

			guard
				let repositoryURL = source.sourceRepositoryURL,
				let appIdentifier = source.sourceAppIdentifier,
				let versionID = source.sourceVersionID
			else {
				return
			}

			let metadata = self._sourceMetadataOnContextQueue(for: destinationAppUUID)
				?? AppSourceMetadata(context: self.context)
			let now = Date()
			if metadata.createdAt == nil {
				metadata.createdAt = now
			}
			metadata.appUUID = destinationAppUUID
			metadata.appKind = kind.rawValue
			metadata.sourceRepositoryURL = repositoryURL
			metadata.sourceRepositoryIdentifier = source.sourceRepositoryIdentifier
			metadata.sourceRepositoryName = source.sourceRepositoryName
			metadata.sourceAppIdentifier = appIdentifier
			metadata.sourceAppName = source.sourceAppName
			metadata.sourceAppVersion = source.sourceAppVersion
			metadata.sourceAppVersionDate = source.sourceAppVersionDate
			metadata.sourceAppDownloadURL = source.sourceAppDownloadURL
			metadata.sourceVersionID = versionID
			metadata.updatedAt = now

				self.saveContextOnContextQueue { error in
					if let error { Logger.storage.error("store: failed to save copied source metadata — \(error.localizedDescription, privacy: .public)") }
				}
		})
	}

	private func _sourceMetadataOnContextQueue(for appUUID: String) -> AppSourceMetadata? {
		let request: NSFetchRequest<AppSourceMetadata> = AppSourceMetadata.fetchRequest()
		request.fetchLimit = 1
		request.predicate = NSPredicate(format: "appUUID == %@", appUUID)
		request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
		return try? context.fetch(request).first
	}
	
	func deleteSourceMetadata(for appUUID: String?) {
		guard let appUUID else {
			return
		}
		perform {
			self._deleteSourceMetadataOnContextQueue(for: appUUID)
		}
	}

	func deleteSourceMetadata(kind: SourceLinkedAppKind) {
		perform {
			let request: NSFetchRequest<AppSourceMetadata> = AppSourceMetadata.fetchRequest()
			request.predicate = NSPredicate(format: "appKind == %@", kind.rawValue)
			do {
				let metadata = try self.context.fetch(request)
				metadata.forEach(self.context.delete)
				self.saveContextOnContextQueue { error in
					if let error { Logger.storage.error("store: failed to delete source metadata — \(error.localizedDescription, privacy: .public)") }
				}
			} catch {
				Logger.storage.error("store: failed to fetch source metadata for deletion — \(error.localizedDescription, privacy: .public)")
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
}
