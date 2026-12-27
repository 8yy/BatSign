//
//  UpdatesView.swift
//  BatSign
//
//  Clean, calm updates surface built with the WSTheme design system.
//

import SwiftUI
import CoreData
import NimbleViews

struct UpdatesView: View {
	@StateObject private var autoUpdateManager = AutoUpdateManager.shared
	@ObservedObject private var updateManager = UpdateManager.shared
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var autoSignManager = AutoSignManager.shared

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

	private var _recentlyUpdated: [Signed] {
		let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
		return _signedApps.filter { ($0.date ?? .distantPast) >= cutoff }.prefix(10).map { $0 }
	}

	private var _sortedUpdates: [AppUpdate] {
		updateManager.updates.values.sorted {
			$0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
		}
	}

	private var _isChecking: Bool {
		autoUpdateManager.isAutoChecking || updateManager.isChecking
	}

	// MARK: Body

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
					Text("BATSIGN")
						.font(BSStore.eyebrowFont)
						.foregroundStyle(BSStore.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)

					_automation()

					if !_sortedUpdates.isEmpty {
						_availableUpdates()
					}

					_heldSection()

					if _hasActivity {
						_activitySection()
					}

					if !_recentlyUpdated.isEmpty {
						_recentSection()
					}

					if _showEmpty {
						WSEmptyState(
							icon: updateManager.lastCheckSucceeded ? "checkmark.seal.fill" : "exclamationmark.arrow.triangle.2.circlepath",
							title: updateManager.lastCheckSucceeded ? "No Repository Updates Found" : "Repository Check Incomplete",
							message: "Only tracked library apps are checked. App Store migration is not supported."
						)
					}
				}
				.padding(.horizontal, WSSpacing.screenPadding)
				.padding(.top, WSSpacing.xs)
				.padding(.bottom, WSSpacing.xxl + 8)
			}
			.bsScreen()
			.navigationTitle("Updates")
			.navigationBarTitleDisplayMode(.large)
			.refreshable {
				await autoUpdateManager.checkNow(notifyWhenClean: false)
			}
		}
	}

	private var _hasActivity: Bool {
		autoSignManager.currentJob != nil || !autoSignManager.queue.isEmpty || !downloadManager.downloads.isEmpty
	}

	private var _showEmpty: Bool {
		_sortedUpdates.isEmpty && downloadManager.downloads.isEmpty && autoSignManager.currentJob == nil && autoSignManager.queue.isEmpty && !_isChecking
	}

	// MARK: Automation

	@ViewBuilder
	private func _automation() -> some View {
		VStack(spacing: WSSpacing.sm + 2) {
			WSCard {
				Toggle(isOn: Binding(
					get: { autoUpdateManager.isAutoUpdateEnabled },
					set: { autoUpdateManager.isAutoUpdateEnabled = $0 }
				)) {
					VStack(alignment: .leading, spacing: 3) {
						Text("Automatic Updates")
							.font(.body.weight(.semibold))
						Text("Updates install themselves in the background")
							.font(WSType.cardSubtitle)
							.foregroundStyle(.secondary)
					}
				}
				.tint(BS.accent)
			}

			WSCard {
				Toggle(isOn: Binding(
					get: { autoUpdateManager.isAutoRenewEnabled },
					set: { autoUpdateManager.isAutoRenewEnabled = $0 }
				)) {
					VStack(alignment: .leading, spacing: 3) {
						Text("Keep Apps Signed")
							.font(.body.weight(.semibold))
						Text("Renews your apps automatically in the background")
							.font(WSType.cardSubtitle)
							.foregroundStyle(.secondary)
					}
				}
				.tint(BS.accent)
			}

			HStack(spacing: WSSpacing.sm + 2) {
				if _isChecking {
					BSSpinner(size: 15, lineWidth: 1.8)
				}

				Text(_statusText)
					.font(.footnote)
					.foregroundStyle(.secondary)

				Spacer()

				WSActionButton(title: "Check") {
					Task { await autoUpdateManager.checkNow(notifyWhenClean: false) }
				}
			}
			.padding(.horizontal, 6)
		}
	}

	private var _statusText: String {
		if _isChecking { return .localized("Checking for Updates") }
		if updateManager.failedSourceCount > 0 {
			return "\(updateManager.failedSourceCount) repositories unavailable. Previous candidates may be stale."
		}
		if let last = autoUpdateManager.lastCheckDate {
			return .localized("Last checked %@.", arguments: last.formatted(.relative(presentation: .named)))
		}
		return .localized("Never checked.")
	}

	// MARK: Available Updates

	@ViewBuilder
	private func _availableUpdates() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.md) {
			HStack(spacing: WSSpacing.sm) {
				WSSectionHeader(title: "Available Updates")
					.frame(maxWidth: .infinity)
				WSActionButton(title: "Update All", systemImage: "arrow.down.circle", isDisabled: !_sortedUpdates.contains { !$0.isStale }) {
					_downloadAll(_sortedUpdates)
				}
			}

			VStack(spacing: WSSpacing.sm + 2) {
				ForEach(_sortedUpdates, id: \.id) { update in
					_updateCard(update)
				}
			}
		}
	}

	private func _updateCard(_ update: AppUpdate) -> some View {
		HStack(spacing: WSSpacing.md) {
			BSAppIconView(app: _resolve(update), size: 57)
				.overlay(alignment: .topTrailing) {
					Circle()
						.fill(BS.accent)
						.frame(width: 10, height: 10)
						.offset(x: 4, y: -4)
				}

			VStack(alignment: .leading, spacing: 3) {
				Text(update.appName)
					.font(.body.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				Text(verbatim: _versionText(update))
					.font(WSType.cardSubtitle)
					.foregroundStyle(.secondary)
					.lineLimit(2)
			}

			Spacer()

			// The row has to answer for the work it started. Nothing here used
			// to observe the transfer, so a tapped row stayed exactly as it was
			// — "Update" and all — while the same job was already running under
			// it, and the only place the download showed was the activity list.
			if update.isStale {
				WSActionButton(title: "Recheck", isDisabled: _isChecking) {
					Task { await autoUpdateManager.checkNow(notifyWhenClean: false) }
				}
			} else if downloadManager.getDownload(by: "\(BatSignAuto.manualUpdatePrefix)_\(update.localUUID)") != nil {
				WSActionButton(title: "Downloading", isDisabled: true) {}
					.opacity(0.6)
			} else {
				WSActionButton(title: "Update") { _download(update) }
			}
		}
		.padding(WSSpacing.cardPadding)
		.bsCard()
		.contextMenu {
			Button {
				BSHaptics.tap()
				_download(update)
			} label: { Label("Update", systemImage: "arrow.down.circle") }
			.disabled(update.isStale)
			Divider()
			Menu {
				Button { autoUpdateManager.setAutoUpdate(true, for: update.bundleIdentifier) }
					label: { Label("Automatic", systemImage: "checkmark.circle.fill") }
				Button { autoUpdateManager.setAutoUpdate(false, for: update.bundleIdentifier) }
					label: { Label("Manual", systemImage: "hand.tap") }
			} label: { Label("Auto-Update", systemImage: "automatic") }
			Divider()
			Button {
				BSHaptics.tap()
				updateManager.skip(version: update.remoteVersion, for: update.bundleIdentifier)
				updateManager.dismissUpdate(withLocalUUID: update.id)
			} label: { Label("Skip This Version", systemImage: "eye.slash") }
			Button {
				BSHaptics.tap()
				updateManager.setHeld(true, for: update.bundleIdentifier)
				updateManager.dismissUpdate(withLocalUUID: update.id)
			} label: { Label("Hold Updates for This App", systemImage: "pause.circle") }
		}
	}

	// MARK: Activity

	@ViewBuilder
	private func _activitySection() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.md) {
			WSSectionHeader(title: "Activity")

			VStack(spacing: WSSpacing.sm + 2) {
				if let job = autoSignManager.currentJob {
					_queueCard(job, isActive: true)
				}
				ForEach(autoSignManager.queue) { job in
					_queueCard(job, isActive: false)
				}
				ForEach(downloadManager.downloads, id: \.id) { download in
					WSDownloadCard(download: download)
				}
			}
		}
	}

	private func _queueCard(_ job: AutoSignManager.Job, isActive: Bool) -> some View {
		HStack(spacing: WSSpacing.md) {
			Image(systemName: isActive ? "square.and.arrow.down.fill" : "hourglass")
				.font(.title3)
				.foregroundStyle(isActive ? BS.accentText : Color.secondary)
				.frame(width: 30)

			VStack(alignment: .leading, spacing: 2) {
				Text(job.appName ?? "Unknown")
					.font(.body.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				Text(_reasonLabel(job.reason))
					.font(WSType.micro)
					.foregroundStyle(.secondary)
			}

			Spacer()

			if isActive { BSSpinner(size: 15, lineWidth: 1.8) }
		}
		.padding(WSSpacing.cardPadding)
		.bsCard()
	}

	// MARK: Recently Updated

	@ViewBuilder
	private func _recentSection() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.md) {
			WSSectionHeader(title: "Recently Updated")

			VStack(spacing: WSSpacing.sm + 2) {
				ForEach(_recentlyUpdated, id: \.uuid) { app in
					HStack(spacing: WSSpacing.md) {
						BSAppIconView(app: app, size: 57)

						VStack(alignment: .leading, spacing: 3) {
							Text(app.name ?? "Unknown")
								.font(.body.weight(.semibold))
								.foregroundStyle(.primary)
								.lineLimit(1)
							Text(verbatim: [
								app.version,
								(app.date ?? .distantPast).formatted(.relative(presentation: .named))
							].compactMap { $0 }.joined(separator: " • "))
								.font(WSType.micro)
								.foregroundStyle(.secondary)
								.lineLimit(2)
						}

						Spacer()

						WSActionButton(title: "Open") {
							UIApplication.openApp(with: app.identifier ?? "")
						}
					}
					.padding(WSSpacing.cardPadding)
					.bsCard()
				}
			}
		}
	}

	// MARK: Held & Skipped

	@ViewBuilder
	private func _heldSection() -> some View {
		let rows = _heldApps()
		if !rows.isEmpty {
			VStack(alignment: .leading, spacing: WSSpacing.md) {
				WSSectionHeader(title: "Held & Skipped")

				VStack(spacing: WSSpacing.sm + 2) {
					ForEach(rows, id: \.identifier) { row in
						HStack(spacing: WSSpacing.md) {
							Image(systemName: row.held ? "pause.circle.fill" : "eye.slash.fill")
								.font(.title3)
								.foregroundStyle(.secondary)
								.frame(width: 30)

							VStack(alignment: .leading, spacing: 2) {
								Text(row.name)
									.font(.body.weight(.semibold))
									.foregroundStyle(.primary)
									.lineLimit(1)
								Text(verbatim: row.held ? "Updates held" : "Skipped \(row.skipped ?? "")")
									.font(WSType.micro)
									.foregroundStyle(.secondary)
							}

							Spacer()

							WSActionButton(title: row.held ? "Resume" : "Unskip", style: .quiet) {
								if row.held {
									updateManager.setHeld(false, for: row.identifier)
								} else {
									updateManager.clearSkip(for: row.identifier)
								}
								// The optimistic restore re-adds what the last check
								// found. A fetch replaces it with the truth: an app the
								// user has since updated by hand must not return as a
								// stale update with a live Update button.
								Task { await autoUpdateManager.refreshUpdatesSilently() }
							}
						}
						.padding(WSSpacing.cardPadding)
						.bsCard()
					}
				}
			}
		}
	}

	// MARK: Helpers

	private func _reasonLabel(_ reason: AutoSignManager.Reason) -> String {
		switch reason {
		case .autoSign: return .localized("Installing")
		case .autoUpdate: return .localized("Installing Update")
		case .renewal: return .localized("Refreshing")
		}
	}

	private func _versionText(_ update: AppUpdate) -> String {
		let version = update.localVersion.map { "\($0) → \(update.remoteVersion)" } ?? update.remoteVersion
		if update.isStale { return "\(version) • Source unavailable; recheck required" }
		if !update.usesInstalledVersion { return "\(version) • Library version; installed version unknown. Manual only." }
		return version

	}

	private func _resolve(_ update: AppUpdate) -> (any AppInfoPresentable)? {
		_signedApps.first { $0.uuid == update.localUUID }
	}

	private func _heldApps() -> [(identifier: String, name: String, held: Bool, skipped: String?)] {
		var seen = Set<String>()
		var rows: [(identifier: String, name: String, held: Bool, skipped: String?)] = []
		for app in _signedApps.map({ $0 as (any AppInfoPresentable) }) + _importedApps.map({ $0 as (any AppInfoPresentable) }) {
			guard let identifier = app.identifier, !seen.contains(identifier) else { continue }
			let held = updateManager.isHeld(for: identifier)
			let skipped = updateManager.skippedVersion(for: identifier)
			if held || skipped != nil {
				seen.insert(identifier)
				rows.append((identifier, app.name ?? identifier, held, skipped))
			}
		}
		return rows
	}

	private func _download(_ update: AppUpdate) {
		guard !update.isStale else { return }
		_ = DownloadManager.shared.startDownload(
			from: update.downloadURL,
			id: "\(BatSignAuto.manualUpdatePrefix)_\(update.localUUID)",
			sourceProvenance: update.sourceProvenance,
			updateSigningContext: AutoSignManager.shared.updateSigningContext(targetUUID: update.localUUID),
			artworkURL: update.artworkURL
		)
	}

	private func _downloadAll(_ updates: [AppUpdate]) {
		for update in updates where !update.isStale {
			_ = DownloadManager.shared.startDownload(
				from: update.downloadURL,
				id: "\(BatSignAuto.manualUpdatePrefix)_\(update.localUUID)",
				sourceProvenance: update.sourceProvenance,
				updateSigningContext: AutoSignManager.shared.updateSigningContext(targetUUID: update.localUUID),
				artworkURL: update.artworkURL
			)
		}
	}
}

