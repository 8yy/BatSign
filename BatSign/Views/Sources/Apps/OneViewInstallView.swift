//
//  OneViewInstallView.swift
//  BatSign
//
//  One-view install: GET → downloading → installing → open,
//  the entire journey on a single screen.
//

import SwiftUI
import Combine
import CoreData
import AltSourceKit
import NimbleViews

// MARK: - Phase
enum OneViewPhase: Equatable {
	case idle
	case downloading
	case preparing
	case needsSign
	case ready
	case installed

	var buttonTitle: String {
		switch self {
		case .idle: return "Get"
		case .downloading: return ""
		case .preparing: return "Installing"
		case .needsSign: return "Sign & Install"
		case .ready: return "Open"
		case .installed: return "Open"
		}
	}
}

// MARK: - Phase resolver
struct OneViewTracker {
	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App
	var startedAt: Date

	@MainActor
	func phase(downloadManager: DownloadManager, autoSignManager: AutoSignManager, signed: [Signed], imported: [Imported], installedIdentifier: String? = nil) -> OneViewPhase {
		if downloadManager.getDownload(by: app.currentUniqueId) != nil
			|| downloadManager.downloads.contains(where: { $0.url == app.currentDownloadUrl }) {
			return .downloading
		}

		let queueJobs = (autoSignManager.currentJob.map { [$0] } ?? []) + autoSignManager.queue
		if queueJobs.contains(where: { $0.appIdentifier == app.id }) {
			return .preparing
		}

		let provenance = source.flatMap { SourceAppProvenance(sourceURL: sourceURL, repository: $0, app: app) }
		let newestSigned = signed
			.filter { BSStoreOffering.matches($0, provenance: provenance) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
		if newestSigned != nil {
			return .ready
		}
		if installedIdentifier != nil { return .installed }

		let newestImported = imported
			.filter { BSStoreOffering.matches($0, provenance: provenance) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
		if newestImported != nil, AutoSignManager.shared.isAutoSignEnabled == false {
			return .needsSign
		}

		return .idle
	}
}

// MARK: - Inline Get button (lists & carousels)
struct WSOneViewGetButton: View {
	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App

	init(sourceURL: URL?, source: ASRepository?, app: ASRepository.App) {
		self.sourceURL = sourceURL
		self.source = source
		self.app = app
	}

	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var autoSignManager = AutoSignManager.shared
	@State private var _tappedGet = false
	@StateObject private var _deviceState = BSStoreDeviceState()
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

	@State private var _startedAt = Date()
	@State private var _progress: Double = 0
	@State private var _speedText = ""
	@State private var _presentingInstall = false
	@State private var _presentingSign = false
	@State private var _cancellable: AnyCancellable?
	private var _speedometer = WSSpeedometer()

	var body: some View {
		let tracker = OneViewTracker(sourceURL: sourceURL, source: source, app: app, startedAt: _startedAt)
		let phase = tracker.phase(
			downloadManager: downloadManager,
			autoSignManager: autoSignManager,
			signed: Array(_signedApps),
			imported: Array(_importedApps),
			installedIdentifier: _deviceState.installedIdentifier
		)

		Group {
			let phase: OneViewPhase = (phase == .idle && _tappedGet) ? .preparing : phase
			switch phase {
			case .idle:
				Button {
					BSHaptics.tap()
					_tappedGet = true
					if let url = app.currentDownloadUrl {
						_startedAt = Date()
						_ = downloadManager.startDownload(
							from: url,
							id: app.currentUniqueId,
							sourceProvenance: _provenance(),
							expectedBytes: app.size ?? 0,
							artworkURL: app.iconURL
						)
					}
				} label: {
					Text(.localized("Get"))
						.lineLimit(0)
						.font(.headline.bold())
						.foregroundStyle(BS.accent)
						.padding(.horizontal, 24)
						.padding(.vertical, 6)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.borderless)
					case .downloading:
						let canCancel = _progress <= 0.75
					Button {
						if canCancel, let download = downloadManager.getDownload(by: app.currentUniqueId) {
							downloadManager.cancelDownload(download)
						}
					} label: {
						VStack(spacing: 2) {
							ZStack {
								Circle()
									.trim(from: 0, to: max(0.02, _progress))
									.stroke(BS.accent, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
									.rotationEffect(.degrees(-90))
									.frame(width: 31, height: 31)
								Text(verbatim: "\(Int(_progress * 100))%")
									.font(.caption2.monospacedDigit().weight(.bold))
									.foregroundStyle(BS.accent)
							}
							Text(verbatim: _speedText.isEmpty ? "…" : _speedText)
								.font(.caption2.monospacedDigit())
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
						.frame(minWidth: 56, minHeight: 44)
					}
					.buttonStyle(.borderless)
						.disabled(!canCancel)
						.accessibilityLabel(.localized(canCancel ? "Cancel Download" : "Preparing Download"))
						.accessibilityValue("\(Int(_progress * 100))%")
						.accessibilityHint(.localized(canCancel ? "Cancels the current download." : "Download is being prepared and can no longer be cancelled here."))
						.accessibilityAddTraits(.updatesFrequently)
			case .preparing:
					VStack(spacing: 3) {
						BSSpinner(size: 20)
							.frame(width: 31, height: 31)
						Text(.localized("Installing"))
							.font(.caption2.weight(.semibold))
							.foregroundStyle(.secondary)
							.multilineTextAlignment(.center)
							.fixedSize(horizontal: false, vertical: true)
					}
					.frame(minWidth: 56, minHeight: 44)
			case .needsSign:
				Button {
					_presentingSign = true
				} label: {
					Text(.localized("Sign"))
						.lineLimit(0)
						.font(.headline.bold())
						.foregroundStyle(BS.accent)
						.padding(.horizontal, 20)
						.padding(.vertical, 6)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.borderless)
			case .ready:
				Button {
					guard let signed = _newestSigned() else { return }
					_presentingInstall = BSStoreInstallPolicy.needsInstallPreview(
						signedIdentifier: signed.identifier, active: _activeWork,
						launch: { UIApplication.tryOpenApp(with: $0) })
				} label: {
					Text(.localized("Open"))
						.lineLimit(0)
						.font(.headline.bold())
						.foregroundStyle(BS.onAccent)
						.padding(.horizontal, 20)
						.padding(.vertical, 6)
						.background(BS.accent)
						.clipShape(Capsule())
				}
				.buttonStyle(.borderless)
			case .installed:
				Button {
					UIApplication.openApp(with: _deviceState.installedIdentifier ?? app.id ?? "")
				} label: {
					Text(.localized("Open"))
						.lineLimit(0)
						.font(.headline.bold())
						.foregroundStyle(BS.onAccent)
						.padding(.horizontal, 20)
						.padding(.vertical, 6)
						.background(BS.success)
						.clipShape(Capsule())
				}
				.buttonStyle(.borderless)
			}
		}
		.animation(.easeInOut(duration: 0.3), value: phase)
		.sheet(isPresented: $_presentingInstall) {
			if let installed = _newestSigned() {
				InstallPreviewView(app: installed).bsLiquidGlassSheet()
			}
		}
		.fullScreenCover(isPresented: $_presentingSign) {
			if let imported = _newestImported() {
				SigningView(app: imported)
			}
		}
		.task(id: _devicePollKey) { await _refreshDevice() }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			_deviceState.refreshToken += 1
		}
		.onAppear {
			_startedAt = Date()
			_setupObserver()
		}
		.onChange(of: phase) { newPhase in
			if newPhase == .installed { _tappedGet = false }
		}
		.onDisappear { _cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			_setupObserver()
		}
	}

	private var _activeWork: Bool {
		downloadManager.getDownload(by: app.currentUniqueId) != nil
			|| downloadManager.downloads.contains { $0.url == app.currentDownloadUrl }
			|| ((autoSignManager.currentJob.map { [$0] } ?? []) + autoSignManager.queue)
				.contains { $0.appIdentifier == app.id }
	}

	private var _devicePollKey: String {
		"\(app.currentUniqueId)|\(_activeWork)|\(_newestSigned()?.uuid ?? "")|\(_deviceState.refreshToken)"
	}

	private func _refreshDevice() async {
		await _deviceState.watch(identifier: app.id, signed: _newestSigned(), active: _activeWork)
	}

	private func _setupObserver() {
		_cancellable?.cancel()
		guard let download = downloadManager.getDownload(by: app.currentUniqueId) else {
			_progress = 0
			_speedText = ""
			return
		}
		_progress = download.overallProgress
		_cancellable = Publishers.CombineLatest(download.$progress, download.$bytesDownloaded).sink { _, bytes in
			_progress = download.overallProgress
			let speed = _speedometer.sample(bytes)
			_speedText = speed.formattedSpeed
		}
	}

	private func _provenance() -> SourceAppProvenance? {
		guard let source else { return nil }
		return SourceAppProvenance(sourceURL: sourceURL, repository: source, app: app)
	}

	private func _newestSigned() -> Signed? {
		_signedApps
			.filter { BSStoreOffering.matches($0, provenance: _provenance()) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
	}

	private func _newestImported() -> Imported? {
		_importedApps
			.filter { BSStoreOffering.matches($0, provenance: _provenance()) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
	}
}

// MARK: - The one-view sheet
struct OneViewInstallView: View {
	@Environment(\.dismiss) var dismiss

	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App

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

	@State private var _startedAt = Date()
	@State private var _presentingInstall = false
	@State private var _signingApp: Imported?
	@State private var _tappedGet = false
	@StateObject private var _deviceState = BSStoreDeviceState()

	private var tracker: OneViewTracker {
		OneViewTracker(sourceURL: sourceURL, source: source, app: app, startedAt: _startedAt)
	}

	private var _download: Download? {
		downloadManager.getDownload(by: app.currentUniqueId)
	}

	private var _newestInstalled: Signed? {
		_signedApps
			.filter { BSStoreOffering.matches($0, provenance: _provenance()) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
	}

	private var _newestImported: Imported? {
		_importedApps
			.filter { BSStoreOffering.matches($0, provenance: _provenance()) }
			.max { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
	}

	private var _activeWork: Bool {
		downloadManager.getDownload(by: app.currentUniqueId) != nil
			|| downloadManager.downloads.contains { $0.url == app.currentDownloadUrl }
			|| ((autoSignManager.currentJob.map { [$0] } ?? []) + autoSignManager.queue)
				.contains { $0.appIdentifier == app.id }
	}

	private var _devicePollKey: String {
		"\(app.currentUniqueId)|\(_activeWork)|\(_newestInstalled?.uuid ?? "")|\(_deviceState.refreshToken)"
	}

	private func _refreshDevice() async {
		await _deviceState.watch(identifier: app.id, signed: _newestInstalled, active: _activeWork)
	}

	private var _phase: OneViewPhase {
		let resolved = tracker.phase(
			downloadManager: downloadManager,
			autoSignManager: autoSignManager,
			signed: Array(_signedApps),
			imported: Array(_importedApps),
			installedIdentifier: _deviceState.installedIdentifier
		)
		return (resolved == .idle && _tappedGet) ? .preparing : resolved
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 22) {
					VStack(spacing: 12) {
						WSAppIcon(url: app.iconURL, size: 100)
						Text(app.currentName)
							.font(.title2.weight(.bold))
							.multilineTextAlignment(.center)
						Text(verbatim: [
							app.currentVersion,
							source?.name
						].compactMap { $0 }.joined(separator: " • "))
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity)

					_statusCard()

					if let whatsNew = app.currentAppVersion?.localizedDescription,
					   !whatsNew.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						VStack(alignment: .leading, spacing: 8) {
							Text("What's New")
								.font(.headline)
							Text(whatsNew)
								.font(.subheadline)
								.foregroundStyle(.secondary)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(WSSpacing.cardPadding)
						.bsCard()
					}

					if let description = app.localizedDescription {
						VStack(alignment: .leading, spacing: 8) {
							Text("Description")
								.font(.headline)
							Text(description)
								.font(.subheadline)
								.foregroundStyle(.secondary)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(WSSpacing.cardPadding)
						.bsCard()
					}
				}
				.padding(WSSpacing.screenPadding)
				.padding(.bottom, 24)
			}
			.bsScreen()
			.navigationTitle("Install")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				NBToolbarButton(role: .dismiss)
			}
			.sheet(isPresented: $_presentingInstall) {
				if let installed = _newestInstalled {
					InstallPreviewView(app: installed).bsLiquidGlassSheet()
				}
			}
			.fullScreenCover(item: $_signingApp) { imported in
				SigningView(app: imported)
			}
			.task(id: _devicePollKey) { await _refreshDevice() }
			.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
				_deviceState.refreshToken += 1
			}
			.onAppear { _startedAt = Date() }
			.onChange(of: _phase) { newPhase in
				if newPhase == .installed { _tappedGet = false }
			}
		}
	}
}

// MARK: - Status card

/// The status card's primary action, tinted. Built as `BSPrimaryButtonStyle`
/// is built — gradient slab, darkened deep stop, the lit rim across the top —
/// with the tint passed in so the install flow can run the success green for
/// "Open" without that button becoming a different control. A flat fill and a
/// `.plain` style is what these were; the press response never reached the eye.
struct OneViewProminentButtonStyle: ButtonStyle {
	var tint: Color

	/// Bat's accent has a named deep stop. Every other semantic tint has no
	/// partner hue to travel to, so it deepens toward itself instead.
	private var deep: Color {
		tint == BS.accent ? BS.accentDeep : tint.opacity(0.78)
	}

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.system(.headline, design: .rounded, weight: .semibold))
			.foregroundStyle(BS.onAccent)
			.frame(maxWidth: .infinity)
			.frame(minHeight: 48)
			.background(
				LinearGradient(colors: [tint, deep],
							   startPoint: .topLeading, endPoint: .bottomTrailing),
				in: RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
			)
			.overlay(
				LinearGradient(
					colors: [Color.white.opacity(0.22), .clear],
					startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42)
				)
				.clipShape(RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous))
			)
			.opacity(configuration.isPressed ? 0.82 : 1)
			.scaleEffect(configuration.isPressed ? 0.97 : 1)
			.animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
	}
}

