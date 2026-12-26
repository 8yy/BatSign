//
//  BackupRestoreView.swift
//  BatSign
//
//  Export and restore sources + preferences.
//
//  Design only. The payload shape, the managed key list, the 5 MB ceiling and
//  every check `BackupPayloadValidator` makes are exactly as they were — this
//  file still calls `BackupPayloadValidator.validate(data:managedKeys:)` and
//  still writes the same keys back to `UserDefaults` in the same order. What
//  changed is that the `NBNavigationView` + `Form` + `NBSection` pair is gone
//  and the two groups are now eyebrow-headed Bat cards.
//

import SwiftUI
import UniformTypeIdentifiers
import NimbleViews
import LocalAuthentication

// MARK: - View
struct BackupRestoreView: View {
	@State private var _statusMessage: String?
	/// Whether the message on screen reports a failure, so the notice can be
	/// drawn as one. Presentation state only — it changes no outcome.
	@State private var _statusIsFailure = false
	@State private var _isImporting = false

	/// Every preference key BatSign owns, in both directions.
	private static let _managedKeys: [String] = [
		"BatSign.autoUpdateEnabled",
		"BatSign.autoUpdateInterval",
		"BatSign.autoUpdateWifiOnly",
		"BatSign.autoUpdateNightOnly",
		"BatSign.autoSignEnabled",
		"BatSign.autoRenewEnabled",
		"BatSign.selfHealRevoked",
		"BatSign.userInterfaceStyle",
		"BatSign.liquidGlassLevel",
		"BatSign.compressionMode",
		"BatSign.useShareSheetForArchiving",
		"islandSkin",
		"BatSign.autoDeleteOldVersions",
		"BatSign.notificationsEnabled",
		"BatSign.badgeUpdates",
		"BatSign.biometricLock",
		"BatSign.perAppAutoUpdate",
		"BatSign.sourceAutoUpdate",
		"BatSign.recentSearches",
		"BatSign.sources.keepOffline",
		"BatSign.sources.refreshSeconds",
		"BatSign.removeWatchPlaceholder",
		"BatSign.removeSupportedDevices",
		"BatSign.defaultTab",
		"BatSign.builtInSourceOptOutURLs",
		"BatSign.userTintColor"
	]

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_backup()

				_restore()

				if let message = _statusMessage {
					_notice(message)
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Backup & Restore"))
		.sheet(isPresented: $_isImporting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.json],
				onDocumentsPicked: { urls in
					guard let url = urls.first else { return }
					_import(url)
				}
			)
			.ignoresSafeArea()
		}
	}
}

// MARK: - Cards
extension BackupRestoreView {
	@ViewBuilder
	private func _backup() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Backup"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_actionRow(
					title: .localized("Export Sources & Settings"),
					systemImage: "square.and.arrow.up",
					hint: .localized("Writes a backup file to Documents and opens the share sheet.")
				) {
					BSHaptics.tap()
					_export()
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)

			Text(.localized("Exports your repositories and all BatSign preferences to a file. Certificates are not included."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, WSSpacing.xs)
		}
	}

	@ViewBuilder
	private func _restore() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Restore"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_actionRow(
					title: .localized("Import Backup File"),
					systemImage: "square.and.arrow.down",
					hint: .localized("Opens the file picker to choose a BatSign backup.")
				) {
					BSHaptics.tap()
					_isImporting = true
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)

			Text(.localized("Adds the repositories from a backup and applies its preferences."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, WSSpacing.xs)
		}
	}

	/// The result of an export or a restore. The Bat stand-in for an inline
	/// alert until the shared one lands in the foundation.
	@ViewBuilder
	private func _notice(_ message: String) -> some View {
		HStack(alignment: .top, spacing: 10) {
			Image(systemName: _statusIsFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(_statusIsFailure ? BS.danger : BS.success)
				.accessibilityHidden(true)

			Text(message)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)

			Spacer(minLength: 0)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(WSSpacing.cardPadding)
		.bsCard(cornerRadius: BS.radiusCard)
		.accessibilityElement(children: .combine)
	}
}

// MARK: - Rows
extension BackupRestoreView {
	/// A single action on its own card row: icon tile, title, and a
	/// chevron-free tap, because both of these act rather than navigate.
	private func _actionRow(
		title: String,
		systemImage: String,
		hint: String,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			HStack(spacing: 12) {
				Image(systemName: systemImage)
					.font(.system(size: 17, weight: .semibold))
					.foregroundStyle(BS.accent)
					.frame(width: 42, height: 42)
					.background(
						BS.accent.opacity(0.12),
						in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
					)
					.accessibilityHidden(true)

				Text(title)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)

				Spacer(minLength: 8)
			}
			.padding(.horizontal, WSSpacing.lg)
			.padding(.vertical, WSSpacing.md)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(title))
		.accessibilityHint(Text(hint))
	}
}

