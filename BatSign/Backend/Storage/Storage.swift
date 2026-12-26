//
//  Persistence.swift
//  BatSign
//
//  Created by samara on 10.04.2025.
//

import CoreData
import Foundation
import OSLog

// MARK: - Storage
final class Storage: ObservableObject {
	static let shared = Storage()
	let container: NSPersistentContainer
	
	private let _name: String = "BatSign"

	init(inMemory: Bool = false, storeDirectory: URL = NSPersistentContainer.defaultDirectoryURL()) {
		container = NSPersistentContainer(name: _name)

		if inMemory {
			container.persistentStoreDescriptions.first?.type = NSInMemoryStoreType
			container.persistentStoreDescriptions.first?.url =
				URL(fileURLWithPath: "/dev/null")
		} else {
			// One store name for the app. The SQLite file and its sidecars live
			// together in the store directory.
			container.persistentStoreDescriptions.first?.url =
				storeDirectory.appendingPathComponent("BatSign.sqlite")
		}
		
		container.persistentStoreDescriptions.first?.shouldMigrateStoreAutomatically = true
		container.persistentStoreDescriptions.first?.shouldInferMappingModelAutomatically = true

		_loadPersistentStoreAggressively()
		container.viewContext.automaticallyMergesChangesFromParent = true
		container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
	}

	var context: NSManagedObjectContext {
		container.viewContext
	}

	/// Inspect attached stores, not descriptions (which may still describe a failed load).
	var isPersistentStoreAvailable: Bool {
		!container.persistentStoreCoordinator.persistentStores.isEmpty
	}

	var isPersistentStoreDurable: Bool {
		let stores = container.persistentStoreCoordinator.persistentStores
		return !stores.isEmpty && stores.allSatisfy {
			$0.type == NSSQLiteStoreType && $0.url?.isFileURL == true
				&& $0.url?.path != "/dev/null" && !$0.isReadOnly
		}
	}

	func requireDurableStore() throws {
		guard isPersistentStoreDurable else {
			throw NSError(domain: "BatSign.ImportStorage", code: 1, userInfo: [
				NSLocalizedDescriptionKey: "The persistent Library is unavailable. The shared archive is preserved; reopen BatSign to retry."
			])
		}
	}

	/// A fresh reader excludes unsaved/failed inserts in viewContext. Never fetch
	/// against an unloaded coordinator: that can otherwise look like an empty Library.
	func committedImportedAppExists(uuid: String) throws -> Bool {
		try requireDurableStore()
		let reader = container.newBackgroundContext()
		var result: Result<Bool, Error> = .success(false)
		reader.performAndWait {
			do {
				try self.requireDurableStore()
				let request = NSFetchRequest<NSFetchRequestResult>(entityName: "Imported")
				request.predicate = NSPredicate(format: "uuid == %@", uuid)
				request.includesPendingChanges = false
				request.fetchLimit = 1
				result = .success(try reader.count(for: request) > 0)
			} catch { result = .failure(error) }
		}
		return try result.get()
	}

	/// Execute work on the context's serial queue. Completion runs after work.
	/// This is asynchronous so callers must not block the main queue awaiting it.
	func perform(_ work: @escaping () -> Void, then completion: (() -> Void)? = nil) {
		context.perform {
			work()
			if let completion { DispatchQueue.main.async(execute: completion) }
		}
	}

	/// Save synchronously for main-queue callers. Background callers should use
	/// the completion overload so they do not block while the view context runs.
	@discardableResult
	func saveContext() -> Error? {
		precondition(Thread.isMainThread, "saveContext() is main-queue-only; use saveContext(completion:) from background work")
		return _saveContextOnCurrentQueue()
	}

	/// Asynchronous save for callers that cannot guarantee main-queue execution.
	func saveContext(completion: @escaping (Error?) -> Void) {
		context.perform {
			let error = self._saveContextOnCurrentQueue()
			DispatchQueue.main.async { completion(error) }
		}
	}

	private func _saveContextOnCurrentQueue() -> Error? {
		guard context.hasChanges else { return nil }
		do {
			try context.save()
			return nil
		} catch {
			Logger.storage.error(
				"store: save failed — \(error.localizedDescription, privacy: .public)"
			)
			return error
		}
	}

	/// Save after a mutation already running inside `context.perform`, then
	/// report the actual result on main without waiting or re-entering the queue.
	func saveContextOnContextQueue(completion: @escaping (Error?) -> Void) {
		let error = _saveContextOnCurrentQueue()
		DispatchQueue.main.async { completion(error) }
	}
	
	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>) {
		clearContext(request: request, completion: nil)
	}

	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>, completion: (() -> Void)?) {
		clearContext(request: request) { _ in
			completion?()
		}
	}

	/// Batch-delete matching rows and report whether Core Data committed the delete.
	/// The completion is delivered on main; callers should gate destructive file cleanup
	/// on a nil error rather than assuming that queued work necessarily succeeded.
	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>, completion: @escaping (Error?) -> Void) {
		context.perform {
			guard let entityName = request.entity?.name else {
				let error = NSError(
					domain: "Storage.ClearContext",
					code: 1,
					userInfo: [NSLocalizedDescriptionKey: "Cannot clear context: fetch request has no entity name"]
				)
				DispatchQueue.main.async { completion(error) }
				return
			}
			let deleteFetchRequest = NSFetchRequest<NSFetchRequestResult>(entityName: entityName)
			deleteFetchRequest.predicate = request.predicate
			let deleteRequest = NSBatchDeleteRequest(fetchRequest: deleteFetchRequest)
				var deleteError: Error?
				do {
					try self.context.execute(deleteRequest)
					self.context.refreshAllObjects()
					deleteError = nil
				} catch let caughtError {
					Logger.storage.error("store: batch delete failed — \(caughtError.localizedDescription, privacy: .public)")
					deleteError = caughtError
				}
				DispatchQueue.main.async { completion(deleteError) }
		}
	}
	
	func countContent<T: NSManagedObject>(for type: T.Type) -> String {
		precondition(Thread.isMainThread, "countContent() must run on main")
		let request = T.fetchRequest()
		return "\((try? context.count(for: request)) ?? 0)"
	}

	/// Retry once without replacing or moving any SQLite files. If the store is
	/// still unavailable, use memory for this session and preserve it for recovery.
	private func _loadPersistentStoreAggressively() {
		container.loadPersistentStores { _, error in
			guard let error else { return }

			Logger.storage.error(
				"store: load failed — \(error.localizedDescription, privacy: .public)"
			)

			self.container.loadPersistentStores { _, secondError in
				guard let secondError else { return }

				Logger.storage.error(
					"store: still unavailable — \(secondError.localizedDescription, privacy: .public)"
				)

				// Everything the app reads goes through this container, so it has
				// to have somewhere to read from. In memory means the session
				// works and nothing persists, which is visible and harmless; the
				// alternative was not launching.
				let fallback = NSPersistentStoreDescription(
					url: URL(fileURLWithPath: "/dev/null")
				)
				fallback.type = NSInMemoryStoreType
				self.container.persistentStoreDescriptions = [fallback]

				self.container.loadPersistentStores { _, thirdError in
					if let thirdError {
						Logger.storage.fault(
							"store: in-memory fallback failed — \(thirdError.localizedDescription, privacy: .public)"
						)
					}
				}
			}
		}
	}
}