extension OneViewInstallView {
	@ViewBuilder
	private func _statusCard() -> some View {
		let phase = _phase

		VStack(spacing: 14) {
			switch phase {
			case .idle, .needsSign:
				Button {
					BSHaptics.tap()
					if phase == .needsSign, let imported = _newestImported {
						// signing automation is off — hand it to the sign flow
						_dismissAndPresentSign(imported)
						return
					}
					_tappedGet = true
					if let url = app.currentDownloadUrl {
						_ = downloadManager.startDownload(
							from: url,
							id: app.currentUniqueId,
							sourceProvenance: _provenance(),
							artworkURL: app.iconURL
						)
					}
				} label: {
					_prominentButton(
						title: phase == .needsSign ? "Sign & Install" : "Get",
						systemImage: "arrow.down.circle.fill"
					)
				}
				.buttonStyle(OneViewProminentButtonStyle(tint: BS.accent))

				Text(phase == .needsSign
					? "Downloaded. Turn on Auto-Sign in Settings for one-tap installs."
					: "Downloads, signs and installs automatically.")
					.font(.caption)
					.foregroundStyle(.secondary)

			case .downloading:
				if let download = _download {
					HStack {
						Text("Downloading")
							.font(.subheadline.weight(.semibold))
						Spacer()
						Text(verbatim: "\(Int(download.overallProgress * 100))%")
							.font(.subheadline.weight(.semibold).monospacedDigit())
							.contentTransition(.numericText())
					}
					ProgressView(value: download.overallProgress)
						.progressViewStyle(.linear)
					HStack {
						if download.totalBytes > 0 {
							Text(verbatim: "\(download.bytesDownloaded.formattedByteCount) of \(download.totalBytes.formattedByteCount)")
						}
						Spacer()
						Button {
							BSHaptics.tap()
							downloadManager.cancelDownload(download)
						} label: {
							Text("Cancel")
								.font(.footnote.weight(.semibold))
								.foregroundStyle(BS.danger)
						}
					}
					.font(.caption2)
					.foregroundStyle(.secondary)
					Text("After the download it signs and installs automatically.")
						.font(.caption2)
						.foregroundStyle(.tertiary)
						.frame(maxWidth: .infinity, alignment: .leading)
				}

			case .preparing:
				HStack(spacing: 12) {
					BSSpinner(size: 20)
					VStack(alignment: .leading, spacing: 3) {
						Text("Installing…")
							.font(.subheadline.weight(.semibold))
						Text("Signing and preparing. You'll be notified when it's ready.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
				}

			case .ready:
				Button {
					BSHaptics.tap()
					guard let signed = _newestInstalled else { return }
					_presentingInstall = BSStoreInstallPolicy.needsInstallPreview(
						signedIdentifier: signed.identifier, active: _activeWork,
						launch: { UIApplication.tryOpenApp(with: $0) })
				} label: {
					_prominentButton(title: "Open", systemImage: "arrow.up.forward.app")
				}
				.buttonStyle(OneViewProminentButtonStyle(tint: BS.accent))
				Text("Attempts to open the app. If refused, shows the signed package's install preview.")
					.font(.caption)
					.foregroundStyle(.secondary)

			case .installed:
				Button {
					BSHaptics.tap()
					UIApplication.openApp(with: _deviceState.installedIdentifier ?? app.id ?? "")
				} label: {
					_prominentButton(title: "Open", systemImage: "app.badge.fill")
				}
				.buttonStyle(OneViewProminentButtonStyle(tint: BS.success))
				Text("Installed on this device.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.padding(WSSpacing.cardPadding)
		.frame(maxWidth: .infinity)
		.bsCard()
		.animation(.smooth, value: phase)
	}

	/// The status card's own label. The fill, rim and press response live in
	/// `OneViewProminentButtonStyle`, so a call site picks its tint and nothing
	/// else — that is what keeps "Get" and the success-green "Open" the same
	/// button rather than two that only look related.
	private func _prominentButton(title: String, systemImage: String) -> some View {
		HStack(spacing: 8) {
			Image(systemName: systemImage)
			Text(title)
		}
	}

	private func _provenance() -> SourceAppProvenance? {
		guard let source else { return nil }
		return SourceAppProvenance(sourceURL: sourceURL, repository: source, app: app)
	}

	private func _dismissAndPresentSign(_ imported: Imported) {
		_signingApp = imported
	}
}
