//
//  BSStore.swift
//  BatSign
//
//  The App Store's own language, rebuilt for this storefront: the palette, the
//  ground, the Today story card and the action pill.
//
//  Two things here are load-bearing rather than cosmetic:
//
//  * The story card measures its artwork before using it as a banner. AltStore
//    sources put a square app icon in the `headerURL` slot, and stretching one
//    across a 330-pt card is what turns a feed into a wall of blown-up icons.
//    Genuinely wide artwork is drawn sharp; anything else becomes the App
//    Store's blurred-artwork ground.
//
//  * The pill reports what is *actually* happening. A download reports its own
//    byte progress, and the install half is read from the system's own install
//    progress for the bundle id, so the pill never claims "done" for a package
//    that was only signed and never landed on the Home Screen.
//

import SwiftUI
import Combine
import CoreData
import AltSourceKit
import NukeUI
import NimbleViews
import CryptoKit

// MARK: - Palette

/// The App Store's palette. Semantic colours on purpose: in dark mode this is
/// the storefront's black ground with #1C1C1E cards, and in light mode the same
/// layout in light greys — one set of tokens, both appearances correct.
enum BSStore {
	static var ground: Color { BS.screen }
	static var card: Color { BS.cardFill }
	static var cardElevated: Color { BS.chipFill }
	static var separator: Color { BS.strokeSoft }
	static var secondary: Color { BS.secondary }
	static var tertiary: Color { BS.tertiary }
	static var blue: Color { BS.accentText }

	/// "THURSDAY, SEPTEMBER 12".
	static var eyebrowFont: Font { .footnote.weight(.semibold) }

	/// The card's artwork area. Fixed, so a card's height never depends on how
	/// long a source's description happens to be.
	static let bannerHeight: CGFloat = 330
}

// MARK: - Ground

/// The storefront's ground: the system background, edge to edge. The App Store
/// is not a slab of its own colour, and neither is this.
struct BSStoreGround: View {
	@Environment(\.bsIsSheet) private var isSheet

	var body: some View {
		Group {
			if isSheet {
				Color.clear
			} else {
				BSStore.ground
			}
		}
		.ignoresSafeArea()
	}
}

extension View {
	/// What every storefront screen sits on.
	func bsStoreScreen() -> some View {
		self.background { BSStoreGround() }
	}
}

// MARK: - Artwork ground

/// A remote image that fills its frame, or a colour while it loads.
private struct BSFill: View {
	let url: URL
	let fallback: Color

	var body: some View {
		LazyImage(url: url) { state in
			if let image = state.image {
				image
					.resizable()
					.aspectRatio(contentMode: .fill)
			} else {
				fallback
			}
		}
	}
}

// MARK: - Story card

/// The Today feed's card, the App Store's signature surface: a tall banner with
/// the category eyebrow and a huge title over the artwork, then the info strip
/// — icon, name, one grey line, and its own Get pill.
struct BSStoryCard: View {
	let source: AltSource
	let repository: ASRepository
	let app: ASRepository.App
	var showsGetPill: Bool = true

	/// The banner URL once it has been measured and found wide. Nil while the
	/// shape is unknown and for artwork that turned out to be square; both draw
	/// the card's own ground, so a card never jumps from a stretched icon to a
	/// correct banner.
	@State private var wideBanner: URL?
	/// A colour lifted from the app's own icon, for sources that publish no
	/// tint of their own.
	@State private var iconTint: Color?

	/// The only banner slot an AltStore source publishes lives on the repository
	/// itself; individual apps carry an icon, not a header. When the repository's
	/// header is missing — or turns out to be a square icon in a banner's slot —
	/// the card falls back to the blurred-artwork ground.
	private var bannerCandidate: URL? {
		repository.headerURL
	}

	private var tint: Color {
		app.tintColor
			?? repository.tintColor
			?? iconTint
			?? Color.bsIdentifierTint(app.currentName)
	}

	private var eyebrow: String {
		if let category = app.category?.trimmingCharacters(in: .whitespacesAndNewlines), !category.isEmpty {
			return category
		}
		return "TODAY"
	}

	private var summary: String {
		let text = app.localizedDescription ?? app.developer ?? repository.name ?? source.name ?? ""
		return text
			.replacingOccurrences(of: "\n", with: " ")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// The artwork the blurred ground is made of — the source's own header when
	/// it publishes one, else the app icon. Nil only when there is no artwork
	/// at all, and the tint is then the whole ground.
	private var artworkUnderlay: URL? {
		bannerCandidate ?? app.iconURL
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			banner
			infoStrip
		}
			.background {
				RoundedRectangle(cornerRadius: 24, style: .continuous)
					.fill(BSSurface.glassMaterial)
					.overlay {
						RoundedRectangle(cornerRadius: 24, style: .continuous).fill(BSSurface.glassFill)
					}
			}
			.overlay {
				RoundedRectangle(cornerRadius: 24, style: .continuous)
					.strokeBorder(BSSurface.rim.opacity(0.9), lineWidth: 0.8)
			}
			.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
			.shadow(color: tint.opacity(0.22), radius: 18, y: 8)
		.task(id: bannerCandidate) {
			guard let candidate = bannerCandidate else {
				wideBanner = nil
				return
			}
			wideBanner = await BSArtwork.shared.isWide(candidate) ? candidate : nil
		}
		.task(id: app.iconURL) {
			guard iconTint == nil, let icon = app.iconURL else { return }
			iconTint = await BSArtwork.shared.dominantColor(icon)
		}
	}

		/// Text sizes the banner at accessibility sizes; artwork remains a background.
		private var banner: some View {
			VStack(spacing: 0) {
				Spacer(minLength: 32)
				storyText
			}
			.frame(minHeight: BSStore.bannerHeight)
			.background { bannerGround }
			.clipped()
		}

