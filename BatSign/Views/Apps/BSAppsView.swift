//
//  BSAppsView.swift
//  BatSign
//
//  BatSign's Apps surface: every app from every source, in BatSign's row shape,
//  with the same list backing the search tab.
//
//  Indexing is the whole performance story here. The list of every app is built
//  once whenever the source set changes and then filtered in a loop, instead of
//  being rebuilt from every repository on every keystroke.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews

struct BSAppsView: View {
	/// The tab it is standing in. The list is the same one; only the heading
	/// differs, so search and the catalogue can never show different rows.
	var title: String = "Apps"
	/// Optional state supplied by the shared Apps navigation host.
	var embeddedQuery: String? = nil
	var embeddedSort: String? = nil
	private var _isEmbedded: Bool { embeddedQuery != nil }

	@StateObject private var _viewModel = SourcesViewModel.shared
	@StateObject private var _sourceVisibility = SourceVisibility.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	private var _catalogSources: [AltSource] {
		_sourceVisibility.visibleSources(_sources)
	}

	/// The flattened catalogue, rebuilt whenever the sources themselves change.
	@State private var _index: [BSAppItem] = []
	@State private var _searchBlobs: [String] = []
	@State private var _isFiltering = false
	@State private var _isIndexing = true
	@State private var _indexGeneration = 0
	@State private var _buildGeneration = 0
	@State private var _refreshContinues = false
	@State private var _indexedKey: String?
	@State private var _publishedSearch: BSSearchSnapshot?
	@State private var _query = ""
	@State private var _results: [BSAppItem] = []
	@State private var _searchTask: Task<Void, Never>?
	@State private var _indexTask: Task<Void, Never>?
	@State private var _indexRequested = false
	@State private var _sort: _AppsSort = .newest

	private enum _AppsSort: String, CaseIterable, Identifiable {
		case newest, name, source
		var id: String { rawValue }
		var title: String {
			switch self {
			case .newest: return "Newest Update"
			case .name: return "Name"
			case .source: return "By Source"
			}
		}
		var icon: String {
			switch self {
			case .newest: return "clock"
			case .name: return "textformat.abc"
			case .source: return "shippingbox"
			}
		}
	}

	private var _isSearching: Bool {
		!_effectiveQuery.isEmpty
	}

