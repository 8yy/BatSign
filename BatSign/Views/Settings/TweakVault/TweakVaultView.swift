//
//  TweakVaultView.swift
//  BatSign
//
//  Persistent library of your favorite tweaks, ready to inject
//  into any signing session.
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers
import Zip

private enum TweakVaultDestructiveAction: Identifiable {
	case tweak(ManagedTweak)
	case version(tweakID: UUID, versionID: UUID, tweakName: String, versionLabel: String)
	case component(tweakID: UUID, versionID: UUID, componentID: UUID, tweakName: String, versionLabel: String, fileName: String)

	var id: String {
		switch self {
		case .tweak(let tweak): return "tweak-\(tweak.id.uuidString)"
		case .version(let tweakID, let versionID, _, _): return "version-\(tweakID.uuidString)-\(versionID.uuidString)"
		case .component(let tweakID, let versionID, let componentID, _, _, _): return "component-\(tweakID.uuidString)-\(versionID.uuidString)-\(componentID.uuidString)"
		}
	}

	var prompt: String {
		switch self {
		case .tweak(let tweak): return "Delete \(tweak.name)?"
		case .version(_, _, let name, let label): return "Delete version \(label) from \(name)?"
		case .component(_, _, _, let name, _, let fileName): return "Remove \(fileName) from \(name)?"
		}
	}

	var actionTitle: String {
		switch self {
		case .tweak: return "Delete Tweak and All Versions"
		case .version: return "Delete Version"
		case .component: return "Remove Component"
		}
	}

	var explanation: String {
		switch self {
		case .tweak:
			return "The managed entry, all its versions and stored component files will be removed. Legacy files in Your Tweaks are separate."
		case .version:
			return "This removes the version and its stored component files. If it is the selected version, the newest remaining version becomes active."
		case .component:
			return "This removes the component from the version and deletes its stored file. Other components in the version remain unchanged."
		}
	}
}

// MARK: - View
struct TweakVaultView: View {
	private struct ManagedAnalysisRequest: Identifiable {
		let id = UUID()
		let tweakID: UUID
		let version: TweakLibraryVersion
		let component: TweakLibraryComponent
		let url: URL
	}

	private enum ManagedAnalysisState {
		case loading
		case machO(TweakMachOAnalysis)
		case deb(TweakDebControl)
		case message(String)
	}

	struct VaultFile: Identifiable {
		let url: URL
		let size: Int64?
		let modified: Date?
		let isDirectory: Bool
		let fileCount: Int
		var id: String { url.absoluteString }

		var kind: Kind { Kind.classify(url) }

		enum Kind: String, CaseIterable, Identifiable {
			case dylib, deb, framework, bundle, appex, other
			var id: String { rawValue }
			var title: String {
				switch self {
				case .dylib: return "Dynamic Libraries"
				case .deb: return "Debian Packages"
				case .framework: return "Frameworks"
				case .bundle: return "Bundles"
				case .appex: return "App Extensions"
				case .other: return "Other Files"
				}
			}
			var symbol: String {
				switch self {
				case .dylib: return "cpu"
				case .deb: return "shippingbox"
				case .framework: return "shippingbox.and.arrow.backward"
				case .bundle: return "folder.badge.gearshape"
				case .appex: return "app.badge"
				case .other: return "doc"
				}
			}
			static func classify(_ url: URL) -> Kind {
				switch url.pathExtension.lowercased() {
				case "dylib": return .dylib
				case "deb": return .deb
				case "framework": return .framework
				case "bundle": return .bundle
				case "appex": return .appex
				default: return .other
				}
			}
		}
	}

	@State private var _files: [VaultFile] = []
	@StateObject private var _libraryStore = TweakLibraryStore.shared
	@State private var _isImporting = false
	@State private var _errorMessage: String?
	@State private var _filesToken = UUID()
	@State private var _filesTask: Task<Void, Never>?
	@State private var _importTask: Task<Void, Never>?
	@State private var _importProgress: (completed: Int, total: Int)?
	@State private var _query = ""
	@State private var _selectedKind: VaultFile.Kind?
	@State private var _pendingDelete: VaultFile?
	@State private var _infoMessage: String?

	nonisolated static var vaultDirectory: URL {
		URL.documentsDirectory.appendingPathComponent("TweakVault", isDirectory: true)
	}

