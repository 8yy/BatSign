//
//  SourcesAddView.swift
//  BatSign
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleJSON
import OSLog
import UIKit

// MARK: - View
/// Adding a source: the repositories this build recommends, the URL field for
/// one it does not, and the two clipboard actions.
///
/// A `ScrollView` of `bsCard` groups rather than a `Form` — the form is stock
/// chrome this screen stopped wearing — with the URL field wearing the
/// app's own search-field surface (`.bsSearchField()`), so the box a user
/// types a repository address into is the same box they type a search into
/// elsewhere. Failures and confirmations are native `.alert`s bound to state;
/// nothing here hunts for a window to present from.
struct SourcesAddView: View {
	typealias RepositoryDataHandler = Result<ASRepository, Error>
	@Environment(\.dismiss) var dismiss

	private let _dataService = NBFetchService()
	
	@State private var _filteredRecommendedSourcesData: [(url: URL, data: ASRepository)] = []
	private func _refreshFilteredRecommendedSourcesData() {
		let candidates = recommendedSourcesData
		let identifiers = candidates.map { $0.data.id ?? $0.url.absoluteString }
		Storage.shared.getSources { sources in
			let existing = Set(sources.compactMap(\.identifier))
			_filteredRecommendedSourcesData = candidates.enumerated().compactMap { index, candidate in
				guard !existing.contains(identifiers[index]) else { return nil }
				return candidate
			}.sorted { lhs, rhs in
				let lhsName = lhs.data.name ?? ""
				let rhsName = rhs.data.name ?? ""
				return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
			}
		}
	}
	
	@State var recommendedSourcesData: [(url: URL, data: ASRepository)] = []
	let recommendedSources: [URL] = []
	
	@State private var _isImporting = false
	@State private var _sourceURL = ""
	
	@State private var _alertTitle: String = ""
	@State private var _alertMessage: String = ""
	@State private var _isAlertPresented: Bool = false
	@State private var _alertAction: (() -> Void)? = nil

	private func _showAlert(title: String, message: String, action: (() -> Void)? = nil) {
		_alertTitle = title
		_alertMessage = message
		_alertAction = action
		_isAlertPresented = true
	}
	
	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					if !_filteredRecommendedSourcesData.isEmpty {
						VStack(alignment: .leading, spacing: 8) {
							BSSectionHeader(.localized("Featured"))
							VStack(spacing: 0) {
								ForEach(Array(_filteredRecommendedSourcesData.enumerated()), id: \.offset) { index, entry in
									_featuredCard(entry)
										.padding(16)
									if index < _filteredRecommendedSourcesData.count - 1 {
										Rectangle()
											.fill(BS.strokeSoft.opacity(0.5))
											.frame(height: 0.5)
											.padding(.horizontal, 16)
									}
								}
							}
							.bsCard(cornerRadius: BS.radiusCard)
						}
					}

					VStack(alignment: .leading, spacing: 8) {
						BSSectionHeader(.localized("Source URL"))
						VStack(alignment: .leading, spacing: 10) {
							TextField(.localized("Enter Source URL"), text: $_sourceURL)
								.keyboardType(.URL)
								// The canonical field: the app's own box, padding,
								// hairline and input rules in one modifier, rather
								// than a hand-mixed fill at a radius this screen
								// invented. The URL keyboard stays.
								.bsSearchField()

							Text(.localized("The only supported repositories are AltStore repositories."))
								.font(WSType.cardSubtitle)
								.foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
							Text(verbatim: "[\(String.localized("Learn more about how to setup a repository..."))](https://faq.altstore.io/developers/make-a-source)")
								.font(WSType.cardSubtitle)
								.foregroundStyle(BS.accentText)
								.fixedSize(horizontal: false, vertical: true)
						}
						.padding(WSSpacing.lg)
						.bsCard(cornerRadius: BS.radiusCard)
					}

