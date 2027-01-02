//
//  LibraryView.swift
//  BatSign
//
//  From-scratch App Store-style library surface.
//

import SwiftUI
import CoreData
import NimbleViews
import OSLog
import UIKit

// MARK: - View
struct LibraryView: View {
	/// Embedded content can reuse the Apps hub or Activity navigation context.
	var embeddedInAppsHub = false
	var embeddedInActivity = false
	private var _usesParentNavigation: Bool { embeddedInAppsHub || embeddedInActivity }
	@Environment(\.dynamicTypeSize) private var _dynamicTypeSize
	@ObservedObject private var _downloadManager = DownloadManager.shared
	@ObservedObject private var _activityLog = ActivityLog.shared
	@ObservedObject private var _externalImports = ExternalIPAImport.shared
	@ObservedObject private var _autoSign = AutoSignManager.shared
	@ObservedObject private var _bulkSign = BSBulkSign.shared
	@StateObject var updateManager = UpdateManager.shared

	/// Whether apps are being picked to sign as one run.
	@State private var _isSelecting = false
	/// The picked apps, by uuid. A `Set` because the only questions ever asked
	/// of it are membership and count.
	@State private var _selection: Set<String> = []

	@State private var _selectedInfoAppPresenting: AnyApp?
	@State private var _selectedSigningAppPresenting: BSLibraryAppOptionsPresentation?
	@State private var _selectedAdvancedSigningAppPresenting: AnyApp?
	@State private var _pendingAppOptionsAction: (BSLibraryAppOptionsAction, AnyApp)?
	@State private var _signingEditIDForDismissal: String?
	@State private var _selectedInstallAppPresenting: AnyApp?
	@State private var _showInstallStatus = false
	@State private var _isImportingPresenting = false
	@State private var _isDownloadingPresenting = false
	@State private var _downloadURLString = ""

	/// An import that produced nothing, waiting to be told. One alert on this
	/// screen and this is it — a file picker that came back empty-handed has
	/// no other way to speak.
	private struct _ImportFailure: Identifiable {
		let id = UUID()
		let fileName: String
		let reason: String
	}
	@State private var _importFailure: _ImportFailure?
	@State private var _missingSignedResult = false
	@ObservedObject private var _tabSelection = BSTabSelection.shared

	@State private var _searchText = ""
	@State private var _selectedScope: Scope = .all
	@State private var _selectedActivityScope: Scope = .all

	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>

	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _importedApps: FetchedResults<Imported>

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>

	/// The search answers, held against the exact inputs that produced them.
	///
	/// The body reads the filter several times per render — the count line,
	/// each section, the picker — and a case-insensitive name match over a
	/// few thousand apps is this screen's most repeated piece of work. The
	/// answer is kept against the query and the object ids it was taken from,
	/// so a publication that changes neither — a download reporting bytes, an
	/// update check landing — re-renders for free instead of re-filtering.
	/// The two lists memoise independently: one going stale must not pin the
	/// other to the query it was last asked under.
	private final class _SearchMemo {
		var signedQuery: String?
		var importedQuery: String?
		var signedIDs: [NSManagedObjectID] = []
		var importedIDs: [NSManagedObjectID] = []
		var signed: [Signed] = []
		var imported: [Imported] = []
	}
	@State private var _memo = _SearchMemo()

	private var _filteredSigned: [Signed] {
		let apps = _signedApps
		let ids = apps.map(\.objectID)
		if _memo.signedQuery == _searchText, _memo.signedIDs == ids { return _memo.signed }
		let filtered = apps.filter { _matches($0.name) }
		_memo.signedQuery = _searchText
		_memo.signedIDs = ids
		_memo.signed = filtered
		return filtered
	}

	private var _filteredImported: [Imported] {
		let apps = _importedApps
		let ids = apps.map(\.objectID)
		if _memo.importedQuery == _searchText, _memo.importedIDs == ids { return _memo.imported }
		let filtered = apps.filter { _matches($0.name) }
		_memo.importedQuery = _searchText
		_memo.importedIDs = ids
		_memo.imported = filtered
		return filtered
	}

	private var _filteredAppCounts: (signed: Int, imported: Int) {
		(_filteredSigned.count, _filteredImported.count)
	}