	nonisolated static func vaultFiles() -> [URL] {
		let directory = vaultDirectory
		try? FileManager.default.createDirectoryIfNeeded(at: directory)
		return (try? FileManager.default.contentsOfDirectory(
			at: directory,
			includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
			options: .skipsHiddenFiles
			))?.filter { url in
				guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]), values.isSymbolicLink != true,
					let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
					let type = attributes[.type] as? FileAttributeType else { return false }
				return (values.isDirectory == true && type == .typeDirectory) || (values.isDirectory != true && type == .typeRegular)
			}.sorted {
			$0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
		} ?? []
	}

	private enum SortOrder: String, CaseIterable, Identifiable {
		case name = "Name", newest = "Newest", largest = "Largest"
		var id: String { rawValue }
	}
	@State private var _sortOrder: SortOrder = .name
	@State private var _selectedURLs = Set<String>()
	@State private var _showDetails: VaultFile?
	@State private var _showBulkDelete = false
	@State private var _isLoaded = false
	@State private var _isImportingVersion = false
	@State private var _showMoveFolder = false
	@State private var _moveTweakID: UUID?
	@State private var _exportMessage: String?
	@State private var _shareManagedURL: URL?
	@State private var _newFolderName = ""
	@State private var _showRenameFolder = false
	@State private var _showCreateFolder = false
	@State private var _showUncategorized = true
	@State private var _renameFolderID: UUID?
	@State private var _renameFolderText = ""
	@State private var _isImportingManaged = false
	@State private var _isImportingArchive = false
	@State private var _archiveImportTask: Task<Void, Never>?
	@State private var _showArchiveCandidateReview = false
	@State private var _pendingArchiveExtraction: TweakIPAExtraction?
	@State private var _pendingArchiveCandidates: [URL] = []
	@State private var _selectedArchiveCandidates = Set<URL>()
	@State private var _pendingArchiveName = ""
	@State private var _showManagedDetails: ManagedTweak?
	@State private var _showVersionImportFor: ManagedTweak?
	@State private var _pendingManagedDestructive: TweakVaultDestructiveAction?
	@State private var _showManagedAnalysis = false
	@State private var _managedAnalysisRequest: ManagedAnalysisRequest?
	@State private var _managedAnalysisState: ManagedAnalysisState = .loading

	private var _filteredFiles: [VaultFile] {
		let query = _query.trimmingCharacters(in: .whitespacesAndNewlines)
		let filtered = _files.filter { file in
			(_selectedKind == nil || file.kind == _selectedKind)
				&& (query.isEmpty || file.url.lastPathComponent.localizedCaseInsensitiveContains(query))
		}
		switch _sortOrder {
		case .name: return filtered.sorted { $0.url.lastPathComponent.localizedCaseInsensitiveCompare($1.url.lastPathComponent) == .orderedAscending }
		case .newest: return filtered.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
		case .largest: return filtered.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
		}
	}

	private var _hasAnyLibraryEntries: Bool {
		!_files.isEmpty || !_libraryStore.tweaks.isEmpty || !_libraryStore.folders.isEmpty
	}

	private var _allManagedComponents: Int {
		_libraryStore.tweaks.reduce(0) { $0 + ($1.selectedVersion?.components.count ?? 0) }
	}

	private var _visibleManagedTweaks: [ManagedTweak] {
		let query = _query.trimmingCharacters(in: .whitespacesAndNewlines)
		let filtered = _libraryStore.tweaks.filter {
			query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
				|| ($0.notes ?? "").localizedCaseInsensitiveContains(query)
				|| $0.targetBundleIdentifiers.contains { $0.localizedCaseInsensitiveContains(query) }
				|| $0.versions.contains { version in
					version.label.localizedCaseInsensitiveContains(query)
						|| version.components.contains { $0.fileName.localizedCaseInsensitiveContains(query) }
				}
		}
		switch _sortOrder {
		case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
		case .newest: return filtered.sorted { $0.createdAt > $1.createdAt }
		case .largest: return filtered.sorted { ($0.selectedVersion?.totalSize ?? 0) > ($1.selectedVersion?.totalSize ?? 0) }
		}
	}

	// The import entry point is a Menu, and on iOS 26 the toolbar draws its own
	// Liquid Glass around an item — around a Menu that surface comes out an oval.
	// The shared surface is hidden and the label draws the same circle the
	// corner buttons draw, so the two controls read as one object.
	private var _importDiameter: CGFloat {
		if #available(iOS 26.0, *) { return 44 }
		return 38
	}

	@ToolbarContentBuilder
	private var _importToolbar: some ToolbarContent {
		if #available(iOS 26.0, *) {
			ToolbarItem(placement: .topBarTrailing) {
				_importMenu
			}
			.sharedBackgroundVisibility(.hidden)
		} else {
			ToolbarItem(placement: .topBarTrailing) {
				_importMenu
			}
		}
	}

	private var _importMenu: some View {
		Menu {
			Button { BSHaptics.tap(); _isImportingManaged = true } label: { Label("Import Component Files", systemImage: "doc.badge.plus") }
			Button { BSHaptics.tap(); _isImportingArchive = true } label: { Label("Import from IPA / ZIP", systemImage: "archivebox") }
			Section {
				Button { BSHaptics.tap(); _showCreateFolder = true } label: { Label("Create Folder", systemImage: "folder.badge.plus") }
			}
		} label: {
			BSGlyphView(kind: .plus, size: 19)
				.foregroundStyle(Color.primary)
				.frame(width: _importDiameter, height: _importDiameter)
				.bsGlassCircle(interactive: true)
		}
		.accessibilityLabel("Add to Tweak Vault")
	}

	private var _errorAlert: Alert {
		Alert(title: Text("Tweak Vault"), message: Text(verbatim: _errorMessage ?? ""), dismissButton: .default(Text("OK")) { _errorMessage = nil })
	}

	var body: some View {
		_contentView
			.bsScreen()
			.tint(BS.accent)
			.toolbar {
				_importToolbar
			}
			// Keep import/folder presenters on the stable root. The content switches
			// between empty state, loading state, and the list; attaching these sheets
			// to the list made every + action silently fail when the vault was empty.
			.sheet(isPresented: $_isImportingManaged) {
				FileImporterRepresentableView(allowedContentTypes: [.dylib, .deb, .framework, .tweakBundle, .appExtension], allowsMultipleSelection: true) { urls in
					guard !urls.isEmpty else { return }
					if _libraryStore.importTweak(name: "", from: urls) == nil {
						_errorMessage = _libraryStore.lastPersistenceError ?? "The selected files could not be added to the managed library."
					} else {
						_infoMessage = "Imported \(urls.count) managed component(s)."
					}
				}
				.ignoresSafeArea()
			}
			.sheet(isPresented: $_isImportingArchive) {
				FileImporterRepresentableView(allowedContentTypes: [.ipa, .tipa, .zip], allowsMultipleSelection: false) { urls in
					guard let url = urls.first else { return }
					_archiveImportTask?.cancel()
					_archiveImportTask = Task { @MainActor in await _importArchiveIntoManagedLibrary(url) }
				}
				.ignoresSafeArea()
			}
			.sheet(isPresented: $_showArchiveCandidateReview, onDismiss: {
				if _pendingArchiveExtraction != nil { _cleanupPendingArchiveReview() }
			}) {
				NavigationStack {
					ScrollView {
						VStack(alignment: .leading, spacing: WSSpacing.xl) {
							TweakVaultCard(title: "\(_selectedArchiveCandidates.count) of \(_pendingArchiveCandidates.count) selected") {
								Text("Choose which discovered tweak components to store. Ordinary app frameworks may also be listed; only import components you intend to inject.")
									.font(.footnote).foregroundStyle(.secondary)
									.fixedSize(horizontal: false, vertical: true)
									.padding(WSSpacing.lg)
								ForEach(_pendingArchiveCandidates, id: \.absoluteString) { candidate in
									TweakVaultHairline()
									Toggle(isOn: Binding(get: { _selectedArchiveCandidates.contains(candidate) }, set: { selected in
										if selected { _selectedArchiveCandidates.insert(candidate) } else { _selectedArchiveCandidates.remove(candidate) }
									})) {
										VStack(alignment: .leading, spacing: 3) {
											Text(candidate.lastPathComponent).font(.subheadline.weight(.medium))
											Text(candidate.pathComponents.suffix(4).joined(separator: "/")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
											Text(candidate.pathExtension.uppercased()).font(.caption2.monospaced()).foregroundStyle(BS.accentText)
										}
									}
									.padding(WSSpacing.lg)
								}
							}
						}
						.padding(.horizontal, WSSpacing.screenPadding)
						.padding(.top, WSSpacing.xs)
						.padding(.bottom, WSSpacing.xxl)
					}
						.background(Color.clear)
					.navigationTitle("Review Archive Contents")
					.navigationBarTitleDisplayMode(.inline)
					.toolbar {
						ToolbarItem(placement: .cancellationAction) { Button("Cancel") { _showArchiveCandidateReview = false; _cleanupPendingArchiveReview() } }
						ToolbarItem(placement: .confirmationAction) { Button("Import Selected") { _commitArchiveReview() }.disabled(_selectedArchiveCandidates.isEmpty) }
					}
				}
					.bsLiquidGlassSheet()
			}
			.sheet(isPresented: $_showCreateFolder) {
				NavigationStack {
					ScrollView {
						VStack(alignment: .leading, spacing: WSSpacing.sm) {
							TweakVaultField(title: "Folder name", text: $_newFolderName)
								.padding(.horizontal, WSSpacing.lg)
								.padding(.vertical, WSSpacing.sm)
						}
						.padding(.horizontal, WSSpacing.screenPadding)
						.padding(.top, WSSpacing.xs)
						.padding(.bottom, WSSpacing.xxl)
					}
						.background(Color.clear)
					.navigationTitle("New Folder")
					.toolbar {
						ToolbarItem(placement: .cancellationAction) { Button("Cancel") { _showCreateFolder = false } }
						ToolbarItem(placement: .confirmationAction) {
							Button("Create") {
								if _libraryStore.addFolder(name: _newFolderName) == nil {
									_errorMessage = "Enter a unique, non-empty folder name."
								} else {
									_infoMessage = "Folder created."
								}
								_newFolderName = ""
								_showCreateFolder = false
							}
						}
					}
				}
				.presentationDetents([.medium])
				.presentationDragIndicator(.visible)
					.bsLiquidGlassSheet()
			}
			.modifier(TweakVaultPresentation(
				errorMessage: $_errorMessage,
				pendingDelete: $_pendingDelete,
				infoMessage: $_infoMessage,
				showBulkDelete: $_showBulkDelete,
				showDetails: $_showDetails,
				isImporting: $_isImporting,
				delete: { _delete($0) },
				deleteSelected: { _deleteSelected() },
				storeFiles: { urls in
					_importTask?.cancel()
					_importTask = Task { @MainActor in
						_importProgress = (0, urls.count)
						var failures: [String] = []
						var imported = 0
						for url in urls {
							guard !Task.isCancelled else { break }
							if let error = await _store(url) { failures.append(error) } else { imported += 1 }
							_importProgress = (imported + failures.count, urls.count)
						}
						_loadFiles()
						_importProgress = nil
						_importTask = nil
						if !failures.isEmpty {
							_errorMessage = .localized("Imported %lld of %lld files. Failures: %@", arguments: imported, urls.count, failures.prefix(4).joined(separator: "\n"))
						} else if imported > 0 {
							_infoMessage = .localized("Imported %lld tweak files.", arguments: imported)
						}
					}
				}
			))
			.onAppear { _loadFiles() }
			.onDisappear { _filesTask?.cancel(); _archiveImportTask?.cancel() }
			.navigationTitle(.localized("Tweak Vault"))
	}

	@ViewBuilder
	private var _contentView: some View {
		if let progress = _importProgress {
			VStack(spacing: WSSpacing.md) {
				BSProgressRing(
					fraction: Double(progress.completed) / Double(max(1, progress.total)),
					size: 40,
					lineWidth: 3,
					showsStop: false
				)
				.accessibilityHidden(true)
				Text(verbatim: .localized("Importing %lld of %lld files…", arguments: progress.completed, progress.total))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.padding(24)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else if !_isLoaded {
			VStack(spacing: WSSpacing.md) {
				BSSpinner(size: 28, lineWidth: 3)
					.accessibilityHidden(true)
				Text(.localized("Loading Tweaks"))
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else if !_hasAnyLibraryEntries {
			emptyState
		} else {
			list
		}
	}

	// The delete sits in its own bar over the list's bottom edge, so the last
	// row is never hidden behind it — the same construction as the Library's
	// bulk bar, with the same surface.
	private var _bulkDeleteBar: some View {
		Button {
			BSHaptics.tap()
			_showBulkDelete = true
		} label: {
			Label("Delete Selected (\(_selectedURLs.count))", systemImage: "trash")
		}
		.buttonStyle(BSPrimaryButtonStyle())
		.padding(.horizontal, WSSpacing.screenPadding)
		.padding(.top, 12)
		.padding(.bottom, 10)
		.background(.bar)
		.overlay(alignment: .top) {
			Rectangle()
				.fill(BS.strokeSoft.opacity(0.4))
				.frame(height: 0.5)
		}
		.transition(.move(edge: .bottom))
	}
}

private struct TweakVaultPresentation: ViewModifier {
	@Binding var errorMessage: String?
	@Binding var pendingDelete: TweakVaultView.VaultFile?
	@Binding var infoMessage: String?
	@Binding var showBulkDelete: Bool
	@Binding var showDetails: TweakVaultView.VaultFile?
	@Binding var isImporting: Bool
	@State private var analysis: TweakDetailAnalysisState = .idle
	let delete: (TweakVaultView.VaultFile) -> Void
	let deleteSelected: () -> Void
	let storeFiles: ([URL]) -> Void

	private enum TweakDetailAnalysisState {
		case idle
		case loading
		case machO(TweakMachOAnalysis)
		case deb(TweakDebControl)
		case message(String)
	}

	func body(content: Content) -> some View {
		content
			.alert(isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
				Alert(title: Text("Tweak Vault"), message: Text(verbatim: errorMessage ?? ""), dismissButton: .default(Text("OK")) { errorMessage = nil })
			}
			.alert(item: $pendingDelete) { file in
				Alert(title: Text("Delete Tweak?"), message: Text("Delete \(file.url.lastPathComponent) from Tweak Vault?"), primaryButton: .destructive(Text("Delete")) { delete(file) }, secondaryButton: .cancel())
			}
			.confirmationDialog("Delete selected tweak files?", isPresented: $showBulkDelete, titleVisibility: .visible) {
				Button("Delete Selected", role: .destructive) { BSHaptics.tap(); deleteSelected() }
				Button("Cancel", role: .cancel) {}
			} message: { Text("Deleted files cannot be restored.") }
			.alert(isPresented: Binding(get: { infoMessage != nil }, set: { if !$0 { infoMessage = nil } })) {
				Alert(title: Text("Tweak Vault"), message: Text(verbatim: infoMessage ?? ""), dismissButton: .default(Text("OK")) { infoMessage = nil })
			}
			.sheet(item: $showDetails) { file in
				NavigationStack {
					ScrollView {
						VStack(alignment: .leading, spacing: WSSpacing.xl) {
							TweakVaultCard(title: String.localized("File Details")) {
								TweakVaultLabeledRow(title: .localized("Name"), value: file.url.lastPathComponent)
								TweakVaultHairline()
								TweakVaultLabeledRow(title: .localized("Type"), value: file.kind.title)
								TweakVaultHairline()
								TweakVaultLabeledRow(title: .localized("Size"), value: file.size.map { $0.formattedByteCount } ?? "Unavailable")
								if let date = file.modified {
									TweakVaultHairline()
									TweakVaultLabeledRow(title: .localized("Modified"), value: date.formatted(date: .abbreviated, time: .shortened))
								}
								if file.isDirectory {
									TweakVaultHairline()
									TweakVaultLabeledRow(title: .localized("Items"), value: file.fileCount.description)
								}
							}
							TweakVaultCard(title: String.localized("Compatibility & Dependencies")) {
								switch analysis {
								case .idle:
									TweakVaultAction("Analyze File") { _analyze(file) }
								case .loading:
									HStack(spacing: 8) {
										BSSpinner(size: 16, lineWidth: 2.2)
											.accessibilityHidden(true)
										Text(.localized("Analyzing file…"))
											.font(.footnote)
											.foregroundStyle(.secondary)
									}
									.padding(WSSpacing.lg)
								case .machO(let result):
									if result.linkedLibraries.isEmpty {
										Text("No linked libraries were reported.").font(.footnote).foregroundStyle(.secondary)
											.padding(WSSpacing.lg)
									} else {
										ForEach(Array(result.linkedLibraries.enumerated()), id: \.offset) { _, library in
											Label(library, systemImage: "link").font(.footnote).textSelection(.enabled)
												.padding(WSSpacing.lg)
										}
									}
									if !result.rpaths.isEmpty {
										Text("Runtime Search Paths").font(.subheadline.weight(.semibold))
											.padding(WSSpacing.lg)
										ForEach(Array(result.rpaths.enumerated()), id: \.offset) { _, path in
											Text(path).font(.footnote.monospaced()).textSelection(.enabled)
												.padding(WSSpacing.lg)
										}
									}
									ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
										Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(BS.warning)
											.padding(WSSpacing.lg)
									}
									TweakVaultHairline()
									TweakVaultAction("Reanalyze") { _analyze(file) }
								case .deb(let result):
									TweakVaultLabeledRow(title: .localized("Package"), value: result.package ?? "Unknown")
									TweakVaultHairline()
									TweakVaultLabeledRow(title: .localized("Version"), value: result.version ?? "Unknown")
									TweakVaultHairline()
									TweakVaultLabeledRow(title: .localized("Architecture"), value: result.architecture ?? "Unknown")
									TweakVaultHairline()
									Text("Declared dependency groups only. BatSign does not resolve alternatives, version constraints, architecture qualifiers or transitive dependencies against a Debian repository.").font(.caption2).foregroundStyle(.secondary)
										.padding(WSSpacing.lg)
									if !result.depends.isEmpty {
										TweakVaultHairline()
										Text("Declared Dependencies").font(.subheadline.weight(.semibold))
											.padding(WSSpacing.lg)
										ForEach(Array(result.depends.enumerated()), id: \.offset) { _, dependency in
											Text(dependency).font(.footnote).textSelection(.enabled)
												.padding(WSSpacing.lg)
										}
									}
									if let description = result.description {
										TweakVaultHairline()
										Text(description).font(.footnote).foregroundStyle(.secondary)
											.padding(WSSpacing.lg)
									}
									TweakVaultHairline()
									TweakVaultAction("Reanalyze") { _analyze(file) }
								case .message(let message):
									Text(message).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
										.padding(WSSpacing.lg)
									TweakVaultHairline()
									TweakVaultAction("Retry Analysis") { _analyze(file) }
								}
								TweakVaultHairline()
								Text("Analysis is read-only and heuristic. It cannot prove runtime compatibility or resolve every package dependency.")
									.font(.caption2).foregroundStyle(.secondary)
									.fixedSize(horizontal: false, vertical: true)
									.padding(WSSpacing.lg)
							}
							TweakVaultCard {
								ShareLink(item: file.url) {
									Label("Share File", systemImage: "square.and.arrow.up")
										.font(.subheadline.weight(.medium))
										.frame(maxWidth: .infinity, alignment: .leading)
										.padding(16)
								}
							}
						}
						.padding(.horizontal, WSSpacing.screenPadding)
						.padding(.top, WSSpacing.xs)
						.padding(.bottom, WSSpacing.xxl)
					}
						.background(Color.clear)
					.navigationTitle("Tweak Details")
					.navigationBarTitleDisplayMode(.inline)
					.task(id: file.id) { await _loadInitialAnalysis(file) }
				}
					.bsLiquidGlassSheet()
			}
			.sheet(isPresented: $isImporting) {
				FileImporterRepresentableView(allowedContentTypes: [.dylib, .deb, .framework, .tweakBundle, .appExtension], allowsMultipleSelection: true) { urls in
					guard !urls.isEmpty else { return }
					storeFiles(urls)
				}.ignoresSafeArea()
			}
	}

	@MainActor
	private func _loadInitialAnalysis(_ file: TweakVaultView.VaultFile) async { await _performAnalysis(file) }

	@MainActor
	private func _analyze(_ file: TweakVaultView.VaultFile) { Task { await _performAnalysis(file) } }

	@MainActor
	private func _performAnalysis(_ file: TweakVaultView.VaultFile) async {
		analysis = .loading
		let url = file.url
		let kind = file.kind
		let result: TweakDetailAnalysisState = await Task.detached(priority: .utility) {
			do {
				switch kind {
				case .dylib: return .machO(try TweakAnalysisService.analyzeMachO(at: url))
				case .framework:
					guard let executable = Bundle(url: url)?.executableURL else { return .message("Framework executable could not be located.") }
					return .machO(try TweakAnalysisService.analyzeMachO(at: executable))
				case .deb: return .deb(try await TweakAnalysisService.readDebControl(at: url))
				case .bundle: return .message("A .bundle is a resource container and is not necessarily an injectable binary.")
				case .appex: return .message("App extensions are placed under PlugIns and re-identified as a child of the host app; they are not injected as a dylib.")
				case .other: return .message("This file type is not supported by the analyzer.")
				}
			} catch { return .message("Analysis failed: \(error.localizedDescription)") }
		}.value
		analysis = result
	}
}

// MARK: - Sections
extension TweakVaultView {
	private var list: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.xl) {
				TweakVaultPixelHeader(count: _files.count + _allManagedComponents, animate: true)
				if _files.count + _libraryStore.tweaks.count > 2 {
					BSSearchField(placeholder: .localized("Search saved tweaks"), text: $_query, showsClearButton: false)
				}
				if !_libraryStore.tweaks.isEmpty || !_libraryStore.folders.isEmpty {
					_managedLibraryCard
				}
				_fileChips
				_selectionCard
				_yourTweaksSection
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, 28)
		}
		.safeAreaInset(edge: .bottom) {
			if !_selectedURLs.isEmpty {
				_bulkDeleteBar
			}
		}
		.animation(.snappy(duration: 0.22), value: _selectedURLs.isEmpty)
		.sheet(item: $_showManagedDetails) { selected in
			NavigationStack {
				_managedTweakDetailsView(selected)
					.navigationTitle(selected.name)
					.navigationBarTitleDisplayMode(.inline)
					.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { _showManagedDetails = nil } } }
			}
				.bsLiquidGlassSheet()
		}
		.sheet(isPresented: $_isImportingVersion) {
			FileImporterRepresentableView(allowedContentTypes: [.dylib, .deb, .framework, .tweakBundle, .appExtension], allowsMultipleSelection: true) { urls in
				guard !urls.isEmpty, let tweak = _showVersionImportFor else { return }
				if _libraryStore.importVersion(for: tweak.id, from: urls, label: "\(tweak.versions.count + 1).0") == nil {
					_errorMessage = _libraryStore.lastPersistenceError ?? "The selected version could not be imported."
				} else {
					_infoMessage = "Imported a new version of \(tweak.name)."
				}
				_showManagedDetails = _libraryStore.tweak(tweak.id)
			}.ignoresSafeArea()
		}
		.sheet(isPresented: $_showRenameFolder) {
			NavigationStack {
				ScrollView {
					VStack(alignment: .leading, spacing: WSSpacing.sm) {
						TweakVaultField(title: "Folder name", text: $_renameFolderText)
							.padding(.horizontal, WSSpacing.lg)
							.padding(.vertical, WSSpacing.sm)
					}
					.padding(.horizontal, WSSpacing.screenPadding)
					.padding(.top, WSSpacing.xs)
					.padding(.bottom, WSSpacing.xxl)
				}
					.background(Color.clear)
				.navigationTitle("Rename Folder")
				.toolbar {
					ToolbarItem(placement: .cancellationAction) { Button("Cancel") { _showRenameFolder = false } }
					ToolbarItem(placement: .confirmationAction) { Button("Save") {
						if let id = _renameFolderID { _libraryStore.renameFolder(id, to: _renameFolderText) }
						_showRenameFolder = false
					} }
				}
			}
			.presentationDetents([.medium])
				.bsLiquidGlassSheet()
		}
		.confirmationDialog("Move managed tweak", isPresented: $_showMoveFolder, titleVisibility: .visible) {
			Button("Uncategorized") { BSHaptics.tap(); if let id = _moveTweakID { _libraryStore.moveTweaks([id], to: nil) } }
			ForEach(_libraryStore.folders) { folder in
				Button(folder.name) { BSHaptics.tap(); if let id = _moveTweakID { _libraryStore.moveTweaks([id], to: folder.id) } }
			}
			Button("Cancel", role: .cancel) {}
		}
		.sheet(isPresented: Binding(get: { _shareManagedURL != nil }, set: { if !$0 { _shareManagedURL = nil } })) {
			if let url = _shareManagedURL {
				ShareLink(item: url)
					.padding(24)
					.presentationDetents([.medium])
					.bsLiquidGlassSheet()
			}
		}
		.alert("Managed Tweak Library", isPresented: Binding(get: { _exportMessage != nil }, set: { if !$0 { _exportMessage = nil } })) {
			Button("OK", role: .cancel) { _exportMessage = nil }
		} message: { Text(verbatim: _exportMessage ?? "") }
			.confirmationDialog(
				_pendingManagedDestructive?.prompt ?? "Confirm removal?",
				isPresented: Binding(get: { _pendingManagedDestructive != nil }, set: { if !$0 { _pendingManagedDestructive = nil } }),
				titleVisibility: .visible
			) {
				Button(_pendingManagedDestructive?.actionTitle ?? "Remove", role: .destructive) {
					BSHaptics.tap()
					guard let action = _pendingManagedDestructive else { return }
					switch action {
					case .tweak(let selected):
						_libraryStore.deleteTweaks([selected.id])
						if _libraryStore.lastPersistenceError == nil {
							_selectedURLs.removeAll()
							if _showManagedDetails?.id == selected.id { _showManagedDetails = nil }
							_infoMessage = "Deleted \(selected.name)."
						}
					case .version(let tweakID, let versionID, let name, let label):
						_libraryStore.deleteVersion(versionID, from: tweakID)
						if _libraryStore.lastPersistenceError == nil {
							_showManagedDetails = _libraryStore.tweak(tweakID)
							_infoMessage = "Deleted version \(label) from \(name)."
						}
					case .component(let tweakID, let versionID, let componentID, let name, let label, let fileName):
						_libraryStore.deleteComponent(componentID, from: versionID, in: tweakID)
						if _libraryStore.lastPersistenceError == nil {
							_showManagedDetails = _libraryStore.tweak(tweakID)
							_infoMessage = "Removed \(fileName) from \(name) version \(label)."
						}
					}
					if let error = _libraryStore.lastPersistenceError { _errorMessage = "Removal failed: \(error)" }
					_pendingManagedDestructive = nil
				}
				Button("Cancel", role: .cancel) { _pendingManagedDestructive = nil }
			} message: {
				Text(_pendingManagedDestructive?.explanation ?? "")
			}
	}

	private var _managedLibraryCard: some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(.localized("Managed Tweak Library"))
			VStack(alignment: .leading, spacing: 0) {
				HStack {
					Label("\(_libraryStore.tweaks.count) tweaks", systemImage: "puzzlepiece.extension")
					Spacer()
					Text("\(_allManagedComponents) components").foregroundStyle(.secondary)
				}
				.font(.caption)
				.padding(WSSpacing.lg)

				if _libraryStore.folders.isEmpty {
					ForEach(_visibleManagedTweaks) { tweak in
						TweakVaultHairline()
						_managedTweakRow(tweak)
							.padding(.horizontal, WSSpacing.lg)
					}
				} else {
					ForEach(_libraryStore.folders) { folder in
						TweakVaultHairline()
						DisclosureGroup {
							ForEach(_visibleManagedTweaks.filter { $0.folderID == folder.id }) { tweak in
								_managedTweakRow(tweak)
							}
						} label: {
							HStack(spacing: WSSpacing.sm) {
								Label(folder.name, systemImage: "folder")
								Spacer(minLength: WSSpacing.sm)
								Text(verbatim: "\(_libraryStore.tweakCount(inFolder: folder.id))")
									.font(.caption.weight(.semibold))
									.foregroundStyle(.secondary)
									.monospacedDigit()
							}
							.padding(.vertical, 10)
						}
						.padding(.horizontal, WSSpacing.lg)
						.frame(minHeight: BS.controlHeight)
						.contextMenu {
							Button("Rename Folder") { BSHaptics.tap(); _renameFolderID = folder.id; _renameFolderText = folder.name; _showRenameFolder = true }
							Button("Delete Folder", role: .destructive) { BSHaptics.tap(); _libraryStore.deleteFolder(folder.id); _infoMessage = "Folder deleted. Its tweaks were moved to Uncategorized." }
						}
					}
					if !_visibleManagedTweaks.filter({ $0.folderID == nil }).isEmpty {
						let uncategorizedTweaks = _visibleManagedTweaks.filter { $0.folderID == nil }
						TweakVaultHairline()
						DisclosureGroup(isExpanded: $_showUncategorized) {
							ForEach(uncategorizedTweaks) { tweak in
								_managedTweakRow(tweak)
							}
						} label: {
							Text(.localized("Uncategorized"))
								.font(WSType.body)
								.foregroundStyle(.primary)
								.padding(.vertical, 10)
						}
						.padding(.horizontal, WSSpacing.lg)
						.frame(minHeight: BS.controlHeight)
					}
				}
				if let error = _libraryStore.lastPersistenceError {
					TweakVaultHairline()
					Label(error, systemImage: "exclamationmark.triangle.fill")
						.font(.footnote)
						.foregroundStyle(BS.warning)
						.padding(WSSpacing.lg)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.bsCard()
		}
	}

	private var _fileChips: some View {
		let kinds: [VaultFile.Kind?] = [nil] + VaultFile.Kind.allCases.filter { kind in _files.contains { $0.kind == kind } }
		return BSChipPicker(items: kinds, selection: $_selectedKind) { kind in
			String.localized(kind?.title ?? "All")
		}
		.padding(.vertical, WSSpacing.xs)
	}

	// Sort and select live in one card: the choice, the count, and the
	// select-all. The delete itself moved to the bar at the bottom edge.
	private var _selectionCard: some View {
		VStack(alignment: .leading, spacing: 0) {
			TweakVaultPickerRow(
				title: "Sort By",
				selection: $_sortOrder,
				options: SortOrder.allCases.map { (tag: $0, label: String.localized($0.rawValue)) }
			)
			TweakVaultHairline()
			HStack(spacing: WSSpacing.md) {
				Text(verbatim: "\(_filteredFiles.count) visible")
					.font(.caption)
					.foregroundStyle(.secondary)
				Spacer(minLength: WSSpacing.md)
				Button(_filteredFiles.allSatisfy { _selectedURLs.contains($0.id) } ? .localized("Deselect All") : .localized("Select All")) {
					BSHaptics.tap()
					if _filteredFiles.allSatisfy({ _selectedURLs.contains($0.id) }) {
						_selectedURLs.subtract(_filteredFiles.map(\.id))
					} else {
						_selectedURLs.formUnion(_filteredFiles.map(\.id))
					}
				}
				.font(.caption.weight(.medium))
				.disabled(_filteredFiles.isEmpty)
			}
			.padding(WSSpacing.lg)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard()
	}

	private var _yourTweaksSection: some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(.localized("Your Tweaks"), trailing: "\(_filteredFiles.count) / \(_files.count)")
			if _filteredFiles.isEmpty {
				Text(.localized("No tweaks match this filter."))
					.font(.footnote)
					.foregroundStyle(BSStore.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(WSSpacing.lg)
					.bsCard()
			} else {
				VStack(alignment: .leading, spacing: 0) {
					ForEach(_filteredFiles) { file in
						_fileRow(file)
						TweakVaultHairline()
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.bsCard()
			}
			Text(.localized("Vault tweaks stay on this device. When signing an app, add a saved file from Signing → Tweaks."))
				.font(.footnote)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func _fileRow(_ file: VaultFile) -> some View {
		HStack(spacing: 14) {
			Button {
				if _selectedURLs.contains(file.id) { _selectedURLs.remove(file.id) } else { _selectedURLs.insert(file.id) }
			} label: { Image(systemName: _selectedURLs.contains(file.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(_selectedURLs.contains(file.id) ? BS.accentText : Color.secondary) }
			.buttonStyle(.plain).accessibilityLabel(_selectedURLs.contains(file.id) ? .localized("Deselect File") : .localized("Select File"))
			Image(systemName: file.kind.symbol)
				.font(.body)
				.foregroundStyle(BS.accentText)
				.frame(width: 30)
			VStack(alignment: .leading, spacing: 3) {
				Text(file.url.lastPathComponent)
					.font(.subheadline.weight(.semibold))
					.lineLimit(2)
				Text(verbatim: "\(file.url.pathExtension.uppercased()) · \(file.size.map { $0.formattedByteCount } ?? String.localized("Size unavailable"))")
					.font(.caption2)
					.foregroundStyle(.tertiary)
			}
			Spacer(minLength: WSSpacing.sm)
			Button { _showDetails = file } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
				.buttonStyle(.plain).accessibilityLabel(.localized("Tweak Details"))
			ShareLink(item: file.url) {
				Image(systemName: "square.and.arrow.up")
					.foregroundStyle(.secondary)
			}
			.accessibilityLabel(Text(verbatim: String.localized("Share %@", arguments: file.url.lastPathComponent)))
				.buttonStyle(.plain)
			// The trailing menu carries what the swipe used to: the destructive
			// path, plus the same two entries the row's long-press exposes.
			Menu {
				Button { BSHaptics.tap(); _showInfo(file) } label: {
					Label(.localized("File Info"), systemImage: "info.circle")
				}
				Section {
					Button(role: .destructive) { BSHaptics.tap(); _pendingDelete = file } label: {
						Label(.localized("Delete"), systemImage: "trash")
					}
				}
			} label: {
				BSGlyphView(kind: .more, size: 18)
					.foregroundStyle(BSStore.secondary)
					.frame(width: 36, height: 36)
			}
			.accessibilityLabel("Actions for \(file.url.lastPathComponent)")
		}
		.padding(WSSpacing.lg)
		.contextMenu {
			Button { _showInfo(file) } label: {
				Label(.localized("File Info"), systemImage: "info.circle")
			}
			Button(role: .destructive) { _pendingDelete = file } label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
	}

	@ViewBuilder
	private func _managedTweakRow(_ tweak: ManagedTweak) -> some View {
		HStack(spacing: 10) {
			Button { _showManagedDetails = tweak } label: {
				HStack(spacing: 10) {
					Image(systemName: tweak.selectedVersion?.components.first.map { TweakFileKind(fileExtension: URL(fileURLWithPath: $0.fileName).pathExtension) == .deb ? "shippingbox" : "puzzlepiece.extension" } ?? "puzzlepiece.extension").foregroundStyle(BS.accentText)
					VStack(alignment: .leading, spacing: 3) {
						Text(tweak.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
						Text("\(tweak.selectedVersion?.label ?? "No version") · \(tweak.selectedVersion?.components.count ?? 0) components").font(.caption2).foregroundStyle(.secondary)
					}
				}
			}
			.buttonStyle(.plain)
			Spacer()
			Toggle("Enabled", isOn: Binding(get: { _libraryStore.tweak(tweak.id)?.isEnabled ?? tweak.isEnabled }, set: { value in _libraryStore.updateTweak(tweak.id) { $0.isEnabled = value } }))
				.labelsHidden().toggleStyle(.switch)
			Menu {
				Button("Add Version") { BSHaptics.tap(); _showVersionImportFor = tweak; _isImportingVersion = true }
				Button("Move to Folder") { BSHaptics.tap(); _moveTweakID = tweak.id; _showMoveFolder = true }
				Section {
					Button("Delete Tweak", role: .destructive) { BSHaptics.tap(); _pendingManagedDestructive = .tweak(_libraryStore.tweak(tweak.id) ?? tweak) }
				}
			} label: {
				BSGlyphView(kind: .more, size: 18)
					.foregroundStyle(BSStore.secondary)
					.frame(width: 36, height: 36)
			}
			.accessibilityLabel("Actions for \(tweak.name)")
		}
		.padding(.vertical, 10)
	}

	private func _detailView(_ file: VaultFile) -> some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.xl) {
				TweakVaultCard(title: String.localized("File Details")) {
					TweakVaultLabeledRow(title: .localized("Name"), value: file.url.lastPathComponent)
					TweakVaultHairline()
					TweakVaultLabeledRow(title: .localized("Type"), value: file.kind.title)
					TweakVaultHairline()
					TweakVaultLabeledRow(title: .localized("Size"), value: file.size.map { $0.formattedByteCount } ?? .localized("Unavailable"))
					if let modified = file.modified {
						TweakVaultHairline()
						TweakVaultLabeledRow(title: .localized("Modified"), value: modified.formatted(date: .abbreviated, time: .shortened))
					}
					if file.isDirectory {
						TweakVaultHairline()
						TweakVaultLabeledRow(title: .localized("Items"), value: file.fileCount.description)
					}
					TweakVaultHairline()
					TweakVaultLabeledRow(title: .localized("Location"), value: String.localized("Tweak Vault"))
				}
				TweakVaultCard(title: String.localized("Compatibility & Dependencies")) {
					Label(.localized("Dependency metadata is not currently parsed by Tweak Vault."), systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
						.padding(WSSpacing.lg)
					TweakVaultHairline()
					Text(.localized("File type alone cannot guarantee compatibility. A future analyzer could read Debian control metadata and linked libraries without changing the signing backend.")).font(.footnote).foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(WSSpacing.lg)
				}
				TweakVaultCard {
					ShareLink(item: file.url) {
						Label(.localized("Share File"), systemImage: "square.and.arrow.up")
							.font(.subheadline.weight(.medium))
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(16)
					}
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.toolbar { ToolbarItem(placement: .confirmationAction) { Button(.localized("Done")) { _showDetails = nil } } }
	}

	private var emptyState: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.xl) {
				TweakVaultPixelHeader(count: 0, animate: true)
				// The editorial empty state the other screens use: straight on the
				// screen's own ground, no pane behind the words.
				VStack(spacing: 12) {
					Image(systemName: "shippingbox")
						.font(.system(size: 34, weight: .regular))
						.foregroundStyle(BSStore.tertiary)
					Text(.localized("No Tweaks Saved"))
						.font(.system(size: 20, weight: .bold, design: .rounded))
					Text(.localized("Import .deb, .dylib, frameworks, bundles or app extensions to build your local tweak library. Compatible files can be selected when signing an app."))
						.font(.system(size: 14))
						.foregroundStyle(BSStore.secondary)
						.multilineTextAlignment(.center)
						.padding(.horizontal, 24)
					Text("Use Import in the top right to add component files or inspect an IPA/ZIP archive.")
						.font(.footnote)
						.foregroundStyle(BSStore.tertiary)
						.multilineTextAlignment(.center)
						.padding(.horizontal, 24)
				}
				.frame(maxWidth: .infinity)
				.padding(.vertical, 48)
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, 28)
		}
	}

	private func _exportManagedTweak(_ tweak: ManagedTweak) {
		guard tweak.selectedVersion != nil else { _exportMessage = "This tweak has no version to export."; return }
		let urls = _libraryStore.exportFileURLs(for: tweak).filter { FileManager.default.fileExists(atPath: $0.path) }
		guard urls.count == tweak.selectedVersion?.components.count else { _exportMessage = "Some component files are missing. Restore the selected version before exporting it."; return }
		guard !urls.isEmpty else { _exportMessage = "The selected version has no available files."; return }
		do {
			let archive = FileManager.default.temporaryDirectory.appendingPathComponent("\(tweak.name.isEmpty ? "Tweak" : tweak.name)-\(UUID().uuidString).zip")
			try? FileManager.default.removeItem(at: archive)
			try Zip.zipFiles(paths: urls, zipFilePath: archive, password: nil, progress: nil)
			_shareManagedURL = archive
		} catch { _exportMessage = error.localizedDescription }
	}

	@MainActor
	private func _importArchiveIntoManagedLibrary(_ url: URL) async {
		_importProgress = (0, 1)
		defer {
			_importProgress = nil
			_archiveImportTask = nil
		}
		do {
			let staged = try await TweakAnalysisService.extractIPAForAnalysis(url)
			guard !Task.isCancelled else { staged.cleanup(); return }
			let candidates = try _discoverArchiveTweakComponents(under: staged.appDirectories)
			guard !candidates.isEmpty else {
				staged.cleanup()
				throw TweakAnalysisError.noTweakComponentsFound
			}
			_pendingArchiveExtraction = staged
			_pendingArchiveCandidates = candidates
			_selectedArchiveCandidates = Set(candidates)
			_pendingArchiveName = staged.appDirectories.first.flatMap { $0.pathExtension.lowercased() == "app" ? $0.deletingPathExtension().lastPathComponent : nil }
				?? url.deletingPathExtension().lastPathComponent
			_showArchiveCandidateReview = true
		} catch {
			_errorMessage = "Archive import failed: \(error.localizedDescription)"
		}
	}

	private func _commitArchiveReview() {
		let selected = _pendingArchiveCandidates.filter { _selectedArchiveCandidates.contains($0) }
		guard !selected.isEmpty else { _errorMessage = "Select at least one component to import."; return }
		guard _libraryStore.importTweak(name: _pendingArchiveName, from: selected) != nil else {
			_errorMessage = _libraryStore.lastPersistenceError ?? "The selected archive components could not be imported."
			return
		}
		_infoMessage = "Imported \(selected.count) component(s) into the managed library."
		_showArchiveCandidateReview = false
		_cleanupPendingArchiveReview()
	}

	private func _cleanupPendingArchiveReview() {
		_pendingArchiveExtraction?.cleanup()
		_pendingArchiveExtraction = nil
		_pendingArchiveCandidates = []
		_selectedArchiveCandidates.removeAll()
		_pendingArchiveName = ""
	}

	private func _discoverArchiveTweakComponents(under roots: [URL]) throws -> [URL] {
		let manager = FileManager.default
		var result: [URL] = []
		var visited = 0
		var totalBytes: Int64 = 0
		for root in roots {
			guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
				throw TweakAnalysisError.unreadableFile
			}
			while let item = enumerator.nextObject() as? URL {
				visited += 1
				guard visited <= 20_000 else { throw TweakAnalysisError.archiveLimitExceeded }
				let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
				guard values.isSymbolicLink != true else { throw TweakAnalysisError.unsafeArchiveEntry(item.lastPathComponent) }
				let ext = item.pathExtension.lowercased()
				let isDirectory = values.isDirectory == true
				if isDirectory && ["framework", "bundle", "appex"].contains(ext) {
					result.append(item)
					enumerator.skipDescendants()
					continue
				}
				if !isDirectory && ["dylib", "deb"].contains(ext) {
					guard let rawSize = values.fileSize else { throw TweakAnalysisError.unreadableFile }
					let size = Int64(rawSize)
					guard size >= 0, size <= 512 * 1024 * 1024, totalBytes <= 2 * 1024 * 1024 * 1024 - size else { throw TweakAnalysisError.archiveLimitExceeded }
					totalBytes += size
					result.append(item)
				}
			}
		}
		return result
	}

	private func _managedTweakDetailsView(_ selected: ManagedTweak) -> some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.xl) {
				TweakVaultCard(title: String.localized("Tweak")) {
					TweakVaultField(title: "Name", text: Binding(get: { _libraryStore.tweak(selected.id)?.name ?? selected.name }, set: { value in _libraryStore.updateTweak(selected.id) { $0.name = value } }))
						.padding(.horizontal, WSSpacing.lg)
						.padding(.vertical, WSSpacing.sm)
					TweakVaultHairline()
					TweakVaultField(title: "Notes", text: Binding(get: { _libraryStore.tweak(selected.id)?.notes ?? selected.notes ?? "" }, set: { value in _libraryStore.updateTweak(selected.id) { $0.notes = value.isEmpty ? nil : value } }), multiline: true)
						.padding(.horizontal, WSSpacing.lg)
						.padding(.vertical, WSSpacing.sm)
					TweakVaultHairline()
					Toggle("Enabled", isOn: Binding(get: { _libraryStore.tweak(selected.id)?.isEnabled ?? selected.isEnabled }, set: { value in _libraryStore.updateTweak(selected.id) { $0.isEnabled = value } }))
						.padding(WSSpacing.lg)
					TweakVaultHairline()
					Toggle("Inject by default", isOn: Binding(get: { _libraryStore.tweak(selected.id)?.injectByDefault ?? selected.injectByDefault }, set: { value in _libraryStore.updateTweak(selected.id) { $0.injectByDefault = value } }))
						.padding(WSSpacing.lg)
					TweakVaultHairline()
					TweakVaultPickerRow(
						title: "Automatic target rule",
						selection: Binding(get: { _libraryStore.tweak(selected.id)?.resolvedTargetRule ?? selected.resolvedTargetRule }, set: { value in _libraryStore.updateTweak(selected.id) { $0.targetRule = value } }),
						options: TweakTargetRule.allCases.map { (tag: $0, label: $0.title) }
					)
					TweakVaultHairline()
					TweakVaultField(title: "Target bundle IDs (comma-separated)", text: Binding(get: { (_libraryStore.tweak(selected.id)?.targetBundleIdentifiers ?? selected.targetBundleIdentifiers).joined(separator: ", ") }, set: { text in _libraryStore.updateTweak(selected.id) { $0.targetBundleIdentifiers = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } } }))
						.padding(.horizontal, WSSpacing.lg)
						.padding(.vertical, WSSpacing.sm)
					TweakVaultHairline()
					Text("Target rules apply to the app being signed. Allowlist rules never auto-inject when the app bundle ID is unknown.").font(.caption2).foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(WSSpacing.lg)
				}
				TweakVaultCard(title: String.localized("Versions")) {
					ForEach(Array((_libraryStore.tweak(selected.id)?.versions ?? selected.versions).enumerated()), id: \.element.id) { versionIndex, version in
						if versionIndex > 0 { TweakVaultHairline() }
						HStack {
							VStack(alignment: .leading, spacing: 2) {
								Text(version.label)
								Text("\(version.components.count) components · \(version.totalSize.formattedByteCount)").font(.caption).foregroundStyle(.secondary)
							}
							Spacer()
							if version.id == (_libraryStore.tweak(selected.id)?.selectedVersionID ?? selected.selectedVersionID) {
								Image(systemName: "checkmark.circle.fill").foregroundStyle(BS.accentText)
							} else {
								Button("Select") { _libraryStore.selectVersion(version.id, for: selected.id) }
							}
							Menu {
								if version.id != (_libraryStore.tweak(selected.id)?.selectedVersionID ?? selected.selectedVersionID) {
									Button("Select Version") { BSHaptics.tap(); _libraryStore.selectVersion(version.id, for: selected.id) }
								}
								Section {
									Button("Delete Version", role: .destructive) {
										BSHaptics.tap()
										_pendingManagedDestructive = .version(tweakID: selected.id, versionID: version.id, tweakName: selected.name, versionLabel: version.label)
									}
								}
							} label: {
								BSGlyphView(kind: .more, size: 18)
									.foregroundStyle(BSStore.secondary)
									.frame(width: 36, height: 36)
							}
							.accessibilityLabel("Version Actions")
						}
						.padding(WSSpacing.lg)
						ForEach(version.components) { component in
							TweakVaultHairline()
							HStack(spacing: 8) {
								Toggle(isOn: Binding(get: {
									_libraryStore.tweak(selected.id)?.versions.first(where: { $0.id == version.id })?.components.first(where: { $0.id == component.id })?.isEnabled ?? component.isEnabled
								}, set: { value in
									_libraryStore.updateTweak(selected.id) { tweak in
										guard let vi = tweak.versions.firstIndex(where: { $0.id == version.id }), let ci = tweak.versions[vi].components.firstIndex(where: { $0.id == component.id }) else { return }
										tweak.versions[vi].components[ci].isEnabled = value
									}
								})) { Text(component.fileName).font(.footnote) }
								Menu {
									Button("Analyze Component") {
										BSHaptics.tap()
										_openManagedAnalysis(tweakID: selected.id, version: version, component: component)
									}
									Button("Share Component") {
										BSHaptics.tap()
										guard let fileURL = _libraryStore.fileURL(for: selected.id, version: version, component: component) else {
											_errorMessage = "The stored component is missing or outside the managed library. Re-import it before sharing."
											return
										}
										_shareManagedURL = fileURL
									}
									Section {
										Button("Remove Component", role: .destructive) {
											BSHaptics.tap()
											_pendingManagedDestructive = .component(tweakID: selected.id, versionID: version.id, componentID: component.id, tweakName: selected.name, versionLabel: version.label, fileName: component.fileName)
										}
									}
								} label: {
									BSGlyphView(kind: .more, size: 18)
										.foregroundStyle(BSStore.secondary)
										.frame(width: 36, height: 36)
								}
								.accessibilityLabel("Component Actions")
							}
							.padding(WSSpacing.lg)
						}
					}
				}
				TweakVaultCard(title: String.localized("Injection Defaults")) {
					Toggle("Use custom injection settings", isOn: Binding(get: { _libraryStore.tweak(selected.id)?.configuration.useCustomSettings ?? selected.configuration.useCustomSettings }, set: { value in _libraryStore.updateTweak(selected.id) { $0.configuration.useCustomSettings = value } }))
						.padding(WSSpacing.lg)
					let current = _libraryStore.tweak(selected.id)?.configuration ?? selected.configuration
					if current.useCustomSettings {
						TweakVaultHairline()
						TweakVaultPickerRow(
							title: "Load command",
							selection: Binding(get: { _libraryStore.tweak(selected.id)?.configuration.injectPath ?? selected.configuration.injectPath ?? .executable_path }, set: { value in _libraryStore.updateTweak(selected.id) { $0.configuration.injectPath = value } }),
							options: Options.InjectPath.allCases.map { (tag: $0, label: $0.rawValue) }
						)
						TweakVaultHairline()
						TweakVaultPickerRow(
							title: "Destination",
							selection: Binding(get: { _libraryStore.tweak(selected.id)?.configuration.injectFolder ?? selected.configuration.injectFolder ?? .frameworks }, set: { value in _libraryStore.updateTweak(selected.id) { $0.configuration.injectFolder = value } }),
							options: Options.InjectFolder.allCases.map { (tag: $0, label: $0.rawValue) }
						)
						TweakVaultHairline()
						Toggle("Inject into app extensions", isOn: Binding(get: { _libraryStore.tweak(selected.id)?.configuration.injectIntoExtensions ?? selected.configuration.injectIntoExtensions }, set: { value in _libraryStore.updateTweak(selected.id) { $0.configuration.injectIntoExtensions = value } }))
							.padding(WSSpacing.lg)
						TweakVaultHairline()
						TweakVaultField(title: "Extension bundle IDs (comma-separated; blank = all)", text: Binding(get: { (_libraryStore.tweak(selected.id)?.configuration.extensionTargetBundleIdentifiers ?? selected.configuration.extensionTargetBundleIdentifiers ?? []).joined(separator: ", ") }, set: { text in _libraryStore.updateTweak(selected.id) { $0.configuration.extensionTargetBundleIdentifiers = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } } }))
							.padding(.horizontal, WSSpacing.lg)
							.padding(.vertical, WSSpacing.sm)
						TweakVaultHairline()
						Text("When specific extension IDs are entered, only those exact extensions are targeted. Missing IDs fail the injection rather than widening scope.").font(.caption2).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
							.padding(WSSpacing.lg)
					}
				}
				TweakVaultCard(title: String.localized("Actions")) {
					TweakVaultAction("Add Version") { _showVersionImportFor = selected; _isImportingVersion = true }
					TweakVaultHairline()
					TweakVaultAction("Export Selected Version") { _exportManagedTweak(_libraryStore.tweak(selected.id) ?? selected) }
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.sheet(isPresented: $_showManagedAnalysis, onDismiss: { _managedAnalysisRequest = nil }) {
			_managedAnalysisSheet
		}
	}

	private var _managedAnalysisSheet: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: WSSpacing.xl) {
					if let request = _managedAnalysisRequest {
						TweakVaultCard(title: String.localized("Component")) {
							TweakVaultLabeledRow(title: .localized("File"), value: request.component.fileName)
							TweakVaultHairline()
							TweakVaultLabeledRow(title: .localized("Type"), value: request.component.kind.rawValue.uppercased())
							TweakVaultHairline()
							TweakVaultLabeledRow(title: .localized("Size"), value: request.component.fileSize.formattedByteCount)
						}
					}
					TweakVaultCard(title: String.localized("Compatibility & Dependencies")) {
						switch _managedAnalysisState {
						case .loading:
							HStack(spacing: 8) {
								BSSpinner(size: 16, lineWidth: 2.2)
									.accessibilityHidden(true)
								Text(.localized("Analyzing component…"))
									.font(.footnote)
									.foregroundStyle(.secondary)
							}
							.padding(WSSpacing.lg)
						case .machO(let result):
							if result.linkedLibraries.isEmpty {
								Text("No linked libraries were reported.").font(.footnote).foregroundStyle(.secondary)
									.padding(WSSpacing.lg)
							} else {
								ForEach(result.linkedLibraries, id: \.self) { library in
									Label(library, systemImage: "link").font(.footnote).textSelection(.enabled)
										.padding(WSSpacing.lg)
								}
							}
							if !result.rpaths.isEmpty {
								Text("Runtime Search Paths").font(.subheadline.weight(.semibold))
									.padding(WSSpacing.lg)
								ForEach(result.rpaths, id: \.self) { path in
									Text(path).font(.footnote.monospaced()).textSelection(.enabled)
										.padding(WSSpacing.lg)
								}
							}
							ForEach(result.warnings, id: \.self) { warning in
								Label(warning, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(BS.warning)
									.padding(WSSpacing.lg)
							}
							TweakVaultHairline()
							TweakVaultAction("Reanalyze") { _managedAnalysisState = .loading; Task { await _performManagedAnalysis() } }
						case .deb(let result):
							TweakVaultLabeledRow(title: .localized("Package"), value: result.package ?? "Unknown")
							TweakVaultHairline()
							TweakVaultLabeledRow(title: .localized("Version"), value: result.version ?? "Unknown")
							TweakVaultHairline()
							TweakVaultLabeledRow(title: .localized("Architecture"), value: result.architecture ?? "Unknown")
							TweakVaultHairline()
							TweakVaultLabeledRow(title: .localized("Maintainer"), value: result.maintainer ?? "Unknown")
							if !result.depends.isEmpty {
								TweakVaultHairline()
								Text("Declared Dependencies").font(.subheadline.weight(.semibold))
									.padding(WSSpacing.lg)
								ForEach(Array(result.depends.enumerated()), id: \.offset) { _, dependency in
									Text(dependency).font(.footnote).textSelection(.enabled)
										.padding(WSSpacing.lg)
								}
							}
							if let description = result.description {
								TweakVaultHairline()
								Text(description).font(.footnote).foregroundStyle(.secondary)
									.padding(WSSpacing.lg)
							}
							TweakVaultHairline()
							Text("Dependency declarations are reported, not resolved against a Debian repository.").font(.caption2).foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
								.padding(WSSpacing.lg)
							TweakVaultHairline()
							TweakVaultAction("Reanalyze") { _managedAnalysisState = .loading; Task { await _performManagedAnalysis() } }
						case .message(let message):
							Text(message).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
								.padding(WSSpacing.lg)
							TweakVaultHairline()
							TweakVaultAction("Retry Analysis") { _managedAnalysisState = .loading; Task { await _performManagedAnalysis() } }
						}
						TweakVaultHairline()
						Text("Analysis is read-only and heuristic. It cannot prove runtime compatibility or guarantee that an app will launch after injection.")
							.font(.caption2).foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
							.padding(WSSpacing.lg)
					}
				}
				.padding(.horizontal, WSSpacing.screenPadding)
				.padding(.top, WSSpacing.xs)
				.padding(.bottom, WSSpacing.xxl)
			}
				.background(Color.clear)
			.navigationTitle("Component Analysis")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { _showManagedAnalysis = false } } }
			.task(id: _managedAnalysisRequest?.id) { await _performManagedAnalysis() }
		}
			.bsLiquidGlassSheet()
	}

	private func _openManagedAnalysis(tweakID: UUID, version: TweakLibraryVersion, component: TweakLibraryComponent) {
		guard let url = _libraryStore.fileURL(for: tweakID, version: version, component: component) else {
			_managedAnalysisRequest = nil
			_managedAnalysisState = .message("The stored component is missing or outside the managed library. Re-import it before analyzing.")
			_showManagedAnalysis = true
			return
		}
		_managedAnalysisRequest = ManagedAnalysisRequest(tweakID: tweakID, version: version, component: component, url: url)
		_managedAnalysisState = .loading
		_showManagedAnalysis = true
	}

	@MainActor
	private func _performManagedAnalysis() async {
		guard let request = _managedAnalysisRequest else { return }
		_managedAnalysisState = .loading
		let result: ManagedAnalysisState = await Task.detached(priority: .utility) {
			guard FileManager.default.fileExists(atPath: request.url.path) else {
				return .message("The stored component is missing. Re-import this component or version.")
			}
			do {
				switch request.component.kind {
				case .dylib:
					return .machO(try TweakAnalysisService.analyzeMachO(at: request.url))
				case .framework:
					guard let executable = Bundle(url: request.url)?.executableURL else { return .message("Framework executable could not be located.") }
					return .machO(try TweakAnalysisService.analyzeMachO(at: executable))
				case .deb:
					return .deb(try await TweakAnalysisService.readDebControl(at: request.url))
				case .bundle:
					return .message("A .bundle is a resource container and is not necessarily an injectable binary.")
				case .appExtension:
					return .message("An app extension is a nested executable bundle, not a dylib. It must be placed and re-identified as a child of the signed app.")
				case .other:
					return .message("This component type is not supported by the analyzer.")
				}
			} catch {
				return .message("Analysis failed: \(error.localizedDescription)")
			}
		}.value
		guard _managedAnalysisRequest?.id == request.id else { return }
		_managedAnalysisState = result
	}
}

