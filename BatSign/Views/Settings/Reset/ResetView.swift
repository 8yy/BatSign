//
//  ResetView.swift
//  BatSign
//
//  Created by samara on 19.06.2025.
//
//  The destructive end of Settings. The screens above it are chrome-only
//  rebuilds; this one also swaps the two UIKit alerts it used to put on screen
//  for native SwiftUI alerts bound to `@State` — same two-step
//  "confirm, then act" flow, same "Reset Failed" copy, same relaunch-only-on-
//  success rule. Nothing about what a reset *does* moved: the static helpers
//  at the bottom of this file are byte-for-byte the ones the app already
//  calls from the launch path.
//

import SwiftUI
import Nuke
import CoreData

// MARK: - Hairline

/// The line between two action rows: half a point of the stroke token.
private struct _Hairline: View {
	var inset: CGFloat = 70

	var body: some View {
		Divider()
			.padding(.leading, inset)
			.padding(.trailing, 16)
	}
}

// MARK: - The confirmation
/// One pending destructive action, as the alerts see it: the title it was
/// raised under, the "cannot be undone" body, and the work itself.
private struct _ResetPrompt {
	let title: String
	let message: String
	let run: () -> Void
}

// MARK: - View
struct ResetView: View {
	@State private var _prompt: _ResetPrompt?
	@State private var _failureMessage: String?

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_cache()
				_coredata()
				_all()
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Reset"))
		// The two UIKit alerts, rebuilt in place: the confirm is destructive
		// and the failure is informational, both on the screen's own chrome
		// instead of a sheet floating over it.
		.alert(
			_prompt?.title ?? "",
			isPresented: Binding(get: { _prompt != nil }, set: { if !$0 { _prompt = nil } }),
			presenting: _prompt
		) { prompt in
			Button(.localized("Cancel"), role: .cancel) { }
			Button(.localized("Proceed"), role: .destructive) {
				prompt.run()
			}
		} message: { prompt in
			Text(prompt.message)
		}
		.alert(
			.localized("Reset Failed"),
			isPresented: Binding(get: { _failureMessage != nil }, set: { if !$0 { _failureMessage = nil } }),
			presenting: _failureMessage
		) { _ in
			Button(.localized("OK"), role: .cancel) { }
		} message: { message in
			Text(message)
		}
	}

	private func _cacheSize() -> String {
		var totalCacheSize = URLCache.shared.currentDiskUsage
		if let nukeCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			totalCacheSize += nukeCache.totalSize
		}
		return "\(ByteCountFormatter.string(fromByteCount: Int64(totalCacheSize), countStyle: .file))"
	}

	/// Raises the confirmation for one destructive action. The body is built
	/// the same way the old UIKit alert built it — optional context
	/// line first, the fixed warning second.
	private func _request(
		title: String,
		message: String = "",
		action: @escaping (@escaping (Error?) -> Void) -> Void
	) {
		var body = ""
		if !message.isEmpty { body = message + "\n" }
		body.append(.localized("This action cannot be undone. Would you like to proceed?"))

		_prompt = _ResetPrompt(title: title, message: body) {
			Self.perform(action: action) { failure in
				self._failureMessage = failure
			}
		}
	}

	/// Runs one confirmed reset. The app relaunches only once the action has
	/// reported success — a failure is handed back to the screen instead, so
	/// the user sees what broke rather than a restart that hides it.
	static func perform(
		action: @escaping (@escaping (Error?) -> Void) -> Void,
		onFailure: @escaping (String) -> Void = { _ in }
	) {
		action { error in
			DispatchQueue.main.async {
				if let error {
					BSHaptics.error()
					onFailure(error.localizedDescription)
				} else {
					UIApplication.shared.suspendAndReopen()
				}
			}
		}
	}
}