	private var _showSigned: Bool {
		_selectedScope == .all || _selectedScope == .signed
	}

	private var _showImported: Bool {
		_selectedScope == .all || _selectedScope == .imported
	}

	private var _isCompletelyEmpty: Bool {
		_filteredAppCounts.signed == 0 && _filteredAppCounts.imported == 0
	}

	private var _recentInstallStatuses: [ActivityEntry] {
		_activityLog.entries.filter {
			switch $0.kind {
			case .installRequested, .installUnconfirmed, .installDeferred, .installed, .failed:
				return true
			case .checked, .downloaded, .updated, .renewed:
				return false
			}
		}.prefix(8).map { $0 }
	}

	private var _hasInstallInProgress: Bool {
		_autoSign.currentJob != nil || _bulkSign.run != nil
	}

	private var _activityShowSigned: Bool {
		_selectedActivityScope == .all || _selectedActivityScope == .signed
	}

	private var _activityShowImported: Bool {
		_selectedActivityScope == .all || _selectedActivityScope == .imported
	}

	private var _activityHasNoAppsForFilter: Bool {
		switch _selectedActivityScope {
		case .all:
			return _filteredAppCounts.signed == 0 && _filteredAppCounts.imported == 0
		case .signed:
			return _filteredAppCounts.signed == 0
		case .imported:
			return _filteredAppCounts.imported == 0
		}
	}

	private func _applyActivityLibraryRequest() {
		guard embeddedInActivity else { return }
		switch _tabSelection.activityLibraryScope {
		case "signed": _selectedActivityScope = .signed
		case "imported": _selectedActivityScope = .imported
		default: _selectedActivityScope = .all
		}
	}
}

extension LibraryView {
	@ViewBuilder
	private var _activitySection: some View {
		VStack(alignment: .leading, spacing: WSSpacing.md) {
			Text("Downloads")
				.font(.title3.weight(.semibold))
			if _downloadManager.downloads.isEmpty {
				Text("Nothing downloading right now.")
					.font(.footnote)
					.foregroundStyle(.secondary)
			} else {
				VStack(spacing: WSSpacing.md) {
					ForEach(_downloadManager.downloads) { download in
						DownloadItemView(download: download, downloadManager: _downloadManager)
					}
				}
			}


		}
	}

	@ViewBuilder
	private var _importRecoverySection: some View {
		if !_externalImports.failedDeliveries.isEmpty {
			DisclosureGroup("Imports Needing Attention (\(_externalImports.failedDeliveries.count))") {
				VStack(alignment: .leading, spacing: WSSpacing.md) {
					ForEach(_externalImports.failedDeliveries) { failure in
						VStack(alignment: .leading, spacing: 8) {
							Text(verbatim: failure.name)
								.font(.subheadline.weight(.medium))
							Text(verbatim: failure.reason)
								.font(.footnote)
								.foregroundStyle(.secondary)
							HStack(spacing: 20) {
								if failure.canRetry {
									Button("Retry Import") { _externalImports.retry(id: failure.id) }
								}
								Button("Dismiss") { _externalImports.dismissFailure(id: failure.id) }
							}
							.buttonStyle(.plain)
							.font(.subheadline.weight(.medium))
							.frame(minHeight: 44)
						}
					}
				}
				.padding(.top, 8)
			}
			.font(.subheadline)
			.accessibilityIdentifier("import-recovery")
		}
	}

	@ViewBuilder
	private var _activityLibrarySection: some View {
		VStack(alignment: .leading, spacing: WSSpacing.md) {
				Text("Library")
					.font(.title2.weight(.bold))
				Text("Signed and imported apps stay separate and actionable.")
					.font(.footnote)
					.foregroundStyle(.secondary)

			if _activityShowSigned && !_filteredSigned.isEmpty {
				_appSection(title: "Signed", apps: _filteredSigned)
			}
			if _activityShowImported && !_filteredImported.isEmpty {
				_appSection(title: "Imported", apps: _filteredImported)
			}
				if _activityHasNoAppsForFilter { _emptyCard() }
		}
	}

	private func _matches(_ name: String?) -> Bool {
		_searchText.isEmpty || (name?.localizedCaseInsensitiveContains(_searchText) ?? false)
	}

