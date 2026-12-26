//
//  SourcesViewModel.swift
//  BatSign
//

import Foundation
import AltSourceKit
import SwiftUI
import NimbleJSON

/// Shared last-known-good catalogue. Cache and network completions publish
/// independently; no view has to wait for the slowest feed to render a snapshot.
@MainActor
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()

	/// The real loader boundary, injectable without moving managed objects off
	/// their owning actor. Only URL strings and decoded repository values cross it.
	struct FeedAccess: Sendable {
		var cached: @Sendable (String) async -> ASRepository?
		var isFresh: @Sendable (String) async -> Bool
		var fetch: @Sendable (String) async -> Result<ASRepository, Error>
		var remove: @Sendable (String) async -> Void

		static let live = FeedAccess(
			cached: { await SourceFeedLoader.shared.cachedRepository(for: $0) },
			isFresh: { await SourceFeedLoader.shared.isFreshRepository(for: $0) },
			fetch: { await SourceFeedLoader.shared.fetch(from: $0) },
			remove: { await SourceFeedLoader.shared.removeCachedRepository(for: $0) }
		)
	}

	private let feeds: FeedAccess
	init(feeds: FeedAccess = .live) { self.feeds = feeds }

	@Published private(set) var isFinished = true
	@Published private(set) var feedErrors: [String: String] = [:]
	@Published var sources: [AltSource: ASRepository] = [:]
	private var repositoryRevisions: [String: UInt64] = [:]
	@Published private(set) var pendingURLs: Set<String> = []
	private struct Flight {
		let task: Task<Void, Never>
		var sources: Set<AltSource>
		var forced: Bool
		var repository: ASRepository?
		var acceptsJoins = true
		var retired = false
	}
	private var flights: [String: Flight] = [:]

	func revision(for source: AltSource) -> UInt64 {
		repositoryRevisions[source.objectID.uriRepresentation().absoluteString] ?? 0
	}

	private func publish(_ repository: ASRepository?, for source: AltSource) {
		let key = source.objectID.uriRepresentation().absoluteString
		repositoryRevisions[key, default: 0] &+= 1
		if let repository { sources[source] = repository }
		else { sources.removeValue(forKey: source) }
	}

	/// Join only matching URLs. Register every source before suspending so newly
	/// subscribed feeds can hydrate while unrelated requests remain in flight.
	func fetchSources(_ sourceCollection: some Collection<AltSource>, refresh: Bool = false, batchSize: Int = SourceFeedLoader.maxConcurrentRequests) async {
		guard !Task.isCancelled, batchSize > 0 else { return }
		let byURL = Dictionary(grouping: sourceCollection.filter { $0.sourceURL != nil }, by: { $0.sourceURL!.absoluteString })
		var tasks: [Task<Void, Never>] = []
		var followUps: [(Task<Void, Never>, [AltSource], ASRepository?)] = []
		for key in byURL.keys.sorted() {
			let requested = Set(byURL[key] ?? [])
			if var flight = flights[key] {
				guard flight.acceptsJoins else {
					if flight.retired {
						for source in requested { publish(nil, for: source) }
					}
					followUps.append((flight.task, Array(requested), flight.repository))
					continue
				}
				flight.sources.formUnion(requested)
				flight.forced = flight.forced || refresh
				flights[key] = flight
				if let repository = flight.repository {
					for source in requested where sources[source] == nil { publish(repository, for: source) }
				}
				tasks.append(flight.task)
			} else {
				feedErrors.removeValue(forKey: key)
				pendingURLs.insert(key)
				isFinished = false
				let task = Task { @MainActor in await self.load(key) }
				flights[key] = Flight(task: task, sources: requested, forced: refresh)
				tasks.append(task)
			}
		}
		// Follow-ups also belong to the catalogue. Cleanup must finish before a
		// new attempt can hydrate or fetch; concurrent follow-ups coalesce normally.
		for (predecessor, requested, completedRepository) in followUps {
			tasks.append(Task { @MainActor in
				await predecessor.value
				if let completedRepository {
					for source in requested { self.publish(completedRepository, for: source) }
				}
				await self.fetchSources(requested, refresh: refresh, batchSize: batchSize)
			})
		}
		// These tasks belong to the catalogue, not a view's task lifetime.
		for task in tasks { await task.value }
	}

	@MainActor
	private final class RefreshWait {
		var continuation: CheckedContinuation<Bool, Never>?
		func finish(_ completed: Bool) {
			let pending = continuation
			continuation = nil
			pending?.resume(returning: completed)
		}
	}

	/// The gesture waits briefly; shared catalogue work keeps its own lifetime.
	/// False means the caller must show that source refresh is still continuing.
	func refreshSources(_ sourceCollection: some Collection<AltSource>, waitNanoseconds: UInt64 = 2_000_000_000) async -> Bool {
		guard !Task.isCancelled else { return false }
		let requested = Array(sourceCollection)
		guard !requested.isEmpty else { return true }
		let wait = RefreshWait()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				wait.continuation = continuation
				let timeout = Task { @MainActor in
					do { try await Task.sleep(nanoseconds: waitNanoseconds) }
					catch { return }
					wait.finish(false)
				}
				Task { @MainActor in
					await self.fetchSources(requested, refresh: true)
					timeout.cancel()
					wait.finish(true)
				}
			}
		} onCancel: {
			Task { @MainActor in wait.finish(false) }
		}
	}

	func retrySource(_ source: AltSource) async {
		await fetchSources([source], refresh: true)
	}

	private func publishCached(_ repository: ASRepository, for key: String) {
		flights[key]?.repository = repository
		for source in flights[key]?.sources ?? [] where sources[source] == nil {
			publish(repository, for: source)
		}
	}

	private func load(_ key: String) async {
		defer {
			flights.removeValue(forKey: key)
			pendingURLs.remove(key)
			isFinished = flights.isEmpty
		}
		if let existing = flights[key]?.sources.compactMap({ sources[$0] }).first {
			publishCached(existing, for: key)
		} else if let cached = await feeds.cached(key) {
			publishCached(cached, for: key)
		}
		let fresh = await feeds.isFresh(key)
		guard flights[key]?.forced == true || !fresh || (flights[key]?.sources.contains(where: { sources[$0] == nil }) ?? false) else { return }
		let result = await feeds.fetch(key)
		// Once consumed, this result cannot satisfy requests arriving during
		// asynchronous cleanup. They must wait and start/join the next flight.
		flights[key]?.acceptsJoins = false
		switch result {
		case .success(let repository):
			flights[key]?.repository = repository
			feedErrors.removeValue(forKey: key)
			let previous = (flights[key]?.sources ?? []).compactMap { source -> (String, ASRepository)? in
				guard let held = sources[source] else { return nil }
				return (source.objectID.uriRepresentation().absoluteString, held)
			}
			let unchanged = await Task.detached(priority: .utility) {
				Set(previous.compactMap { $0.1 == repository ? $0.0 : nil })
			}.value
			for source in flights[key]?.sources ?? [] where !unchanged.contains(source.objectID.uriRepresentation().absoluteString) {
				publish(repository, for: source)
			}
		case .failure(let error):
			feedErrors[key] = error.localizedDescription
			if let fetchError = error as? NBFetchService.NBFetchServiceError,
				case .httpError(let statusCode, _) = fetchError,
				RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: statusCode) {
				flights[key]?.retired = true
				flights[key]?.repository = nil
				for source in flights[key]?.sources ?? [] { publish(nil, for: source) }
				await feeds.remove(key)
			}
			// Transient and parse failures preserve the last-known-good snapshot.
		}
	}
}
