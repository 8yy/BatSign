//
//  DiscoverView.swift
//  BatSign
//
//  The storefront home, the App Store's Today: one full-width story card after
//  another as the user scrolls — artwork, eyebrow, big title, summary, and the
//  info strip with its own pill.
//
//  The cards are the whole page. There is no second grid and no section of
//  "shortcuts" competing with them, because the App Store's Today is a feed of
//  stories and nothing else — the sources that feed it live on their own tab.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews

struct DiscoverView: View {
	var embeddedQuery: String? = nil
	var embeddedNavigation = false
	var onOpenEmbeddedItem: ((BSAppItem) -> Void)? = nil
	@StateObject private var viewModel = SourcesViewModel.shared
	@State private var _isAddingPresenting = false
	@State private var _isSettingsPresenting = false
	@State private var _isUpdatesPresenting = false
	#if DEBUG
	@State private var _debugPage: BSDebugPage?
	#endif

	/// The feed owns the stack. A card pushes onto this path instead of
	/// carrying a link of its own, which is the only arrangement in which every
	/// card responds — including the ones a lazy stack has recycled.
	@State private var _path = NavigationPath()

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	// MARK: Body

	var body: some View {
		Group {
			if embeddedNavigation {
				_feed
			} else {
				NavigationStack(path: $_path) { _feed }
			}
		}
		.task(id: Array(_sources)) { await viewModel.fetchSources(_sources) }
		#if DEBUG
		.onAppear {
			if CommandLine.arguments.contains("-settings") { _isSettingsPresenting = true }
			_openDebugPageIfAsked()
		}
		#endif
	}

