//
//  SourcesHubView.swift
//  BatSign
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleJSON
import OSLog
import Nuke
import NukeUI
import CryptoKit
import CoreData

/// User-provided community source catalogue. Each source remains visible when
/// offline or incompatible so the user can see its status and exact URL.
struct SourcesHubView: View {
	private typealias SourceDefinition = BuiltInSourceCatalog.SourceDefinition

	private struct RepositoryCandidate: Identifiable, Sendable {
		let definition: SourceDefinition
		let repository: ASRepository
		var id: String { definition.id }
		var storageID: String { repository.id ?? definition.urlString }
		var iconURL: URL? { repository.iconURL ?? repository.apps.first?.iconURL }
	}

	private enum SourceState {
		case checking
		case ready(RepositoryCandidate)
		case stale(RepositoryCandidate, String)
		case failed(String)
	}

	private struct SourceFetchResult: Sendable {
		let definition: SourceDefinition
		let result: Result<ASRepository, Error>
	}

	@Environment(\.dismiss) private var dismiss
	@FetchRequest(entity: AltSource.entity(), sortDescriptors: []) private var _storedSources: FetchedResults<AltSource>
	@State private var _states: [String: SourceState] = [:]
	@State private var _selectedURLs = Set<String>()
	@State private var _isLoading = false
	@State private var _isAdding = false
	@State private var _inFlightURLs = Set<String>()
	@State private var _errorMessage: String?
	@State private var _infoMessage: String?
	@State private var _query = ""
	@State private var _customSourceURL = ""
	@State private var _isAddingCustomSource = false

	private let _definitions = BuiltInSourceCatalog.definitions

