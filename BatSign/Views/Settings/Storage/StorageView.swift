//
//  StorageView.swift
//  BatSign
//
//  Storage usage and confirmed, identity-based cleanup.
//
import SwiftUI
import CoreData

// MARK: - Hairline

/// The line between two rows on a card: half a point of the stroke token,
/// inset to the content edge. The system's 1 pt `Divider` is a Form's line,
/// not this app's.
private struct _Hairline: View {
	var inset: CGFloat = 70

	var body: some View {
		Divider()
			.padding(.leading, inset)
			.padding(.trailing, 16)
	}
}

// MARK: - View
struct StorageView: View {
	@State private var _sizes: [Category: Int64] = [:]
	@State private var _isCleaning = false
	@State private var _cleanedMessage: String?
	@State private var _pendingCleanup: CleanupAction?
	@State private var _showCleanupConfirmation = false

	private enum CleanupAction { case superseded, duplicates, archives }
	/// The size walk runs off the main thread, so this says whether one is in
	/// flight, and the token decides which walk is allowed to publish.
	@State private var _isCalculatingSizes = false
	@State private var _sizesToken = UUID()
	@State private var _sizesTask: Task<Void, Never>?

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

	enum Category: String, CaseIterable {
		case archives = "Archives"
		case certificates = "Certificates"
		case installed = "Installed Apps"
		case imports = "Imported Apps"
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_usage()

				_cleanup()

				if let message = _cleanedMessage {
					_notice(message)
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Storage"))
		.confirmationDialog(
			.localized("Remove stored files?"),
			isPresented: $_showCleanupConfirmation,
			titleVisibility: .visible
		) {
			Button(.localized("Remove"), role: .destructive) {
				guard !_isCleaning else { return }
				switch _pendingCleanup {
				case .superseded: _cleanSuperseded()
				case .duplicates: _cleanDuplicates()
				case .archives: _clearArchives()
				case nil: break
				}
				_pendingCleanup = nil
			}
			Button(.localized("Cancel"), role: .cancel) { _pendingCleanup = nil }
		} message: {
			Text(.localized("This permanently removes the selected stored copies or archives. Apps are matched only by exact bundle identifier; the latest sign date is kept, including ties."))
		}
		.onAppear { _refreshSizes() }
		.onDisappear { _sizesTask?.cancel() }
	}
}

// MARK: - Cards
extension StorageView {
	/// Usage — one row per directory, then the total the four add up to.
	@ViewBuilder
	private func _usage() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Usage"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				ForEach(Array(Category.allCases.enumerated()), id: \.element) { index, category in
					_usageRow(category)
					if index < Category.allCases.count - 1 {
						_Hairline()
					}
				}

				_Hairline()

