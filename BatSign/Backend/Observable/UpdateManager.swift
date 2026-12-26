//
//  UpdateManager.swift
//  BatSign
//
//  Created by Dominic on 24.05.2026.
//

import AltSourceKit
import CoreData
import Foundation
import NimbleJSON

// BEGIN PURE UPDATE CANDIDATE POLICY
struct AppUpdate: Identifiable, Equatable {
	let id: String
	let localUUID: String
	let localVersion: String?
	let remoteVersion: String
	let appName: String
	let bundleIdentifier: String
	let downloadURL: URL
	let sourceURL: URL
	let sourceProvenance: SourceAppProvenance
	let whatsNew: String?
	var usesInstalledVersion: Bool = false
	var isStale: Bool = false
	var isSignedLibraryApp: Bool = false
	var artworkURL: URL? = nil

	var allowsAutomaticUpdate: Bool { !isStale && usesInstalledVersion && isSignedLibraryApp }
}


enum UpdateCandidatePolicy {
	static func reconcile(previous: [String: AppUpdate], fresh: [String: AppUpdate],
		configured: [URL], successful: [URL], localUUIDs: Set<String>) -> [String: AppUpdate] {
		let configuredKeys = Set(configured.map(sourceKey))
		let successfulKeys = Set(successful.map(sourceKey))
		var result = fresh
		for (id, update) in previous where result[id] == nil && localUUIDs.contains(id) {
			let key = sourceKey(update.sourceURL)
			guard configuredKeys.contains(key), !successfulKeys.contains(key) else { continue }
			var stale = update
			stale.isStale = true
			result[id] = stale
		}
		return result
	}

	static func isRemoteNewer(_ remote: String, than local: String?) -> Bool {
		guard let local, !local.isEmpty else { return false }
		let remoteParts = remote.split(separator: ".", omittingEmptySubsequences: false)
			.map(_versionComponent)
		let localParts = local.split(separator: ".", omittingEmptySubsequences: false)
			.map(_versionComponent)
		guard !remoteParts.isEmpty, !localParts.isEmpty,
			remoteParts.allSatisfy({ $0 != nil }), localParts.allSatisfy({ $0 != nil }) else {
			// Unknown version formats have no reliable ordering. Lexical comparison
			// can label a downgrade as an update (or hide a genuine one).
			return false
		}

		let remotePartsUnwrapped = remoteParts.compactMap { $0 }
		let localPartsUnwrapped = localParts.compactMap { $0 }
		for index in 0..<max(remotePartsUnwrapped.count, localPartsUnwrapped.count) {
			let remotePart = index < remotePartsUnwrapped.count
				? remotePartsUnwrapped[index]
				: VersionComponent(number: 0, suffix: "")
			let localPart = index < localPartsUnwrapped.count
				? localPartsUnwrapped[index]
				: VersionComponent(number: 0, suffix: "")
			if remotePart.number != localPart.number {
				return remotePart.number > localPart.number
			}
			if remotePart.suffix != localPart.suffix {
				// A plain release outranks a suffixed prerelease on the same
				// numeric component; suffixes otherwise compare naturally (b10 > b9).
				if remotePart.suffix.isEmpty { return true }
				if localPart.suffix.isEmpty { return false }
				return _suffixIsNewer(remotePart.suffix, than: localPart.suffix)
			}
		}
		return false
	}

	private struct VersionComponent {
		let number: Int
		let suffix: String
	}

	private static func _versionComponent(_ component: Substring) -> VersionComponent? {
		let digits = component.prefix { $0 >= "0" && $0 <= "9" }
		guard !digits.isEmpty, let number = Int(digits) else { return nil }
		return VersionComponent(number: number, suffix: String(component.dropFirst(digits.count)).lowercased())
	}

	private static func _suffixIsNewer(_ remote: String, than local: String) -> Bool {
		func runs(_ value: String) -> [String] {
			var result: [String] = []
			var current = ""
			var previousWasNumber: Bool?
			for character in value {
				let isNumber = character >= "0" && character <= "9"
				if let previousWasNumber, previousWasNumber != isNumber {
					result.append(current)
					current = ""
				}
				current.append(character)
				previousWasNumber = isNumber
			}
			if !current.isEmpty { result.append(current) }
			return result
		}

		let remoteRuns = runs(remote)
		let localRuns = runs(local)
		for index in 0..<max(remoteRuns.count, localRuns.count) {
			guard index < remoteRuns.count else { return false }
			guard index < localRuns.count else { return true }
			let remoteRun = remoteRuns[index]
			let localRun = localRuns[index]
			if remoteRun == localRun { continue }
			if let remoteNumber = Int(remoteRun), let localNumber = Int(localRun) {
				return remoteNumber > localNumber
			}
			return remoteRun.localizedStandardCompare(localRun) == .orderedDescending
		}
		return false
	}