	private var _feed: some View {
		ScrollView {
			LazyVStack(spacing: 18) {
				_masthead().padding(.bottom, 2)
				let cards = _visibleCards
				if cards.isEmpty {
					if !(embeddedQuery ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						VStack(spacing: 12) {
							Image(systemName: "magnifyingglass")
								.font(.system(size: 30, weight: .regular))
							.foregroundStyle(BSStore.tertiary)
							Text("No Matching Apps")
								.font(.system(size: 18, weight: .bold, design: .rounded))
								Text(verbatim: String.localized("No Today stories match ‘%@’.", arguments: (embeddedQuery ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
									.font(.system(size: 14))
									.foregroundStyle(BSStore.secondary)
								.multilineTextAlignment(.center)
								.padding(.horizontal, 24)
						}
						.frame(maxWidth: .infinity).padding(.vertical, 44)
					} else {
						_emptyFeed()
					}
				} else {
					ForEach(cards, id: \.app.currentUniqueId) { card in
						BSStoryCardLink(source: card.source, repository: card.repository, app: card.app) {
							let item = _item(for: card)
							if embeddedNavigation { onOpenEmbeddedItem?(item) } else { _path.append(item) }
						}
					}
				}
			}
			.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
		}
		.background { BSStoreGround() }
		.navigationTitle(embeddedQuery == nil ? "Today" : (embeddedNavigation ? "Today" : ""))
		.navigationBarTitleDisplayMode(.large)
		.toolbar { if !embeddedNavigation { _cornerControls } }
		.refreshable { await viewModel.fetchSources(_sources, refresh: true) }
		.sheet(isPresented: $_isAddingPresenting) { SourcesAddView().bsLiquidGlassSheet() }
		.sheet(isPresented: $_isSettingsPresenting) { SettingsView().bsLiquidGlassSheet() }
		.sheet(isPresented: $_isUpdatesPresenting) { NavigationStack { UpdatesView() }.bsLiquidGlassSheet() }
		#if DEBUG
		.sheet(item: $_debugPage) { page in
			NavigationStack {
				SourceAppsDetailView(sourceURL: page.sourceURL, source: page.repository, app: page.app)
		}
			.bsLiquidGlassSheet()
		}
		#endif
	}
	}

#if DEBUG
// MARK: - Debug page

extension DiscoverView {
	/// An app page opened by `-apppage`, so the bar's own action pill can be
	/// looked at without a finger.
	///
	/// The normal app-page header is shown here. Scroll the page to verify that
	/// its icon and GET action move into the navigation bar only after the
	/// content header has left the screen.
	struct BSDebugPage: Identifiable {
		let id = UUID()
		let sourceURL: URL?
		let repository: ASRepository
		let app: ASRepository.App
	}

	/// `-apppage <bundle id>`, retried while the sources are still loading: the
	/// repositories arrive asynchronously, and a hook that only worked when it
	/// raced the network is a hook that fails half the time.
	func _openDebugPageIfAsked() {
		guard let index = CommandLine.arguments.firstIndex(of: "-apppage"),
		      CommandLine.arguments.count > index + 1 else { return }
		let wanted = CommandLine.arguments[index + 1]

		Task { @MainActor in
			for _ in 0..<15 {
				for source in _sources {
					guard let repository = viewModel.sources[source] else { continue }
					guard let app = repository.apps.first(where: { $0.id == wanted }) else { continue }
					_debugPage = BSDebugPage(
						sourceURL: source.sourceURL,
						repository: repository,
						app: app
					)
					return
				}
				try? await Task.sleep(nanoseconds: 1_000_000_000)
		}
		}
	}
}
#endif

// MARK: - Masthead

extension DiscoverView {
	/// Today's two corner controls: Updates and Settings, as two buttons.
	///
	/// They used to be two adjacent toolbar items, and on iOS 26 the toolbar
	/// draws *one* shared Liquid Glass capsule around adjacent items — measured
	/// on the simulator, the two of them came out as a single 128 pt button with
	/// two glyphs in it, where Sources' lone "+" is a 46 pt circle. The shared
	/// surface is therefore switched off for this position and each control
	/// draws its own circle, which is the same circle this app has always drawn
	/// below iOS 26. Both live in one item so the gap between them is a number
	/// this file chooses rather than one the system decides.
	@ToolbarContentBuilder
	private var _cornerControls: some ToolbarContent {
		if #available(iOS 26.0, *) {
			ToolbarItem(placement: .topBarTrailing) {
				_cornerRow
			}
			.sharedBackgroundVisibility(.hidden)
		} else {
			ToolbarItem(placement: .topBarTrailing) {
				_cornerRow
			}
		}
	}

	private var _cornerRow: some View {
		HStack(spacing: 10) {
			BSCornerButton(glyph: .swap, label: "Updates", standalone: true) {
				_isUpdatesPresenting = true
			}
			BSCornerButton(glyph: .gear, label: "Settings", standalone: true) {
				_isSettingsPresenting = true
			}
		}
	}

	/// The date the feed is signed with. The title itself is the navigation
	/// bar's, so this screen collapses and pushes exactly like the Apps tab
	/// does; the corner controls live in the toolbar for the same reason.
	/// Settings is not a tab in the bar — it opens from here, which is why this
	/// is the only screen in the app with a gear on it.
	private func _masthead() -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
				.font(BSStore.eyebrowFont)
				.foregroundStyle(BSStore.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

// MARK: - Feed

extension DiscoverView {
	/// A card, in the shape the catalogue pushes: the same value the Apps tab
	/// and search use, so a page opened from Today is the page opened from
	/// anywhere else.
	private func _item(
		for card: (source: AltSource, repository: ASRepository, app: ASRepository.App)
	) -> BSAppItem {
		BSAppItem(
			storedSource: card.source,
			sourceURL: card.source.sourceURL,
			source: card.repository,
			app: card.app
		)
	}

	/// The day's stories, newest first: every entry deduplicated to one story
	/// per bundle id and then ordered by the app's own real publish date, so
	/// the top of Today is genuinely the latest release across every source
	/// rather than whatever the sources happened to be named.
	///
	/// A feed, not a shelf — but also a finite one. Today is a set of stories,
	/// not the catalogue: a repository with nine thousand entries would otherwise
	/// ask this page to consider nine thousand cards, each of which measures its
	/// own artwork and extracts a dominant colour. It is capped, and the
	/// catalogue itself lives on Apps and in search.
	private static let _feedLimit = 60

	/// The same content stamp the Apps index keys on, so the feed is built
	/// once per source change instead of once per frame. Ordering every app
	/// on every render is exactly the kind of work that turns a scroll into
	/// a stutter at 20k entries.
	private static let _cacheLock = NSLock()
	private static var _cacheKey: String?
	private static var _cache: [(source: AltSource, repository: ASRepository, app: ASRepository.App)] = []

	private var _visibleCards: [(source: AltSource, repository: ASRepository, app: ASRepository.App)] {
		let cards = _cards
		let query = (embeddedQuery ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		guard !query.isEmpty else { return cards }
		return cards.filter { card in
			let app = card.app
			return app.currentName.localizedCaseInsensitiveContains(query)
				|| (app.id ?? "").localizedCaseInsensitiveContains(query)
					|| (app.developer ?? "").localizedCaseInsensitiveContains(query)
				|| (card.source.name ?? "").localizedCaseInsensitiveContains(query)
				|| (card.source.sourceURL?.absoluteString ?? "").localizedCaseInsensitiveContains(query)
		}
	}

	private var _cards: [(source: AltSource, repository: ASRepository, app: ASRepository.App)] {
		let sources = Array(_sources)
		let repositories = viewModel.sources
		let key = sources.map { source in
			let id = source.objectID.uriRepresentation().absoluteString
			return "\(id):\(viewModel.revision(for: source))"
		}.joined(separator: "|")

		Self._cacheLock.lock()
		if Self._cacheKey == key {
			let hit = Self._cache
			Self._cacheLock.unlock()
			return hit
		}
		Self._cacheLock.unlock()

		var best: [String: (source: AltSource, repository: ASRepository, app: ASRepository.App)] = [:]
		best.reserveCapacity(Self._feedLimit * 4)

		for source in sources {
			guard let repository = repositories[source] else { continue }
			for app in repository.apps {
				// Keyed on the bundle id, so a repository that lists every historical
				// build of one app contributes one story rather than twenty — and
				// the newest build of that bundle id is the one that wins.
				let bundleKey = app.id ?? app.currentUniqueId
				let candidate = app.currentDate?.date ?? .distantPast
				if let existing = best[bundleKey] {
					let held = existing.app.currentDate?.date ?? .distantPast
					let wins = candidate > held
						|| (candidate == held
							&& existing.app.currentName == "Unknown"
							&& app.currentName != "Unknown")
					guard wins else { continue }
				}
				best[bundleKey] = (source, repository, app)
			}
		}

		let cards = best.values.sorted { lhs, rhs in
			let l = lhs.app.currentDate?.date ?? .distantPast
			let r = rhs.app.currentDate?.date ?? .distantPast
			if l != r { return l > r }
			return lhs.app.currentName.localizedCaseInsensitiveCompare(rhs.app.currentName) == .orderedAscending
		}.prefix(Self._feedLimit)

		let result = Array(cards)
		Self._cacheLock.lock()
		Self._cacheKey = key
		Self._cache = result
		Self._cacheLock.unlock()
		return result
		}

		/// Distinguish the initial frame before `.task` starts from a completed
		/// failed load. `isFinished` begins true, so the loading state also checks
		/// whether any configured repository is still missing.
	///
	/// Nothing here adds a source: sources are managed on their own tab, and an
	/// "Add Source" row in the middle of a storefront is what made Today read as
	/// a setup screen rather than as the App Store.
	@ViewBuilder
	private func _emptyFeed() -> some View {
		if _sources.isEmpty {
			VStack(spacing: 12) {
				Image(systemName: "sparkles.rectangle.stack")
					.font(.system(size: 34, weight: .regular))
					.foregroundStyle(BSStore.tertiary)
				Text("No Sources")
					.font(.system(size: 20, weight: .bold, design: .rounded))
				Text("Add a repository on the Sources tab and its apps appear here as today's stories.")
					.font(.system(size: 14))
					.foregroundStyle(BSStore.secondary)
					.multilineTextAlignment(.center)
				.padding(.horizontal, 24)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 60)
		} else if !viewModel.isFinished || _sources.contains(where: {
			viewModel.sources[$0] == nil && viewModel.feedErrors[$0.sourceURL?.absoluteString ?? ""] == nil
		}) {
			VStack(spacing: 12) {
				ProgressView().controlSize(.regular)
				Text("Loading your sources")
					.font(.system(size: 17, weight: .semibold, design: .rounded))
				Text("Today’s stories will appear as each repository becomes available.")
					.font(.system(size: 14))
					.foregroundStyle(BSStore.secondary)
					.multilineTextAlignment(.center)
					.padding(.horizontal, 24)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 44)
		} else if _sources.contains(where: { viewModel.sources[$0] == nil }) {
			VStack(spacing: 12) {
				Image(systemName: "wifi.exclamationmark")
					.font(.system(size: 30, weight: .regular))
						.foregroundStyle(BSStore.tertiary)
				Text("Sources couldn't be loaded")
					.font(.system(size: 18, weight: .bold, design: .rounded))
				Text("Check your connection and retry. Cached stories will remain available when a source has a saved copy.")
					.font(.system(size: 14))
					.foregroundStyle(BSStore.secondary)
					.multilineTextAlignment(.center)
					.padding(.horizontal, 24)
				Button("Retry") {
					Task { await viewModel.fetchSources(_sources, refresh: true) }
				}
				.buttonStyle(.borderedProminent)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 44)
		} else {
			VStack(spacing: 12) {
				Image(systemName: "square.grid.2x2")
					.font(.system(size: 30, weight: .regular))
					.foregroundStyle(BSStore.tertiary)
				Text("No apps in your sources")
					.font(.system(size: 18, weight: .bold, design: .rounded))
				Text("Your repositories loaded successfully, but there are no apps to show in Today.")
					.font(.system(size: 14))
					.foregroundStyle(BSStore.secondary)
					.multilineTextAlignment(.center)
					.padding(.horizontal, 24)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 44)
		}
	}
}
