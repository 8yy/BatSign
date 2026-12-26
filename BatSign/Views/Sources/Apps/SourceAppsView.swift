//
//  SourceAppsView.swift
//  BatSign
//
//  One source's catalogue. It is drawn exactly like the Apps tab — the same
//  rows, the same pill, the same large title that collapses on scroll — so a
//  source's page and the catalogue can never look like two different apps.
//
//  It used to be a UIKit table with `ignoresSafeArea`, which is why it read as
//  the old design and why going into it had none of the standard navigation
//  behaviour. This is the same data on the storefront's own components.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

// MARK: - Sort
extension SourceAppsView {
	enum SortOption: String, CaseIterable {
		case `default` = "default"
		case name
		case date

		var displayName: String {
			switch self {
			case .default:	.localized("Default")
			case .name:		.localized("Name")
			case .date:		.localized("Date")
			}
		}
	}
}

// MARK: - View
struct SourceAppsView: View {
	@AppStorage("BatSign.sourceSortOptionRawValue") private var _sortOptionRawValue: String = SortOption.default.rawValue
	@AppStorage("BatSign.sourceSortAscending") private var _sortAscending: Bool = true

	@State private var _sortOption: SortOption = .default
	@State private var _searchText = ""
	@State private var _sourceContexts: [SourceRepositoryContext]?
	@StateObject private var _sourceVisibility = SourceVisibility.shared

	/// Whether apps are being picked to fetch and sign as one run.
	@State private var _isSelecting = false
	/// The picked apps, by the catalogue's own row id.
	@State private var _selection: Set<String> = []

	/// What the Copy action has to say, waiting to be shown. Native SwiftUI,
	/// same as the Library's import notice — not a UIKit alert hunting for a
	/// window to present in.
	private struct _CopyNotice: Identifiable {
		let id = UUID()
		let title: String
		let message: String
	}
	@State private var _copyNotice: _CopyNotice?

	var object: [AltSource]
	@ObservedObject var viewModel: SourcesViewModel

	private var _navigationTitle: String {
		if object.count == 1 {
			object.first?.name ?? .localized("Unknown")
		} else {
			.localized("%lld Sources", arguments: object.count)
		}
	}

	/// A compact key that changes when this page's source set or the fetched
	/// repository content changes. Built the same way the Apps tab's key is,
	/// so the two surfaces agree about when the shared cache is stale.
	private var _indexKey: String {
		let sourceIDs = object.map { $0.identifier ?? $0.sourceURL?.absoluteString ?? "" }
		let repositoryIDs = object.map { source -> String in
			guard let repository = viewModel.sources[source] else { return "pending" }
			return "\(repository.apps.count):\(viewModel.revision(for: source))"
		}
		return sourceIDs.joined(separator: ",") + "||" + repositoryIDs.joined(separator: ",")
	}

	/// The flattened catalogue, read through the index cache the Apps tab
	/// shares.
	///
	/// The index is the same list the Apps tab builds, so it is keyed and
	/// stored the same way — one build per source-set change, and every later
	/// body evaluation (a keystroke in the search field, a download reporting
	/// bytes while a run is live) a key lookup instead of a walk of every
	/// repository on the main thread. An empty catalogue for a source that
	/// has not finished loading is not a result worth remembering, so only a
	/// non-empty build is stored — same rule the Apps tab keeps.
	private var _catalogue: [BSAppItem] {
		let key = _indexKey
		if let cached = BSAppIndex.cached(for: key) { return cached }
		let items = BSAppIndex.build(sources: object, repositories: viewModel.sources)
		if !items.isEmpty { BSAppIndex.cache(items, for: key) }
		return items
	}

	/// The catalogue narrowed by the search field and ordered by the sort
	/// menu. Filtering is a plain loop over an already-flattened array.
	private var _items: [BSAppItem] {
		var items = _catalogue

		let query = _searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		if !query.isEmpty {
			items = items.filter {
				$0.app.currentName.localizedCaseInsensitiveContains(query)
					|| ($0.app.developer ?? "").localizedCaseInsensitiveContains(query)
					|| ($0.app.category ?? "").localizedCaseInsensitiveContains(query)
			}
		}

		switch _sortOption {
		case .default:
			// The catalogue's own order, which is newest-first by the app's
			// real publish date — the same order the Apps tab and search hand
			// out, because they are the same index.
			break
		case .name:
			items.sort {
				if $0.sortKey != $1.sortKey { return $0.sortKey < $1.sortKey }
				return $0.id < $1.id
			}
		case .date:
			// Newest first as the resting direction. The second press flips
			// it to oldest-first, which is what the chevron below reports.
			items.sort {
				if $0.sortDate != $1.sortDate { return $0.sortDate > $1.sortDate }
				return $0.id < $1.id
			}
		}

		if _sortOption != .default, !_sortAscending {
			items.reverse()
		}
		return items
	}