// MARK: - Actions
extension BackupRestoreView {
	/// Puts a message on screen and says whether it is a failure, so the
	/// notice above can be coloured honestly.
	private func _report(_ message: String, failure: Bool = false) {
		_statusMessage = message
		_statusIsFailure = failure
	}

	private static let _maximumExportedBackupBytes = BackupPayloadValidator.maximumBackupBytes
	private static let _maximumExportedSources = BackupPayloadValidator.maximumSourceCount

	private var _backupPayload: [String: Any] {
		var settings: [String: Any] = [:]
		for key in Self._managedKeys {
			if let value = UserDefaults.standard.object(forKey: key) {
				settings[key] = value
			}
		}

		let sources = Storage.shared.getSources().compactMap { $0.sourceURL?.absoluteString }

		return [
			"format": "signos-backup",
			"version": 1,
			"exportedAt": ISO8601DateFormatter().string(from: Date()),
			"sources": sources,
			"settings": settings
		]
	}

	private func _export() {
		let payload = _backupPayload
		guard let sources = payload["sources"] as? [String], sources.count <= Self._maximumExportedSources else {
			_report(.localized("Backup failed: too many sources."), failure: true)
			BSHaptics.error()
			return
		}

		guard JSONSerialization.isValidJSONObject(payload) else {
			_report(.localized("Backup failed: invalid data."), failure: true)
			BSHaptics.error()
			return
		}

		do {
			let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
			guard data.count <= Self._maximumExportedBackupBytes else {
				_report(.localized("Backup failed: file exceeds 5 MB."), failure: true)
				BSHaptics.error()
				return
			}
			let stamp = Int(Date().timeIntervalSince1970)
			let url = URL.documentsDirectory.appendingPathComponent("BatSign-Backup-\(stamp).json")
			try data.write(to: url)
			_report(.localized("Backup saved to Documents."))
			BSHaptics.success()
			UIActivityViewController.show(activityItems: [url])
		} catch {
			_report(.localized("Backup failed: %@").replacingOccurrences(of: "%@", with: error.localizedDescription), failure: true)
			BSHaptics.error()
		}
	}

	private func _import(_ url: URL) {
		let secured = url.startAccessingSecurityScopedResource()
		defer { if secured { url.stopAccessingSecurityScopedResource() } }

		do {
			let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
			guard let fileSize = attributes[.size] as? NSNumber,
				fileSize.intValue <= BackupPayloadValidator.maximumBackupBytes else {
				throw BackupPayloadValidator.ValidationError.backupTooLarge
			}
			let data = try Data(contentsOf: url, options: [.mappedIfSafe])
			let payload = try BackupPayloadValidator.validate(data: data, managedKeys: Self._managedKeys)

			// Parsing and all schema checks complete before the first local mutation.
			for (key, value) in payload.settings {
				if key == "BatSign.biometricLock", value as? Bool == true {
					guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { continue }
				}
				UserDefaults.standard.set(value, forKey: key)
			}

			let restoredCount = payload.settings.count
			guard !payload.sources.isEmpty else {
				_report(String.localized("Restored %lld settings and %lld sources.", arguments: restoredCount, 0))
				BSHaptics.success()
				return
			}

			_report(String.localized("Restoring %lld settings and %lld sources.", arguments: restoredCount, payload.sources.count))
			let pending = DispatchGroup()
			let lock = NSLock()
			var failures: [String] = []
			var added = 0
			for source in payload.sources {
				pending.enter()
				BSCore.handleSource(source, silent: true) { error in
					lock.lock()
					if let error {
						failures.append("\(source): \(error.localizedDescription)")
					} else {
						added += 1
					}
					lock.unlock()
					pending.leave()
				}
			}
			pending.notify(queue: .main) {
				if failures.isEmpty {
					self._report(String.localized("Restored %lld settings and %lld sources.", arguments: restoredCount, added))
					BSHaptics.success()
				} else {
					self._report(String.localized("Restored %lld settings and %lld of %lld sources. %@", arguments: restoredCount, added, payload.sources.count, failures.prefix(3).joined(separator: "; ")), failure: true)
					BSHaptics.success()
				}
			}
		} catch {
			_report(.localized("Restore failed: %@").replacingOccurrences(of: "%@", with: error.localizedDescription), failure: true)
			BSHaptics.error()
		}
	}
}