	private var _visibleDefinitions: [SourceDefinition] {
		guard !_query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return _definitions }
		return _definitions.filter {
			$0.name.localizedCaseInsensitiveContains(_query) ||
			$0.urlString.localizedCaseInsensitiveContains(_query) ||
			$0.kind.rawValue.localizedCaseInsensitiveContains(_query)
		}
	}

	private var _readyCandidates: [RepositoryCandidate] {
		_definitions.compactMap { definition in
			_candidate(in: _states[definition.id])
		}
	}

	private func _candidate(in state: SourceState?) -> RepositoryCandidate? {
		guard let state else { return nil }
		switch state {
		case .ready(let candidate), .stale(let candidate, _): return candidate
		case .checking, .failed: return nil
		}
	}

	private var _availableCandidates: [RepositoryCandidate] {
		_readyCandidates.filter { !_storedIdentifiers.contains($0.storageID) && !_storedURLKeys.contains(BuiltInSourceCatalog.urlKey($0.definition.urlString)) }
	}

	private var _storedURLKeys: Set<String> {
		Set(_storedSources.compactMap { $0.sourceURL?.absoluteString }.map(BuiltInSourceCatalog.urlKey))
	}

	private var _storedIdentifiers: Set<String> {
		Set(_storedSources.compactMap(\.identifier))
	}

	private var _readyCount: Int {
		_readyCandidates.count
	}

	private var _hasRefreshErrors: Bool {
		_states.values.contains { state in
			switch state {
			case .failed, .stale: return true
			case .checking, .ready: return false
			}
		}
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 10) {
					_searchBar
						_customSourceCard
					_sourcesSection
				}
				.padding(.horizontal, 16)
				.padding(.top, 12)
				.padding(.bottom, 32)
			}
			.bsScreen()
			.navigationTitle("Sources Hub")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Done") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					if _isAdding {
						BSSpinner(size: 16, lineWidth: 2)
					} else if !_selectedURLs.isEmpty {
						Button("Add (\(_selectedURLs.count))", action: _addSelected)
							.fontWeight(.semibold)
					}
				}
			}
			.disabled(_isAdding)
			.alert("Couldn’t Add Repository", isPresented: Binding(
				get: { _errorMessage != nil }, set: { if !$0 { _errorMessage = nil } }
			)) {
				Button("OK", role: .cancel) { _errorMessage = nil }
			} message: { Text(_errorMessage ?? "Please try again.") }
			.alert("Sources Hub", isPresented: Binding(
				get: { _infoMessage != nil }, set: { if !$0 { _infoMessage = nil } }
			)) {
				Button("OK", role: .cancel) { _infoMessage = nil }
			} message: { Text(_infoMessage ?? "") }
			.task { await _loadCandidates() }
		}
	}

	private var _searchBar: some View {
		BSSearchField(placeholder: "Search repositories", text: $_query)
	}

	private var _customSourceCard: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 10) {
				Image(systemName: "link.badge.plus")
					.font(.system(size: 18, weight: .semibold))
				Text("Add a Source")
					.font(.system(size: 17, weight: .semibold, design: .rounded))
				Spacer()
				if _isAddingCustomSource { BSSpinner(size: 17, lineWidth: 2) }
			}
			Text("Paste an AltStore-compatible repository URL to add it directly.")
				.font(.system(size: 13))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			HStack(spacing: 10) {
				TextField("https://example.com/source.json", text: $_customSourceURL)
					.keyboardType(.URL)
					.textContentType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.font(.system(size: 13))
					.padding(.horizontal, 12)
					.padding(.vertical, 12)
					.background(Color(uiColor: .secondarySystemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
					.submitLabel(.go)
					.onSubmit(_addCustomSource)
				Button(action: _addCustomSource) {
					Image(systemName: "arrow.up.right")
						.font(.system(size: 15, weight: .bold))
						.frame(width: 44, height: 44)
						.bsGlassCircle(interactive: true)
				}
				.buttonStyle(.plain)
				.disabled(_customSourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || _isAddingCustomSource || _isAdding)
				.opacity(_customSourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || _isAddingCustomSource || _isAdding ? 0.45 : 1)
				.accessibilityLabel("Add custom source URL")
			}
		}
		.padding(WSSpacing.cardPadding)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsGlass(cornerRadius: 24)
	}

	@MainActor
	private func _addCustomSource() {
		let address = _customSourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !address.isEmpty, !_isAddingCustomSource, !_isAdding else { return }
		guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else {
			_errorMessage = "Enter a valid http or https repository URL."
			return
		}
		BSHaptics.tap()
		_isAddingCustomSource = true
		let fetch = NBFetchService()
		fetch.fetch(from: url) { (result: Result<ASRepository, Error>) in
			DispatchQueue.main.async {
				_isAddingCustomSource = false
				switch result {
				case .failure(let error):
					_errorMessage = error.localizedDescription
				case .success(let repository):
					let identifier = repository.id ?? url.absoluteString
					guard !Storage.shared.sourceExists(identifier) else {
						_errorMessage = "This repository has already been added."
						return
					}
					Storage.shared.addSource(url, repository: repository, id: identifier) { error in
						if let error {
							_errorMessage = error.localizedDescription
						} else {
							_customSourceURL = ""
							_infoMessage = "Repository added to your Sources."
							BSHaptics.success()
						}
					}
				}
			}
		}
	}

	private var _sourcesSection: some View {
		let storedIdentifiers = _storedIdentifiers
		return VStack(alignment: .leading, spacing: 10) {
				HStack {
					Text("SOURCE CATALOGUE").font(BSStore.eyebrowFont).foregroundStyle(BSStore.secondary)
					Spacer()
					Button {
						BSHaptics.tap()
						Task { await _loadCandidates(force: true) }
					} label: {
						Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
					}.accessibilityLabel("Refresh repositories").disabled(_isLoading)
					Button(_selectedURLs.count == _availableCandidates.count && !_availableCandidates.isEmpty ? "Deselect ready" : "Select ready") {
					BSHaptics.tap()
					if _selectedURLs.count == _availableCandidates.count && !_availableCandidates.isEmpty { _selectedURLs.removeAll() }
					else { _selectedURLs = Set(_availableCandidates.map(\.id)) }
					}.font(.caption.weight(.medium)).disabled(_availableCandidates.isEmpty || _isLoading)
			}
			LazyVStack(spacing: 0) {
				ForEach(Array(_visibleDefinitions.enumerated()), id: \.element.id) { index, definition in
					_sourceRow(definition, storedIdentifiers: storedIdentifiers)
					if index < _visibleDefinitions.count - 1 {
						Rectangle()
							.fill(BS.strokeSoft.opacity(0.5))
							.frame(height: 0.5)
							.padding(.leading, WSSpacing.cardPadding)
					}
				}
			}
			.bsCard()
			if !_isLoading && _hasRefreshErrors {
				Button {
					BSHaptics.tap()
					Task { await _loadCandidates(force: true) }
				} label: {
					Label("Retry failed refreshes", systemImage: "arrow.clockwise").font(.subheadline.weight(.medium))
				}.frame(maxWidth: .infinity, alignment: .center)
			}
		}
	}

	@ViewBuilder
	private func _sourceRow(_ definition: SourceDefinition, storedIdentifiers: Set<String>) -> some View {
		let state = _states[definition.id]
		let candidate = _candidate(in: state)
		let alreadyAdded = _storedURLKeys.contains(BuiltInSourceCatalog.urlKey(definition.urlString)) || (candidate.map { storedIdentifiers.contains($0.storageID) } ?? false)
		HStack(alignment: .top, spacing: 12) {
			SourceRepositoryIcon(
				primaryURL: candidate?.repository.iconURL,
				fallbackURL: candidate?.repository.apps.first?.iconURL,
				kind: definition.kind.rawValue
			)
			VStack(alignment: .leading, spacing: 5) {
				Text(definition.name)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(BS.onSurface)
					.fixedSize(horizontal: false, vertical: true)
				VStack(alignment: .leading, spacing: 4) {
					Text(definition.kind.rawValue)
						.font(.caption.weight(.medium))
						.foregroundStyle(definition.kind == .jailbreak ? BS.warning : BS.accentText)
					if let candidate {
						Text("· \(candidate.repository.apps.count) apps")
							.font(.caption).foregroundStyle(.secondary)
					}
				}
				Text(definition.note).font(.footnote).foregroundStyle(BSStore.secondary)
					.fixedSize(horizontal: false, vertical: true)
				Text(verbatim: definition.urlString).font(.system(.caption, design: .monospaced))
					.foregroundStyle(BSStore.secondary).textSelection(.enabled)
					.fixedSize(horizontal: false, vertical: true)
				VStack(alignment: .leading, spacing: 6) {
					if _inFlightURLs.contains(definition.id) {
						BSSpinner(size: 13, lineWidth: 1.8)
						Text(candidate == nil ? "Checking feed…" : "Refreshing saved feed…")
							.font(.caption).foregroundStyle(.secondary)
					} else if candidate != nil {
						if case .stale(_, let error) = state {
							Label("Using saved feed; refresh failed", systemImage: "exclamationmark.triangle.fill")
								.font(.caption.weight(.medium)).foregroundStyle(BS.warning)
							Text(error).font(.caption2).foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
						} else {
							Label(alreadyAdded ? "Already added" : "Valid AltSource feed",
								  systemImage: alreadyAdded ? "checkmark.circle.fill" : "checkmark.circle")
								.font(.caption.weight(.medium))
								.foregroundStyle(alreadyAdded ? .secondary : BS.success)
							if definition.isBuiltIn {
								Text("Official").font(.caption.weight(.bold)).foregroundStyle(BS.accentText)
							}
						}
					} else if case .failed(let message) = state {
						Label("Could not validate", systemImage: "exclamationmark.triangle.fill")
							.font(.caption.weight(.medium)).foregroundStyle(BS.warning)
						Text(message).font(.caption2).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					} else {
						Text("Waiting to check").font(.caption).foregroundStyle(.secondary)
					}
				}
				.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if let candidate, !alreadyAdded {
				Button {
					BSHaptics.tap()
					if !_selectedURLs.insert(candidate.id).inserted { _selectedURLs.remove(candidate.id) }
				} label: {
					Image(systemName: _selectedURLs.contains(candidate.id) ? "checkmark.circle.fill" : "plus.circle")
						.font(.system(size: 24)).foregroundStyle(BSStore.blue)
				}.buttonStyle(.plain)
					.accessibilityLabel(_selectedURLs.contains(candidate.id) ? "Deselect \(definition.name)" : "Select \(definition.name)")
			} else if alreadyAdded {
				Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(.secondary)
			} else if case .failed = state {
				Button {
					BSHaptics.tap()
					Task { await _loadCandidates(force: true, only: [definition.id]) }
				} label: {
					Image(systemName: "arrow.clockwise.circle").font(.system(size: 22)).foregroundStyle(BSStore.blue)
				}.buttonStyle(.plain).accessibilityLabel("Retry \(definition.name)").disabled(_isLoading)
			}
		}
		.padding(14)
	}

	@MainActor
	private func _loadCandidates(force: Bool = false, only identifiers: Set<String>? = nil) async {
		guard !_isLoading else { return }
		_isLoading = true
		defer { _isLoading = false }

		// Reserve all URLs before suspending. Retry and view re-entry cannot race
		// another check because this is the single coordinator for feed requests.
		let pending = _definitions.filter { definition in
			if let identifiers, !identifiers.contains(definition.id) { return false }
			guard !_inFlightURLs.contains(definition.id) else { return false }
			if force || _states[definition.id] == nil { return true }
			if case .checking = _states[definition.id] { return true }
			return false
		}
		guard !pending.isEmpty else { return }
		for definition in pending {
			_inFlightURLs.insert(definition.id)
			if _candidate(in: _states[definition.id]) == nil {
				_states[definition.id] = .checking
			}
		}
		defer { pending.forEach { _inFlightURLs.remove($0.id) } }

		// Hydrate last-known-good data before refreshing. Existing successful rows
		// are retained during refresh and remain selectable if the request fails.
			for definition in pending where _candidate(in: _states[definition.id]) == nil {
				if let repository = await SourceFeedLoader.shared.cachedRepository(for: definition.urlString) {
					guard !Task.isCancelled else { return }
					_states[definition.id] = .ready(RepositoryCandidate(definition: definition, repository: repository))
				}
			}

			// Cached feeds are already visible and selectable. Revalidate only stale
			// snapshots during normal Hub entry; an explicit retry remains forced.
			var refreshPending: [SourceDefinition] = []
			for definition in pending {
				let fresh = await SourceFeedLoader.shared.isFreshRepository(for: definition.urlString)
				if !force, _candidate(in: _states[definition.id]) != nil, fresh {
					_inFlightURLs.remove(definition.id)
				} else {
					refreshPending.append(definition)
				}
			}
			guard !refreshPending.isEmpty else { return }

			await withTaskGroup(of: SourceFetchResult.self) { group in
				var nextIndex = 0
				for definition in refreshPending.prefix(SourceFeedLoader.maxConcurrentRequests) {
				group.addTask {
					let result = await SourceFeedLoader.shared.fetch(from: definition.urlString)
					return SourceFetchResult(definition: definition, result: result)
				}
				nextIndex += 1
			}
				while let fetched = await group.next() {
					guard !Task.isCancelled else { group.cancelAll(); return }
					if case .failure(let error) = fetched.result,
						let fetchError = error as? NBFetchService.NBFetchServiceError,
						case .httpError(let statusCode, _) = fetchError,
						RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: statusCode) {
						await SourceFeedLoader.shared.removeCachedRepository(for: fetched.definition.urlString)
					}
					_apply(fetched)
					if nextIndex < refreshPending.count {
						let definition = refreshPending[nextIndex]
					nextIndex += 1
					group.addTask {
						let result = await SourceFeedLoader.shared.fetch(from: definition.urlString)
						return SourceFetchResult(definition: definition, result: result)
					}
				}
			}
		}
	}

	@MainActor
	private func _apply(_ fetched: SourceFetchResult) {
		switch fetched.result {
		case .success(let repository):
			_states[fetched.definition.id] = .ready(RepositoryCandidate(definition: fetched.definition, repository: repository))
			if let iconURL = repository.currentIconURL { BSRepositoryArtworkCache.warm(iconURL) }
			case .failure(let error):
				if let fetchError = error as? NBFetchService.NBFetchServiceError,
					case .httpError(let statusCode, _) = fetchError,
					RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: statusCode) {
					_states[fetched.definition.id] = .failed(error.localizedDescription)
				} else if let candidate = _candidate(in: _states[fetched.definition.id]) {
				_states[fetched.definition.id] = .stale(candidate, error.localizedDescription)
			} else {
				_states[fetched.definition.id] = .failed(error.localizedDescription)
			}
			Logger.misc.error("Source Hub feed failed \(fetched.definition.urlString, privacy: .public): \(error.localizedDescription, privacy: .public)")
		}
	}

	@MainActor
	private func _addSelected() {
		let selected = _availableCandidates.filter { _selectedURLs.contains($0.id) }
		guard !selected.isEmpty else { return }
		let previouslyStored = _storedIdentifiers
		_isAdding = true
		let repos = Dictionary(selected.compactMap { candidate -> (URL, ASRepository)? in
			guard let url = candidate.definition.url else { return nil }
			var repository = candidate.repository
			if repository.iconURL == nil, let fallbackIcon = candidate.iconURL {
				repository.iconURL = fallbackIcon
			}
			return (url, repository)
		}, uniquingKeysWith: { first, _ in first })
		Storage.shared.addSources(repos: repos) { error in
			_isAdding = false
			if let error { _errorMessage = error.localizedDescription; return }
			let added = Set(selected.map(\.storageID).filter { !previouslyStored.contains($0) }).count
			_selectedURLs.removeAll()
			_infoMessage = added == 1 ? "Repository added to your Sources." : "\(added) repositories are now in your Sources list."
		}
	}
}