/// A small native pixel matrix gives the Vault an identity without a mascot or
/// a raster illustration. The sweep advances at 4 Hz; Reduce Motion freezes it.
private struct TweakVaultPixelHeader: View {
	let count: Int
	let animate: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		HStack(spacing: WSSpacing.lg) {
			TimelineView(.animation(minimumInterval: 0.24, paused: !animate || reduceMotion)) { timeline in
				TweakVaultPixelMatrix(phase: reduceMotion ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate / 0.24) % 18)
			}.frame(width: 112, height: 52)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 5) {
				Text("BATSign / TWEAK VAULT")
					.font(.system(size: 10, weight: .bold, design: .monospaced))
					.tracking(1.0)
					.foregroundStyle(.secondary)
				Text(.localized("Tweak Vault"))
					.font(.system(.title3, design: .rounded).weight(.bold))
				Text(count == 1 ? "1 saved component" : "\(count) saved components")
					.font(.caption).foregroundStyle(.secondary)
			}
			Spacer(minLength: 0)
		}
		.padding(WSSpacing.lg)
		.bsGlass(cornerRadius: BS.radiusCard)
	}
}

private struct TweakVaultPixelMatrix: View {
	let phase: Int

	var body: some View {
		Canvas { context, size in
			let columns = 18
			let rows = 8
			let pixel: CGFloat = 4
			let step: CGFloat = 6
			let originX = max(0, (size.width - CGFloat(columns - 1) * step - pixel) / 2)
			let originY = max(0, (size.height - CGFloat(rows - 1) * step - pixel) / 2)
			for row in 0..<rows {
				for column in 0..<columns {
					let distance = abs(column - phase % columns)
					let circularDistance = min(distance, columns - distance)
					let pulse = circularDistance <= 1 && (row + phase / 3) % 2 == 0
					let grain = (column * 7 + row * 11) % 17
					guard pulse || grain < 5 else { continue }
					let rect = CGRect(x: originX + CGFloat(column) * step, y: originY + CGFloat(row) * step, width: pixel, height: pixel)
					let color = pulse ? BS.accent : Color.primary.opacity(grain < 2 ? 0.65 : 0.24)
					context.fill(Path(roundedRect: rect, cornerRadius: 0.6), with: .color(color))
				}
			}
		}
	}
}