	// MARK: Body
	var body: some View {
		Group {
			if embeddedInAppsHub || embeddedInActivity {
				_content
			} else {
				NavigationStack {
					_content
				}
			}
		}
	}

	private var _content: some View {
		Group {
			if embeddedInActivity {
				ScrollView {
						VStack(alignment: .leading, spacing: 20) {
							_activitySection
							_importRecoverySection
							_activityLibrarySection
						}
					.padding(.horizontal, 16)
					.padding(.top, 8)
					.padding(.bottom, 28)
					.bsReadableWidth()
				}
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: 22) {
						BSSignStripSlot()
						Text(_countText.uppercased())
							.font(BSStore.eyebrowFont)
							.foregroundStyle(BSStore.secondary)
							.frame(maxWidth: .infinity, alignment: .leading)
						_searchBar()
						if _showSigned && !_filteredSigned.isEmpty {
							_appSection(title: Scope.signed.title, apps: _filteredSigned)
						}
						if _showImported && !_filteredImported.isEmpty {
							_appSection(title: "Imported", apps: _filteredImported)
						}
						if _isCompletelyEmpty { _emptyCard() }
					}
					.padding(.horizontal, 16)
					.padding(.top, 4)
					.padding(.bottom, 28)
					.bsReadableWidth()
				}
			}
		}
		.bsScreen()
		.bsChrome()
		.safeAreaInset(edge: .bottom) {
			if _isSelecting && !embeddedInActivity {
				BSBulkActionBar(
					count: _selection.count,
					title: _bulkTitle,
					action: _startBulkSign,
					selectAll: _toggleSelectAll,
					cancel: _endSelecting
				)
			}
		}
		.animation(.snappy(duration: 0.22), value: _isSelecting)
		.onChange(of: _searchText) { _ in _selection.removeAll() }
			.onChange(of: _selectedScope) { _ in _selection.removeAll() }