	@ViewBuilder
	private var bannerGround: some View {
		// The ground: the app's or source's own tint, so every card is
		// recognisably that app's before a word is read. Held back whenever real
		// artwork sits under it, so the artwork's colours lead.
		LinearGradient(
			colors: [
				tint.opacity(wideBanner == nil ? 0.9 : 0.5),
				tint.opacity(wideBanner == nil ? 0.35 : 0.16),
			],
			startPoint: .topLeading,
			endPoint: .bottomTrailing
		)

		if let wideBanner {
			BSFill(url: wideBanner, fallback: Color.clear)
		} else if let artworkUnderlay {
			// No wide banner: the App Store's blurred-artwork ground. The
			// artwork is blown up and thrown out of focus under the tint rather
			// than shown as itself — the icon is already in the strip below, and
			// lifting it into the banner is what made the feed read as a wall of
			// app icons instead of a storefront.
			//
			// Overscanned before it is blurred. A blur samples past its own
			// bounds and softens the edge of the result, which is what leaves a pale rim
			// inside the card's rounded corners; pushing the layer wider than
			// the card moves that soft edge outside the clip, so the artwork
			// reaches all four corners, corner curves included.
			BSFill(url: artworkUnderlay, fallback: Color.clear)
				.scaleEffect(1.34)
				.blur(radius: 34, opaque: true)
				.saturation(1.5)
				.opacity(0.92)
		}
	}


	private var storyText: some View {
		VStack(alignment: .leading, spacing: 7) {
			Text(eyebrow.uppercased())
				.font(.caption.weight(.semibold))
				.tracking(0.9)
				.foregroundStyle(.white.opacity(0.85))
			Text(app.currentName)
				.font(.system(.largeTitle, design: .rounded).weight(.bold))
				.foregroundStyle(.white)
				.fixedSize(horizontal: false, vertical: true)
			Text(summary)
				.font(.subheadline)
				.foregroundStyle(.white.opacity(0.8))
				.multilineTextAlignment(.leading)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
			.padding(16)
			.background(.black.opacity(0.82))
	}

	private var infoStrip: some View {
		HStack(spacing: 12) {
			// The same 60 the catalogue rows use. The strip itself carries the
			// card's colour as a darker glass below, so the icon stays flat on
			// it — a pane of its own would double the brand. The strip icon used
			// to be drawn a step smaller, which made the identical file read as a
			// lower-resolution asset on Today than on Apps.
			WSAppIcon(url: app.iconURL, size: 60, cornerRadius: 13.5)

			VStack(alignment: .leading, spacing: 2) {
				Text(app.currentName)
					.font(.system(size: 15, weight: .semibold))
					.lineLimit(1)
				Text(app.developer ?? repository.name ?? source.name ?? "App")
					.font(.system(size: 13))
					.foregroundStyle(BSStore.secondary)
					.lineLimit(1)
			}

			Spacer(minLength: 8)

				if showsGetPill {
					BSGetPill(sourceURL: source.sourceURL, repository: repository, app: app)
				}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 13)
			.background(BS.cardFill)
	}
}

// MARK: - Story card link

/// Keeps story navigation and the GET action as independent accessible controls.
struct BSStoryCardLink: View {
	let source: AltSource
	let repository: ASRepository
	let app: ASRepository.App
	/// What the feed does when the card — and not the pill — is tapped.
	let onOpen: () -> Void

	var body: some View {
		ZStack(alignment: .bottomTrailing) {
			Button(action: onOpen) {
				BSStoryCard(source: source, repository: repository, app: app, showsGetPill: false)
					.contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
			}
			.buttonStyle(.plain)
				.accessibilityLabel(app.currentName)
				.accessibilityHint(.localized("Opens app details."))

			// The GET control remains a sibling in the accessibility and hit-test
			// tree, but overlays the original info-strip slot so separating the
			// actions does not alter the card's layout or move GET below the card.
			BSGetPill(sourceURL: source.sourceURL, repository: repository, app: app)
				.padding(.trailing, 14)
				.padding(.bottom, 13)
		}
	}
}

// MARK: - List row

/// One catalogue row: 60-pt icon, 17-pt semibold name, one grey line, hairline
/// separator inset to the text, and the pill trailing.
struct BSStoreRow: View {
	let storedSource: AltSource
	let sourceURL: URL?
	let repository: ASRepository
	let app: ASRepository.App
	var showsSeparator: Bool = true
	var showsChevron: Bool = false
	/// Whether the row carries its GET pill. Kept switchable because a row can
	/// also be *picked* — a multi-sign run takes several apps at once, and a
	/// pill that downloads one of them belongs to the other mode.
		var showsPill: Bool = true
		@Environment(\.dynamicTypeSize) private var dynamicTypeSize

		var body: some View {
			VStack(spacing: 0) {
				(dynamicTypeSize.isAccessibilitySize
					? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
					: AnyLayout(HStackLayout(spacing: 12))) {
				WSAppIcon(url: app.iconURL, size: 60, cornerRadius: 13.5)

				VStack(alignment: .leading, spacing: 2) {
					Text(app.currentName)
						.font(.body.weight(.semibold))
						.foregroundStyle(BS.primary)
						.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
					Text(verbatim: subtitle)
						.font(.subheadline)
						.foregroundStyle(BSStore.secondary)
						.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
				}

					if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }

					if showsPill {
					BSGetPill(sourceURL: sourceURL, repository: repository, app: app)
				}

				if showsChevron {
					Image(systemName: "chevron.forward")
						.font(.footnote.weight(.semibold))
						.foregroundStyle(BSStore.tertiary)
				}
			}
			// The App Store's row is 10 pt of padding around a 60-pt icon.
			.padding(.vertical, 10)

			if showsSeparator {
				Rectangle()
					.fill(BSStore.separator)
					.frame(height: 0.5)
			}

		}
		.padding(.horizontal, 16)
		.contentShape(Rectangle())
	}

	private var subtitle: String {
		let sourceName = repository.name ?? storedSource.name ?? sourceURL?.host ?? "Source"
		guard let version = app.currentVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty else { return sourceName }
		return "\(version) · \(sourceName)"
	}
}