/// Repository logos use the repository's declared icon first and only fall
/// back to the first app's own icon when the repository doesn't declare one or
/// the image fails to load. URLs are sourced only from the decoded feed.
private struct SourceRepositoryIcon: View {
	let primaryURL: URL?
	let fallbackURL: URL?
	let kind: String

	@State private var _failedURLs = Set<URL>()

	private var activeURL: URL? {
		if let primaryURL, !_failedURLs.contains(primaryURL) { return primaryURL }
		if let fallbackURL, !_failedURLs.contains(fallbackURL) { return fallbackURL }
		return nil
	}

	var body: some View {
		Group {
			if let activeURL {
				LazyImage(url: activeURL) { state in
					if let image = state.image {
						image.resizable().scaledToFill()
					} else {
						placeholder
							.onChange(of: state.error != nil) { failed in
								if failed { _failedURLs.insert(activeURL) }
							}
					}
				}
			} else {
				placeholder
			}
		}
		.frame(width: 48, height: 48)
		.clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(48), style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: BS.iconRadius(48), style: .continuous).strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5))
		.accessibilityHidden(true)
	}

	private var placeholder: some View {
		ZStack {
			RoundedRectangle(cornerRadius: BS.iconRadius(48), style: .continuous).fill(BS.cardFillFaded)
			Image(systemName: kind == "Jailbreak / package manager" ? "wrench.and.screwdriver" : kind == "Signing app" ? "signature" : "square.stack.3d.up")
				.font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
		}
	}
}