.onAppear { _applyActivityLibraryRequest() }
				.onChange(of: _tabSelection.activityLibraryRequest) { _ in _applyActivityLibraryRequest() }
		.navigationTitle(.localized(embeddedInActivity ? "Activity" : "Library"))
		.navigationBarTitleDisplayMode(embeddedInAppsHub ? .inline : .large)
			.toolbar {
				if embeddedInActivity {
					ToolbarItem(placement: .topBarLeading) {
						Picker("Activity filter", selection: $_selectedActivityScope) {
							ForEach(Scope.allCases, id: \.self) { scope in
								Text(scope.title).tag(scope)
							}
						}
						.pickerStyle(.menu)
						.tint(BS.onSurface)
						.foregroundStyle(BS.onSurface)
						.accessibilityIdentifier("activity-filter")
					}
					ToolbarItem(placement: .topBarTrailing) {
						Button {
							_showInstallStatus = true
						} label: {
							Image(systemName: "arrow.down.app")
								.foregroundStyle(BS.onSurface)
						}
						.tint(BS.onSurface)
						.accessibilityLabel("Install status")
						.accessibilityIdentifier("activity-install-status")
					}
				} else {
					ToolbarItem(placement: embeddedInAppsHub ? .topBarTrailing : .topBarLeading) {
					if !_isCompletelyEmpty {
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
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button(.localized("Import from Files"), systemImage: "folder") {
							BSHaptics.tap(); _isImportingPresenting = true
						}
						Button(.localized("Import from Link"), systemImage: "link") {
							BSHaptics.tap(); _isDownloadingPresenting = true
						}
					} label: {
						Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
					}
					.accessibilityLabel(.localized("Add App"))
				}
			}
		}
		.refreshable { await _checkForUpdates() }
			.sheet(item: $_selectedInfoAppPresenting) { app in
				LibraryInfoView(app: app.base)
					.bsLiquidGlassSheet()
			}
			.sheet(item: $_selectedInstallAppPresenting, onDismiss: { _presentPendingSignedInstall() }) { app in
				InstallPreviewView(app: app.base, isSharing: app.archive)
					.presentationDetents([.medium, .large])
						.bsLiquidGlassSheet()
			}
				.sheet(item: $_selectedSigningAppPresenting, onDismiss: {
					if let id = _signingEditIDForDismissal {
						_tabSelection.finishSigningEdit(id)
						_signingEditIDForDismissal = nil
					}
					_finishAppOptionsDismissal()
				}) { presentation in
					LibraryAppOptionsView(
						presentation: presentation,
						hasUpdate: updateManager.update(for: presentation.app) != nil
					) { action in
						_pendingAppOptionsAction = (action, AnyApp(base: presentation.app))
						_selectedSigningAppPresenting = nil
					}
				}
				.sheet(item: $_selectedAdvancedSigningAppPresenting) { app in
					SigningView(app: app.base)
						.bsLiquidGlassSheet()
				}
				.sheet(isPresented: $_showInstallStatus) {
					NavigationStack {
						ScrollView {
							VStack(alignment: .leading, spacing: WSSpacing.md) {
								if _hasInstallInProgress { BSSignStripSlot() }
								if _recentInstallStatuses.isEmpty {
									Text(_hasInstallInProgress ? "Installation is in progress." : "No install requests yet.")
										.foregroundStyle(.secondary)
								} else {
									BSActivityTimeline(entries: _recentInstallStatuses)
								}
								}
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(20)
						}
						.navigationTitle("Install Status")
						.navigationBarTitleDisplayMode(.inline)
						.toolbar {
							ToolbarItem(placement: .confirmationAction) {
								Button("Done") { _showInstallStatus = false }
							}
						}
					}
					.presentationDetents([.medium, .large])
					.bsLiquidGlassSheet()
				}

			.sheet(isPresented: $_isImportingPresenting, onDismiss: {
				_tabSelection.isImportFilePickerPresented = false
			}) {
				FileImporterRepresentableView(
					allowedContentTypes: [.ipa, .tipa],
					allowsMultipleSelection: true,
					onDocumentsPicked: { urls in
						for url in urls {
							_ = ExternalIPAImport.shared.receive(url)
						}
						// Cancellation is a dismissal too. Import admission above
						// retains provider access before the picker releases it.
						_isImportingPresenting = false
					}
				)
				.ignoresSafeArea()
				.onAppear { _tabSelection.isImportFilePickerPresented = true }
			}
			// The link entry sheet: same presentation family as the chooser, so
			// the two surfaces a user meets back to back read as one system.
			// The download itself is the same call the old alert's OK button
			// made — same id prefix, same manager.
			.sheet(isPresented: $_isDownloadingPresenting) {
				_URLImportSheet(address: $_downloadURLString) { url in
					_ = DownloadManager.shared.startDownload(from: url, id: "BatSignManualDownload_\(UUID().uuidString)")
				}
				.presentationDetents([.fraction(0.42), .medium, .large])
					.bsLiquidGlassSheet()
			}
			// The one alert this screen shows, and only when an import has
			// already come back empty: title, the reason, one OK. Native
			// SwiftUI, drawn by the same stack the sheets above are — not a
			// `UIAlertController` hunting for a window to present in and
			// looking like a different app when it finds one.
			.alert(
				.localized("Import"),
				isPresented: Binding(
					get: { _importFailure != nil },
					set: { if !$0 { _importFailure = nil } }
				),
				presenting: _importFailure
			) { _ in
				Button(.localized("OK"), role: .cancel) {}
			} message: { failure in
				Text(verbatim: .localized(
					"Couldn’t import ‘%@’ — %@",
					arguments: failure.fileName, failure.reason
				))
			}
				.alert("Installation unavailable", isPresented: $_missingSignedResult) {
					Button("OK", role: .cancel) {}
				} message: {
					Text("The signed result is no longer available. Sign the app again and retry.")
				}
				.onReceive(NotificationCenter.default.publisher(for: Notification.Name("BatSign.installApp"))) { notification in
					guard let id = notification.userInfo?["signedAppID"] as? String, !id.isEmpty else {
						_missingSignedResult = true
						return
					}
					_tabSelection.requestSignedInstall(id)
				}
					.task(id: _tabSelection.pendingSignedInstallIDs) { _presentPendingSignedInstall() }
					.task(id: _tabSelection.pendingSigningEditIDs) { _presentPendingSigningEdit() }
				.onChange(of: _missingSignedResult) { visible in
					if !visible { _presentPendingSignedInstall() }
				}
				#if DEBUG
					.onAppear {
						if CommandLine.arguments.contains("-select") {
							// The rehearsal hook for multi-sign: a script cannot tap
							// "Select" or a row, so the mode is asked for on screen with
							// everything in it picked.
							Task { @MainActor in
								try? await Task.sleep(nanoseconds: 1_200_000_000)
								withAnimation(.snappy(duration: 0.22)) { _isSelecting = true }
								try? await Task.sleep(nanoseconds: 600_000_000)
								_toggleSelectAll()
							}
						}
				}
							#endif
				}
			}

