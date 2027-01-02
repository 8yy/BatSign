//
//  InstallPreview.swift
//  BatSign
//
//  Created by samara on 22.04.2025.
//

import SwiftUI
import OSLog
import NimbleViews

// MARK: - View
/// The install hand-off: the icon with the transfer drawn over it, where the
/// job has got to, and the one button that matters once it lands.
///
/// The panel is `bsGlass` rather than a filled card — it is the sheet's only
/// floating object, the device mock the user watches — and the sheet's own
/// backdrop is pinned to `BS.screen` behind it, so the glass blurs the screen
/// it belongs to instead of the system's material showing through the 16 pt
/// margin around it. Two surfaces, no third.
///
struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss

	@AppStorage("BatSign.useShareSheetForArchiving") private var _useShareSheet: Bool = false
	@AppStorage("BatSign.installationMethod") private var _installationMethod: Int = 0
	@State private var preparationTask: Task<Void, Never>?
	@State private var progressTask: Task<Void, Never>?
	@State private var installDeadlineTask: Task<Void, Never>?
	@State private var didStartInstall = false
	@State private var didEndHandOff = false
	@State private var archive: ArchiveHandler?
	@State private var installReceipt: BSInstallReceipt?
	@State private var verifiedInstalled = false
	@State private var savedArchiveForRecovery: URL?

	
	@State private var _alertTitle: String = ""
	@State private var _alertMessage: String = ""
	@State private var _isAlertPresented: Bool = false
	@State private var _alertDismissAction: (() -> Void)? = nil
	
	var app: AppInfoPresentable
	@StateObject var viewModel: InstallerStatusViewModel
	@StateObject var installer: ServerInstaller
	
	@State var isSharing: Bool
	
	init(app: AppInfoPresentable, isSharing: Bool = false) {
		self.app = app
		self.isSharing = isSharing
		let viewModel = InstallerStatusViewModel(isIdevice: UserDefaults.standard.integer(forKey: "BatSign.installationMethod") == 1)
		self._viewModel = StateObject(wrappedValue: viewModel)
		// This used to be `try! ServerInstaller(...)` inside a view's
		// initialiser: the port can still be held by the install that just
		// finished, and the app was taken down as the sheet opened. The
		// initialiser no longer throws; a failure is a message on the sheet.
		self._installer = StateObject(wrappedValue: ServerInstaller(app: app, viewModel: viewModel))
	}
	
	// MARK: Body
	var body: some View {
		GeometryReader { geometry in
			ScrollView {
				VStack(alignment: .leading, spacing: WSSpacing.lg) {
					Spacer(minLength: WSSpacing.lg)
					InstallProgressView(app: app, viewModel: viewModel)
						.frame(maxWidth: .infinity)
					Spacer(minLength: WSSpacing.lg)
					_status()
					_button()
				}
				.padding(WSSpacing.lg)
				.frame(minHeight: geometry.size.height)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
		.clipShape(RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous))
		.bsGlass(cornerRadius: BS.radiusCard)
		.padding()
		.background(Color.clear)
		.interactiveDismissDisabled(isHandOffActive)
		.alert(_alertTitle, isPresented: $_isAlertPresented) {
			Button(.localized("OK")) {
				_alertDismissAction?()
			}
		} message: {
			Text(_alertMessage)
		}
		.onReceive(viewModel.$status) { newStatus in
			switch newStatus {
			case .completed, .broken:
				_endHandOff()
			default:
				break
			}
		}
		.onAppear {
			// Keep the server available when the user leaves BatSign to confirm
			// the install or check the Home Screen.
			guard !didReachTerminalStatus else { return }
			BSJobKeepAlive.shared.begin(BSJobKeepAlive.Reason.manualInstall)
			_install()
		}
		.onDisappear(perform: _endHandOff)
	}

	private var isHandOffActive: Bool {
		didStartInstall && !didReachTerminalStatus
	}

	private var didReachTerminalStatus: Bool {
		// A queued server update must not re-lock dismissal after teardown.
		if didEndHandOff { return true }
		return switch viewModel.status {
		case .completed, .broken: true
		default: false
		}
	}

	/// Where the job has got to, in the system's own words — the status view
	/// model supplies both the string and the glyph, so this row is never out
	/// of step with the states the installer actually reports.
	@ViewBuilder
	private func _status() -> some View {
		Group {
			if savedArchiveForRecovery != nil {
				Label(.localized("IPA saved. Files could not be opened."), systemImage: "archivebox")
			} else {
				Label(viewModel.statusLabel, systemImage: viewModel.statusImage)
			}
		}
			.font(.subheadline.weight(.medium))
			.labelStyle(.titleAndIcon)
			.foregroundStyle(BS.onSurface)
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
			.animation(.smooth, value: viewModel.statusImage)
	}
	
	/// Open requires verified installation; active hand-offs can be stopped,
	/// and a saved IPA can be shared explicitly if Files could not open.
	@ViewBuilder
	private func _button() -> some View {
		ZStack {
				if viewModel.isCompleted, verifiedInstalled, let receipt = installReceipt {
					Button {
						BSHaptics.tap()
						UIApplication.openApp(with: receipt.bundleID)
				} label: {
					let label = HStack(spacing: 6) {
						Image(systemName: "arrow.up.forward.app")
							.accessibilityHidden(true)
						Text(.localized("Open"))
					}
					.font(.subheadline.weight(.semibold))
					.padding(.horizontal, 16)
					.padding(.vertical, 8)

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
				.accessibilityHint(.localized("Opens the app on this device."))
				.compatTransition()
			} else if isHandOffActive {
				Button(role: .destructive, action: _cancelInstall) {
					Text(.localized("Cancel Install"))
				}
				.accessibilityHint(.localized("Stops BatSign’s install server. Check the Home Screen to see whether iOS finished installing."))
			} else if let package = savedArchiveForRecovery {
				ShareLink(item: package) {
					Text(.localized("Share IPA"))
				}
			} else if didReachTerminalStatus {
				Button(.localized("Close")) { dismiss() }
			}
		}
		.frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
		.fixedSize(horizontal: false, vertical: true)
		.tint(BS.accentText)
		.animation(.easeInOut(duration: 0.3), value: viewModel.isCompleted)
	}

	private func _cancelInstall() {
		guard isHandOffActive else { return }
		viewModel.status = .broken(CancellationError())
		_endHandOff()
		dismiss()
	}

	private func _endHandOff() {
		guard !didEndHandOff else { return }
		didEndHandOff = true
		preparationTask?.cancel()
		progressTask?.cancel()
		progressTask = nil
		installDeadlineTask?.cancel()
		installDeadlineTask = nil
		installer.stop()
		archive?.clean()
		BSJobKeepAlive.shared.end(BSJobKeepAlive.Reason.manualInstall)
	}

	private func _install() {
		let ownBundleID = Bundle.main.bundleIdentifier ?? ""
		guard isSharing || (app.identifier ?? "") != ownBundleID || _installationMethod == 1 else {
			_showInstallError(
				.localized("You cannot update ‘%@‘ with itself, please use an alternative tool to update it.", arguments: Bundle.main.name),
				action: { dismiss() }
			)
			return
		}

		if !isSharing, _installationMethod == 0, !installer.isAvailable {
			let startupError = installer.startupError ?? ServerInstaller.OTAError.payloadUnavailable
			viewModel.status = .broken(startupError)
			_showInstallError(.localized("The local install server could not start: %@", arguments: startupError.localizedDescription))
			return
		}

		guard preparationTask == nil, !didStartInstall else { return }
		preparationTask = Task(priority: .userInitiated) { @MainActor in
			defer { preparationTask = nil }
			let archiveHandler = ArchiveHandler(app: app, viewModel: viewModel)
			archive = archiveHandler
			do {
				try await archiveHandler.move()
				try Task.checkCancellation()
				let packageURL = try await archiveHandler.archive()
				try Task.checkCancellation()

				if isSharing {
					let package = try await archiveHandler.moveToArchive(packageURL)
					try Task.checkCancellation()
					if _useShareSheet {
						archiveHandler.clean()
						dismiss()
						UIActivityViewController.show(activityItems: [package])
						return
					}
					if let filesURL = FileManager.default.archives.toSharedDocumentsURL(),
					   await UIApplication.shared.open(filesURL) {
						try Task.checkCancellation()
						dismiss()
					} else if !Task.isCancelled {
						savedArchiveForRecovery = package
						_endHandOff()
					}
					return
				}

				if _installationMethod == 0 {
					guard !didReachTerminalStatus else { return }
						let receipt = try BSInstallReceipt(signedAppID: app.uuid ?? "", stagedBundle: archiveHandler.stagedBundle)
						guard receipt.bundleID != (Bundle.main.bundleIdentifier ?? "") else {
							throw NSError(domain: "BatSign.InstallHandoff", code: 5, userInfo: [NSLocalizedDescriptionKey: String.localized("You cannot update this app with itself. Use an alternative tool.")])
						}
						installer.packageUrl = packageURL
						let installURL = try await installer.validatedOTAInstallURL(stagedBundle: archiveHandler.stagedBundle)
						let (baseline, baselineStamp) = await Task.detached(priority: .utility) {
							let reading = BSDeviceApps.read(receipt.bundleID)
							return (reading, reading.stamp)
						}.value
						try Task.checkCancellation()
						guard !didReachTerminalStatus else { return }
						installReceipt = receipt
						didStartInstall = true
						viewModel.status = .ready
						installDeadlineTask?.cancel()
						installDeadlineTask = startServerStateWatchdog(viewModel: viewModel)
						progressTask = startInstallProgressPolling(receipt: receipt, baseline: baseline, baselineStamp: baselineStamp, viewModel: viewModel)
						if !(await UIApplication.shared.open(installURL)), !didReachTerminalStatus {
						throw ServerInstaller.OTAError.handoffRejected
					}
				}
			} catch {
				archiveHandler.clean()
				guard !Task.isCancelled else { installer.stop(); return }
				guard !didReachTerminalStatus else { return }
				viewModel.status = .broken(error)
				_showInstallError(error.localizedDescription)
			}
		}
	}

	private func _showInstallError(_ message: String, action: (() -> Void)? = nil) {
		_alertTitle = String.localized("Install")
		_alertMessage = message
		_alertDismissAction = action ?? {
			dismiss()
		}
		_isAlertPresented = true
	}
	
	/// All non-terminal server states have a deadline. A state is considered
	/// stuck when it remains unchanged for 90 seconds; the entire operation is
	/// bounded at 660 seconds. `.installing` has its own poller, which only marks
	/// completion after checking the installed bundle version.
	private func startServerStateWatchdog(
		viewModel: InstallerStatusViewModel
	) -> Task<Void, Never> {
		Task { @MainActor in
			let overallDeadline = Date().addingTimeInterval(660)
			var observedStatus = viewModel.status
			var stateDeadline = Date().addingTimeInterval(90)
			while !Task.isCancelled, Date() < overallDeadline {
				let currentStatus = viewModel.status
				if !Self.sameNonterminalStatus(currentStatus, observedStatus) {
					observedStatus = currentStatus
					let timeout: TimeInterval = {
						if case .sendingPayload = currentStatus { return 300 }
						return 90
					}()
					stateDeadline = Date().addingTimeInterval(timeout)
				}
				switch currentStatus {
				case .completed, .broken:
					return
				case .ready, .sendingManifest, .sendingPayload:
					if Date() >= stateDeadline {
						let message: String
						switch currentStatus {
						case .ready:
							message = String.localized("iOS did not start the install. Check the network connection and installation settings, then retry or export the signed IPA to a compatible installer.")
						case .sendingManifest:
							message = String.localized("iOS requested the install manifest but did not continue. Check the certificate, provisioning profile, and installation settings, then retry or export the signed IPA to a compatible installer.")
						case .sendingPayload:
							message = String.localized("The IPA transfer stalled before it finished. Check the connection and available storage, then retry or export the signed IPA to a compatible installer.")
						default:
							message = String.localized("Installation did not make progress. Review the installation settings, then retry or export the signed IPA to a compatible installer.")
						}
						viewModel.status = .broken(NSError(
							domain: "BatSign.InstallHandoff",
							code: 3,
							userInfo: [NSLocalizedDescriptionKey: message]
						))
						return
					}
				case .installing:
					// The global deadline below is the backstop; progress polling
					// independently confirms success with device-side evidence.
					break
				case .none:
					break
				}
				try? await Task.sleep(nanoseconds: 500_000_000)
			}

			guard !Task.isCancelled else { return }
			switch viewModel.status {
			case .completed, .broken:
				return
			default:
				viewModel.status = .broken(NSError(
					domain: "BatSign.InstallHandoff",
					code: 4,
					userInfo: [NSLocalizedDescriptionKey: String.localized("Installation exceeded the allowed time. Check the Home Screen before retrying; do not start a second install if the app is already present.")]
				))
			}
		}
	}

	private static func sameNonterminalStatus(
		_ lhs: InstallerStatusViewModel.InstallerStatus,
		_ rhs: InstallerStatusViewModel.InstallerStatus
	) -> Bool {
		switch (lhs, rhs) {
		case (.ready, .ready), (.sendingManifest, .sendingManifest), (.sendingPayload, .sendingPayload), (.installing, .installing), (.none, .none):
			return true
		default:
			return false
		}
	}

		private func startInstallProgressPolling(
			receipt: BSInstallReceipt,
			baseline: BSAppReading,
			baselineStamp: String?,
			viewModel: InstallerStatusViewModel
		) -> Task<Void, Never> {
			Task.detached(priority: .background) {
				let deadline = Date().addingTimeInterval(660)
				var sawProgress = false
				let interval: UInt64 = 500_000_000
				var lastLogged = -1.0

				while !Task.isCancelled, Date() < deadline {
					let reading = BSDeviceApps.read(receipt.bundleID)
					guard !Task.isCancelled else { return }
					if let reported = reading.installFraction {
						sawProgress = true
						let progress = _normalizeInstallProgress(reported)
						if progress != lastLogged {
							lastLogged = progress
							Logger.misc.info("Install progress: \(progress)")
						}
						await MainActor.run {
							guard !Task.isCancelled, !didReachTerminalStatus else { return }
							viewModel.installProgress = progress
						}
					}
					if receipt.verdict(baseline: baseline, reading: reading, baselineStamp: baselineStamp, sawProgress: sawProgress).landingReason != nil {
						await MainActor.run {
							guard !Task.isCancelled, !didReachTerminalStatus else { return }
							installDeadlineTask?.cancel()
							installDeadlineTask = nil
							verifiedInstalled = true
							viewModel.installProgress = 1
							viewModel.status = .completed(.success(()))
						}
						return
					}
					try? await Task.sleep(nanoseconds: interval)
				}


			if !Task.isCancelled, Date() >= deadline {
				await MainActor.run {
					guard !Task.isCancelled, !didReachTerminalStatus else { return }
					viewModel.status = .broken(NSError(
						domain: "BatSign.InstallProgress",
						code: 2,
						userInfo: [NSLocalizedDescriptionKey: String.localized("Installation unconfirmed: iOS did not provide enough evidence that the requested build was installed. Check the Home Screen before retrying; an older installed version does not confirm this install.")]
					))
				}
			}
		}
	}

	nonisolated private func _normalizeInstallProgress(_ rawProgress: Double) -> Double {
		min(1.0, max(0.0, (rawProgress - 0.6) / 0.3))
	}
}