// MARK: - Card chrome

/// One card group: the uppercase header sits above the surface, and the rows
/// carry their own padding inside it — the construction Sources draws its
/// Featured and Actions cards with.
private struct TweakVaultCard<Content: View>: View {
	let title: String?
	let trailing: String?
	@ViewBuilder var content: Content

	init(title: String? = nil, trailing: String? = nil, @ViewBuilder content: () -> Content) {
		self.title = title
		self.trailing = trailing
		self.content = content()
	}

	var body: some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			if let title {
				BSSectionHeader(title, trailing: trailing)
			}
			VStack(alignment: .leading, spacing: 0) { content }
				.frame(maxWidth: .infinity, alignment: .leading)
				.bsCard()
		}
	}
}

/// The only separator this app draws: a half-point hairline, inset to match
/// the rows around it. `inset: 0` is for rows that already sit inside a
/// padded container (a disclosure group's own content).
private struct TweakVaultHairline: View {
	var inset: CGFloat = WSSpacing.lg

	var body: some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.horizontal, inset)
	}
}

/// The row a `LabeledContent` used to be: the key on the left, the value
/// trailing in the secondary label, overridable to two lines so a long path
/// or timestamp never truncates.
private struct TweakVaultLabeledRow: View {
	let title: String
	let value: String