extension LibraryView {
	private func _presentPendingSigningEdit() {
		guard _selectedSigningAppPresenting == nil,
		      let id = _tabSelection.pendingSigningEditIDs.first else { return }
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.fetchLimit = 1
		request.predicate = NSPredicate(format: "uuid == %@", id)
		guard let result = try? Storage.shared.context.fetch(request).first else {
			_tabSelection.finishSigningEdit(id)
			return
		}
		_signingEditIDForDismissal = id
		_selectedSigningAppPresenting = BSLibraryAppOptionsPresentation(app: result, startsOnInstallOptions: true)
	}

	private func _openAppOptions(_ app: any AppInfoPresentable, installOptions: Bool = false, installAsCopy: Bool = false) {
		guard !_isSelecting, _selectedSigningAppPresenting == nil,
		      _selectedAdvancedSigningAppPresenting == nil else { return }
		BSHaptics.tap()
		_selectedSigningAppPresenting = BSLibraryAppOptionsPresentation(
			app: app, startsOnInstallOptions: installOptions, installAsCopy: installAsCopy
		)
	}

	/// Never ask SwiftUI to replace a live menu sheet with an unrelated sheet.
	private func _finishAppOptionsDismissal() {
		guard let (action, wrapped) = _pendingAppOptionsAction else { return }
		_pendingAppOptionsAction = nil
		let app = wrapped.base
		switch action {
		case .info:
			_selectedInfoAppPresenting = wrapped
		case .update:
			if let update = updateManager.update(for: app) { _startUpdateDownload(update) }
		case .install:
			_selectedInstallAppPresenting = wrapped
		case .export:
			_selectedInstallAppPresenting = AnyApp(base: app, archive: true)
		case .advancedSigning:
			_selectedAdvancedSigningAppPresenting = wrapped
		case .remove:
			if let identifier = app.identifier { BSInstallWatcher.shared.retireFromLibrary(identifier) }
			Storage.shared.deleteApp(for: app)
		}
	}

	private func _presentPendingSignedInstall() {
		guard _selectedInstallAppPresenting == nil, !_missingSignedResult,
		      let id = _tabSelection.pendingSignedInstallIDs.first else { return }
		_tabSelection.consumeSignedInstall(id)
		guard let result = _signedApps.first(where: { !$0.isDeleted && $0.uuid == id }) else {
			_missingSignedResult = true
			return
		}
		_selectedInstallAppPresenting = AnyApp(base: result)
	}
}

// MARK: - URL import sheet

/// The link entry sheet behind "Download from URL": one field, a paste
/// affordance when the clipboard already holds a fetchable link, and the
/// button that starts the transfer. Lives outside `LibraryView` so it can
/// carry its own `\.dismiss` — the environment value only resolves against
/// the sheet the view is actually rendered in.
private struct _URLImportSheet: View {
	@Environment(\.dismiss) private var dismiss
	@Binding var address: String
	/// The chooser's stand-in for the old alert's OK button: same call, same
	/// download id prefix, handed back to the Library to run.
	var onDownload: (URL) -> Void

	/// http/https only, and only with a real host — anything else is not a
	/// link the downloader will treat as a package source, so the button
	/// stays asleep until the field parses as one.
	private var parsedURL: URL? {
		let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let url = URL(string: trimmed),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https",
			  url.host != nil else { return nil }
		return url
	}