	// MARK: Body
	var body: some View {
		VStack(spacing: 0) {
			// The run — or the tray it replaced — hoisted above the branches
			// entirely. A search keystroke, a spinner, an index rebuild: what
			// is underneath this slot changes, the slot does not. A run in
			// flight that vanishes from the screen because someone typed is
			// the bug this placement exists to make impossible.
			BSSignStripSlot()
				.padding(.horizontal, 16)

			Group {
				if _catalogue.isEmpty, !viewModel.isFinished,
					object.contains(where: { viewModel.sources[$0] == nil }) {
					BSSpinner(size: 24)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
				} else if _items.isEmpty {
					ScrollView {
						WSEmptyState(
							icon: "square.grid.2x2",
							title: _searchText.isEmpty
								? (object.contains(where: { viewModel.sources[$0] == nil }) ? "Source Couldn't Load" : "No Apps")
								: "No Matches",
							message: _searchText.isEmpty
								? (object.contains(where: { viewModel.sources[$0] == nil })
									? "Check your connection and pull to retry. Saved apps remain available when a cached copy exists."
									: "This source has not published any apps yet.")
								: "No app matches “\(_searchText)”."
						)
						.padding(.horizontal, 16)
						.padding(.top, 40)
					}
				} else {
					ScrollView {
						BSAppList(items: _items, picking: _isSelecting ? $_selection : nil)
							.padding(.top, 4)
							.padding(.bottom, 28)
					}
					.scrollIndicators(.hidden)
				}
			}
		}
		.bsScreen()
		.safeAreaInset(edge: .bottom) {
			if _isSelecting {
				BSBulkActionBar(
					count: _selection.count,
					title: _bulkTitle,
					action: _startBulkDownload,
					selectAll: _toggleSelectAll,
					cancel: _endSelecting
				)
			}
		}
		.animation(.snappy(duration: 0.22), value: _isSelecting)
		.navigationTitle(_navigationTitle)
		.navigationBarTitleDisplayMode(.large)
		// The Sources tab hides its own bar so its masthead can lead. A pushed
		// page has to say so explicitly, or it inherits that hidden bar and
		// arrives with no back button.
		.toolbar(.visible, for: .navigationBar)
		.searchable(
			text: $_searchText,
			placement: .navigationBarDrawer(displayMode: .always),
			prompt: Text("Apps, developers")
		)
		.toolbarTitleMenu {
			if let first = _sourceContexts?.first, object.count == 1 {
				if let url = first.repository.website {
					Button(.localized("Visit Website"), systemImage: "globe") {
						UIApplication.open(url)
					}
				}

				if let url = first.repository.patreonURL {
					Button(.localized("Visit Patreon"), systemImage: "dollarsign.circle") {
						UIApplication.open(url)
					}
				}
			}

			Divider()

			Button(.localized("Copy"), systemImage: "doc.on.doc") {
				guard !object.isEmpty else {
					_copyNotice = _CopyNotice(
						title: .localized("Error"),
						message: .localized("No sources to copy")
					)
					return
				}
				UIPasteboard.general.string = object.compactMap {
					$0.sourceURL?.absoluteString
				}.joined(separator: "\n")
				_copyNotice = _CopyNotice(
					title: .localized("Success"),
					message: .localized("Sources copied to clipboard")
				)
			}
		}
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				if !_items.isEmpty {
					// One word, in the corner the system puts it in: this screen has
					// one mode the other screens do not, and picking several apps to
					// fetch and sign at once is it.
					Button(_isSelecting ? "Done" : "Select") {
						BSHaptics.tap()
						withAnimation(.snappy(duration: 0.22)) {
							_isSelecting.toggle()
							if !_isSelecting { _selection.removeAll() }
						}
					}
					.font(.body.weight(_isSelecting ? .semibold : .regular))
				}
			}