	var body: some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(.subheadline)
			Spacer(minLength: WSSpacing.md)
			Text(verbatim: value)
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.trailing)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding(WSSpacing.lg)
		.accessibilityElement(children: .combine)
	}
}

/// The card's picker row: label on the left, current value and the menu
/// chevron trailing, with the `Picker` inside a `Menu` — the same construction
/// as `SettingsView._pickerRow`, because a styled picker will not take a
/// custom label cleanly.
private struct TweakVaultPickerRow<Selection: Hashable>: View {
	let title: String
	@Binding var selection: Selection
	let options: [(tag: Selection, label: String)]

	@ViewBuilder
	var body: some View {
		let current = options.first(where: { $0.tag == selection })?.label ?? ""
		Menu {
			Picker(selection: $selection) {
				ForEach(options.indices, id: \.self) { index in
					Text(options[index].label).tag(options[index].tag)
				}
			} label: {
				Text(.localized(title))
			}
		} label: {
			HStack(spacing: 6) {
				Text(.localized(title))
					.font(.subheadline)
				Spacer(minLength: WSSpacing.sm)
				Text(current)
					.font(.subheadline)
					.foregroundStyle(BSStore.secondary)
					.lineLimit(1)
				Image(systemName: "chevron.up.chevron.down")
					.font(.system(size: 11, weight: .bold))
					.foregroundStyle(BSStore.secondary)
			}
		}
		.accessibilityLabel(.localized(title))
		.accessibilityValue(current)
		.padding(WSSpacing.lg)
	}
}