// MARK: - Headers

/// The Today masthead: the date eyebrow and the huge title.
struct BSStoreHeroHeader: View {
	let eyebrow: String
	let title: String

	var body: some View {
		VStack(alignment: .leading, spacing: 1) {
			Text(eyebrow.uppercased())
				.font(BSStore.eyebrowFont)
				.foregroundStyle(BSStore.secondary)
			Text(title)
				.font(.system(.largeTitle, design: .rounded, weight: .bold))
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
}

/// A section heading: big bold title, optional trailing link or count.
struct BSStoreSectionHeader: View {
	let title: String
	var trailing: String?

	var body: some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(.system(.title2, design: .rounded, weight: .bold))
			Spacer(minLength: 12)
			if let trailing {
				Text(trailing)
					.font(.system(size: 15))
					.foregroundStyle(BSStore.blue)
			}
		}
	}
}

/// A filter chip: capsule with an optional symbol, selected state in blue.
struct BSStoreChip: View {
	let title: String
	var symbol: String?
	let selected: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 6) {
				if let symbol {
					Image(systemName: symbol)
						.font(.system(size: 13, weight: .semibold))
				}
				Text(title)
					.font(.system(size: 15, weight: .semibold))
			}
				.foregroundStyle(selected ? BS.onAccent : BS.primary)
				.padding(.horizontal, 14)
				.padding(.vertical, 10)
				.frame(minHeight: 44)
				.background(selected ? BS.accent : BSStore.cardElevated, in: Capsule())
				.overlay(Capsule().strokeBorder(BS.controlStroke, lineWidth: 1))
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}
}

// MARK: - Shared install options

struct BSInstallOptionsSummary: View {
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	let customization: BSInstallCustomization
	let subtitle: String
	let onEdit: (BSInstallCustomizationField) -> Void

	init(
		customization: BSInstallCustomization,
		subtitle: String = "Applied when you tap Get",
		onEdit: @escaping (BSInstallCustomizationField) -> Void
	) {
		self.customization = customization
		self.subtitle = subtitle
		self.onEdit = onEdit
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: 3) {
				Text("Install options")
					.font(.headline)
				Text(subtitle)
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 16)
			.padding(.top, 15)
			.padding(.bottom, 8)