			NBToolbarMenu(
				systemImage: "line.3.horizontal.decrease",
				style: .icon,
				placement: .topBarTrailing
			) {
				_sortActions()
			}
		}
		.onAppear {
			_sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .default
			_load()
		}
		.task(id: object) { await viewModel.fetchSources(object) }
		.refreshable { await viewModel.fetchSources(object, refresh: true) }
		.onChange(of: _indexKey) { _ in
			_load()
		}
		.onChange(of: _sortOption) { newValue in
			_sortOptionRawValue = newValue.rawValue
		}
		// Title, reason, one OK — drawn by the same stack as the rest of the
		// page instead of by a UIKit alert looking for a window.
		.alert(
			_copyNotice?.title ?? .localized("Copy"),
			isPresented: Binding(
				get: { _copyNotice != nil },
				set: { if !$0 { _copyNotice = nil } }
			),
			presenting: _copyNotice
		) { _ in
			Button(.localized("OK"), role: .cancel) {}
		} message: { notice in
			Text(notice.message)
		}
	}

	private func _load() {
		let loadedSources = object.compactMap { source -> SourceRepositoryContext? in
			guard let repository = viewModel.sources[source] else { return nil }
			return SourceRepositoryContext(sourceURL: source.sourceURL, repository: repository)
		}
		_sourceContexts = loadedSources
	}

	struct SourceRepositoryContext: Equatable {
		let sourceURL: URL?
		let repository: ASRepository

		static func == (lhs: SourceRepositoryContext, rhs: SourceRepositoryContext) -> Bool {
			lhs.sourceURL == rhs.sourceURL &&
			lhs.repository.id == rhs.repository.id &&
			lhs.repository.name == rhs.repository.name &&
			lhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" } ==
			rhs.repository.apps.map { "\($0.currentUniqueId)|\($0.currentVersion ?? "")" }
		}
	}

	struct SourceAppRoute: Identifiable, Hashable {
		let sourceURL: URL?
		let source: ASRepository
		let app: ASRepository.App
		let id: String = UUID().uuidString
	}
}

// MARK: - Picking several

extension SourceAppsView {
	private var _pickedItems: [BSAppItem] {
		_items.filter { _selection.contains($0.id) }
	}

	private var _bulkTitle: String {
		_selection.count == 1 ? "Download & Sign 1 App" : "Download & Sign \(_selection.count) Apps"
	}

	/// One run: every picked app is fetched and signed, one after another.
	///
	/// The transfers are the app's own download pipeline and the signing is the
	/// app's own queue, so what a single app does when it is fetched from a
	/// source — import, sign, install, live card, outcome popup — is exactly what
	/// each app of the run does. What is different is only that they run in turn
	/// and report their place in the run while they do.
	private func _startBulkDownload() {
		let items = _pickedItems
		guard !items.isEmpty else { return }

		let started = BSBulkSign.shared.downloadAndSign(items, title: _bulkTitle)
		_endSelecting()

		if started == 0 {
			BSHaptics.error()
		}
	}

	private func _toggleSelectAll() {
		withAnimation(.snappy(duration: 0.2)) {
			if _selection.count >= _items.count {
				_selection.removeAll()
			} else {
				_selection = Set(_items.map(\.id))
			}
		}
	}

	private func _endSelecting() {
		withAnimation(.snappy(duration: 0.22)) {
			_isSelecting = false
			_selection.removeAll()
		}
	}
}

// MARK: - Extension: View (Sort)
extension SourceAppsView {
	@ViewBuilder
	private func _sortActions() -> some View {
		Section(.localized("Filter by")) {
			ForEach(SortOption.allCases, id: \.displayName) { opt in
				_sortButton(for: opt)
			}
		}
	}

	private func _sortButton(for option: SortOption) -> some View {
		Button {
			if _sortOption == option {
				_sortAscending.toggle()
			} else {
				_sortOption = option
				_sortAscending = true
			}
		} label: {
			HStack {
				Text(option.displayName)
				Spacer()
				if _sortOption == option {
					Image(systemName: _sortAscending ? "chevron.up" : "chevron.down")
				}
			}
		}
	}
}

extension View {
	@ViewBuilder
	func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
		item: Binding<Item?>,
		@ViewBuilder destination: @escaping (Item) -> Destination
	) -> some View {
		if #available(iOS 17, *) {
			self.navigationDestination(item: item, destination: destination)
		} else {
			self
		}
	}
}