// MARK: - View extension
extension ResetView {
	@ViewBuilder
	private func _cache() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Cache"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_row(
					.localized("Reset Work Cache"),
					systemImage: "xmark.rectangle.portrait",
					action: { completion in
						Self.clearWorkCache()
						completion(nil)
					}
				)

				_Hairline()

				_row(
					.localized("Reset Network Cache"),
					systemImage: "xmark.rectangle.portrait",
					message: { _cacheSize() },
					action: { completion in
						Self.clearNetworkCache()
						completion(nil)
					}
				)
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	@ViewBuilder
	private func _coredata() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Library Data"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_row(
					.localized("Reset Sources"),
					systemImage: "xmark.circle",
					message: { Storage.shared.countContent(for: AltSource.self) },
					action: { completion in
						Self.resetSources(completion: completion)
					}
				)

				_Hairline()

				_row(
					.localized("Reset Signed Apps"),
					systemImage: "xmark.circle",
					message: { Storage.shared.countContent(for: Signed.self) },
					action: { completion in
						Self.deleteSignedApps(completion: completion)
					}
				)

				_Hairline()

				_row(
					.localized("Reset Imported Apps"),
					systemImage: "xmark.circle",
					message: { Storage.shared.countContent(for: Imported.self) },
					action: { completion in
						Self.deleteImportedApps(completion: completion)
					}
				)

				_Hairline()

				_row(
					.localized("Reset Certificates"),
					systemImage: "xmark.circle",
					message: { Storage.shared.countContent(for: CertificatePair.self) },
					action: { completion in
						Self.resetCertificates(completion: completion)
					}
				)
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	@ViewBuilder
	private func _all() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Full Reset"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_row(
					.localized("Reset Settings"),
					systemImage: "xmark.octagon",
					destructive: true,
					action: { completion in
						Self.resetUserDefaults()
						completion(nil)
					}
				)

				_Hairline()

				_row(
					.localized("Reset All"),
					systemImage: "xmark.octagon",
					destructive: true,
					action: { completion in
						Self.resetAll(completion: completion)
					}
				)
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	/// One destructive action: icon tile, title, and the work behind it. The
	/// `destructive` flag is the only difference between the ordinary groups
	/// and the pair that wipes the whole app, which is exactly how the old
	/// screen split it — a `Section` carrying `.foregroundStyle(.red)`.
	private func _row(
		_ title: String,
		systemImage: String,
		destructive: Bool = false,
		message: @escaping () -> String = { "" },
		action: @escaping (@escaping (Error?) -> Void) -> Void
	) -> some View {
		let tint: Color = destructive ? BS.danger : BS.accent

		return Button {
			BSHaptics.tap()
			_request(title: title, message: message(), action: action)
		} label: {
			HStack(spacing: 12) {
				Image(systemName: systemImage)
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(tint)
					.frame(width: 42, height: 42)
					.background(
						tint.opacity(0.12),
						in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					)
					.accessibilityHidden(true)

				Text(title)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(destructive ? BS.danger : Color.primary)

				Spacer(minLength: 8)
			}
			.padding(.horizontal, WSSpacing.lg)
			.padding(.vertical, WSSpacing.md)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(title))
		.accessibilityHint(.localized("Asks for confirmation before running."))
	}
}

// MARK: - View extension: reset
extension ResetView {
	static func clearWorkCache() {
		let fileManager = FileManager.default
		let tmpDirectory = fileManager.temporaryDirectory

		// The legacy staging directory is scratch space in name only: a job
		// interrupted across the staging move left its package there, and the
		// launch-time recovery that rescues it runs *after* this sweep. Wiping
		// it here made the rescue dead code — the file it exists to find was
		// always already gone. Recovery rescues or ignores it; this sweep
		// passes it by.
		let legacyStagingName = DownloadManager.legacyStagingDirectory.lastPathComponent

		// An import in flight unpacks into tmp/BatSignImport_<uuid>. This sweep
		// runs on a utility queue during launch — which is exactly when a share
		// launches the app — so deleting that directory mid-unzip is the share
		// that opens BatSign and adds nothing to the Library. A recent import
		// workspace is left alone; an abandoned one is reclaimed after an hour.
		let now = Date()
		let importPrefix = "BatSignImport_"

		if let files = try? fileManager.contentsOfDirectory(atPath: tmpDirectory.path()) {
			for file in files where file != legacyStagingName {
				let url = tmpDirectory.appendingPathComponent(file)
				if file.hasPrefix(importPrefix), Self._isRecent(url, than: 60 * 60, now: now) {
					continue
				}
				try? fileManager.removeItem(at: url)
			}
		}
	}