			_installOptionRow(.icon, value: customization.iconName ?? (customization.iconData == nil ? "Original" : "Custom"))
			_installOptionRow(.name, value: customization.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter an app name" : customization.appName.trimmingCharacters(in: .whitespacesAndNewlines))
			_installOptionRow(.bundleIdentifier, value: customization.effectiveBundleIdentifier.isEmpty ? "Enter a bundle ID" : customization.effectiveBundleIdentifier)
			_installOptionRow(.duplicate, value: customization.duplicate ? "On" : "Off")
		}
		.background(BSStore.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: 18, style: .continuous)
				.strokeBorder(BSStore.separator.opacity(0.45), lineWidth: 0.7)
		}
		.accessibilityIdentifier("install-options-summary")
	}

	private func _installOptionRow(_ field: BSInstallCustomizationField, value: String) -> some View {
		VStack(spacing: 0) {
			HStack(spacing: 12) {
				if field == .icon, customization.iconData != nil {
					BSInstallIconPreview(data: customization.iconData, size: 28)
						.accessibilityIdentifier("install-options-icon-preview")
				}
				if dynamicTypeSize.isAccessibilitySize {
					VStack(alignment: .leading, spacing: 4) {
						Text(field.title)
							.font(.subheadline)
							.foregroundStyle(.secondary)
						Text(value)
							.font(.subheadline.weight(.medium))
							.foregroundStyle(.primary)
							.fixedSize(horizontal: false, vertical: true)
					}
					Spacer(minLength: 0)
				} else {
					Text(field.title)
						.font(.subheadline)
						.foregroundStyle(.secondary)
					Spacer(minLength: 8)
					Text(value)
						.font(.subheadline.weight(.medium))
						.foregroundStyle(.primary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				Button("Edit") { onEdit(field) }
					.font(.subheadline.weight(.semibold))
					.frame(minWidth: 44, minHeight: 44)
					.accessibilityLabel("Edit \(field.title)")
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 6)
			if field != .duplicate {
				Rectangle()
					.fill(BSStore.separator.opacity(0.45))
					.frame(height: 0.5)
					.padding(.leading, 16)
			}
		}
	}
}

// MARK: - Storefront install truth

/// Registry presence is an idle-state fact, never completion of an active update.
enum BSStoreInstallPolicy {
	static func canOpen(inRegistry: Bool, installing: Bool, active: Bool) -> Bool {
		// An idle LaunchServices progress object can outlive the install. Active
		// updates still require the separate build-identity landing verdict.
		inRegistry && !active
	}

	static func canAttemptOpen(signedIdentifier: String?, active: Bool) -> Bool {
		!(signedIdentifier ?? "").isEmpty && !active
	}

	/// Invoked only by a tap on an exact provenance-matched signed package.
	/// The result selects a fallback view, never an install-completion verdict.
	static func needsInstallPreview(signedIdentifier: String?, active: Bool, launch: (String) -> Bool) -> Bool {
		guard canAttemptOpen(signedIdentifier: signedIdentifier, active: active), let signedIdentifier else { return false }
		return !launch(signedIdentifier)
	}

	static func matches(repositoryURL: String?, appID: String?, version: String?, downloadURL: String?,
						expectedRepositoryURL: String?, expectedAppID: String?, expectedVersion: String?, expectedDownloadURL: String?) -> Bool {
		guard let repositoryURL, let appID, let expectedRepositoryURL, let expectedAppID else { return false }
		return repositoryURL == expectedRepositoryURL && appID == expectedAppID
			&& version == expectedVersion && downloadURL == expectedDownloadURL
	}
}

// MARK: - Source offering matching

@MainActor
enum BSStoreOffering {
	static func matches(_ app: AppInfoPresentable, provenance: SourceAppProvenance?) -> Bool {
		guard let provenance, let metadata = Storage.shared.sourceMetadata(for: app) else { return false }
		return BSStoreInstallPolicy.matches(
			repositoryURL: metadata.sourceRepositoryURL?.absoluteString,
			appID: metadata.sourceAppIdentifier, version: metadata.sourceAppVersion,
			downloadURL: metadata.sourceAppDownloadURL?.absoluteString,
			expectedRepositoryURL: provenance.sourceRepositoryURL.absoluteString,
			expectedAppID: provenance.sourceAppIdentifier, expectedVersion: provenance.sourceAppVersion,
			expectedDownloadURL: provenance.sourceAppDownloadURL?.absoluteString)
	}
}

/// A controlled asynchronous snapshot. Body evaluation never calls the device registry.
@MainActor
final class BSStoreDeviceState: ObservableObject {
	@Published private(set) var installedIdentifier: String?
	@Published private(set) var fraction: Double?
	@Published var refreshToken = 0
	private var baselines: [String: BSAppReading] = [:]

	func watch(identifier: String?, signed: Signed?, active: Bool) async {
		installedIdentifier = nil
		fraction = nil
		guard let identifier, !identifier.isEmpty else { return }
		let effectiveIdentifier = signed?.identifier ?? identifier
		let identifiers = identifier == effectiveIdentifier ? [identifier] : [identifier, effectiveIdentifier]
		let expectedPath = signed.flatMap { Storage.shared.getAppDirectory(for: $0)?.path }
		let expected = expectedPath.flatMap { BSInstallProbe.buildIdentity(at: $0) }
			?? BuildIdentity(version: nil, build: nil)
		let deadline = Date().addingTimeInterval(240)
		var lastDiagnostic: String?
		repeat {
			// Keep the storefront's private UIKit reads on its main actor, outside
			// body evaluation, so foreground refresh observes the current workspace.
			let snapshot = BSDeviceApps.snapshot()
			let readings = identifiers.map { ($0, BSDeviceApps.read($0, using: snapshot, diagnostics: lastDiagnostic == nil)) }
			guard !Task.isCancelled else { return }
			fraction = nil
			for (id, reading) in readings {
				if active {
					let baseline = baselines[id] ?? reading
					baselines[id] = baseline
					if id == effectiveIdentifier, !expected.isEmpty {
						let verdict = BSInstallVerdict.decide(InstallEvidence(
							wasInstalled: baseline.isInRegistry || !baseline.canTellAbsence,
							baselineStamp: baseline.stamp, baselineIdentity: baseline.identity,
							expected: expected, reading: reading,
							sawProgress: false, sawInFlight: false, sawInstallAtEnd: false))
						if verdict.landingReason != nil { installedIdentifier = id }
					}
				} else {
					baselines[id] = reading
					if BSStoreInstallPolicy.canOpen(inRegistry: reading.isInRegistry, installing: reading.isInstalling, active: active) {
						installedIdentifier = id
					}
				}
				if active, let value = reading.installFraction { fraction = min(value, 0.998) }
			}
			let diagnostic = "source=\(identifier) effective=\(effectiveIdentifier) active=\(active) open=\(installedIdentifier ?? "nil") readings="
				+ readings.map { id, reading in
					"\(id){registry=\(reading.isInRegistry), identity=\(reading.identity.described), path=\(reading.path ?? "nil"), fraction=\(reading.installFraction.map(String.init(describing:)) ?? "nil"), answered=\(reading.registryAnswered), absence=\(reading.canTellAbsence)}"
				}.joined(separator: ";")
			if diagnostic != lastDiagnostic {
				FileLogger.log(diagnostic, category: "store-device")
				lastDiagnostic = diagnostic
			}
			if !active || installedIdentifier != nil { return }
			try? await Task.sleep(nanoseconds: 600_000_000)
		} while !Task.isCancelled && Date() < deadline
	}
}

// MARK: - Completed customization identity

/// Signing output choices only: editor labels and an inactive copy suffix do
/// not change the package. Icon bytes are fingerprinted, never stored twice.
struct BSStoreCustomizationSignature: Codable, Equatable, Sendable {
	let name: String
	let identifier: String
	let iconFingerprint: String?

	init?(name: String?, identifier: String?, iconData: Data?) {
		guard let name, let identifier, (iconData?.count ?? 0) <= 10 * 1024 * 1024 else { return nil }
		let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
		let normalizedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !normalizedName.isEmpty, normalizedName.utf8.count <= 4096,
			!normalizedID.isEmpty, normalizedID.utf8.count <= 255 else { return nil }
		self.name = normalizedName
		self.identifier = normalizedID
		iconFingerprint = iconData.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
	}
}

/// Preferences-backed completed-signing receipts, never installation receipts.
/// Bounded independently of Library size; reaching capacity conservatively
/// refuses another receipt rather than deleting unrelated or older evidence.
@MainActor
final class BSStoreCustomizationReceipts: ObservableObject {
	static let shared = BSStoreCustomizationReceipts()
	static let storageKey = "BatSign.storeCustomizationReceipts.v1"
	private static let maximumBytes = 1024 * 1024
	private static let maximumReceipts = 512
	private struct Envelope: Codable {
		let version: Int
		var receipts: [String: BSStoreCustomizationSignature]
	}
	private let defaults: UserDefaults
	private var receipts: [String: BSStoreCustomizationSignature] = [:]
	@Published private(set) var revision: UInt = 0

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		if let data = defaults.data(forKey: Self.storageKey), data.count <= Self.maximumBytes,
			let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
			envelope.version == 1, envelope.receipts.count <= Self.maximumReceipts {
			receipts = envelope.receipts
		}
	}

	func signature(for signedUUID: String?) -> BSStoreCustomizationSignature? {
		guard let signedUUID else { return nil }
		return receipts[signedUUID]
	}

	@discardableResult
	func record(signedUUID: String, signedName: String?, signedIdentifier: String?,
		requestedName: String?, requestedIdentifier: String?, iconData: Data?) -> Bool {
		guard !signedUUID.isEmpty, signedUUID.utf8.count <= 128,
			let signature = BSStoreCustomizationSignature(name: requestedName, identifier: requestedIdentifier, iconData: iconData),
			signedName == signature.name, signedIdentifier == signature.identifier else { return false }
		if let existing = receipts[signedUUID] { return existing == signature }
		guard receipts.count < Self.maximumReceipts else { return false }
		var updated = receipts
		updated[signedUUID] = signature
		guard let data = try? JSONEncoder().encode(Envelope(version: 1, receipts: updated)),
			data.count <= Self.maximumBytes else { return false }
		// UserDefaults follows the app's preference persistence pattern. This is
		// not a synchronous filesystem durability or installation-success claim.
		defaults.set(data, forKey: Self.storageKey)
		receipts = updated
		revision &+= 1
		return true
	}
}