/// Performs network I/O, feed decoding and disk-cache operations away from the
/// SwiftUI main actor. Only successful, decodable feeds are written to disk.
actor SourceFeedLoader {
	static let shared = SourceFeedLoader()
	static let maxConcurrentRequests = 8
	private static let requestTimeout: TimeInterval = 20
	private static let resourceTimeout: TimeInterval = 45
	private let session: URLSession
	private struct CachedFeed: Sendable {
		let repository: ASRepository
		var data: Data?
		var etag: String?
		var lastModified: String?
	}
	// Validators live with their actual decoded body; clears/retirements invalidate both.
	// Disk caches remain plain feeds, so a new process first revalidates with a full GET.
	private var memoryCache: [String: CachedFeed] = [:]
	private static let bodyByteLimit = 24 * 1024 * 1024
	private var retainedBodyBytes = 0
	private var bodyRecency: [String] = []

	private func touchBody(for key: String) {
		guard memoryCache[key]?.data != nil else { return }
		bodyRecency.removeAll { $0 == key }
		bodyRecency.append(key)
	}

	private func retain(_ cached: CachedFeed, for key: String) {
		retainedBodyBytes -= memoryCache[key]?.data?.count ?? 0
		bodyRecency.removeAll { $0 == key }
		var stored = cached
		if let data = stored.data, data.count <= Self.bodyByteLimit {
			while retainedBodyBytes + data.count > Self.bodyByteLimit, !bodyRecency.isEmpty {
				let oldest = bodyRecency.removeFirst()
				retainedBodyBytes -= memoryCache[oldest]?.data?.count ?? 0
				memoryCache[oldest]?.data = nil
				memoryCache[oldest]?.etag = nil
				memoryCache[oldest]?.lastModified = nil
			}
			retainedBodyBytes += data.count
			bodyRecency.append(key)
		} else {
			stored.data = nil
			stored.etag = nil
			stored.lastModified = nil
		}
		// Evict raw bytes and their validators together, retaining decoded offline data.
		memoryCache[key] = stored
	}
	private let cacheDirectory: URL
	private let legacyCacheDirectory: URL
	// Only short file operations share the clear/write ordering queue. A large
	// offline decode must not block a completed network feed (or vice versa).
	private let diskQueue = DispatchQueue(label: "BatSign.SourceFeedCache", qos: .utility)
	private let cacheDecodeQueue = DispatchQueue(label: "BatSign.SourceFeedCache.Decode", qos: .utility)
	private let networkDecodeQueue = DispatchQueue(label: "BatSign.SourceFeedNetwork.Decode", qos: .userInitiated)
	private var cacheGeneration: UInt64 = 0
	private var sourceGenerations: [String: UInt64] = [:]
	private var requests: [String: Task<Result<ASRepository, Error>, Never>] = [:]
	private var activeRequests = 0
	private var requestWaiters: [CheckedContinuation<Void, Never>] = []

	init(session: URLSession? = nil, cacheDirectory: URL? = nil, legacyCacheDirectory: URL? = nil) {
		if let session { self.session = session }
		else {
			let configuration = URLSessionConfiguration.ephemeral
			configuration.timeoutIntervalForRequest = Self.requestTimeout
			configuration.timeoutIntervalForResource = Self.resourceTimeout
			configuration.httpMaximumConnectionsPerHost = Self.maxConcurrentRequests
			self.session = URLSession(configuration: configuration)
		}
		self.legacyCacheDirectory = legacyCacheDirectory ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
			.appendingPathComponent("SourcesHubFeeds", isDirectory: true)
		self.cacheDirectory = cacheDirectory ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
			.appendingPathComponent("BatSign/SourceFeeds", isDirectory: true)
	}

	private var keepsOffline: Bool {
		UserDefaults.standard.object(forKey: "BatSign.sources.keepOffline") as? Bool ?? true
	}

	/// Actor-isolated enqueue happens before suspension. File operations accepted
	/// before a clear finish before its deletion; stale work is never enqueued later.
	private func onDisk<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
		await withCheckedContinuation { continuation in
			diskQueue.async { continuation.resume(returning: work()) }
		}
	}

	func cacheSize() async -> Int64 {
		let directories = [cacheDirectory, legacyCacheDirectory]
		return await onDisk {
			directories.reduce(Int64(0)) { total, directory in
				let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
				return total + files.filter { $0.pathExtension == "json" }.reduce(Int64(0)) {
					$0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
				}
			}
		}
	}

	func clearCache() async {
		cacheGeneration &+= 1
		memoryCache.removeAll()
		retainedBodyBytes = 0
		bodyRecency.removeAll()
		let directories = [cacheDirectory, legacyCacheDirectory]
		await onDisk {
			for directory in directories {
				let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
				for file in files where file.pathExtension == "json" && file.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
					try? FileManager.default.removeItem(at: file)
				}
			}
		}
	}

	func cachedRepository(for urlString: String) async -> ASRepository? {
		guard keepsOffline else { return nil }
		if let cached = memoryCache[urlString] { touchBody(for: urlString); return cached.repository }
		let generation = cacheGeneration, sourceGeneration = sourceGenerations[urlString, default: 0]
		let currentURL = cacheURL(for: urlString)
		let legacyURL = legacyCacheDirectory.appendingPathComponent(currentURL.lastPathComponent)
		let data: Data? = await onDisk {
			let current = try? Data(contentsOf: currentURL)
			guard let data = current ?? (try? Data(contentsOf: legacyURL)) else { return nil }
			if current == nil {
				try? FileManager.default.createDirectory(at: currentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
				try? data.write(to: currentURL, options: .atomic)
			}
			return data
		}
		guard generation == cacheGeneration, sourceGeneration == sourceGenerations[urlString, default: 0], keepsOffline else { return nil }
		let cached: CachedFeed? = await withCheckedContinuation { continuation in
			cacheDecodeQueue.async {
				guard let data, let decoded = try? JSONDecoder().decode(ASRepository.self, from: data) else {
					continuation.resume(returning: nil)
					return
				}
				continuation.resume(returning: CachedFeed(repository: decoded, data: data))
			}
		}
		guard generation == cacheGeneration, sourceGeneration == sourceGenerations[urlString, default: 0], keepsOffline else { return nil }
		// Another hydration/network completion may have won while disk work ran.
		if let existing = memoryCache[urlString] { touchBody(for: urlString); return existing.repository }
		if let cached { retain(cached, for: urlString) }
		return cached?.repository
	}

	func isFreshRepository(for urlString: String) async -> Bool {
		let generation = cacheGeneration, sourceGeneration = sourceGenerations[urlString, default: 0]
		let path = cacheURL(for: urlString)
		let modifiedAt: Date? = await onDisk {
			(try? FileManager.default.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date
		}
		guard generation == cacheGeneration, sourceGeneration == sourceGenerations[urlString, default: 0] else { return false }
		return !RepositoryRefreshPolicy.shouldRefresh(cachedAt: modifiedAt)
	}

	func removeCachedRepository(for urlString: String) async {
		sourceGenerations[urlString, default: 0] &+= 1
		retainedBodyBytes -= memoryCache.removeValue(forKey: urlString)?.data?.count ?? 0
		bodyRecency.removeAll { $0 == urlString }
		let currentURL = cacheURL(for: urlString)
		let legacyURL = legacyCacheDirectory.appendingPathComponent(currentURL.lastPathComponent)
		await onDisk {
			try? FileManager.default.removeItem(at: currentURL)
			try? FileManager.default.removeItem(at: legacyURL)
		}
	}

	func fetch(from urlString: String) async -> Result<ASRepository, Error> {
		if let request = requests[urlString] { return await request.value }
		guard let url = URL(string: urlString), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
			return .failure(NBFetchService.NBFetchServiceError.invalidURL)
		}
		// Capture before *any* suspension, including the shared request queue.
		let generation = cacheGeneration, sourceGeneration = sourceGenerations[urlString, default: 0]
		let request = Task {
			let result = await self.load(url, key: urlString, generation: generation, sourceGeneration: sourceGeneration)
			self.requests.removeValue(forKey: urlString)
			return result
		}
		requests[urlString] = request
		// A view's cancellation cannot cancel work borrowed by another surface.
		return await request.value
	}

	private func acquireRequest() async {
		if activeRequests < Self.maxConcurrentRequests { activeRequests += 1; return }
		await withCheckedContinuation { requestWaiters.append($0) }
	}

	private func releaseRequest() {
		if requestWaiters.isEmpty { activeRequests -= 1 }
		else { requestWaiters.removeFirst().resume() }
	}

	private func download(_ request: URLRequest) async throws -> (Data, URLResponse) {
		await acquireRequest()
		defer { releaseRequest() }
		return try await session.data(for: request)
	}

	private func load(_ url: URL, key: String, generation: UInt64, sourceGeneration: UInt64) async -> Result<ASRepository, Error> {
		var request = URLRequest(url: url)
		request.timeoutInterval = Self.requestTimeout
		request.cachePolicy = .reloadIgnoringLocalCacheData
		let previous = keepsOffline && generation == cacheGeneration && sourceGeneration == sourceGenerations[key, default: 0] ? memoryCache[key] : nil
		if let previous, previous.data != nil {
			touchBody(for: key)
			request.setValue(previous.etag, forHTTPHeaderField: "If-None-Match")
			request.setValue(previous.lastModified, forHTTPHeaderField: "If-Modified-Since")
		}
		let data: Data
		let response: URLResponse
		do { (data, response) = try await download(request) }
		catch { return .failure(NBFetchService.NBFetchServiceError.networkError(error)) }
		let http = response as? HTTPURLResponse
		let notModified = http?.statusCode == 304
		if let http, !(200...299).contains(http.statusCode) && !notModified {
			return .failure(NBFetchService.NBFetchServiceError.httpError(statusCode: http.statusCode, url: http.url ?? url))
		}
		// A 304 is usable only with the exact body retained for this request.
		guard !notModified || previous?.data != nil else {
			return .failure(NBFetchService.NBFetchServiceError.noData)
		}
		guard notModified || !data.isEmpty else { return .failure(NBFetchService.NBFetchServiceError.noData) }
		let decoded: Result<(CachedFeed, Bool), Error> = await withCheckedContinuation { continuation in
			networkDecodeQueue.async {
				if var previous, previous.data != nil, notModified || previous.data == data {
					previous.etag = http?.value(forHTTPHeaderField: "ETag") ?? (notModified ? previous.etag : nil)
					previous.lastModified = http?.value(forHTTPHeaderField: "Last-Modified") ?? (notModified ? previous.lastModified : nil)
					continuation.resume(returning: .success((previous, true)))
					return
				}
				do {
					let repository = try JSONDecoder().decode(ASRepository.self, from: data)
					continuation.resume(returning: .success((CachedFeed(repository: repository, data: data, etag: http?.value(forHTTPHeaderField: "ETag"), lastModified: http?.value(forHTTPHeaderField: "Last-Modified")), false)))
				} catch { continuation.resume(returning: .failure(NBFetchService.NBFetchServiceError.parsingError(error))) }
			}
		}
		guard case .success(let (cached, unchanged)) = decoded else {
			return decoded.map { $0.0.repository }
		}
		guard generation == cacheGeneration, sourceGeneration == sourceGenerations[key, default: 0], keepsOffline else { return .success(cached.repository) }
		retain(cached, for: key)
		let destination = cacheURL(for: key)
		await onDisk {
			do {
				if unchanged, FileManager.default.fileExists(atPath: destination.path) {
					try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
				} else {
					try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
					try cached.data?.write(to: destination, options: .atomic)
				}
			} catch {
				Logger.misc.error("Source cache write failed")
			}
		}
		// Clear/retire may have run during disk I/O; their queued deletion wins.
		// Never repopulate memory after that suspension.
		return .success(cached.repository)
	}

	private func cacheURL(for urlString: String) -> URL {
		let digest = SHA256.hash(data: Data(urlString.utf8))
			.map { String(format: "%02x", $0) }
			.joined()
		return cacheDirectory.appendingPathComponent(digest).appendingPathExtension("json")
	}
}

/// Uses the same Nuke memory and disk caches as the rest of the app, so source
/// logos fetched once are available immediately on subsequent Hub openings.
enum BSRepositoryArtworkCache {
	private static let prefetcher = ImagePrefetcher(pipeline: .shared, destination: .diskCache, maxConcurrentRequestCount: 4)
	static func warm(_ url: URL) { prefetcher.startPrefetching(with: [url]) }
}