/// The canonical field box around a screen-owned `TextField`: padding, fill,
/// hairline and the input rules in one modifier, exactly as the search field
/// wears it. The title stays the field's own placeholder and accessibility
/// label, so every key the old Form row used is still the same key.
private struct TweakVaultField: View {
	let title: LocalizedStringKey
	@Binding var text: String
	var multiline: Bool = false

	@ViewBuilder
	var body: some View {
		if multiline {
			TextField(title, text: $text, axis: .vertical)
				.bsSearchField()
		} else {
			TextField(title, text: $text)
				.bsSearchField()
		}
	}
}

/// A card's action row: the same construction as Sources' Actions card —
/// medium subheadline, leading, full-width tap target, its own haptic.
private struct TweakVaultAction: View {
	let title: String
	let action: () -> Void

	init(_ title: String, action: @escaping () -> Void) {
		self.title = title
		self.action = action
	}

	var body: some View {
		Button {
			BSHaptics.tap()
			action()
		} label: {
			Text(.localized(title))
				.font(.subheadline.weight(.medium))
				.foregroundStyle(.primary)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(16)
		}
		.buttonStyle(.plain)
	}
}

// MARK: - Actions
extension TweakVaultView {
	private func _loadFiles() {
		let token = UUID()
		_filesToken = token
		_filesTask?.cancel()
		_filesTask = Task.detached(priority: .utility) {
			let urls = TweakVaultView.vaultFiles()
			let entries = urls.map { url -> VaultFile in
				let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
				let isDirectory = values?.isDirectory ?? false
				let count = isDirectory ? ((try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? 0) : 0
				return VaultFile(
					url: url,
					size: values?.fileSize.map(Int64.init),
					modified: values?.contentModificationDate,
					isDirectory: isDirectory,
					fileCount: count
				)
			}
			guard !Task.isCancelled else { return }
			await MainActor.run {
				guard _filesToken == token else { return }
				_files = entries
				_selectedURLs.formIntersection(Set(entries.map(\.id)))
				_isLoaded = true
			}
		}
	}

	private func _store(_ url: URL) async -> String? {
		let result: String? = await Task.detached(priority: .utility) { () -> String? in
			let secured = url.startAccessingSecurityScopedResource()
			defer { if secured { url.stopAccessingSecurityScopedResource() } }
			let ext = url.pathExtension.lowercased()
			let directoryKinds: Set<String> = ["framework", "bundle", "appex"]
			let fileKinds: Set<String> = ["deb", "dylib"]
			guard directoryKinds.contains(ext) || fileKinds.contains(ext) else {
				return String.localized("%@ is not a supported tweak file.", arguments: url.lastPathComponent)
			}
			guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]),
				values.isSymbolicLink != true,
				(directoryKinds.contains(ext) == (values.isDirectory == true)) else {
				return String.localized("The type and contents of %@ do not match.", arguments: url.lastPathComponent)
			}
			guard let rootAttributes = try? FileManager.default.attributesOfItem(atPath: url.path),
				let rootType = rootAttributes[.type] as? FileAttributeType,
				(directoryKinds.contains(ext) ? rootType == .typeDirectory : rootType == .typeRegular) else {
				return "Special files and symbolic links cannot be imported into the Tweak Vault."
			}
			let directory = TweakVaultView.vaultDirectory
			do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
			catch { return String.localized("Couldn't open the tweak vault: %@", arguments: error.localizedDescription) }

			// Limit both leaf files and recursive bundles. Skip symbolic links so
			// a crafted bundle cannot make the scanner/copy escape its own tree.
			let maxBytes: Int64 = 128 * 1024 * 1024
			if values.isDirectory != true {
				guard let size = values.fileSize, Int64(size) >= 0, Int64(size) <= maxBytes else { return "\(url.lastPathComponent) exceeds the 128 MB import limit or has unknown size." }
			} else {
				let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles])
				guard let enumerator else { return "The contents of \(url.lastPathComponent) could not be safely inspected." }
				var bytes: Int64 = 0
				var count = 0
				while let item = enumerator.nextObject() as? URL {
					count += 1
					guard count <= 5000 else { return "\(url.lastPathComponent) contains too many entries (limit: 5,000)." }
					guard let itemValues = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]), itemValues.isSymbolicLink != true,
						let itemAttributes = try? FileManager.default.attributesOfItem(atPath: item.path),
						let itemType = itemAttributes[.type] as? FileAttributeType,
						itemType == .typeDirectory || itemType == .typeRegular else {
						return "Symbolic links are not allowed inside imported tweak bundles."
					}
					if itemType == .typeRegular {
						guard let itemSize = itemValues.fileSize, Int64(itemSize) >= 0, bytes <= maxBytes - Int64(itemSize) else {
							return "\(url.lastPathComponent) exceeds the 128 MB import limit or has unknown size."
						}
						bytes += Int64(itemSize)
					}
					guard bytes <= maxBytes else { return "\(url.lastPathComponent) exceeds the 128 MB import limit." }
				}
			}

			var destination = directory.appendingPathComponent(url.lastPathComponent)
			var counter = 1
			while FileManager.default.fileExists(atPath: destination.path) {
				let base = (url.lastPathComponent as NSString).deletingPathExtension
				destination = directory.appendingPathComponent("\(base) (\(counter)).\(ext)")
				counter += 1
			}
			do {
				try FileManager.default.copyItem(at: url, to: destination)
				// Re-check the copied tree so a source mutation between preflight and copy
				// cannot leave an unsafe partial entry in the vault.
				if directoryKinds.contains(ext) {
					guard let copiedEnumerator = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: [.isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles]) else {
						try? FileManager.default.removeItem(at: destination)
						return "The copied bundle could not be safely inspected."
					}
					var copiedCount = 0
					var copiedBytes: Int64 = 0
					while let item = copiedEnumerator.nextObject() as? URL {
						copiedCount += 1
						guard copiedCount <= 5000, let itemValues = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey]), itemValues.isSymbolicLink != true else {
							try? FileManager.default.removeItem(at: destination)
							return "The copied bundle failed safety validation."
						}
						let itemSize = Int64(itemValues.fileSize ?? 0)
						guard itemSize >= 0, copiedBytes <= maxBytes - itemSize else {
							try? FileManager.default.removeItem(at: destination)
							return "The copied bundle exceeds the 128 MB import limit."
						}
						copiedBytes += itemSize
					}
				} else {
					let copiedValues = try destination.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
					guard copiedValues.isSymbolicLink != true, let size = copiedValues.fileSize, Int64(size) <= maxBytes else {
						try? FileManager.default.removeItem(at: destination)
						return "The copied file failed safety validation."
					}
				}
				return nil
			} catch {
				try? FileManager.default.removeItem(at: destination)
				return String.localized("Couldn't import %@: %@", arguments: url.lastPathComponent, error.localizedDescription)
			}
		}.value
		return result
	}

	private func _deleteSelected() {
		let selected = _files.filter { _selectedURLs.contains($0.id) }
		var failures: [String] = []
		for file in selected {
			do { try FileManager.default.removeItem(at: file.url) }
			catch { failures.append("\(file.url.lastPathComponent): \(error.localizedDescription)") }
		}
		_selectedURLs.removeAll()
		_loadFiles()
		let deleted = selected.count - failures.count
		if failures.isEmpty { _infoMessage = .localized("Deleted %lld tweak files.", arguments: deleted) }
		else { _errorMessage = .localized("Deleted %lld files; %lld failed: %@", arguments: deleted, failures.count, failures.prefix(3).joined(separator: "\n")) }
	}

	private func _delete(_ file: VaultFile) {
		do {
			try FileManager.default.removeItem(at: file.url)
			_pendingDelete = nil
			_loadFiles()
		} catch {
			_pendingDelete = nil
			_errorMessage = .localized("Couldn't delete %@: %@", arguments: file.url.lastPathComponent, error.localizedDescription)
		}
	}

	private func _showInfo(_ file: VaultFile) {
		let date = file.modified?.formatted(date: .abbreviated, time: .shortened) ?? .localized("Unknown")
		let size = file.size.map { $0.formattedByteCount } ?? .localized("Unknown")
		_infoMessage = .localized("Type: %@\nSize: %@\nModified: %@\nContents: %lld files", arguments: file.kind.title, size, date, file.fileCount)
	}
}