enum BSStoreCustomizationPolicy {
	static func isOriginal(_ customization: BSInstallCustomization) -> Bool {
		customization.appName.trimmingCharacters(in: .whitespacesAndNewlines) == customization.originalName
			&& customization.effectiveBundleIdentifier == customization.originalBundleIdentifier
			&& customization.iconData == nil
	}
}

// MARK: - The pill

/// What the pill is doing for one app, derived only from state the app can
/// actually observe.
enum BSPillState: Equatable {
	case get
	/// A transfer with real byte progress.
	case downloading(Double)
	/// Unpacking, signing, or waiting in the queue — work with no fraction.
	case signing
	/// The system is installing the package, at its own reported fraction.
	case installing(Double)
	/// Explicit launch attempt with matched-package install fallback; not installed truth.
	case openOrInstall
	/// The registry confirmed the app on the device.
	case open
	/// Nothing downloadable.
	case unavailable

	/// The store's own casing: the button is set in caps, and the width follows
	/// from the word rather than from a fixed frame.
	var label: String {
		switch self {
		case .get: return "GET"
		case .signing: return ""
		case .installing: return ""
		case .downloading: return ""
		case .open, .openOrInstall: return "OPEN"
		case .unavailable: return ""
		}
	}
}

/// The App Store's action pill — a neutral capsule with the tint's own blue
/// type on it, becoming a bare progress ring while work is in flight. One
/// derivation feeds every row and card, so two surfaces cannot disagree.
private enum BSGetPillSheet: Identifiable {
	case options
	case edit(BSInstallCustomizationField)
	case install(Signed)

	var id: String {
		switch self {
		case .options: return "options"
		case .edit(let field): return "edit-\(field.id)"
		case .install(let app): return "install-\(app.uuid ?? "")"
		}
	}
}

struct BSGetPill: View {
	let sourceURL: URL?
	let repository: ASRepository?
	let app: ASRepository.App
	/// The bar's own copy. A navigation bar carries a step smaller control than
	/// a list row does, and drawing the row's pill at the row's size up there is
	/// what made the scrolled state read as a button that had been misplaced.
	var compact: Bool = false
	/// The app-detail page uses the App Store's blue GET treatment. Catalogue
	/// rows keep their existing neutral/glass pill.
	var appPageStyle: Bool = false
	/// Whether this pill is drawn *inside* the navigation bar — the GET that
	/// takes the header's place in the top-right corner as a detail page
	/// scrolls.
	///
	/// It changes one thing, and it is the thing that made that control look
	/// broken: the surface. A toolbar item on iOS 26 is already given the
	/// system's Liquid Glass, and adjacent items are grouped into a single
	/// capsule around it, so a pill that paints a glass surface of its own up
	/// there is two glasses stacked on one another — which renders as a
	/// washed-out slab rather than as a capsule. In the bar on 26 the surface is
	/// the system's, and below 26 the system draws nothing, so the app's own
	/// fallback is the only one there is and stands as it always did.
	var inBar: Bool = false

	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var autoSignManager = AutoSignManager.shared
	@ObservedObject private var customizationReceipts = BSStoreCustomizationReceipts.shared

	@FetchRequest private var signedApps: FetchedResults<Signed>

	/// The transfer's own numbers, relayed from the `Download` itself.
	///
	/// The manager only republishes when the queue changes, so a view observing
	/// nothing but the manager would draw a ring that never moved — which is
	/// exactly how the storefront's ring used to behave next to the download
	/// header's. These two mirrors are fed by the download's own publishers, so
	/// the ring tracks the bytes as they arrive and animates between them.
	@State private var _fileProgress: Double = 0
	@State private var _unpackageProgress: Double = 0

	/// The system's own install fraction for this bundle id, polled only while
	/// an install is plausibly running.
	@StateObject private var deviceState = BSStoreDeviceState()
	@State private var activeSheet: BSGetPillSheet?
	@State private var showingCustomizationError = false
	private let sharedCustomization: Binding<BSInstallCustomization>?
	@State private var localCustomization: BSInstallCustomization
	/// Fingerprint once per draft edit, off the main actor; never scan signed files.
	@State private var signatureDraft: BSInstallCustomization?
	@State private var cachedSignature: BSStoreCustomizationSignature?

	/// Detail-page copies share their owner's draft; catalogue rows keep local state.
	private var customization: BSInstallCustomization {
		get { sharedCustomization?.wrappedValue ?? localCustomization }
		nonmutating set {
			if let sharedCustomization {
				sharedCustomization.wrappedValue = newValue
			} else {
				localCustomization = newValue
			}
		}
	}

	init(
		sourceURL: URL?,
		repository: ASRepository?,
		app: ASRepository.App,
		compact: Bool = false,
		inBar: Bool = false,
		appPageStyle: Bool = false,
		customization: Binding<BSInstallCustomization>? = nil
	) {
		self.sourceURL = sourceURL
		self.repository = repository
		self.app = app
		self.compact = compact
		self.inBar = inBar
		self.appPageStyle = appPageStyle
		self.sharedCustomization = customization
		_localCustomization = State(initialValue: customization?.wrappedValue ?? BSInstallCustomization.loadDraft(for: app))

		_signedApps = FetchRequest(
			entity: Signed.entity(),
			sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
			predicate: nil,
			animation: .snappy
		)
	}