				_totalRow()
			}
			.bsCard(cornerRadius: BS.radiusCard)

			Text(.localized("Superseded copies share an exact bundle identifier. The latest sign date is kept, not the highest version; ties are kept."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, WSSpacing.xs)
		}
	}

	/// Cleanup — the three confirmed sweeps, each one a plain action row with no
	/// chevron, because nothing here navigates.
	@ViewBuilder
	private func _cleanup() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Cleanup"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_cleanupRow(
					title: .localized("Remove Superseded Copies"),
					subtitle: .localized("%lld old copies", arguments: _supersededCount),
					systemImage: "arrow.3.trianglepath",
					isEnabled: !_isCleaning && _supersededCount > 0
				) {
					_pendingCleanup = .superseded
					_showCleanupConfirmation = true
				}

				_Hairline()

				_cleanupRow(
					title: .localized("Remove Imported Duplicates"),
					subtitle: .localized("%lld imported duplicates", arguments: _duplicateCount),
					systemImage: "square.stack.3d.up.slash",
					isEnabled: !_isCleaning && _duplicateCount > 0
				) {
					_pendingCleanup = .duplicates
					_showCleanupConfirmation = true
				}

				_Hairline()

				_cleanupRow(
					title: .localized("Clear Archives"),
					subtitle: ByteCountFormatter.string(fromByteCount: _sizes[.archives] ?? 0, countStyle: .file),
					systemImage: "archivebox",
					isEnabled: !_isCleaning && (_sizes[.archives] ?? 0) > 0
				) {
					_pendingCleanup = .archives
					_showCleanupConfirmation = true
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	/// What a sweep did, once it has reported back. The Bat stand-in for the
	/// inline alert that the shared component does not ship yet: the notice
	/// sits on its own card rather than as a stray line under a list.
	@ViewBuilder
	private func _notice(_ message: String) -> some View {
		HStack(alignment: .top, spacing: 10) {
			Image(systemName: "info.circle.fill")
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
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
extension StorageView {
	private func _usageRow(_ category: Category) -> some View {
		let bytes = _sizes[category] ?? 0

		return HStack(spacing: 12) {
			Image(systemName: _icon(for: category))
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			Text(verbatim: category.rawValue)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)

			Spacer(minLength: 8)

			Text(verbatim: bytes.formattedByteCount)
				.font(.footnote.weight(.semibold).monospacedDigit())
				.foregroundStyle(.secondary)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, WSSpacing.md)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(verbatim: category.rawValue))
		.accessibilityValue(Text(verbatim: bytes.formattedByteCount))
	}

	private func _totalRow() -> some View {
		let total = Category.allCases.reduce(Int64(0)) { $0 + (_sizes[$1] ?? 0) }

		return HStack(spacing: 12) {
			Image(systemName: "internaldrive")
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			Text(.localized("Total"))
				.font(.body.weight(.semibold))

			Spacer(minLength: 8)

			Text(verbatim: total.formattedByteCount)
				.font(.footnote.weight(.bold).monospacedDigit())
				.foregroundStyle(BS.accent)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, WSSpacing.md)
		.frame(maxWidth: .infinity, alignment: .leading)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(.localized("Total"))
		.accessibilityValue(Text(verbatim: total.formattedByteCount))
	}

	private func _cleanupRow(
		title: String,
		subtitle: String,
		systemImage: String,
		isEnabled: Bool,
		action: @escaping () -> Void
	) -> some View {
		Button {
			action()
		} label: {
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

				VStack(alignment: .leading, spacing: 2) {
					Text(title)
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)
					Text(subtitle)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				Spacer(minLength: 8)
			}
			.padding(.horizontal, WSSpacing.lg)
			.padding(.vertical, WSSpacing.md)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.disabled(!isEnabled)
		.opacity(isEnabled ? 1 : 0.4)
		.accessibilityLabel(Text(title))
		.accessibilityValue(Text(subtitle))
		.accessibilityHint(isEnabled
						   ? .localized("Shows a confirmation before removing files.")
						   : .localized("Nothing to remove right now."))
	}
}

// MARK: - Counts
extension StorageView {
	private var _supersededCount: Int { _supersededVictims().count }
	private var _duplicateCount: Int { _duplicateVictims().count }

	private func _record(_ app: NSManagedObject & AppInfoPresentable) -> StorageCleanupPolicy.Record {
		StorageCleanupPolicy.Record(
			uuid: app.uuid.flatMap { $0.isEmpty ? nil : $0 } ?? app.objectID.uriRepresentation().absoluteString,
			identifier: app.identifier,
			signDate: app.date
		)
	}

	private func _supersededVictims() -> [Signed] {
		let victims = StorageCleanupPolicy.superseded(_signedApps.map { _record($0) })
		return _signedApps.filter { victims.contains(_record($0).uuid) }
	}

	private func _duplicateVictims() -> [Imported] {
		let victims = StorageCleanupPolicy.duplicates(
			_importedApps.map { _record($0) }, signed: _signedApps.map { _record($0) }
		)
		return _importedApps.filter { victims.contains(_record($0).uuid) }
	}

	private func _safeDirectory(_ app: AppInfoPresentable) -> URL? {
		guard let uuid = app.uuid, let directory = Storage.shared.getUuidDirectory(for: app) else { return nil }
		let root = app.isSigned ? FileManager.default.signed : FileManager.default.unsigned
		return StorageCleanupPolicy.safeDirectory(directory, root: root, uuid: uuid)
	}
}

// MARK: - Actions
extension StorageView {
	private func _cleanSuperseded() {
		guard !_isCleaning else { return }
		BSHaptics.tap()
		_isCleaning = true

		// Unlinking the bundles is the slow half of a cleanup, so only the
		// directories (plain URLs) go to the background. The store rows are
		// tied to the main-queue view context, so they are deleted in the hop
		// back — `deleteApp` then finds nothing left to remove itself.
		let victims = _supersededVictims().filter { _safeDirectory($0) != nil }
		let victimIDs = victims.map(\.objectID)
		let directories = victims.compactMap { _safeDirectory($0) }

		Task.detached(priority: .utility) {
			let fileManager = FileManager.default
			for directory in directories {
				try? fileManager.removeItem(at: directory)
			}

			await MainActor.run {
				for id in victimIDs {
					guard let victim = try? Storage.shared.context.existingObject(with: id),
						  let app = victim as? AppInfoPresentable, _safeDirectory(app) != nil else { continue }
					Storage.shared.deleteApp(for: app)
				}

				_isCleaning = false
				_cleanedMessage = victimIDs.isEmpty
					? .localized("Nothing to clean up.")
					: .localized("Removed %lld old copies.", arguments: victimIDs.count)
				_refreshSizes()
				BSHaptics.success()
			}
		}
	}

	private func _cleanDuplicates() {
		guard !_isCleaning else { return }
		BSHaptics.tap()
		_isCleaning = true

		let victims = _duplicateVictims().filter { _safeDirectory($0) != nil }
		let victimIDs = victims.map(\.objectID)
		let directories = victims.compactMap { _safeDirectory($0) }

		Task.detached(priority: .utility) {
			let fileManager = FileManager.default
			for directory in directories {
				try? fileManager.removeItem(at: directory)
			}

			await MainActor.run {
				for id in victimIDs {
					guard let victim = try? Storage.shared.context.existingObject(with: id),
						  let app = victim as? AppInfoPresentable, _safeDirectory(app) != nil else { continue }
					Storage.shared.deleteApp(for: app)
				}

				_isCleaning = false
				_cleanedMessage = victimIDs.isEmpty
					? .localized("Nothing to clean up.")
					: .localized("Removed %lld imported duplicates.", arguments: victimIDs.count)
				_refreshSizes()
				BSHaptics.success()
			}
		}
	}

	private func _clearArchives() {
		guard !_isCleaning else { return }
		_isCleaning = true
		BSHaptics.tap()

		let archives = FileManager.default.archives
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: archives)

			await MainActor.run {
				try? FileManager.default.createDirectoryIfNeeded(at: FileManager.default.archives)
				_isCleaning = false
				_cleanedMessage = .localized("Archives cleared.")
				_refreshSizes()
				BSHaptics.success()
			}
		}
	}

	private func _icon(for category: Category) -> String {
		switch category {
		case .archives: return "archivebox"
		case .certificates: return "checkmark.seal"
		case .installed: return "square.stack.3d.up.fill"
		case .imports: return "tray.and.arrow.down.fill"
		}
	}

	/// Counting a directory stats every file inside it — every extracted bundle
	/// and every archive — which is far too slow to do while the form draws, so
	/// the whole walk runs on one background task and only the results come
	/// back to the main actor.
	///
	/// A refresh supersedes whatever is already in flight: the older task is
	/// cancelled so it stops burning CPU on numbers nobody will see, and the
	/// token stops one that was already on its way back from publishing over
	/// the fresher ones.
	private func _refreshSizes() {
		_isCalculatingSizes = true
		let token = UUID()
		_sizesToken = token

		// Resolved before the task: the walk must not touch view state.
		let fileManager = FileManager.default
		let archives = fileManager.archives
		let certificates = fileManager.certificates
		let signed = fileManager.signed
		let unsigned = fileManager.unsigned

		_sizesTask?.cancel()
		_sizesTask = Task.detached(priority: .utility) {
			let sizes: [Category: Int64] = [
				.archives: StorageView._directorySize(archives),
				.certificates: StorageView._directorySize(certificates),
				.installed: StorageView._directorySize(signed),
				.imports: StorageView._directorySize(unsigned)
			]

			guard !Task.isCancelled else { return }
			await MainActor.run {
				guard _sizesToken == token else { return }
				_sizes = sizes
				_isCalculatingSizes = false
			}
		}
	}

	/// `nonisolated` because this view is main actor bound through `View`, and
	/// the whole point is that the walk does not run there.
	private nonisolated static func _directorySize(_ url: URL) -> Int64 {
		let fileManager = FileManager.default
		guard
			let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
		else {
			return 0
		}

		var total: Int64 = 0
		for case let fileURL as URL in enumerator {
			if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
				total += Int64(size)
			}
		}
		return total
	}
}

