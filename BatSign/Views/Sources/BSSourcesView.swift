//
//  BSSourcesView.swift
//  BatSign
//
//  BatSign's Sources surface. BatSign's own storage, fetching and refresh rules
//  are untouched underneath — this is the list, in BatSign's shape.
//

import SwiftUI
import CoreData
import AltSourceKit
import NimbleViews

struct BSSourcesView: View {
	/// Pushed Settings destinations reuse their parent's navigation stack.
	var embedded: Bool = false

	@StateObject private var _viewModel = SourcesViewModel.shared

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _allSources: FetchedResults<AltSource>

	/// The sources this screen manages: the ones the user added.
	///
	private var _sources: [AltSource] {
		Array(_allSources)
	}

	@State private var _isHubPresenting = false
	@State private var _sourceFilter = ""
	@StateObject private var _sourceVisibility = SourceVisibility.shared
	@State private var _autoSourceOverrides: [String: Bool] = UserDefaults.standard.dictionary(forKey: "BatSign.sourceAutoUpdate") as? [String: Bool] ?? [:]
	@State private var _refreshDates: [String: Date] = UserDefaults.standard.dictionary(forKey: "BatSign.sourceRefreshDates") as? [String: Date] ?? [:]

	private var _visibleSources: [AltSource] {
		let query = _sourceFilter.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !query.isEmpty else { return _sources }
		return _sources.filter { source in
			(source.name ?? "").localizedCaseInsensitiveContains(query)
				|| (source.sourceURL?.absoluteString ?? "").localizedCaseInsensitiveContains(query)
				|| (source.identifier ?? "").localizedCaseInsensitiveContains(query)
		}
	}

	private var _countText: String {
		_sources.count == 1 ? "1 source" : "\(_sources.count) sources"
	}

	var body: some View {
		Group {
			if embedded {
				_content
			} else {
				NavigationStack {
					_content
				}
			}
		}
		.task(id: Array(_sources)) {
			await _viewModel.fetchSources(_sources)
			_autoSourceOverrides = UserDefaults.standard.dictionary(forKey: "BatSign.sourceAutoUpdate") as? [String: Bool] ?? [:]
		}
	}

	private var _content: some View {
			ScrollView {
				VStack(alignment: .leading, spacing: 18) {
					HStack(alignment: .firstTextBaseline, spacing: 12) {
						Text(_countText.uppercased())
							.font(BSStore.eyebrowFont)
							.foregroundStyle(BSStore.secondary)
						Spacer(minLength: 8)
					}

					if _sources.isEmpty {
						_emptyState
					} else if _visibleSources.isEmpty {
						WSEmptyState(
							icon: TabEnum.sources.icon,
							title: "No Matching Sources",
							message: "No source matches ‘\(_sourceFilter)’. Use the Bat filter to change your search."
						)
					} else {
						_sourcesList
					}
				}
				.padding(.horizontal, 16)
				.padding(.top, 4)
				.padding(.bottom, 28)
			}
			.scrollIndicators(.hidden)
			.bsScreen()
			.navigationTitle("Sources")
			.navigationBarTitleDisplayMode(.large)
			.toolbar {
					ToolbarItem(placement: .topBarTrailing) {
						Menu {
								Section("Manage Sources Shown in Apps") {
									ForEach(_sources, id: \.objectID) { source in
										let isShown = _sourceVisibility.isVisible(source)
										Button {
											_sourceVisibility.setVisible(!isShown, for: source)
										} label: {
											Label(
												(isShown ? "Hide from Apps tab" : "Show in Apps tab") + " — " + (source.name ?? "Source"),
												systemImage: isShown ? "eye.slash" : "eye"
											)
										}
									}
								}
								if !_sources.isEmpty { Divider() }
								Section("Filter Sources") {
							TextField("Filter sources", text: $_sourceFilter)
								.textInputAutocapitalization(.never)
								.autocorrectionDisabled()
							if !_sourceFilter.isEmpty {
								Button("Clear Filter", systemImage: "xmark.circle") {
									_sourceFilter = ""
								}
							}
								}
						} label: {
							BSGlyphView(kind: .bat, size: 19)
									.foregroundStyle(BS.onSurface)
						}
						.accessibilityLabel("Filter sources")
						.tint(Color.primary)
					}
					ToolbarItem(placement: .topBarTrailing) {
						BSCornerButton(glyph: .plus, label: "Add Source") {
							_isHubPresenting = true
						}
					}
			}
			.refreshable {
				await _viewModel.fetchSources(_sources, refresh: true)
			_markRefreshedSuccessfulSources()
			}
			.sheet(isPresented: $_isHubPresenting) {
				SourcesHubView()
					.bsLiquidGlassSheet()
			}
	}

	@ViewBuilder
	private var _emptyState: some View {
		WSEmptyState(
			icon: TabEnum.sources.icon,
			title: "No Sources",
			message: "A source is where apps come from. Use the + button to add a repository, and its apps will appear here."
		)
	}

	@ViewBuilder
	private var _sourcesList: some View {
		BSAppListStyleContainer {
			ForEach(Array(_visibleSources.enumerated()), id: \.element.objectID) { index, source in
				_sourceRowItem(source: source, index: index, count: _visibleSources.count)
			}
		}
	}

}