					VStack(alignment: .leading, spacing: 8) {
						BSSectionHeader(.localized("Actions"))
						VStack(spacing: 0) {
							Button {
								BSHaptics.tap()
								_isImporting = true
								_fetchImportedRepositories(UIPasteboard.general.string) {
									dismiss()
								}
							} label: {
								HStack {
									Label(.localized("Import from Clipboard"), systemImage: "square.and.arrow.down")
										.font(.subheadline.weight(.medium))
										.foregroundStyle(.primary)
									Spacer()
									Image(systemName: "chevron.right")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.tertiary)
								}
								.padding(16)
							}
							.buttonStyle(.plain)

							Rectangle()
								.fill(BS.strokeSoft.opacity(0.5))
								.frame(height: 0.5)
								.padding(.horizontal, 16)

							Button {
								BSHaptics.tap()
								let sources = Storage.shared.getSources()
								guard !sources.isEmpty else {
									_showAlert(title: .localized("Error"), message: .localized("No sources to export"))
									return
								}
								let sourceURLs = sources.compactMap { $0.sourceURL?.absoluteString }
								guard !sourceURLs.isEmpty else {
									_showAlert(title: .localized("Error"), message: .localized("No valid source URLs to export"))
									return
								}
								UIPasteboard.general.string = sourceURLs.joined(separator: "\n")
								_showAlert(title: .localized("Success"), message: .localized("Sources copied to clipboard")) {
									dismiss()
								}
							} label: {
								HStack {
									Label(.localized("Export Sources to Clipboard"), systemImage: "doc.on.doc")
										.font(.subheadline.weight(.medium))
										.foregroundStyle(.primary)
									Spacer()
									Image(systemName: "chevron.right")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.tertiary)
								}
								.padding(16)
							}
							.buttonStyle(.plain)
						}
						.bsCard(cornerRadius: BS.radiusCard)
					}
				}
				.padding(16)
			}
			.bsScreen()
			.scrollIndicators(.hidden)
			.navigationTitle(String.localized("Add Source"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) {
						dismiss()
					}
					.foregroundStyle(BS.accentText)
				}
				
				ToolbarItem(placement: .confirmationAction) {
					if !_isImporting {
						Button(.localized("Save")) {
							BSHaptics.tap()
							BSCore.handleSource(_sourceURL) { _ in
								dismiss()
							}
						}
						.fontWeight(.semibold)
						.foregroundStyle(_sourceURL.isEmpty ? Color.secondary : BS.accentText)
						.disabled(_sourceURL.isEmpty)
					} else {
						BSSpinner(size: 18)
					}
				}
			}
			.alert(_alertTitle, isPresented: $_isAlertPresented) {
				Button(.localized("OK")) {
					_alertAction?()
				}
			} message: {
				Text(_alertMessage)
			}
			.animation(.smooth, value: _filteredRecommendedSourcesData.map { $0.data.id ?? "" })
			.task {
				await _fetchRecommendedRepositories()
			}
		}
	}
	
	private func _fetchRecommendedRepositories() async {
		let fetched = await _concurrentFetchRepositories(from: recommendedSources)
		await MainActor.run {
			recommendedSourcesData = fetched
			_refreshFilteredRecommendedSourcesData()
		}
	}

	/// The featured source's card: icon, name, how many apps it carries, and
	/// the one tap that adds it. Once added it leaves the list — the filter
	/// above drops what the storage already holds.
	///
	/// The inner card keeps this family's 18 corner (Sources' own established
	/// value) so a featured row reads as the same object Sources draws
	/// elsewhere; it sits inside the section's `bsCard` as a deliberate
	/// nesting, not as a second flat surface appearing by accident.
	private func _featuredCard(_ entry: (url: URL, data: ASRepository)) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 12) {
				WSAppIcon(url: entry.data.currentIconURL, size: 52, cornerRadius: BS.iconRadius(52))

				VStack(alignment: .leading, spacing: 3) {
					Text(entry.data.name ?? "Source")
						.font(WSType.cardTitle)
						.foregroundStyle(.primary)
						.lineLimit(1)
					Text(verbatim: _appsText(entry.data))
						.font(WSType.cardSubtitle)
						.foregroundStyle(.secondary)
				}

				Spacer(minLength: 8)

				Button {
					BSHaptics.tap()
					Storage.shared.addSource(entry.url, repository: entry.data) { _ in
						_refreshFilteredRecommendedSourcesData()
					}
				} label: {
					let label = Text("Add")
						.font(.subheadline.weight(.semibold))
						.padding(.horizontal, 18)
						.frame(minHeight: 32)

					if #available(iOS 26.0, *) {
						label
							.foregroundStyle(BS.onSurface)
							.bsGlassCapsule(interactive: true)
							.contentShape(Capsule())
					} else {
						label
							.foregroundStyle(BS.onAccent)
							.background(BS.accent, in: Capsule())
					}
				}
				.buttonStyle(.plain)
				.accessibilityLabel(Text(entry.data.name ?? "Add"))
				.accessibilityHint(Text(.localized("Adds this source to your list.")))
			}

			Text(verbatim: entry.url.absoluteString)
				.font(.caption.monospaced())
				.foregroundStyle(.tertiary)
				.lineLimit(1)
				.truncationMode(.middle)
		}
		.padding(WSSpacing.cardPadding)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard(cornerRadius: 18)
		.padding(.vertical, 4)
	}

	private func _appsText(_ repo: ASRepository) -> String {
		let count = repo.apps.count
		return count == 1 ? "1 app" : "\(count) apps"
	}
	
	private func _fetchImportedRepositories(
		_ code: String?,
		competion: @escaping () -> Void
	) {
		guard let code else { return }
		
		let handler = ASDeobfuscator(with: code)
		let repoUrls = handler.decode().compactMap { URL(string: $0) }
		guard !repoUrls.isEmpty else { return }
		
		Task {
			let fetched = await _concurrentFetchRepositories(from: repoUrls)
			
			let dict = Dictionary(fetched, uniquingKeysWith: { first, _ in first })

			await MainActor.run {
				Storage.shared.addSources(repos: dict) { _ in
					competion()
				}
			}
		}
	}
	
	private func _concurrentFetchRepositories(
		from urls: [URL]
	) async -> [(url: URL, data: ASRepository)] {
		let dataService = _dataService
		return await withTaskGroup(of: (URL, ASRepository?).self, returning: [(url: URL, data: ASRepository)].self) { group in
			for url in urls {
				group.addTask {
						let repository = await withCheckedContinuation { (continuation: CheckedContinuation<ASRepository?, Never>) in
							dataService.fetch(from: url) { (result: RepositoryDataHandler) in
								switch result {
							case .success(let repo):
								continuation.resume(returning: repo)
							case .failure(let error):
								Logger.misc.error("Failed to fetch \(url): \(error.localizedDescription)")
								continuation.resume(returning: nil)
							}
							}
						}
						return (url, repository)
					}
			}

			var results: [(url: URL, data: ASRepository)] = []
			for await (url, repository) in group {
				if let repository { results.append((url: url, data: repository)) }
			}
			return results
		}
	}

}