	private static func _isRecent(_ url: URL, than age: TimeInterval, now: Date) -> Bool {
		guard
			let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
				.contentModificationDate
		else {
			// No timestamp to argue with: treat it as live rather than risk
			// deleting a workspace the running import still has open.
			return true
		}
		return now.timeIntervalSince(modified) < age
	}
	
	static func clearNetworkCache() {
		URLCache.shared.removeAllCachedResponses()
		HTTPCookieStorage.shared.removeCookies(since: Date.distantPast)
		
		if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			dataCache.removeAll()
		}
		
		if let imageCache = ImagePipeline.shared.configuration.imageCache as? Nuke.ImageCache {
			imageCache.removeAll()
		}
	}
	
	static func resetSources(completion: @escaping (Error?) -> Void = { _ in }) {
		Storage.shared.clearContext(request: AltSource.fetchRequest(), completion: completion)
	}
	
	static func deleteSignedApps(completion: @escaping (Error?) -> Void = { _ in }) {
		// The rows are the job. Deleting them must end whatever the pipeline
		// still holds for them, or a watch survives the reset and a card goes
		// on saying "Installing…" for an app the user just deleted everywhere.
		let identifiers = (try? Storage.shared.context.fetch(Signed.fetchRequest()))?.compactMap(\.identifier) ?? []
		for identifier in identifiers {
			BSInstallWatcher.shared.retireFromLibrary(identifier)
		}
		Storage.shared.clearContext(request: Signed.fetchRequest()) { error in
			guard error == nil else { completion(error); return }
			Storage.shared.deleteSourceMetadata(kind: .signed)
			do {
				try FileManager.default.removeFileIfNeeded(at: FileManager.default.signed)
				completion(nil)
			} catch {
				completion(error)
			}
		}
	}
	
	static func deleteImportedApps(completion: @escaping (Error?) -> Void = { _ in }) {
		Storage.shared.clearContext(request: Imported.fetchRequest()) { error in
			guard error == nil else { completion(error); return }
			Storage.shared.deleteSourceMetadata(kind: .imported)
			do {
				try FileManager.default.removeFileIfNeeded(at: FileManager.default.unsigned)
				completion(nil)
			} catch {
				completion(error)
			}
		}
	}
	
	static func resetCertificates(resetAll: Bool = false, completion: @escaping (Error?) -> Void = { _ in }) {
		Storage.shared.clearContext(request: CertificatePair.fetchRequest()) { error in
			guard error == nil else { completion(error); return }
			do {
				try FileManager.default.removeFileIfNeeded(at: FileManager.default.certificates)
				if !resetAll { UserDefaults.standard.set(0, forKey: "BatSign.selectedCert") }
				completion(nil)
			} catch {
				completion(error)
			}
		}
	}
	
	static func resetUserDefaults() {
		// The books live in defaults. They go before the domain does, so a
		// watch is not left running over a store that no longer exists — and
		// nothing is left armed to revive on the next launch.
		BSInstallWatcher.shared.cancel(nil)
		LiveStatus.endOrphans()
		UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
	}
	
	static func resetAll(completion: @escaping (Error?) -> Void = { _ in }) {
		clearWorkCache()
		clearNetworkCache()
		resetSources { error in
			guard error == nil else { completion(error); return }
			deleteSignedApps { error in
				guard error == nil else { completion(error); return }
				deleteImportedApps { error in
					guard error == nil else { completion(error); return }
					resetCertificates(resetAll: true) { error in
						guard error == nil else { completion(error); return }
						resetUserDefaults()
						completion(nil)
					}
				}
			}
		}
	}
}
