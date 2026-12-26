//
//  Storage+Sources.swift
//  BatSign
//
//  Created by samara on 12.04.2025.
//

import CoreData
import AltSourceKit
import OSLog
import UIKit.UIImpactFeedbackGenerator

// MARK: - Class extension: Sources
extension Storage {
	/// Subscription metadata only: apps and valid-feed status come from real cached/network decoding.
	func onboardBuiltInSources() {
		perform {
			let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
			let existing: [AltSource]
			do { existing = try self.context.fetch(request) }
			catch {
				Logger.misc.error("Source onboarding read failed: \(error.localizedDescription, privacy: .public)")
				return
			}
			for source in existing where source.sourceURL?.absoluteString == "https://raw.githubusercontent.com/927tx/IPA-Vault/refs/heads/main/ipavaultsource.json" {
				source.sourceURL = URL(string: "https://repo.ipavault.app")
			}
			let missing = BuiltInSourceCatalog.missingSources(
				existingURLs: Set(existing.compactMap { $0.sourceURL?.absoluteString }),
				existingIdentifiers: Set(existing.compactMap(\.identifier))
			)
			var inserted: [AltSource] = []
			for definition in missing {
				let source = AltSource(context: self.context)
				source.name = definition.name
				source.identifier = definition.id
				source.sourceURL = definition.url
				source.date = Date()
				inserted.append(source)
			}
			self.saveContextOnContextQueue { error in
				if let error {
					self.perform { inserted.forEach(self.context.delete) }
					Logger.misc.error("Source onboarding save failed: \(error.localizedDescription, privacy: .public)")
					return
				}
				// Re-read after saving: a user deletion queued during launch wins.
				Task { @MainActor in
					let subscriptions = self.getSources().filter {
						guard let url = $0.sourceURL?.absoluteString else { return false }
						return BuiltInSourceCatalog.definition(for: url) != nil && !BuiltInSourceCatalog.isOptedOut(url)
					}
					await SourcesViewModel.shared.fetchSources(subscriptions)
				}
			}
		}
	}

	/// Retrieve sources in an array, we don't normally need this in swiftUI but we have it for the copy sources action
	func getSources() -> [AltSource] {
		precondition(Thread.isMainThread, "getSources() returns viewContext objects and must run on main")
		let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
		return (try? context.fetch(request)) ?? []
	}

	func getSources(completion: @escaping ([AltSource]) -> Void) {
		perform {
			let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
			let sources = (try? self.context.fetch(request)) ?? []
			DispatchQueue.main.async { completion(sources) }
		}
	}
	
	func addSource(
		_ url: URL,
		name: String? = "Unknown",
		identifier: String,
		iconURL: URL? = nil,
		deferSave: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		perform {
			guard !self._sourceExistsOnContextQueue(identifier), !self._sourceURLExistsOnContextQueue(url) else {
				Logger.misc.debug("ignoring \(identifier)")
				DispatchQueue.main.async { completion(nil) }
				return
			}

			let new = AltSource(context: self.context)
			new.name = name
			new.date = Date()
			new.identifier = identifier
			new.sourceURL = url
			new.iconURL = iconURL

			let finish: (Error?) -> Void = { error in
				if let error {
				self.context.delete(new)
				DispatchQueue.main.async { completion(error) }
				} else {
					BuiltInSourceCatalog.setOptedOut(false, urlString: url.absoluteString)
					if !deferSave { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
					DispatchQueue.main.async { completion(nil) }
				}
			}
			if deferSave { finish(nil) } else { self.saveContextOnContextQueue(completion: finish) }
		}
	}
	
	func addSource(
		_ url: URL,
		repository: ASRepository,
		id: String = "",
		deferSave: Bool = false,
		completion: @escaping (Error?) -> Void
	) {
		addSource(
			url,
			name: repository.name,
			identifier: !id.isEmpty
				? id
				: (repository.id ?? url.absoluteString),
			iconURL: repository.currentIconURL,
			deferSave: deferSave,
			completion: completion
		)
	}

	func addSources(
		repos: [URL: ASRepository],
		completion: @escaping (Error?) -> Void
	) {
		perform {
			var addedSources: [AltSource] = []
			var seenIdentifiers = Set<String>()
			for (url, repo) in repos {
				let identifier = repo.id ?? url.absoluteString
				guard seenIdentifiers.insert(identifier).inserted,
					  !self._sourceExistsOnContextQueue(identifier),
					  !self._sourceURLExistsOnContextQueue(url) else { continue }
				let source = AltSource(context: self.context)
				source.name = repo.name
				source.date = Date()
				source.identifier = identifier
				source.sourceURL = url
				source.iconURL = repo.currentIconURL
				addedSources.append(source)
			}

			self.saveContextOnContextQueue { error in
				if let error {
					self.perform {
						addedSources.forEach(self.context.delete)
						self.saveContextOnContextQueue { _ in completion(error) }
					}
					return
				}
				for url in repos.keys { BuiltInSourceCatalog.setOptedOut(false, urlString: url.absoluteString) }
				if !addedSources.isEmpty { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
				completion(nil)
			}
		}
	}

	func deleteSource(for source: AltSource) {
		perform {
			if let urlString = source.sourceURL?.absoluteString {
				BuiltInSourceCatalog.setOptedOut(true, urlString: urlString)
			}
			if source.managedObjectContext === self.context {
				self.context.delete(source)
			} else if let identifier = source.identifier, self._sourceExistsOnContextQueue(identifier) {
				let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
				request.fetchLimit = 1
				request.predicate = NSPredicate(format: "identifier == %@", identifier)
				if let stored = try? self.context.fetch(request).first { self.context.delete(stored) }
			}
			self.saveContextOnContextQueue { error in
				if let error { Logger.misc.error("Could not delete source: \(error.localizedDescription, privacy: .public)") }
			}
		}
	}

	func sourceExists(_ identifier: String) -> Bool {
		precondition(Thread.isMainThread, "sourceExists() is a synchronous viewContext query and must run on main")
		return _sourceExistsOnContextQueue(identifier)
	}

	func sourceExists(_ identifier: String, completion: @escaping (Bool) -> Void) {
		perform {
			let exists = self._sourceExistsOnContextQueue(identifier)
			DispatchQueue.main.async { completion(exists) }
		}
	}

	private func _sourceURLExistsOnContextQueue(_ url: URL) -> Bool {
		let request: NSFetchRequest<AltSource> = AltSource.fetchRequest()
		let key = BuiltInSourceCatalog.urlKey(url.absoluteString)
		return ((try? context.fetch(request)) ?? []).contains {
			guard let storedURL = $0.sourceURL else { return false }
			return BuiltInSourceCatalog.urlKey(storedURL.absoluteString) == key
		}
	}

	private func _sourceExistsOnContextQueue(_ identifier: String) -> Bool {
		let fetchRequest: NSFetchRequest<AltSource> = AltSource.fetchRequest()
		fetchRequest.predicate = NSPredicate(format: "identifier == %@", identifier)

		do {
			let count = try context.count(for: fetchRequest)
			return count > 0
		} catch {
			Logger.misc.error("Error checking if repository exists: \(error)")
			return false
		}
	}
}