	/// The clipboard, but only when offering it is worth a tap: the field is
	/// empty and the pasteboard already holds something that parses.
	private var pasteboardAddress: String? {
		let clipboard = UIPasteboard.general.string?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		guard address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
			  let pasted = clipboard,
			  !pasted.isEmpty
		else { return nil }
		guard let url = URL(string: pasted),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https",
			  url.host != nil else { return nil }
		return pasted
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				VStack(alignment: .leading, spacing: 5) {
					Text(.localized("DOWNLOAD"))
						.font(BSStore.eyebrowFont)
						.foregroundStyle(.secondary)
						.textCase(.uppercase)
						.kerning(0.6)
					Text(.localized("Download from URL"))
						.font(.system(size: 22, weight: .bold, design: .rounded))
						.accessibilityAddTraits(.isHeader)
					Text(.localized("Paste a direct link to an app package and BatSign will fetch it into your Library."))
						.font(.system(size: 15))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				HStack(spacing: 8) {
					Image(systemName: "link")
						.foregroundStyle(.secondary)
						.accessibilityHidden(true)
					TextField(.localized("https://…"), text: $address)
						.accessibilityLabel("App package URL")
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
					if let pasted = pasteboardAddress {
						Button(.localized("Paste")) {
							address = pasted
						}
						.font(.caption.weight(.semibold))
						.foregroundStyle(BS.accentText)
					}
				}
				.padding(.horizontal, 14)
				.frame(minHeight: BS.controlHeight)
				.bsCard(cornerRadius: BS.radiusControl)

				VStack(spacing: 10) {
					Button(.localized("Download")) {
						guard let url = parsedURL else { return }
						onDownload(url)
						dismiss()
					}
					.buttonStyle(BSPrimaryButtonStyle())
					.disabled(parsedURL == nil)

					Button(.localized("Cancel")) {
						address = ""
						dismiss()
					}
					.buttonStyle(BSGlassButtonStyle())
				}
			}
			.padding(.horizontal, 20)
			.padding(.top, 26)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.bsScreen()
	}
}

// MARK: - The row's trailing pill

/// Signed packages can be installed; imports offer Update, progress, or Get.
///
/// It watches the signing queue itself rather than borrowing the screen's
/// observation — the queue moves on every job a multi-sign run or an
/// auto-sign enqueues, and only this pill reads it, so only this pill
/// redraws. `WSActionButton` fires the tap haptic itself, so this never
/// fires a second one at the call site.
private struct LibraryActionPill: View {
	@ObservedObject private var _autoSign = AutoSignManager.shared

	let app: any AppInfoPresentable
	/// The update the row above already looked up for its badge — one lookup
	/// per row, not two.
	let update: AppUpdate?
	let onUpdate: (AppUpdate) -> Void
	let onInstall: () -> Void
	let onGet: () -> Void
	let onOptions: () -> Void

	var body: some View {
		if app.isSigned {
			// A signed package is available to install, not evidence it is on the device.
			WSActionButton(title: "Install", action: onInstall)
		} else if let update {
			WSActionButton(title: "Update") {
				onUpdate(update)
			}
		} else if _isInstalling {
			HStack(spacing: 8) {
				BSSpinner(size: 16)
				Text(.localized("Installing"))
					.font(.caption.weight(.semibold))
					.foregroundStyle(.secondary)
			}
			.frame(minWidth: 68, minHeight: 30)
			.accessibilityLabel(.localized("Installing"))
		} else if _autoSign.isAutoSignEnabled {
			// Manual Get always reviews the same per-app install choices,
			// regardless of the background automatic-signing preference.
			WSActionButton(title: "Get", systemImage: "arrow.down.circle", action: onGet)
		} else {
			HStack(spacing: 8) {
				Button(action: onOptions) {
					Image(systemName: "slider.horizontal.3")
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(.primary)
						.frame(width: 34, height: 30)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.plain)
.accessibilityLabel("App Options")
					.accessibilityHint("Review install options and app actions. Advanced Signing is available separately.")
				.accessibilityIdentifier("library-signing-options")

				WSActionButton(title: "Get", systemImage: "arrow.down.circle", action: onGet)
			}
		}
	}



	private var _isInstalling: Bool {
		// Keyed by uuid, not bundle id — a not-yet-installed import has no
		// identifier worth matching on, and `isBusy` already answers
		// "queued or signing right now" in one call.
		guard let uuid = app.uuid else { return false }
		return _autoSign.isBusy(uuid)
	}
}

// MARK: - Picking several

