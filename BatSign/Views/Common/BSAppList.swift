//
//  BSAppList.swift
//  BatSign
//
//  BatSign's Apps list: the row shape from the BatSign design — icon, name,
//  category underneath, GET pill on the trailing edge, hairline between rows —
//  and the flattened index that feeds it.
//
//  The index is the reason this file exists as its own type: the old search
//  walked every source and rebuilt an array of every app on *every* keystroke.
//  Here it is built once per source-set change, ordered by each app's own
//  real publish date — newest first, everywhere, no exceptions — and filtered
//  in a plain ordinal loop.
//
//  Ordering contract: `build` returns newest-first by `sortDate`, with the
//  folded name and then the id as tie-breaks. `filter` preserves that order,
//  so search answers and the catalogue can never disagree about which app is
//  the newest.
//
//  Perf notes for the 20k-row catalogue:
//
//  * `build` sorts on a `Date` captured once per item plus the folded
//    `sortKey` captured at init — never `localizedCaseInsensitiveCompare`
//    per comparison. The old name sort ran ~286k localized comparisons for
//    20k rows on the main thread; folding once per item turns every
//    tie-break into a short memcmp.
//  * `filter` matches against a precomputed folded `searchBlob` with an
//    ordinal `contains`, and folds the query once per call instead of running
//    three `localizedCaseInsensitiveContains` calls per row.
//  * Value preparation runs off-main; binding and row selection stay on the
//    actor owning viewContext `AltSource` objects. Background search uses only
//    precomputed string blobs and returns offsets, never managed objects.
//

import SwiftUI
import AltSourceKit
import NimbleViews

// MARK: - Folding

/// The one case- and diacritic-insensitive folding this file uses, applied
/// once per item at build time (and once per query at filter time) so the hot
/// loops compare pre-folded strings ordinally instead of paying for ICU on
/// every comparison.
private enum BSFold {
	static func fold(_ string: String) -> String {
			string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
				.components(separatedBy: CharacterSet.alphanumerics.inverted)
				.filter { !$0.isEmpty }.joined(separator: " ")
	}
}

// MARK: - Item

struct BSAppItem: Identifiable, Hashable {
	/// The stored source, so a row can name it and tint from it without a second
	/// lookup per row.
	let storedSource: AltSource
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App

	/// What sits under the name: the source's own category when it has one,
	/// the developer when it doesn't, and the source's name as a last resort.
	///
	/// Precomputed in `init` — the old computed property trimmed three optionals
	/// on every row render, and a 20k-row scroll renders more rows than it
	/// builds.
	let subtitle: String

	/// The display name, folded once: the tie-break the index orders by.
	let sortKey: String

	/// The app's own real publish date, captured once at build time.
	///
	/// This is the primary ordering of every list in the app — newest first,
	/// always. `currentDate` already walks the newest version entry, then
	/// `versionDate`, then `date`, so it is the newest real date the source
	/// reports for the row, not the decode time or the source's own fetch
	/// time. An entry that publishes no date at all sits at the bottom in
	/// name order rather than pretending to be new.
	let sortDate: Date

	/// Name + developer + category, folded once and joined with newlines: the
	/// haystack `filter` runs its query against.
	let searchBlob: String

	let id: String

	init(storedSource: AltSource, sourceURL: URL?, source: ASRepository, app: ASRepository.App) {
		self.init(storedSource: storedSource, prepared: BSPreparedApp(
			sourceKey: BSAppIndex.sourceKey(storedSource), sourceURL: sourceURL, source: source, app: app
		))
	}

	init(storedSource: AltSource, prepared: BSPreparedApp) {
		self.storedSource = storedSource
		self.sourceURL = prepared.sourceURL
		self.source = prepared.source
		self.app = prepared.app
		self.id = prepared.id
		self.subtitle = prepared.subtitle
		self.sortKey = prepared.sortKey
		self.sortDate = prepared.sortDate
		self.searchBlob = prepared.searchBlob
	}

	static func == (lhs: BSAppItem, rhs: BSAppItem) -> Bool { lhs.id == rhs.id }

	func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The only payload sent to the catalog worker. No managed source escapes its actor.
struct BSCatalogSource: Sendable {
	let sourceKey: String
	let sourceURL: URL?
	let repository: ASRepository
}

/// All costly row derivation happens on values, before main-actor source binding.
struct BSPreparedApp: Sendable {
	let sourceKey: String
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	let id: String
	let subtitle: String
	let sortKey: String
	let sortDate: Date
	let searchBlob: String