	// MARK: Derivation

	private var download: Download? {
		// The store's own install is keyed by the catalogue id, the one the row
		// is built from.
		if let storeDownload = downloadManager.getDownload(by: app.currentUniqueId) {
			return storeDownload
		}

		// An update is a different job with a different id: it is started from
		// the Updates tab or the Library under a prefix that carries the *local*
		// app's uuid, which the catalogue row has no reason to know. Matching it
		// here by download URL is what keeps the pill honest in both places —
		// the row was showing "GET" beside an app that was already fetching,
		// which is the one thing a pill must not do.
		guard let downloadURL = app.currentDownloadUrl else { return nil }
		return downloadManager.downloads.first { $0.url == downloadURL }
	}

	private var offeringSigned: [Signed] {
		signedApps.filter { BSStoreOffering.matches($0, provenance: _provenance()) }
	}

	private var customizationSignature: BSStoreCustomizationSignature? {
		// Default/no-icon identity is cheap and available immediately. A changed
		// icon waits for its own task result, never reusing another draft's hash.
		if customization.iconData == nil {
			return BSStoreCustomizationSignature(name: customization.appName,
				identifier: customization.effectiveBundleIdentifier, iconData: nil)
		}
		return signatureDraft == customization ? cachedSignature : nil
	}

	private var newestSigned: Signed? {
		offeringSigned.first { signed in
			if let receipt = customizationReceipts.signature(for: signed.uuid) {
				return receipt == customizationSignature && signed.name == receipt.name
					&& signed.identifier == receipt.identifier
			}
			// Older custom output has no frozen request receipt. Only unchanged
			// original identity/icon gets the conservative legacy fallback.
			return BSStoreCustomizationPolicy.isOriginal(customization)
				&& signed.name == customization.originalName
				&& signed.identifier == customization.originalBundleIdentifier
				&& signed.icon != "BSIcon60x60"
		}
	}

	private var needsCustomizedDownload: Bool {
		guard newestSigned == nil else { return false }
		// Registry evidence can retain the old default OPEN, but cannot establish
		// that a name/icon/copy edit was ever signed or installed.
		return !offeringSigned.isEmpty || !BSStoreCustomizationPolicy.isOriginal(customization)
	}

	private var jobInFlight: Bool {
		guard let identifier = app.id else { return false }
		if let current = autoSignManager.currentJob, current.appIdentifier == identifier { return true }
		return autoSignManager.queue.contains { $0.appIdentifier == identifier }
	}

	/// The real answer, from the system, not from our own bookkeeping.
	private var isInstalled: Bool {
		deviceState.installedIdentifier == customization.effectiveBundleIdentifier
	}

	// MARK: Transfer

	/// The fraction the ring reports while a transfer runs.
	///
	/// The transfer's own bytes, and nothing else. The download header narrates
	/// transfer and unpacking as a single bar, which is honest for a header and
	/// wrong for this ring: blended the same way, the ring stops at 70% the
	/// instant the file lands, which is what "the download never reaches the
	/// end" looked like.
	private var _transferFraction: Double {
		guard let download else { return 0 }
		return download.onlyArchiving ? _unpackageProgress : _fileProgress
	}

	/// True once there is nothing left to move — the transfer's half of the job
	/// is over, and everything after it is a phase with a name of its own.
	private var _transferIsComplete: Bool { download?.didFinishTransfer == true }

	private var state: BSPillState {
		if download != nil {
			return _transferIsComplete ? .signing : .downloading(_transferFraction)
		}
		if jobInFlight {
			// Signing first, then the system's own install progress. Only a
			// genuine install fraction above zero means the package has left
			// our hands and iOS has started putting it on the Home Screen.
			if let installFraction = deviceState.fraction, installFraction > 0, installFraction < 0.999 {
				return .installing(installFraction)
			}
			return .signing
		}
		if let installFraction = deviceState.fraction, installFraction > 0, installFraction < 0.999 {
			return .installing(installFraction)
		}
		if needsCustomizedDownload {
			return app.currentDownloadUrl == nil ? .unavailable : .get
		}
		// OPEN names an explicit action, not registry truth. No launch is attempted
		// until the tap; only a refusal opens the matched package's install preview.
		if BSStoreInstallPolicy.canAttemptOpen(signedIdentifier: newestSigned?.identifier, active: false) {
			return .openOrInstall
		}
		if isInstalled { return .open }
		if app.currentDownloadUrl == nil { return .unavailable }
		if newestSigned != nil { return .installing(1) }
		return .get
	}

	// MARK: Body

	/// A ring means a fraction is genuinely in flight. A finished install is a
	/// word — "Install" — and drawing it as a full ring hid the one control
	/// that could still do something.
	private var isRing: Bool {
		switch state {
		case .downloading: return true
		case .installing(let fraction): return fraction < 0.999
		default: return false
		}
	}

	// MARK: Metrics

		/// App-page actions own separate glass capsules instead of sharing one toolbar surface.
		private var _leavesSurfaceToTheSystem: Bool {
			guard inBar, !appPageStyle else { return false }
		if #available(iOS 26.0, *) { return true }
		return false
	}

	/// The store's own control: 30 pt tall in a list, a step smaller in a bar,
	/// as wide as its word needs and no wider.
		private var _height: CGFloat { 44 }
	private var _ringSide: CGFloat { compact ? 22 : 24 }
	private var _ringBoxWidth: CGFloat { compact ? 32 : 36 }
	/// The store's own side padding on its button. Wide enough that "GET"
	/// reads as a control and not as a word.
		private var _labelInset: CGFloat { compact ? 16 : 18 }
		private var _usesProminentGet: Bool { appPageStyle && (state == .get || state == .signing) }