extension LibraryView {
	/// Everything this screen can sign: signed packages, then the
	/// imports — the order the list is read in, so
	/// "sign the first three" means the three at the top of the screen.
	private var _pickableApps: [any AppInfoPresentable] {
		var apps: [any AppInfoPresentable] = []
		if _showSigned {
			apps.append(contentsOf: _filteredSigned.map { $0 as any AppInfoPresentable })
		}
		if _showImported {
			apps.append(contentsOf: _filteredImported.map { $0 as any AppInfoPresentable })
		}
		return apps
	}

	private func _isPicked(_ app: any AppInfoPresentable) -> Bool {
		guard let uuid = app.uuid else { return false }
		return _selection.contains(uuid)
	}

	private func _togglePick(_ app: any AppInfoPresentable) {
		guard let uuid = app.uuid else { return }
		BSHaptics.tap()
		withAnimation(.snappy(duration: 0.2)) {
			if _selection.contains(uuid) {
				_selection.remove(uuid)
			} else {
				_selection.insert(uuid)
			}
		}
	}

	private var _bulkTitle: String {
		_selection.count == 1 ? "Sign 1 App" : "Sign \(_selection.count) Apps"
	}

	/// One run, from the apps picked. The queue does the work and the cards say
	/// what it is doing; this only has to hand it the list in the right order.
	private func _startBulkSign() {
		let apps = _pickableApps.filter { _isPicked($0) }
		guard !apps.isEmpty else { return }

		let started = BSBulkSign.shared.sign(apps, title: _bulkTitle)
		_endSelecting()

		// The only failure that can happen here is every job being refused — no
		// certificate, a retired build — and the queue has already said why per
		// app. This says that the run did not start at all, which is the part
		// none of those individual lines can. 
		if started == 0 {
			BSHaptics.error()
		}
	}