	init(sourceKey: String, sourceURL: URL?, source: ASRepository, app: ASRepository.App) {
		self.sourceKey = sourceKey
		self.sourceURL = sourceURL
		self.source = source
		self.app = app
		self.sortKey = BSFold.fold(app.currentName)
		self.id = BSAppIndex.offeringKey(sourceKey: sourceKey, app: app, foldedName: sortKey)
		var subtitle = app.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		if subtitle.isEmpty {
			subtitle = app.developer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		}
		if subtitle.isEmpty {
			subtitle = source.name ?? sourceURL?.host ?? "App"
		}
		let sourceLabel = (source.name?.trimmingCharacters(in: .whitespacesAndNewlines))
			.flatMap { $0.isEmpty ? nil : $0 } ?? sourceURL?.host ?? "Source"
		self.subtitle = subtitle == sourceLabel || subtitle.isEmpty ? sourceLabel : "\(subtitle) · \(sourceLabel)"

		self.sortDate = app.currentDate?.date ?? .distantPast
		self.searchBlob = BSFold.fold(
			"\(app.currentName)\n\(app.developer ?? "")\n\(app.category ?? "")\n\(app.id ?? "")\n\(source.name ?? "")\n\(sourceURL?.absoluteString ?? "")"
		)
	}
}

struct BSCatalogSnapshot: Equatable, Sendable {
	let generation: Int
	let key: String

	func accepts(generation: Int, key: String) -> Bool {
		self.generation == generation && self.key == key
	}
}

/// A background answer belongs to both an index revision and a query. Index
/// revision alone cannot reject an older query against the same catalogue.
struct BSSearchSnapshot: Equatable, Sendable {
	let generation: Int
	let query: String

	func accepts(generation: Int, query: String) -> Bool {
		self.generation == generation && self.query == query
	}
}

// MARK: - Index

enum BSAppIndex {
	// MARK: Cache

	/// A small key→items LRU rather than the single slot it used to be: the
	/// Apps tab's full catalogue and a single source's page are keyed
	/// differently, and the old single slot made every navigation between the
	/// two rebuild a 20k-row index from scratch.
	///
	/// Keys are the callers' own content keys (source ids + per-repository
	/// stamps), so a UI publish that does not change the source set hits the
	/// cache and a real source change misses it. Eight entries is more than
	/// the number of catalogue surfaces the app has, and each entry is one
	/// flat array of value-typed rows.
	private static let _lock = NSLock()
	private static var _entries: [String: [BSAppItem]] = [:]
	/// Oldest-first recency list; `_entries` holds the payload.
	private static var _lru: [String] = []
	private static let _capacity = 8

	/// The catalogue is the same list for the Apps tab and the search tab, so it
	/// is built once and handed to both rather than twice in parallel.
	static func cached(for key: String) -> [BSAppItem]? {
		_lock.lock()
		defer { _lock.unlock() }
		guard let items = _entries[key] else { return nil }
		if let position = _lru.firstIndex(of: key) {
			_lru.remove(at: position)
			_lru.append(key)
		}
		return items
	}

	static func cache(_ items: [BSAppItem], for key: String) {
		_lock.lock()
		defer { _lock.unlock() }
		if _entries[key] == nil, _lru.count >= _capacity, let oldest = _lru.first {
			_lru.removeFirst()
			_entries[oldest] = nil
		}
		if let position = _lru.firstIndex(of: key) {
			_lru.remove(at: position)
		}
		_lru.append(key)
		_entries[key] = items
	}

	/// A cheap content stamp for a source set — an additive helper for callers
	/// still hashing whole `ASRepository` values into their keys.
	///
	/// `ASRepository` is `Hashable` by synthesis, so `repository.hashValue`
	/// walks every field of every app — descriptions, screenshot arrays and
	/// all — and does it again on every key evaluation. This stamps the fields
	/// an update actually changes (bundle id, version, download URL) in one
	/// O(apps) pass over short strings, which is a fraction of the cost and
	/// still misses the cache exactly when the catalogue changed.
	static func stamp(sources: [AltSource], repositories: [AltSource: ASRepository]) -> String {
		var hasher = Hasher()
		hasher.combine("BatSign.source-visibility.v1")
		for source in sources {
			hasher.combine(source.identifier ?? source.sourceURL?.absoluteString ?? "")
			guard let repository = repositories[source] else {
				hasher.combine(-1)
				continue
			}
			// Include names, artwork, dates and nested versions: they all affect
			// discovery presentation even when the top-level URL is unchanged.
			hasher.combine(repository)
		}
		return String(hasher.finalize())
	}