		@ViewBuilder
		private var _getGlass: some View {
			if #available(iOS 26.0, *),
			   !UIAccessibility.isReduceTransparencyEnabled,
			   !UIAccessibility.isDarkerSystemColorsEnabled {
				Color.clear.glassEffect(.regular.tint(BS.accent).interactive(), in: Capsule())
			} else {
				Capsule().fill(BS.accent)
			}
		}


	var body: some View {
		Group {
			if inBar {
				HStack(spacing: 10) {
				if let title = _toolbarTitle {
					// Give the navigation bar a native text-title Button. A custom
					// Button label is treated as an overflow action on iOS 26 and
					// replaced with an ellipsis, even when its content is a GET pill.
					Button(title, action: _act)
						.font(.system(size: 15, weight: .semibold))
						.tracking(0.4)
						.foregroundStyle(_usesProminentGet ? BS.onAccent : BSStore.blue)
						.padding(.horizontal, 18)
						.frame(minHeight: _height)
						.background {
							if _usesProminentGet {
								_getGlass
							} else if !_leavesSurfaceToTheSystem {
								Color.clear.bsGlassCapsule(interactive: true)
							}
						}
						.contentShape(Capsule())
						.lineLimit(1)
						.fixedSize(horizontal: true, vertical: false)
						.layoutPriority(1)
						.buttonStyle(.plain)
						.disabled(state == .unavailable || state == .signing)
				} else {
					Button(action: _act) {
						_pillContent
					}
					.buttonStyle(.plain)
					.disabled(state == .unavailable || state == .signing)
					.accessibilityLabel(_accessibilityLabel)
				}
				if appPageStyle { _installOptionsButton }
				}
			} else {
					if appPageStyle && !compact {
						HStack(spacing: 10) {
							Button(action: _act) {
								_pillContent
							}
							.buttonStyle(.plain)
							.disabled(state == .unavailable || state == .signing)

							_installOptionsButton
						}
					} else {

					Button(action: _act) {
						_pillContent
					}
					.buttonStyle(.plain)
					.disabled(state == .unavailable || state == .signing)
				}
			}
		}
		.accessibilityHint(state == .openOrInstall
			? "Attempts to open the app. If the launch is refused, shows the signed package's install preview. Installation status is unavailable."
			: "")
			.animation(.spring(response: 0.3, dampingFraction: 0.8), value: state)
			.sheet(item: $activeSheet) { sheet in
				switch sheet {
					case .options:
						_installOptionsSheet
							.bsFittedSheet()
						.presentationDragIndicator(.visible)
						.bsLiquidGlassSheet()
				case .edit(let field):
					BSInstallCustomizationView(app: app, field: field, initialCustomization: customization) { updated in
						customization = updated
						updated.saveDraft(for: app)
					}
					.bsLiquidGlassSheet()
				case .install(let signed):
					InstallPreviewView(app: signed)
						.bsLiquidGlassSheet()
				}
			}

		.alert("Check install options", isPresented: $showingCustomizationError) {
			if customization.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Button("Edit App Name") { activeSheet = .edit(.name) }
			} else {
				Button("Edit Bundle ID") { activeSheet = .edit(.bundleIdentifier) }
			}
			Button("Cancel", role: .cancel) { }
		} message: {
			Text(customization.validationMessage ?? "Check the app name and Bundle ID in Install options, then try again.")
		}