// MARK: - Pure cleanup policy
// Kept independent of Core Data, SwiftUI, and deletion so identity tests cannot remove files.
enum StorageCleanupPolicy {
	struct Record {
		let uuid: String
		let identifier: String?
		let signDate: Date?
	}

	static func key(_ record: Record) -> String {
		if let identifier = record.identifier, !identifier.isEmpty { return "id:" + identifier }
		return "uuid:" + record.uuid
	}

	static func superseded(_ records: [Record]) -> Set<String> {
		var newest: [String: Date] = [:]
		for record in records {
			let identity = key(record)
			newest[identity] = max(newest[identity] ?? .distantPast, record.signDate ?? .distantPast)
		}
		return Set(records.filter {
			($0.signDate ?? .distantPast) < (newest[key($0)] ?? .distantPast)
		}.map(\.uuid))
	}

	static func duplicates(_ imports: [Record], signed: [Record]) -> Set<String> {
		let identifiers = Set(signed.compactMap { record -> String? in
			guard let id = record.identifier, !id.isEmpty else { return nil }
			return id
		})
		return Set(imports.filter {
			guard let id = $0.identifier, !id.isEmpty else { return false }
			return identifiers.contains(id)
		}.map(\.uuid))
	}

	static func safeDirectory(_ directory: URL, root: URL, uuid: String) -> URL? {
		guard !uuid.isEmpty, uuid != ".", uuid != "..", !uuid.contains("/"),
			  directory.isFileURL, root.isFileURL else { return nil }
		let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
		let resolved = directory.standardizedFileURL.resolvingSymlinksInPath()
		guard resolved.deletingLastPathComponent() == resolvedRoot,
			  resolved.lastPathComponent == uuid else { return nil }
		return resolved
	}
}