	private var _effectiveQuery: String {
		_query.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var _effectiveSort: _AppsSort {
		_AppsSort(rawValue: embeddedSort ?? "") ?? _sort
	}

	private var _displayed: [BSAppItem] {
		let items = _isSearching ? _results : _index
		switch _effectiveSort {
		case .newest:
			return items
		case .name:
			return items.sorted { $0.app.currentName.localizedStandardCompare($1.app.currentName) == .orderedAscending }
		case .source:
			return items.sorted {
				let lhs = $0.source.name ?? $0.sourceURL?.host ?? ""
				let rhs = $1.source.name ?? $1.sourceURL?.host ?? ""
				let order = lhs.localizedStandardCompare(rhs)
				if order != .orderedSame { return order == .orderedAscending }
				return $0.app.currentName.localizedStandardCompare($1.app.currentName) == .orderedAscending
			}
		}
	}

	/// A source that has not been fetched yet is not an empty store. While any
	/// repository is still missing there is nothing honest to say, so the page
	/// keeps its spinner instead of claiming there are no apps.
	private var _isLoadingCatalogue: Bool {
		let sources = _catalogSources
		guard _index.isEmpty, !sources.isEmpty else { return false }
		return sources.contains {
			_viewModel.sources[$0] == nil
				&& _viewModel.feedErrors[$0.sourceURL?.absoluteString ?? ""] == nil
		}
	}

	private var _pendingSourceCount: Int {
		_catalogSources.filter {
			_viewModel.sources[$0] == nil
				&& _viewModel.feedErrors[$0.sourceURL?.absoluteString ?? ""] == nil
		}.count
	}

	private var _failedSources: [AltSource] {
		_catalogSources.filter { _viewModel.feedErrors[$0.sourceURL?.absoluteString ?? ""] != nil }
	}

	private var _failedSourceCount: Int { _failedSources.count }

	private var _refreshingSourceCount: Int {
		_catalogSources.filter { _viewModel.pendingURLs.contains($0.sourceURL?.absoluteString ?? "") }.count
	}

	private func _refreshCatalog(_ sources: [AltSource]) async {
		_refreshContinues = !(await _viewModel.refreshSources(sources))
	}

	@ViewBuilder
	private var _searchCoverage: some View {
		let searching = _isSearching && _pendingSourceCount > 0
		let updating = _refreshContinues && _refreshingSourceCount > 0
		let failed = _failedSources
			let loading = _refreshingSourceCount > 0
			if !_index.isEmpty && (searching || updating || loading || !failed.isEmpty) {
				HStack(spacing: 8) {
					if searching || updating || loading { ProgressView().controlSize(.small) }
					Group {
						if searching {
							Text("Searching more sources…")
						} else if updating {
							Text("Updating sources…")
						} else if loading {
							Text("Loading more sources…")
						} else {
							Text("Some sources couldn’t refresh. Showing available apps.")
						}
					}
				.font(.caption)
				.foregroundStyle(.secondary)
				Spacer(minLength: 0)
				if !failed.isEmpty {
					Button("Retry") {
						Task { await _refreshCatalog(failed) }
					}
					.tint(BS.onSurface)
					.frame(minHeight: BS.controlHeight)
					.accessibilityHint("Refresh only the sources that couldn’t load.")
				}
			}
			.padding(.horizontal, 16).padding(.vertical, 8)
		}
	}

	/// A compact key that changes when the source set or fetched repository
	/// content changes. A cheap repository hash avoids sorting and serializing
	/// every app on each SwiftUI body evaluation.
	private var _indexKey: String {
		let sources = _catalogSources
		let sourceIDs = sources.map { $0.identifier ?? $0.sourceURL?.absoluteString ?? "" }
		let repositoryIDs = sources.map { source -> String in
			guard let repository = _viewModel.sources[source] else { return "pending" }
			return "\(repository.apps.count):\(_viewModel.revision(for: source))"
		}
		return sourceIDs.joined(separator: ",") + "||" + repositoryIDs.joined(separator: ",")
	}

	var body: some View {
		Group {
				if (_isIndexing || _isLoadingCatalogue) && _index.isEmpty {
					ProgressView()
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				} else if _catalogSources.isEmpty {
					ScrollView {
						WSEmptyState(
							icon: TabEnum.apps.icon,
							title: _sources.isEmpty ? "No Sources Yet" : "No Visible Sources",
							message: "Go to Settings → Sources to add or show sources in Apps."
						)
						.padding(.horizontal, 16)
						.padding(.top, 40)
					}
					} else if _index.isEmpty && _catalogSources.contains(where: {
						_viewModel.sources[$0] == nil
					}) {
						ScrollView {
							WSEmptyState(
								icon: "wifi.exclamationmark",
								title: "Sources Couldn't Load",
								message: "Check your connection, then retry loading your sources."
							)
							.padding(.horizontal, 16)
							.padding(.top, 40)
							Button("Retry") {
								Task { await _refreshCatalog(_failedSources) }
							}
							.buttonStyle(.borderedProminent)
						}
					} else if _index.isEmpty {
					ScrollView {
							WSEmptyState(
								icon: TabEnum.apps.icon,
							title: "No Apps Yet",
									message: "Import a local IPA with the download icon above, or add a source to browse its apps."
						)
						.padding(.horizontal, 16)
						.padding(.top, 40)
					}
				} else if _displayed.isEmpty {
					ScrollView {
							WSEmptyState(
								icon: TabEnum.apps.icon,
						title: _isFiltering || _isIndexing || _pendingSourceCount > 0 ? "Searching Sources" : (_failedSourceCount > 0 ? "Search Incomplete" : "No Matches"),
						message: _isFiltering || _isIndexing || _pendingSourceCount > 0
							? "Checking your full catalog for ‘\(_effectiveQuery)’…"
							: (_failedSourceCount > 0 ? "Some sources couldn't load. Retry to search their apps." : "No app matches ‘\(_effectiveQuery)’.")
						)
						.padding(.horizontal, 16)
						.padding(.top, 40)
					}
				} else {
					ScrollView {
						BSAppList(items: _displayed)
							.padding(.top, 4)
							.padding(.bottom, 28)
					}
					.scrollIndicators(.hidden)
				}
		}
		.bsScreen()
		.safeAreaInset(edge: .top, spacing: 0) { _searchCoverage }
		.refreshable {
			await _refreshCatalog(_catalogSources)
		}
		.task(id: _catalogSources) {
			// Keep the last catalog visible, but revalidate every visible source on entry.
			await _viewModel.fetchSources(_catalogSources, refresh: true)
		}
		.onChange(of: _refreshingSourceCount) { count in
			if count == 0 { _refreshContinues = false }
		}
		.onAppear {
			if let embeddedQuery, embeddedQuery != _query {
				_query = embeddedQuery
				_debouncedSearch(embeddedQuery)
			}
			_requestIndex()
		}
		.onChange(of: _indexKey) { _ in _requestIndex() }
		.onDisappear {
			_indexRequested = false
			_indexTask?.cancel()
			_searchTask?.cancel()
		}
		.onChange(of: _query) { newValue in
			guard !_isEmbedded else { return }
			_debouncedSearch(newValue)
		}
		.onChange(of: embeddedQuery) { newValue in
			guard let newValue, newValue != _query else { return }
			_query = newValue
			_debouncedSearch(newValue)
		}
		.onChange(of: embeddedSort) { newValue in
			guard let newValue, let sort = _AppsSort(rawValue: newValue), sort != _sort else { return }
			_sort = sort
		}
	}

	// MARK: Indexing

	/// Revisions mark the current build dirty instead of restarting its debounce
	/// or worker. A continuous stream therefore publishes complete snapshots and
	/// performs at most one follow-up build for all revisions received meanwhile.
	@MainActor
	private func _requestIndex() {
		_indexRequested = true
		guard _indexTask == nil else { return }
		_indexTask = Task { @MainActor in
			repeat {
				_indexRequested = false
				await _buildIndex(progressive: true)
			} while _indexRequested && !Task.isCancelled
			_indexTask = nil
			if _indexRequested { _requestIndex() }
		}
	}

	@MainActor
	private func _buildIndex(progressive: Bool = false) async {
		if _indexedKey == _indexKey {
			_debouncedSearch(_effectiveQuery)
			return
		}
		_buildGeneration &+= 1
		var snapshot = BSCatalogSnapshot(generation: _buildGeneration, key: _indexKey)
		_isIndexing = true
		defer {
			if snapshot.generation == _buildGeneration { _isIndexing = false }
		}

		do {
			// This is a throttle, not a restarting trailing-edge debounce.
			let delay = BSAppIndex.coalescingNanoseconds(hasIndex: !_index.isEmpty)
			if delay > 0 { try await Task.sleep(nanoseconds: delay) }
			try Task.checkCancellation()
			guard snapshot.accepts(generation: _buildGeneration, key: _indexKey) || progressive else { return }
			snapshot = BSCatalogSnapshot(generation: _buildGeneration, key: _indexKey)
			let sources = _catalogSources
			let sourceIDs = sources.map { $0.objectID.uriRepresentation().absoluteString }
			let loadedIDs = Set(sources.filter { _viewModel.sources[$0] != nil }.map { $0.objectID.uriRepresentation().absoluteString })
			// New content may queue a follow-up, but removed/hidden/retired sources
			// must never be resurrected by an older completed worker.
			func canPublish() -> Bool {
				guard snapshot.generation == _buildGeneration else { return false }
				if snapshot.key == _indexKey { return true }
				guard progressive,
					_catalogSources.map({ $0.objectID.uriRepresentation().absoluteString }) == sourceIDs else { return false }
				let currentLoaded = Set(_catalogSources.filter { _viewModel.sources[$0] != nil }.map { $0.objectID.uriRepresentation().absoluteString })
				return loadedIDs.isSubset(of: currentLoaded)
			}
			let items: [BSAppItem]
			let blobs: [String]
			if let cached = BSAppIndex.cached(for: snapshot.key) {
				items = cached
				blobs = cached.map(\.searchBlob)
			} else {
				// Only Sendable values cross to the worker; no AltSource or self.
				let values = BSAppIndex.snapshot(sources: sources, repositories: _viewModel.sources)
				let measurement = BSPerformance.begin(.catalogIndex)
				defer { measurement.finish(.cancelled) }
				let worker = Task.detached(priority: .userInitiated) {
					let prepared = try BSAppIndex.prepare(values)
					return (prepared, prepared.map(\.searchBlob))
				}
				let (prepared, searchBlobs) = try await withTaskCancellationHandler {
					try await worker.value
				} onCancel: {
					worker.cancel()
				}
				try Task.checkCancellation()
				guard canPublish() else { return }
				items = BSAppIndex.bind(prepared, sources: sources)
				blobs = searchBlobs
				measurement.finish(count: items.count)
			}
			try Task.checkCancellation()
			guard canPublish() else { return }
			if !items.isEmpty { BSAppIndex.cache(items, for: snapshot.key) }

			// Build generations reject obsolete workers. Search generations change
			// only when rows publish, so an in-flight build cannot relabel old rows.
			_searchTask?.cancel()
			_indexGeneration &+= 1
			_index = items
			_searchBlobs = blobs
			_indexedKey = snapshot.key
			_debouncedSearch(_effectiveQuery)
		} catch is CancellationError {
			// A newer revision owns publication. Keep the complete visible catalog.
		} catch {
			FileLogger.log("Catalog preparation failed: \(error)", category: "search")
		}
	}

	/// Typing does not filter on the keystroke itself. A short pause is waited
	/// out first, so a fast typist produces one filter rather than six.
	@MainActor
	private func _debouncedSearch(_ text: String) {
		_searchTask?.cancel()

		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			_results = []
			_isFiltering = false
			_publishedSearch = nil
			return
		}
		if _publishedSearch?.accepts(generation: _indexGeneration, query: trimmed) == true {
			_isFiltering = false
			return
		}
		_isFiltering = true
		if _publishedSearch?.query != trimmed {
			_results = []
			_publishedSearch = nil
		}

		let index = _index
		let blobs = _searchBlobs
		let snapshot = BSSearchSnapshot(generation: _indexGeneration, query: trimmed)
		let measurement = BSPerformance.begin(.search)
		_searchTask = Task {
			defer { measurement.finish(.cancelled) }
			try? await Task.sleep(nanoseconds: 120_000_000)
			guard !Task.isCancelled else { return }

			let worker = Task.detached(priority: .userInitiated) {
				BSAppIndex.matchingOffsets(blobs, query: trimmed)
			}
			let offsets = await withTaskCancellationHandler {
				await worker.value
			} onCancel: {
				worker.cancel()
			}

			guard !Task.isCancelled, snapshot.accepts(generation: _indexGeneration, query: _effectiveQuery) else { return }
			_results = offsets.map { index[$0] }
			_publishedSearch = snapshot
			_isFiltering = false
			measurement.finish(count: offsets.count)
			FileLogger.log("search published: generation=\(snapshot.generation), queryLength=\(trimmed.count), catalog=\(index.count), matches=\(offsets.count)", category: "search")
		}
	}
}