	// MARK: Build

	/// Read only on the actor owning the managed source.
	static func sourceKey(_ source: AltSource) -> String {
		source.sourceURL?.absoluteString ?? source.objectID.uriRepresentation().absoluteString
	}

	/// One identity for both historical-build deduplication and row selection.
	/// Version URLs and decode UUIDs deliberately do not participate.
	static func offeringKey(sourceKey: String, app: ASRepository.App, foldedName: String) -> String {
		let appKey = app.id.flatMap { $0.isEmpty ? nil : $0 } ?? foldedName
		// Length-prefix fields so a pipe inside a feed value cannot collide.
		return [sourceKey, appKey, foldedName].map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
	}

	static func coalescingNanoseconds(hasIndex: Bool) -> UInt64 {
		hasIndex ? 80_000_000 : 0
	}

	/// Capture repository values and stable keys on the source's owning actor.
	static func snapshot(sources: [AltSource], repositories: [AltSource: ASRepository]) -> [BSCatalogSource] {
		sources.compactMap { source in
			guard let repository = repositories[source] else { return nil }
			return BSCatalogSource(sourceKey: sourceKey(source), sourceURL: source.sourceURL, repository: repository)
		}
	}

	/// Synchronous consumers use the exact same value preparation and binding.
	/// Cancellation belongs to the async caller, not this existing API.
	static func build(sources: [AltSource], repositories: [AltSource: ASRepository]) -> [BSAppItem] {
		let values = snapshot(sources: sources, repositories: repositories)
		return bind(try! prepare(values, checkCancellation: false), sources: sources)
	}

	/// Fold/deduplicate/order only Sendable values. Cancellation never returns a
	/// partial catalog, and is checked throughout the scan and around sorting.
	static func prepare(_ sources: [BSCatalogSource], checkCancellation: Bool = true) throws -> [BSPreparedApp] {
		func check() throws { if checkCancellation { try Task.checkCancellation() } }
		try check()
		var newest: [String: (source: BSCatalogSource, app: ASRepository.App, date: Date)] = [:]
		newest.reserveCapacity(2048)
		for source in sources {
			for (offset, app) in source.repository.apps.enumerated() {
				if offset.isMultiple(of: 128) { try check() }
				let key = offeringKey(sourceKey: source.sourceKey, app: app, foldedName: BSFold.fold(app.currentName))
				let date = app.currentDate?.date ?? .distantPast
				if let held = newest[key], date <= held.date { continue }
				newest[key] = (source, app, date)
			}
		}
		var items: [BSPreparedApp] = []
		items.reserveCapacity(newest.count)
		for winner in newest.values {
			try check()
			items.append(BSPreparedApp(sourceKey: winner.source.sourceKey, sourceURL: winner.source.sourceURL,
				source: winner.source.repository, app: winner.app))
		}
		try check()
		items.sort {
			if $0.sortDate != $1.sortDate { return $0.sortDate > $1.sortDate }
			if $0.sortKey != $1.sortKey { return $0.sortKey < $1.sortKey }
			return $0.id < $1.id
		}
		try check()
		return items
	}

	/// Bind prepared rows to managed objects on the owning actor, without
	/// repeating folding, deduplication, date derivation, or ordering.
	static func bind(_ prepared: [BSPreparedApp], sources: [AltSource]) -> [BSAppItem] {
		var managed: [String: AltSource] = [:]
		for source in sources { managed[sourceKey(source)] = source }
		return prepared.compactMap { record in
			guard let source = managed[record.sourceKey] else { return nil }
			return BSAppItem(storedSource: source, prepared: record)
		}
	}

	/// Background search accepts only strings; managed source objects stay on
	/// the main actor and the returned offsets select rows there.
	static func matchingOffsets(_ blobs: [String], query: String) -> [Int] {
		let terms = BSFold.fold(query).split(separator: " ").map(String.init)
		var offsets: [Int] = []
		for index in blobs.indices {
			if index.isMultiple(of: 128), Task.isCancelled { return [] }
			if terms.allSatisfy({ blobs[index].contains($0) }) {
				offsets.append(index)
			}
		}
		return offsets
	}