	private func _toggleSelectAll() {
		let uuids = _pickableApps.compactMap { $0.uuid }
		withAnimation(.snappy(duration: 0.2)) {
			if _selection.count >= uuids.count {
				_selection.removeAll()
			} else {
				_selection = Set(uuids)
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

	// MARK: - Sections
extension LibraryView {
	private var _countText: String {
		let counts = _filteredAppCounts
		let total = counts.signed + counts.imported
		return total == 1 ? "1 APP" : "\(total) APPS"
	}

	@ViewBuilder
	private func _searchBar() -> some View {
		VStack(alignment: .leading, spacing: 10) {
			// The canonical field — same box the Sources bar wears, so the
			// two search surfaces cannot disagree about their own surface
			// again.
			BSSearchField(placeholder: .localized("Search Library"), text: $_searchText)

			// The last stock control the screen had, now in the app's own
			// chips: accent on the selected one, the chip well on the others,
			// the tap haptic and the `.isSelected` trait carried by `BSChip`
			// itself. Three labels that fit — no scroll, no truncation.
			BSChipPicker(
				items: Scope.allCases,
				selection: $_selectedScope,
				horizontalScroll: false
			) { scope in
				scope.title
			}
		}
	}

	@ViewBuilder
	private func _appSection(title: String, apps: [any AppInfoPresentable]) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			WSSectionTitle(title: title, actionTitle: "\(apps.count)")

			VStack(spacing: 10) {
				ForEach(apps, id: \.uuid) { app in
					_appCard(app)
				}
			}
		}
	}

	@ViewBuilder
	private func _appCard(_ app: any AppInfoPresentable) -> some View {
		Group {
			if _dynamicTypeSize.isAccessibilitySize {
				_stackedAppCardContent(app)
			} else {
				ViewThatFits(in: .horizontal) {
					HStack(spacing: 14) {
						_appCardIdentity(app)
						Spacer(minLength: 0)
						if !_isSelecting { _actionPill(app) }
					}
					_stackedAppCardContent(app)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(14)
		.bsCard()
		.overlay(
			RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous)
				.strokeBorder(
					_isSelecting && _isPicked(app) ? BS.accentText : .clear,
					lineWidth: 1.5
				)
		)
		.contentShape(Rectangle())
		.onLongPressGesture(minimumDuration: 0.5) {
			_openAppOptions(app)
		}
		.accessibilityAction(named: "App Options") {
			_openAppOptions(app)
		}
		.animation(.snappy(duration: 0.2), value: _isSelecting)
		.animation(.snappy(duration: 0.2), value: _selection)
	}

	private func _stackedAppCardContent(_ app: any AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			_appCardIdentity(app)
			if !_isSelecting { _actionPill(app) }
		}
	}

	private func _appCardIdentity(_ app: any AppInfoPresentable) -> some View {
		HStack(spacing: 14) {
			// While apps are being picked, the row's leading edge is the picker and
			// the pill on its trailing edge goes away: a row in this mode answers
			// one question, and two controls that both look tappable is how a
			// person ends up in a signing sheet they did not ask for.
			if _isSelecting {
				let appName = app.name ?? .localized("Unknown App")
				let selectionLabelKey = _isPicked(app) ? "Deselect %@" : "Select %@"
				let selectionLabel = String.localized(selectionLabelKey).replacingOccurrences(of: "%@", with: appName)
				Button {
					_togglePick(app)
				} label: {
					Image(systemName: _isPicked(app) ? "checkmark.circle.fill" : "circle")
						.font(.system(size: 22, weight: .regular))
						.foregroundStyle(_isPicked(app) ? BS.accentText : BS.controlStroke)
						.frame(width: 44, height: 44)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(selectionLabel)
				.accessibilityValue(.localized(_isPicked(app) ? "Selected" : "Not Selected"))
				.accessibilityHint(.localized("Toggles selection for batch actions."))
				.transition(.scale(scale: 0.7).combined(with: .opacity))
			}

			BSAppIconView(app: app, size: 57)
				.overlay(alignment: .topTrailing) {
					if updateManager.update(for: app) != nil {
						Circle()
							.fill(BS.accent)
							.frame(width: 10, height: 10)
							.offset(x: 4, y: -4)
					}
				}

			VStack(alignment: .leading, spacing: 3) {
				Text(app.name ?? "Unknown")
					.font(.body.weight(.semibold))
					.foregroundStyle(.primary)
				Text(verbatim: app.version ?? "")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			.fixedSize(horizontal: false, vertical: true)
		}
		.layoutPriority(1)
	}

	@ViewBuilder
	private func _actionPill(_ app: any AppInfoPresentable) -> some View {
		// The pill watches the signing queue itself rather than borrowing the
		// screen's observation: only this pill cares whether an install is in
		// flight, and making every row re-filter because a queue entry moved
		// is how a library of a few hundred apps starts to stutter on a
		// scroll. The update is handed in — the row above already looked it
		// up for the badge, and one lookup per row is the budget.
		LibraryActionPill(
			app: app,
			update: updateManager.update(for: app),
			onUpdate: { _startUpdateDownload($0) },
			onInstall: { _selectedInstallAppPresenting = AnyApp(base: app) },
			onGet: { _openAppOptions(app, installOptions: true) },
			onOptions: { _openAppOptions(app) }
		)
	}

	private func _emptyCard() -> some View {
		// The same editorial empty state the other tabs use: straight on the
		// screen's own ground, no pane behind the words.
		VStack(spacing: 12) {
			Image(systemName: "clock.arrow.circlepath")
				.font(.system(size: 34, weight: .regular))
				.foregroundStyle(BSStore.tertiary)
			Text("No Apps Yet")
				.font(.system(size: 20, weight: .bold, design: .rounded))
			Text("Import an app or grab one from your sources.")
				.font(.system(size: 14))
				.foregroundStyle(BSStore.secondary)
				.multilineTextAlignment(.center)
				.padding(.horizontal, 24)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 48)
	}

}

// MARK: - Actions
extension LibraryView {
	enum Scope: CaseIterable {
		case all
		case signed
		case imported

		var title: String {
			switch self {
			case .all:		return "All"
			case .signed:	return "Signed"
			case .imported:	return "Imports"
			}
		}
	}

	private func _checkForUpdates() async {
		let localApps = _signedApps.map { $0 as AppInfoPresentable }
			+ _importedApps.map { $0 as AppInfoPresentable }
		await updateManager.refreshForUpdates(
			sources: Array(_sources),
			localApps: localApps
		)
	}

	private func _startUpdateDownload(_ update: AppUpdate) {
		BSHaptics.tap()
		_ = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "\(BatSignAuto.manualUpdatePrefix)_\(update.localUUID)",
			sourceProvenance: update.sourceProvenance
		)
	}
}