		// The transfer's own publishers, not the manager's queue.
		.onReceive(_fileProgressValues) { _fileProgress = $0 }
		.onReceive(_unpackageValues) { _unpackageProgress = $0 }
		.task(id: customization) { await _refreshCustomizationSignature() }
		.task(id: _pollKey) { await _watchInstall() }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
			deviceState.refreshToken += 1
		}
	}

	private var _installOptionsButton: some View {
		Button {
			BSHaptics.tap()
			activeSheet = .options
		} label: {
			Image(systemName: "slider.horizontal.3")
				.font(.system(size: 14, weight: .semibold))
				.foregroundStyle(.primary)
				.frame(width: 44, height: 44)
				.background {
					if !_leavesSurfaceToTheSystem {
						Color.clear.bsGlassCapsule(interactive: true)
					}
				}
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Install options")
		.accessibilityHint("Choose the app name, icon, bundle ID, or install a copy. Changes apply to the next download.")
		.accessibilityIdentifier("install-options-button")
	}

	private var _installOptionsSheet: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 12) {
					_installOptionsSummary
				}
				.padding(.horizontal, 16)
				.padding(.top, 8)
				.padding(.bottom, 16)
				.bsFittedSheetContent()
			}
			.bsScreen()
			.navigationTitle("Install Options")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { activeSheet = nil }
				}
			}
		}
	}

	private var _installOptionsSummary: some View {
		BSInstallOptionsSummary(customization: customization) { field in
			activeSheet = .edit(field)
		}
	}

	private var _pillContent: some View {
		// The shell is the content's *background*, not a sibling in a stack.
		// A `Capsule` is flexible as a sibling and makes the whole pill greedy;
		// as a background, the word decides the width.
		_content
			.background {
				if _usesProminentGet {
					_getGlass
				} else if !isRing, !_leavesSurfaceToTheSystem {
					Color.clear.bsGlassCapsule(interactive: true)
				}
			}
			.contentShape(Capsule())
	}

	private var _accessibilityLabel: String {
		switch state {
		case .get, .signing: return "GET"
		case .downloading: return "Stop Download"
		case .installing(let fraction): return fraction >= 0.999 ? "INSTALL" : "Installing"
		case .open, .openOrInstall: return "OPEN"
		case .unavailable: return "Unavailable"
		}
	}

	private var _toolbarTitle: String? {
		switch state {
		case .get, .signing: return "GET"
		case .installing(let fraction) where fraction >= 0.999: return "INSTALL"
		case .open, .openOrInstall: return "OPEN"
		case .unavailable: return ""
		default: return nil
		}
	}

	@ViewBuilder
	private var _content: some View {
		switch state {
		case .downloading(let fraction):
			BSProgressRing(fraction: fraction, size: _ringSide, lineWidth: 2.4, showsStop: true)
				.frame(width: _ringBoxWidth, height: _height)
		case .installing(let fraction):
			if fraction >= 0.999 {
				_label("INSTALL")
			} else {
				BSProgressRing(fraction: fraction, size: _ringSide, lineWidth: 2.4, showsStop: false)
					.frame(width: _ringBoxWidth, height: _height)
			}
		case .signing:
				if appPageStyle {
					// The app page keeps its named action visible in both places.
					// A ProgressView inside a navigation toolbar is rendered by
					// SwiftUI as an ellipsis/dots control, unlike the main page pill.
					// Keep the same GET label on the header and its scrolled copy.
					_label("GET")
				} else {
					ProgressView()
						.controlSize(.small)
						.tint(BSStore.blue)
						.frame(width: _ringBoxWidth, height: _height)
				}
		default:
			_label(state.label)
		}
	}

	private func _label(_ text: String) -> some View {
			Text(text)
				.font(.subheadline.weight(.semibold))
			.tracking(0.4)
				.foregroundStyle(_usesProminentGet ? BS.onAccent : BSStore.blue)
			.padding(.horizontal, _labelInset)
			.frame(minHeight: _height)
	}

	/// Nil-safe relays of the download's own progress publishers, so the ring
	/// re-renders when a byte arrives rather than only when the queue moves.
	private var _fileProgressValues: AnyPublisher<Double, Never> {
		download?.$progress.eraseToAnyPublisher() ?? Empty<Double, Never>().eraseToAnyPublisher()
	}

	private var _unpackageValues: AnyPublisher<Double, Never> {
		download?.$unpackageProgress.eraseToAnyPublisher() ?? Empty<Double, Never>().eraseToAnyPublisher()
	}

	// MARK: Actions

	private func _startCustomizedDownload(_ customization: BSInstallCustomization) {
		guard customization.isValid else {
			showingCustomizationError = true
			return
		}
		guard let url = app.currentDownloadUrl else { return }
		deviceState.refreshToken += 1
		_ = downloadManager.startDownload(
			from: url,
			id: app.currentUniqueId,
			bundleID: customization.effectiveBundleIdentifier,
			displayName: customization.appName,
			sourceProvenance: _provenance(),
			expectedBytes: app.size ?? 0,
			signingOptions: customization.signingOptions,
			signingIconData: customization.iconData,
			artworkURL: app.iconURL
		)
	}

	private func _act() {
		BSHaptics.tap()
		switch state {
		case .get:
			_startCustomizedDownload(customization)
		case .downloading:
			// The ring is a stop button: tapping a running transfer cancels it
			// and the pill falls back to GET.
			if let download { downloadManager.cancelDownload(download) }
		case .installing(let fraction):
			if fraction >= 0.999, let signed = newestSigned {
				activeSheet = .install(signed)
			}
		case .openOrInstall:
			guard let signed = newestSigned else { return }
			if BSStoreInstallPolicy.needsInstallPreview(
				signedIdentifier: signed.identifier, active: download != nil || jobInFlight,
				launch: { identifier in
					let accepted = UIApplication.tryOpenApp(with: identifier)
					FileLogger.log("user launch attempt id=\(identifier) accepted=\(accepted); installation not verified", category: "store-device")
					return accepted
				}) {
				activeSheet = .install(signed)
			}
		case .open:
			UIApplication.openApp(with: deviceState.installedIdentifier ?? app.id ?? "")
		case .signing, .unavailable:
			break
		}
	}

	// MARK: Draft signature

	private func _refreshCustomizationSignature() async {
		let draft = customization
		let signature = await Task.detached(priority: .utility) {
			BSStoreCustomizationSignature(name: draft.appName,
				identifier: draft.effectiveBundleIdentifier, iconData: draft.iconData)
		}.value
		guard !Task.isCancelled, customization == draft else { return }
		cachedSignature = signature
		signatureDraft = draft
	}

	// MARK: Install probe

	/// Re-arms the probe whenever the picture changes: a new job, a new signed
	/// package, or a transfer starting.
	private var _pollKey: String {
		let job = jobInFlight ? "1" : "0"
		let signed = "\(newestSigned?.uuid ?? "")|\(newestSigned?.date?.timeIntervalSince1970.description ?? "0")"
		let downloading = download != nil ? "1" : "0"
		return "\(app.currentUniqueId)|\(job)|\(signed)|\(downloading)|\(deviceState.refreshToken)"
	}

	/// Progress describes work, never success. The watch keeps its original
	/// baseline across task restarts when a newly signed record arrives.
	private func _watchInstall() async {
		await deviceState.watch(identifier: app.id, signed: newestSigned, active: download != nil || jobInFlight)
		guard !Task.isCancelled else { return }
	}

	private func _provenance() -> SourceAppProvenance? {
		guard let repository else { return nil }
		return SourceAppProvenance(sourceURL: sourceURL, repository: repository, app: app)
	}
}

// MARK: - Progress ring

/// The App Store's download ring: a blue arc over a faint track, with the
/// rounded stop bar in the middle while a transfer can still be cancelled.
struct BSProgressRing: View {
	let fraction: Double
	var size: CGFloat = 32
	var lineWidth: CGFloat = 2.5
	var showsStop = true

	var body: some View {
		ZStack {
			Circle()
				.stroke(BSStore.blue.opacity(0.2), lineWidth: lineWidth)
			Circle()
				.trim(from: 0, to: max(0.02, min(1, fraction)))
				.stroke(BSStore.blue, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
				.rotationEffect(.degrees(-90))
			if showsStop {
				RoundedRectangle(cornerRadius: 1.5, style: .continuous)
					.fill(BSStore.blue)
					.frame(width: size * 0.26, height: size * 0.26)
			}
		}
		.frame(width: size, height: size)
		.animation(.linear(duration: 0.2), value: fraction)
	}
}