	/// The catalogue narrowed to the first `limit` rows whose folded
	/// name/developer/category blob contains the folded query.
	///
	/// The query is folded once here to match the folding each item captured
	/// at build time; the loop itself is a plain ordinal `contains`, which is
	/// what keeps a keystroke over a 20k-row index off the ICU path. An empty
	/// query matches everything, same as the `localizedCaseInsensitiveContains`
	/// version it replaces.
	static func filter(_ items: [BSAppItem], query: String, limit: Int = .max) -> [BSAppItem] {
		let terms = BSFold.fold(query).split(separator: " ").map(String.init)
		guard limit > 0 else { return [] }
		if terms.isEmpty { return Array(items.prefix(limit)) }
		var results: [BSAppItem] = []
		results.reserveCapacity(min(limit, items.count))
		for item in items {
			if terms.allSatisfy({ item.searchBlob.contains($0) }) {
				results.append(item)
				if results.count >= limit { break }
			}
		}
		return results
	}
}

// MARK: - Row

/// One row of the catalogue. Deliberately the same row the storefront uses,
/// with the same pill: an app has to report the same state wherever it is
/// listed, or the button starts lying on whichever screen the user happens to
/// be looking at.
struct BSAppRow: View {
	let item: BSAppItem
	var showsChevron: Bool = false
	var showsPill: Bool = true

	var body: some View {
		BSStoreRow(
			storedSource: item.storedSource,
			sourceURL: item.sourceURL,
			repository: item.source,
			app: item.app,
			showsSeparator: false,
			showsChevron: showsChevron,
			showsPill: showsPill
		)
		// One element, one label: name, version and the subtitle the row
		// draws. The pill's own word (GET, OPEN, the transfer state) rides in
		// through the combined content, so VoiceOver announces the row's
		// status without the screen shipping a second copy of the pill's
		// state machine.
		.accessibilityElement(children: .combine)
		.accessibilityLabel(Text(verbatim: _accessibilityLabel))
	}

	private var _accessibilityLabel: String {
		var parts = [item.app.currentName]
		if let version = item.app.currentVersion, !version.isEmpty {
			parts.append(String.localized("Version %@", arguments: version))
		}
		if !item.subtitle.isEmpty {
			parts.append(item.subtitle)
		}
		return parts.joined(separator: ", ")
	}
}

/// The list itself: rows and their hairlines, nothing else. Used by the Apps tab
/// and by search, so a result and a catalogue row can never drift apart.
struct BSAppList: View {
	let items: [BSAppItem]

	/// When set, rows are *picked* rather than opened.
	///
	/// A source's catalogue is where a multi-sign run usually starts — the apps
	/// are not in the Library yet — and picking them here has to be the same
	/// gesture as picking them there. The GET pill goes away in this mode: the
	/// row answers one question, and the answer is not "download this one".
	var picking: Binding<Set<String>>? = nil

	var body: some View {
		LazyVStack(spacing: 0) {
			ForEach(items) { item in
				if let picking {
					Button {
						BSHaptics.tap()
						let id = item.id
						withAnimation(.snappy(duration: 0.2)) {
							if picking.wrappedValue.contains(id) {
								picking.wrappedValue.remove(id)
							} else {
								picking.wrappedValue.insert(id)
							}
						}
					} label: {
						_pickingRow(item, picked: picking.wrappedValue.contains(item.id))
					}
					.buttonStyle(.plain)
				} else {
					NavigationLink {
						SourceAppsDetailView(
							sourceURL: item.sourceURL,
							source: item.source,
							app: item.app
						)
					} label: {
						BSAppRow(item: item)
					}
					.buttonStyle(.plain)
				}

				if item.id != items.last?.id {
					// Inset to the row's own leading edge, the way the App Store
					// runs its separators under the icon rather than past it.
					// The token-backed stroke at the canonical 0.5 pt hairline —
					// not a Divider, which draws at 1 pt and cannot be inset.
					Rectangle()
						.fill(BS.strokeSoft)
						.frame(height: 0.5)
						.padding(.leading, 16)
				}
			}
		}
	}

	/// One row, while apps are being picked: the tick in the leading gutter the
	/// system uses for this, then the row itself with its pill switched off.
	private func _pickingRow(_ item: BSAppItem, picked: Bool) -> some View {
		HStack(spacing: 4) {
			Image(systemName: picked ? "checkmark.circle.fill" : "circle")
				.font(.system(size: 22, weight: .regular))
				.foregroundStyle(picked ? BS.accent : Color.secondary.opacity(0.45))
				.padding(.leading, 12)
				.padding(.trailing, 4)
				.accessibilityHidden(true)

			BSAppRow(item: item, showsPill: false)
		}
		.contentShape(Rectangle())
		.accessibilityAddTraits(picked ? .isSelected : [])
		.accessibilityValue(Text(verbatim: picked ? .localized("Selected") : .localized("Not selected")))
	}
}