// MARK: - Download Card

struct WSDownloadCard: View {
	let download: Download

	@State private var _speedometer = WSSpeedometer()
	@State private var _speedText = ""
	@State private var _etaText = ""

	var body: some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			HStack(spacing: WSSpacing.sm + 2) {
				Image(systemName: "arrow.down.circle.fill")
					.font(.title3)
					.foregroundStyle(.tint)
					.symbolRenderingMode(.hierarchical)

				Text(download.fileName)
					.font(.footnote.weight(.semibold))
					.lineLimit(1)

				Spacer()

				Text(verbatim: "\(Int(download.overallProgress * 100))%")
					.font(.caption.weight(.semibold).monospacedDigit())
					.foregroundStyle(.secondary)
					.contentTransition(.numericText())

				Button {
					BSHaptics.tap()
					if let dl = DownloadManager.shared.getDownload(by: download.id) {
						DownloadManager.shared.cancelDownload(dl)
					}
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(.tertiary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(.localized("Cancel Download"))
				.accessibilityHint(.localized("Cancels the current download."))
			}

			ProgressView(value: download.overallProgress)
				.progressViewStyle(.linear)

			HStack(spacing: WSSpacing.xs) {
				if download.totalBytes > 0 {
					Text(verbatim: download.totalBytes.formattedByteCount)
				}
				if !_speedText.isEmpty {
					Text(verbatim: "• \(_speedText)")
				}
				if !_etaText.isEmpty {
					Text(verbatim: "• \(_etaText)")
				}
			}
			.font(WSType.micro)
			.foregroundStyle(.tertiary)
		}
		.padding(WSSpacing.cardPadding)
		.bsCard()
		.onReceive(download.$bytesDownloaded) { bytes in
			let speed = _speedometer.sample(bytes)
			_speedText = speed.formattedSpeed
			if speed > 0, download.totalBytes > bytes {
				_etaText = (Double(download.totalBytes - bytes) / speed).formattedEta
			} else {
				_etaText = ""
			}
		}
	}
}