// MARK: - Sources Hub entry point

extension BSSourcesView {
	private var _sourcesHubCard: some View {
		Button {
			BSHaptics.tap()
			_isHubPresenting = true
		} label: {
			HStack(spacing: 14) {
					BSHubGlyph()

				VStack(alignment: .leading, spacing: 4) {
					Text("Sources Hub")
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(.primary)
					Text("Browse and add repositories")
						.font(.system(size: 14))
						.foregroundStyle(.secondary)
				}

				Spacer()
				Image(systemName: "chevron.forward")
					.font(.footnote.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.padding(WSSpacing.cardPadding)
			.frame(maxWidth: .infinity, alignment: .leading)
			.bsCard()
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityHint("Browse recommended repositories or add repository URLs")
	}
}

/// Pixel-art gold star mark used only by the Sources Hub card.
private struct BSHubGlyph: View {
	var body: some View {
		Image("SourcesHubLogo")
			.resizable()
			.interpolation(.none)
			.scaledToFit()
			.frame(width: 48, height: 48)
			.accessibilityLabel("Sources Hub")
	}
}

// MARK: - The row

extension BSSourcesView {
	@ViewBuilder
	private func _sourceRowItem(source: AltSource, index: Int, count: Int) -> some View {
		NavigationLink {
			SourceAppsView(object: [source], viewModel: _viewModel)
		} label: {
			_sourceRow(source)
		}
		.buttonStyle(.plain)
		.contextMenu {
			_sourceContextMenu(source)
		}

		if index < count - 1 {
			Rectangle()
				.fill(BS.strokeSoft.opacity(0.5))
				.frame(height: 0.5)
				.padding(.leading, 16)
		}
	}

	private func _sourceRow(_ source: AltSource) -> some View {
		HStack(spacing: 14) {
			WSAppIcon(url: _viewModel.sources[source]?.currentIconURL ?? source.iconURL, size: 46, cornerRadius: BS.iconRadius(46))

			VStack(alignment: .leading, spacing: 2) {
				Text(source.name ?? "Source")
					.font(.headline)
					.foregroundStyle(BS.onSurface)
					.fixedSize(horizontal: false, vertical: true)

				Text(verbatim: _caption(source))
					.font(.subheadline)
					.foregroundStyle(BSStore.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}

			Spacer(minLength: 8)

			Image(systemName: "chevron.forward")
				.font(.footnote.weight(.semibold))
				.foregroundStyle(.tertiary)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 10)
		.contentShape(Rectangle())
	}

	private func _caption(_ source: AltSource) -> String {
		let count = _viewModel.sources[source]?.apps.count
		let autoOff = !(_autoSourceOverrides[source.identifier ?? ""] ?? true)

		var base: String
		if let count {
			base = count == 1 ? "1 app" : "\(count) apps"
			if let rejected = _viewModel.sources[source]?.rejectedAppCount, rejected > 0 {
				base += " · \(rejected) invalid entries skipped"
			}
			if _viewModel.feedErrors[source.sourceURL?.absoluteString ?? ""] != nil {
				base += " · Cached, refresh failed"
			}
			} else if !_viewModel.isFinished {
				return "Refreshing…"
			} else if _viewModel.feedErrors[source.sourceURL?.absoluteString ?? ""] != nil {
				return "Refresh failed · Retry"
			} else {
				return "Couldn't load source"
			}

		let suffix = autoOff ? " • Auto-Updates Off" : ""
		if let last = _refreshDates[source.identifier ?? ""] {
			return "\(base) • \(last.formatted(.relative(presentation: .named)))\(suffix)"
		}
		return base + suffix
	}

	@ViewBuilder
	private func _sourceContextMenu(_ source: AltSource) -> some View {
		let identifier = source.identifier ?? ""
		let autoEnabled = _autoSourceOverrides[identifier] ?? true

		Button {
			let now = !autoEnabled
			_autoSourceOverrides[identifier] = now
			AutoUpdateManager.shared.setSourceAutoUpdate(now, for: source)
		} label: {
			Label(autoEnabled ? "Disable Auto-Updates" : "Enable Auto-Updates", systemImage: "automatic")
		}

		Divider()

		Button(role: .destructive) {
			Storage.shared.deleteSource(for: source)
		} label: {
			Label("Remove Source", systemImage: "trash")
		}
	}

	private func _markRefreshedSuccessfulSources() {
		for source in _sources {
			guard let url = source.sourceURL?.absoluteString,
				_viewModel.feedErrors[url] == nil,
				_viewModel.sources[source] != nil else { continue }
			_refreshDates[source.identifier ?? ""] = Date()
		}
		UserDefaults.standard.set(_refreshDates, forKey: "BatSign.sourceRefreshDates")
	}
}

/// One glass pane holding a run of rows, the way BatSign groups its lists.
struct BSAppListStyleContainer<Content: View>: View {
	@ViewBuilder var content: Content

	var body: some View {
		LazyVStack(spacing: 0) {
			content
		}
		.bsCard(cornerRadius: BS.radiusCard)
	}
}