	static func sourceKey(_ url: URL) -> String {
		var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
		let scheme = components?.scheme?.lowercased()
		let host = components?.host?.lowercased()
		components?.scheme = scheme
		components?.host = host
		components?.fragment = nil
		
		if var path = components?.percentEncodedPath, path.hasSuffix("/") {
			path.removeLast()
			components?.percentEncodedPath = path
		}
		return (components?.url ?? url).absoluteString
	}
	
}
// END PURE UPDATE CANDIDATE POLICY

@MainActor
final class UpdateManager: ObservableObject {
	static let shared = UpdateManager()
	
	typealias RepositoryDataHandler = Result<ASRepository, Error>
	
	@Published private(set) var updates: [String: AppUpdate] = [:]
	@Published private(set) var isChecking = false
	@Published private(set) var lastCheckedDate: Date?
	@Published private(set) var lastCheckSucceeded = false
	@Published private(set) var failedSourceCount = 0
	
	private let _dataService = NBFetchService()
	
	private init() {}
	
	func update(for app: AppInfoPresentable) -> AppUpdate? {
		guard let uuid = app.uuid else { return nil }
		return updates[uuid]
	}
	
	private var _checkTask: Task<Void, Never>?
	private var _checkID: UUID?
	private var _checkWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]

	/// A gesture waits at most two seconds, not the sum of repository timeouts.
	/// The manager owns the single flight; timeout/disappearance only removes this
	/// waiter. isChecking remains true until the real result has been published.
	@discardableResult
	func refreshForUpdates(
		sources: [AltSource],
		localApps: [AppInfoPresentable],
		waitNanoseconds: UInt64 = 2_000_000_000
	) async -> Bool {
		guard !Task.isCancelled else { return false }
		let (id, _) = _startCheck(sources: sources, localApps: localApps)
		return await _waitForCheck(id, waitNanoseconds: waitNanoseconds)
	}

	/// Full-result callers join the same flight rather than returning stale state.
	/// Only an expiring caller that STARTED the flight may cancel its requests;
	/// a joining background caller must not cancel someone else's foreground work.
	func checkForUpdates(
		sources: [AltSource],
		localApps: [AppInfoPresentable],
		preserveOnFailure: Bool = false,
		cancelOnExpiration: Bool = false
	) async {
		guard !Task.isCancelled else { return }
		let (id, started) = _startCheck(sources: sources, localApps: localApps)
		_ = await _waitForCheck(id, cancelFlight: started && cancelOnExpiration)
	}

	private func _startCheck(sources: [AltSource], localApps: [AppInfoPresentable]) -> (UUID, Bool) {
		if let id = _checkID { return (id, false) }
		let id = UUID()
		_checkID = id
		isChecking = true
		lastCheckSucceeded = false
		_checkTask = Task { @MainActor in
			await self._performCheck(sources: sources, localApps: localApps)
			// Cancellation can finish after a partial publication and a deletion.
			self._pruneInvalidCandidates(sources: sources, localApps: localApps)
			self._checkTask = nil
			self._checkID = nil
			self.lastCheckedDate = Date()
			self.isChecking = false
			let waiters = self._checkWaiters
			self._checkWaiters.removeAll()
			for waiter in waiters.values { waiter.resume(returning: true) }
		}
		return (id, true)
	}

	/// A continuation registry avoids spawning a task awaiting task.value for each
	/// gesture. Timed-out/cancelled waiters are removed immediately, not retained
	/// until a slow source finally finishes. No structured race waits on the loser.
	private func _waitForCheck(_ id: UUID, waitNanoseconds: UInt64? = nil, cancelFlight: Bool = false) async -> Bool {
		let waiterID = UUID()
		var timeout: Task<Void, Never>?
		defer { timeout?.cancel() }
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				guard !Task.isCancelled else {
					if cancelFlight, _checkID == id { _checkTask?.cancel() }
					continuation.resume(returning: false)
					return
				}
				guard _checkID == id else {
					continuation.resume(returning: true)
					return
				}
				_checkWaiters[waiterID] = continuation
				if let waitNanoseconds {
					timeout = Task { @MainActor in
						do { try await Task.sleep(nanoseconds: waitNanoseconds) }
						catch { return }
						self._checkWaiters.removeValue(forKey: waiterID)?.resume(returning: false)
					}
				}
			}
		} onCancel: {
			Task { @MainActor in
				if cancelFlight, self._checkID == id { self._checkTask?.cancel() }
				self._checkWaiters.removeValue(forKey: waiterID)?.resume(returning: false)
			}
		}
	}

	private func _performCheck(sources: [AltSource], localApps: [AppInfoPresentable]) async {
		// All checks use the cancellation-safe bridge; gesture expiration does not
		// cancel this manager-owned task, but an owning BG task's expiration does.
		let repositories = await _fetchRepositoriesCancellable(from: sources, localApps: localApps)
		guard !Task.isCancelled else { return }
		let successfulURLs = repositories.compactMap { $0.0.sourceURL }
		let successfulKeys = Set(successfulURLs.map(UpdateCandidatePolicy.sourceKey))
		failedSourceCount = sources.filter { Self._isLive($0) }.filter {
			guard let url = $0.sourceURL else { return true }
			return !successfulKeys.contains(UpdateCandidatePolicy.sourceKey(url))
		}.count
		lastCheckSucceeded = failedSourceCount == 0
	}

	private func _publishCandidates(repositories: [(AltSource, ASRepository)], sources: [AltSource], localApps: [AppInfoPresentable]) async {
		let scanned = await _findUpdates(repositories: repositories, localApps: localApps)
		guard !Task.isCancelled else { return }
		// The cooperative scan yields: captured managed rows may have been deleted
		// and saved (then detached) after an earlier candidate captured its URL.
		// Revalidate fresh AND retained candidates at this non-suspending boundary.
		let configured = sources.filter { Self._isLive($0) }.compactMap { $0.sourceURL }
		let configuredKeys = Set(configured.map(UpdateCandidatePolicy.sourceKey))
		let localUUIDs = Set(localApps.filter { Self._isLive($0) }.compactMap { $0.uuid })
		let fresh = scanned.filter {
			localUUIDs.contains($0.key) && configuredKeys.contains(UpdateCandidatePolicy.sourceKey($0.value.sourceURL))
		}
		let successfulURLs = repositories.filter { Self._isLive($0.0) }.compactMap { $0.0.sourceURL }
		// Preserve only configured, still-local candidates from pending/failed sources.
		// Even foreground refreshes must not turn a partial response into all-current.
		updates = _applySkips(UpdateCandidatePolicy.reconcile(
			previous: updates, fresh: fresh,
			configured: configured, successful: successfulURLs,
			localUUIDs: localUUIDs
		))
		_dismissedUpdates = UpdateCandidatePolicy.reconcile(
			previous: _dismissedUpdates, fresh: fresh,
			configured: configured, successful: successfulURLs,
			localUUIDs: localUUIDs
		).filter { updates[$0.key] == nil }
	}

	private static func _isLive(_ row: Any) -> Bool {
		guard let object = row as? NSManagedObject else { return true }
		return !object.isDeleted && object.managedObjectContext != nil
	}

	private func _pruneInvalidCandidates(sources: [AltSource], localApps: [AppInfoPresentable]) {
		let configuredKeys = Set(sources.filter { Self._isLive($0) }.compactMap { $0.sourceURL }.map(UpdateCandidatePolicy.sourceKey))
		let localUUIDs = Set(localApps.filter { Self._isLive($0) }.compactMap { $0.uuid })
		func isValid(_ entry: (key: String, value: AppUpdate)) -> Bool {
			localUUIDs.contains(entry.key) && configuredKeys.contains(UpdateCandidatePolicy.sourceKey(entry.value.sourceURL))
		}
		updates = updates.filter(isValid)
		_dismissedUpdates = _dismissedUpdates.filter(isValid)
	}

	/// Independent feeds share an eight-request window. URLs are fetched once,
	/// but every configured source entry is retained in matching/reconciliation.
	/// Completion order must not change the original source precedence.
	private func _fetchRepositoriesCancellable(from sources: [AltSource], localApps: [AppInfoPresentable]) async -> [(AltSource, ASRepository)] {
		var seen = Set<URL>()
		let urls = sources.compactMap { $0.sourceURL }.filter { seen.insert($0).inserted }
		var fetched: [URL: ASRepository] = [:]
		return await withTaskGroup(of: (URL, ASRepository?).self) { group in
			var next = 0
			while next < min(8, urls.count) {
				let url = urls[next]
				group.addTask { (url, await self._fetchRepositoryCancellable(from: url)) }
				next += 1
			}
			while let (url, repository) = await group.next() {
				guard !Task.isCancelled else { group.cancelAll(); return [] }
				if let repository { fetched[url] = repository }
				if next < urls.count {
					let url = urls[next]
					group.addTask { (url, await self._fetchRepositoryCancellable(from: url)) }
					next += 1
				}
				if repository != nil {
					let completed = sources.compactMap { source -> (AltSource, ASRepository)? in
						guard let url = source.sourceURL, let repository = fetched[url] else { return nil }
						return (source, repository)
					}
					await _publishCandidates(repositories: completed, sources: sources, localApps: localApps)
				}
			}
			let completed = sources.compactMap { source -> (AltSource, ASRepository)? in
				guard let url = source.sourceURL, let repository = fetched[url] else { return nil }
				return (source, repository)
			}
			await _publishCandidates(repositories: completed, sources: sources, localApps: localApps)
			return completed
		}
	}

	private func _fetchRepositoryCancellable(from url: URL) async -> ASRepository? {
		let requestBox = CancellableFetchRequest()
		let completionGate = FetchCompletionGate()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { (continuation: CheckedContinuation<ASRepository?, Never>) in
				requestBox.installCompletion {
					if completionGate.take() { continuation.resume(returning: nil) }
				}
				let task = _dataService.fetchCancellable(from: url) { (result: Result<ASRepository, Error>) in
					guard completionGate.take() else { return }
					if case .success(let repository) = result {
						continuation.resume(returning: repository)
					} else {
						continuation.resume(returning: nil)
					}
				}
				requestBox.install(task)
				if Task.isCancelled { requestBox.cancelAndFinish() }
			}
		} onCancel: {
			requestBox.cancelAndFinish()
		}
	}

	private final class FetchCompletionGate: @unchecked Sendable {
		private let lock = NSLock()
		private var completed = false

		func take() -> Bool {
			lock.lock(); defer { lock.unlock() }
			guard !completed else { return false }
			completed = true
			return true
		}
	}

	private final class CancellableFetchRequest: @unchecked Sendable {
		private let lock = NSLock()
		private var task: URLSessionDataTask?
		private var finishCancelled: (() -> Void)?
		private var cancelled = false

		func install(_ task: URLSessionDataTask) {
			lock.lock()
			self.task = task
			let cancelNow = cancelled
			lock.unlock()
			if cancelNow { task.cancel() }
		}

		func installCompletion(_ completion: @escaping () -> Void) {
			lock.lock()
			finishCancelled = completion
			let finishNow = cancelled
			lock.unlock()
			if finishNow { completion() }
		}

		func cancel() {
			lock.lock()
			cancelled = true
			let task = self.task
			lock.unlock()
			task?.cancel()
		}

		func cancelAndFinish() {
			lock.lock()
			cancelled = true
			let task = self.task
			let finish = finishCancelled
			lock.unlock()
			task?.cancel()
			finish?()
		}
	}

	// MARK: - Skips & Holds

	/// Updates the user dismissed by skipping or holding. Kept rather than
	/// discarded: "Unskip" is the reversal of "Skip", and re-running a full
	/// network check to get the entry back is not something a tap should depend
	/// on. A newer version published in the meantime replaces the stored one on
	/// the next check, and the stored one is dropped by `_applySkips` if the skip
	/// is still in force.
	private var _dismissedUpdates: [String: AppUpdate] = [:]

	func dismissUpdate(withLocalUUID id: String) {
		guard let removed = updates.removeValue(forKey: id) else { return }
		_dismissedUpdates[id] = removed
	}

	func isHeld(for identifier: String) -> Bool {
		let held = UserDefaults.standard.dictionary(forKey: "BatSign.heldApps") as? [String: Bool] ?? [:]
		return held[identifier] ?? false
	}

	func setHeld(_ held: Bool, for identifier: String) {
		var dict = UserDefaults.standard.dictionary(forKey: "BatSign.heldApps") as? [String: Bool] ?? [:]
		dict[identifier] = held
		UserDefaults.standard.set(dict, forKey: "BatSign.heldApps")
		// A held app's updates were removed from the list when it was held; the
		// release of the hold is the moment they come back, and nothing else
		// re-fetches them.
		if !held { _restoreDismissed(for: identifier) }
		objectWillChange.send()
	}

	func skip(version: String, for identifier: String) {
		var dict = UserDefaults.standard.dictionary(forKey: "BatSign.skippedVersions") as? [String: String] ?? [:]
		dict[identifier] = version
		UserDefaults.standard.set(dict, forKey: "BatSign.skippedVersions")
		objectWillChange.send()
	}

	func clearSkip(for identifier: String) {
		var dict = UserDefaults.standard.dictionary(forKey: "BatSign.skippedVersions") as? [String: String] ?? [:]
		dict.removeValue(forKey: identifier)
		UserDefaults.standard.set(dict, forKey: "BatSign.skippedVersions")
		// The whole point of the button. Without this the skip clears and the
		// update is still gone, which reads as Unskip having deleted it.
		_restoreDismissed(for: identifier)
		objectWillChange.send()
	}

	/// Puts back every update dismissed for this app that the skip/hold rules no
	/// longer suppress. Re-running the same filter that removed them is what
	/// keeps a *different* still-skipped version from sneaking back in, and it
	/// is also why the store only drops what was actually restored: an app can
	/// be held and skipped at once, and releasing one of the two must not burn
	/// the entry the other one still needs.
	private func _restoreDismissed(for identifier: String) {
		let matching = _dismissedUpdates.filter { $0.value.bundleIdentifier == identifier }
		guard !matching.isEmpty else { return }
		let restored = _applySkips(matching)
		// A newer version may already be showing — the source published again
		// after the skip, and a check found it. Restoring the old one over it
		// would turn an Unskip into a downgrade.
		for entry in restored where updates[entry.key] == nil {
			updates[entry.key] = entry.value
		}
		let restoredKeys = Set(restored.keys)
		_dismissedUpdates = _dismissedUpdates.filter { key, _ in
			!(matching[key] != nil && restoredKeys.contains(key))
		}
	}

	func skippedVersion(for identifier: String) -> String? {
		let skipped = UserDefaults.standard.dictionary(forKey: "BatSign.skippedVersions") as? [String: String] ?? [:]
		return skipped[identifier]
	}

	/// Removes held apps and skipped versions; a skipped version
	/// resurfaces automatically once something newer is published.
	private func _applySkips(_ found: [String: AppUpdate]) -> [String: AppUpdate] {
		let skipped = UserDefaults.standard.dictionary(forKey: "BatSign.skippedVersions") as? [String: String] ?? [:]
		let held = UserDefaults.standard.dictionary(forKey: "BatSign.heldApps") as? [String: Bool] ?? [:]

		return found.filter { entry in
			let update = entry.value
			if held[update.bundleIdentifier] == true { return false }
			if skipped[update.bundleIdentifier] == update.remoteVersion { return false }
			return true
		}
	}
	
	private func _findUpdates(
		repositories: [(AltSource, ASRepository)],
		localApps: [AppInfoPresentable]
	) async -> [String: AppUpdate] {
		var foundUpdates: [String: AppUpdate] = [:]
		// Index once, preserving first-match semantics, instead of scanning every
		// remote app again for every library row. Core Data stays on MainActor.
		var indexed: [(AltSource, ASRepository, [String: ASRepository.App])] = []
		for (source, repository) in repositories {
			var appsByID: [String: ASRepository.App] = [:]
			for (index, app) in repository.apps.enumerated() {
				if index.isMultiple(of: 256) {
					await Task.yield()
					guard !Task.isCancelled else { return [:] }
				}
				if let id = app.id, appsByID[id] == nil { appsByID[id] = app }
			}
			indexed.append((source, repository, appsByID))
		}
		let metadataByUUID = Storage.shared.getSourceMetadata().reduce(into: [String: AppSourceMetadata]()) {
			$0[$1.appUUID] = $1
		}
		let metadataCandidates = localApps.compactMap { app -> SourceMetadataCandidate? in
			guard
				Self._isLive(app),
				let uuid = app.uuid,
				let metadata = metadataByUUID[uuid]
			else {
				return nil
			}
			return SourceMetadataCandidate(appUUID: uuid, app: app, metadata: metadata)
		}
		
		for localApp in localApps {
			await Task.yield()
			guard !Task.isCancelled else { return [:] }
			guard Self._isLive(localApp), let localUUID = localApp.uuid else {
				continue
			}
			
			let sourceAppIdentifier: String
			let sourceAppVersion: String?
			let storedSourceURL: URL
			if
				let directMetadata = metadataByUUID[localUUID],
				let metadataSourceAppIdentifier = directMetadata.sourceAppIdentifier,
				let metadataSourceURL = directMetadata.sourceRepositoryURL
			{
				// A row that is missing either half is not a reason to stop
				// checking this app for ever. It used to `continue`, which meant
				// one half-written metadata row permanently silenced updates for
				// an app — the banner that never came back. Falling through to the
				// branches below re-derives what a complete row would have said.
				sourceAppIdentifier = metadataSourceAppIdentifier
				sourceAppVersion = directMetadata.sourceAppVersion
				storedSourceURL = metadataSourceURL
			} else if let fallback = _fallbackMetadataCandidate(
				for: localApp,
				localUUID: localUUID,
				candidates: metadataCandidates
			) {
				guard
					let metadataSourceAppIdentifier = fallback.metadata.sourceAppIdentifier,
					let metadataSourceURL = fallback.metadata.sourceRepositoryURL
				else {
					continue
				}
				
				sourceAppIdentifier = metadataSourceAppIdentifier
				sourceAppVersion = fallback.metadata.sourceAppVersion
				storedSourceURL = metadataSourceURL
				Storage.shared.copySourceMetadata(
					from: fallback.appUUID,
					to: localUUID,
					kind: localApp.isSigned ? .signed : .imported
				)
			} else if
				let localSourceURL = localApp.source,
				let localIdentifier = localApp.identifier
			{
				sourceAppIdentifier = localIdentifier
				sourceAppVersion = localApp.version
				storedSourceURL = localSourceURL
			} else {
				continue
			}
			
			for (source, repository, appsByID) in indexed {
				guard Self._isLive(source), let sourceURL = source.sourceURL else {
					continue
				}
				
				guard _matchesStoredRepository(storedSourceURL: storedSourceURL, sourceURL: sourceURL) else {
					continue
				}
				
				guard let remoteApp = appsByID[sourceAppIdentifier] else {
					continue
				}
				
				guard let remoteVersion = remoteApp.currentVersion, !remoteVersion.isEmpty else {
					continue
				}
				
				// Query only the known library bundle; do not discover App Store apps.
				let device = localApp.identifier.map { BSDeviceApps.read($0, using: .unreadable) }
				let installedVersion = device?.isInRegistry == true ? device?.identity.version : nil
				let baseline = installedVersion ?? localApp.version ?? sourceAppVersion
				guard UpdateCandidatePolicy.isRemoteNewer(remoteVersion, than: baseline) else { continue }

				guard let downloadURL = remoteApp.currentDownloadUrl else {
					continue
				}
				
				guard let provenance = SourceAppProvenance(
					sourceURL: sourceURL,
					repository: repository,
					app: remoteApp
				) else {
					continue
				}
				
				foundUpdates[localUUID] = AppUpdate(
					id: localUUID,
					localUUID: localUUID,
					localVersion: baseline,
					remoteVersion: remoteVersion,
					appName: remoteApp.currentName,
					bundleIdentifier: sourceAppIdentifier,
					downloadURL: downloadURL,
					sourceURL: sourceURL,
					sourceProvenance: provenance,
					whatsNew: remoteApp.currentAppVersion?.localizedDescription,
					usesInstalledVersion: installedVersion != nil,
					isSignedLibraryApp: localApp.isSigned,
					artworkURL: remoteApp.iconURL
				)
				break
			}
		}
		
		return foundUpdates
	}
	
	private func _matchesStoredRepository(
		storedSourceURL: URL,
		sourceURL: URL
	) -> Bool {
		UpdateCandidatePolicy.sourceKey(storedSourceURL) == UpdateCandidatePolicy.sourceKey(sourceURL)
	}

	private func _fallbackMetadataCandidate(
		for localApp: AppInfoPresentable,
		localUUID: String,
		candidates: [SourceMetadataCandidate]
	) -> SourceMetadataCandidate? {
		guard
			localApp.isSigned,
			let localIdentifier = localApp.identifier,
			let localVersion = localApp.version
		else {
			return nil
		}
		
		return candidates.first {
			Self._isLive($0.app) && $0.appUUID != localUUID &&
			!$0.app.isSigned &&
			$0.app.identifier == localIdentifier &&
			$0.app.version == localVersion
		}
	}
}

private struct SourceMetadataCandidate {
	let appUUID: String
	let app: AppInfoPresentable
	let metadata: AppSourceMetadata
}
