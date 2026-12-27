//
//  SigningView.swift
//  BatSign
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import CoreData
import PhotosUI
import NimbleViews

// MARK: - View
/// The signing sheet — the app's most important screen, and the one that
/// starts a run.
///
/// * The initial certificate is read from `BatSign.selectedCert` in `init`.
///   The picker edits the signing sheet’s temporary selection, which resolves
///   the certificate by UUID rather than by its position in the fetch.
/// * `_temporaryOptions` is still a plain `@State` copy of
///   `OptionsManager.shared.options` that the engine reads at the moment of
///   signing — the Reset bar item still restores it, and nothing on this
///   screen writes it through to `OptionsManager`.
/// * `BSCore.signPackageFile` returns the persisted signed-record ID to the
///   install handoff. The delete-after-sign branch retains its existing behavior.
///
/// What changed is the surface: the stock navigation, form and section
/// chrome is gone, the UIKit alerts are now SwiftUI alerts bound to state on
/// this view (so they can never outlive the sheet they belong to), and
/// everything is drawn from the Bat tokens — `bsScreen`, `bsCard`,
/// `BSSectionHeader`, `BSPrimaryButtonStyle`, `BSHaptics`.
struct SigningView: View {
	@Environment(\.dismiss) var dismiss
	@StateObject private var _optionsManager = OptionsManager.shared

	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _didInitializeOptions = false
	@State private var _temporaryCertificate: Int
	@State private var _temporaryCertificateUUID: String?
	@State private var _isAddingCertificatePresenting = false
	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isSigning = false
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?

	/// The "no certificate" guard. Raised before a run starts; dismissing it
	/// leaves the sheet open, exactly as the UIKit alert did.
	@State private var _isNoCertificateAlertPresenting = false

	/// The signing failure message. The only way out of it is its Dismiss
	/// button, which closes the sheet — the same single-action alert the
	/// engine's callback used to raise from the top view controller.
	@State private var _signingErrorMessage: String? = nil

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>

	private func _selectedCert() -> CertificatePair? {
		guard let identity = _temporaryCertificateUUID else { return nil }
		return certificates.first { $0.uuid == identity }
	}

	var app: AppInfoPresentable

	init(app: AppInfoPresentable) {
		self.app = app
		let storedCert = UserDefaults.standard.integer(forKey: "BatSign.selectedCert")
		let identity = Storage.shared.getCertificate(for: storedCert)?.uuid
		__temporaryCertificate = State(initialValue: identity == nil ? -1 : storedCert)
		__temporaryCertificateUUID = State(initialValue: identity)
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					_appHeader(for: app)
					_identitySection(for: app)
					_cert()
				}
				.padding(.horizontal, 16)
				.padding(.top, 14)
				.padding(.bottom, 20)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.scrollIndicators(.hidden)
			.bsScreen()
			.safeAreaInset(edge: .bottom) {
				_signButton()
			}

			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button {
						BSHaptics.tap()
						dismiss()
					} label: {
						Image(systemName: "chevron.left")
					}
					.accessibilityLabel(.localized("Dismiss"))
				}
				ToolbarItem(placement: .principal) {
					Label(.localized("Signing"), systemImage: "signature")
						.font(.system(.headline, design: .rounded))
				}
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						BSHaptics.tap()
						_temporaryOptions = OptionsManager.shared.options
						appIcon = nil
					} label: {
						Text(.localized("Reset"))
							.font(.subheadline.weight(.semibold))
					}
					.accessibilityLabel(.localized("Reset"))
					.accessibilityHint(.localized("Restores the signing options to your saved defaults."))
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) { SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: .constant(true)).bsLiquidGlassSheet() }
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.image],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self.appIcon = UIImage.fromFile(selectedFileURL)?.resizeToSquare()
					}
				)
				.ignoresSafeArea()
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }

				Task {
					if let data = try? await newValue.loadTransferable(type: Data.self),
					   let image = UIImage(data: data)?.resizeToSquare() {
						appIcon = image
					}
				}
			}
			// Both alerts live here rather than in the engine's callback: a
			// SwiftUI alert is a child of the sheet, so it can never be left
			// hanging over a different screen the way a UIKit alert presented
			// from the top view controller could.
			.alert(.localized("No Certificate"), isPresented: $_isNoCertificateAlertPresenting) {
				Button(.localized("OK"), role: .cancel) { }
			} message: {
				Text(.localized("Use Choose Certificate to select or add a signing certificate."))
			}
			.alert(
				.localized("Error"),
				isPresented: Binding(
					get: { _signingErrorMessage != nil },
					set: { if !$0 { _signingErrorMessage = nil } }
				)
			) {
				Button(.localized("Dismiss"), role: .cancel) {
					dismiss()
				}
			} message: {
				Text(verbatim: _signingErrorMessage ?? "")
			}
			.disabled(_isSigning)
			.animation(.smooth, value: _isSigning)
			.simultaneousGesture(
				DragGesture(minimumDistance: 25)
					.onEnded { value in
						guard
							value.startLocation.x < 44,
							value.translation.width > 60,
							abs(value.translation.height) < 60
						else { return }
						dismiss()
					}
			)
		}
		.onChange(of: certificates.map(\.uuid)) { identities in
			let index = _temporaryCertificateUUID.flatMap { identity in identities.firstIndex { $0 == identity } } ?? -1
			if _temporaryCertificate != index { _temporaryCertificate = index }
		}
		.onAppear {
			// Returning from the picker must not reapply defaults over temporary edits.
			guard !_didInitializeOptions else { return }
			_didInitializeOptions = true

			// ppq protection
			if
				_optionsManager.options.ppqProtection,
				let identifier = app.identifier,
				let cert = _selectedCert(),
				cert.ppQCheck
			{
				_temporaryOptions.appIdentifier = "\(identifier).\(_optionsManager.options.ppqString)"
			}

			if
				let currentBundleId = app.identifier,
				let newBundleId = _temporaryOptions.identifiers[currentBundleId]
			{
				_temporaryOptions.appIdentifier = newBundleId
			}

			if
				let currentName = app.name,
				let newName = _temporaryOptions.displayNames[currentName]
			{
				_temporaryOptions.appName = newName
			}
		}
	}
}

// MARK: - Extension: View
extension SigningView {
	/// The app itself: icon, name, version. The icon is a `Menu`, because the
	/// three ways in (alternative icon, Files, Photos) are actions rather than
	/// a destination — but it is drawn as a tappable Bat object, with an
	/// accent badge so the affordance reads without a label under it.
	@ViewBuilder
	private func _appHeader(for app: AppInfoPresentable) -> some View {
		HStack(spacing: 16) {
			Menu {
				Button(.localized("Select Alternative Icon"), systemImage: "app.dashed") {
					BSHaptics.tap()
					_isAltPickerPresenting = true
				}
				Button(.localized("Choose from Files"), systemImage: "folder") {
					BSHaptics.tap()
					_isFilePickerPresenting = true
				}
				Button(.localized("Choose from Photos"), systemImage: "photo") {
					BSHaptics.tap()
					_isImagePickerPresenting = true
				}
			} label: {
				_iconMenuLabel(for: app)
			}
			.accessibilityLabel(.localized("App Icon"))
			.accessibilityHint(.localized("Opens the app icon options."))

			VStack(alignment: .leading, spacing: 4) {
				Text(_temporaryOptions.appName ?? app.name ?? "App")
					.font(.system(.title3, design: .rounded).weight(.bold))
					.lineLimit(2)
				Text(verbatim: _temporaryOptions.appVersion ?? app.version ?? "")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}

			Spacer(minLength: 0)
		}
		.padding(WSSpacing.cardPadding)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard(cornerRadius: BS.radiusCard)
	}

	/// The icon the app-header `Menu` opens on: the picked image when there is
	/// one, the bundle's own artwork otherwise, with the accent badge that says
	/// "this is a control" without a word of copy under it.
	@ViewBuilder
	private func _iconMenuLabel(for app: AppInfoPresentable) -> some View {
		Group {
			if let icon = appIcon {
				Image(uiImage: icon)
					.appIconStyle(size: 64)
			} else {
				BSAppIconView(app: app, size: 64)
			}
		}
		.overlay(alignment: .bottomTrailing) {
			Image(systemName: "camera.fill")
				.font(.system(size: 10, weight: .bold))
				.foregroundStyle(BS.onAccent)
				.frame(width: 22, height: 22)
				.background(BS.accent, in: Circle())
				.overlay(Circle().strokeBorder(BS.screen, lineWidth: 2))
				.offset(x: 4, y: 4)
				.accessibilityHidden(true)
		}
	}

	/// Name / Identifier / Version — the three values `_temporaryOptions`
	/// overrides, each one pushing its own editor.
	@ViewBuilder
	private func _identitySection(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Identity"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_navRow(
					.localized("Name"),
					icon: "character.cursor.ibeam",
					value: (_temporaryOptions.appName ?? app.name) ?? .localized("Unknown")
				) {
					SigningPropertiesView(
						title: .localized("Name"),
						initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
						bindingValue: $_temporaryOptions.appName
					)
				}

				_hairline()

				_navRow(
					.localized("Identifier"),
					icon: "person.text.rectangle",
					value: (_temporaryOptions.appIdentifier ?? app.identifier) ?? .localized("Unknown")
				) {
					SigningPropertiesView(
						title: .localized("Identifier"),
						initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
						bindingValue: $_temporaryOptions.appIdentifier
					)
				}

				_hairline()

				_navRow(
					.localized("Version"),
					icon: "number",
					value: (_temporaryOptions.appVersion ?? app.version) ?? .localized("Unknown")
				) {
					SigningPropertiesView(
						title: .localized("Version"),
						initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
						bindingValue: $_temporaryOptions.appVersion
					)
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	/// The pinned Sign bar. `BSPrimaryButtonStyle` carries the accent ramp and
	/// the pressed state; the disabled case is the same opacity the old slab
	/// used, so a run in flight reads as in flight.
	@ViewBuilder
	private func _signButton() -> some View {
		VStack(spacing: 0) {
			Rectangle()
				.fill(BS.strokeSoft.opacity(0.5))
				.frame(height: 0.5)

			HStack {
				Button {
					_start()
				} label: {
					HStack(spacing: 8) {
						if _isSigning {
							ProgressView()
								.tint(BS.onAccent)
						} else {
							Image(systemName: "signature")
						}
						Text(verbatim: _isSigning ? .localized("Signing") : .localized("Sign"))
					}
				}
				.buttonStyle(BSPrimaryButtonStyle())
				.disabled(_isSigning)
				.opacity(_isSigning ? 0.7 : 1.0)
				.accessibilityLabel(_isSigning ? .localized("Signing") : .localized("Sign"))
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 10)
			.background(.bar)
		}
	}

	/// The same picker stays mounted when a certificate is selected or removed.
	@ViewBuilder
	private func _cert() -> some View {
		let cert = _selectedCert()
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Signing"))
				.accessibilityAddTraits(.isHeader)

			NavigationLink {
				CertificatesView(selectedCert: Binding(get: { _temporaryCertificate }, set: { index in
					_temporaryCertificate = index
					_temporaryCertificateUUID = certificates.indices.contains(index) ? certificates[index].uuid : nil
				}))
				// The existing picker hides management toolbar actions when given a binding.
				.toolbar {
					ToolbarItem(placement: .topBarTrailing) {
						BSCornerButton(glyph: .plus, label: .localized("Add Certificate")) {
							_isAddingCertificatePresenting = true
						}
					}
				}
				.sheet(isPresented: $_isAddingCertificatePresenting) {
					CertificatesAddView()
						.presentationDetents([.large])
						.bsLiquidGlassSheet()
				}
			} label: {
				HStack(spacing: 12) {
					if let cert {
						_iconWell(
							cert.revoked ? "exclamationmark.shield.fill" : "checkmark.seal.fill",
							tint: cert.revoked ? BS.danger : BS.accentText
						)

						VStack(alignment: .leading, spacing: 3) {
							Text(cert.nickname ?? .localized("Certificate"))
								.font(.subheadline.weight(.semibold))
								.foregroundStyle(.primary)
								.lineLimit(1)
							if cert.revoked {
								Text(.localized("Revoked — pick another certificate"))
									.font(.caption)
									.foregroundStyle(BS.danger)
							} else if let expiration = cert.expiration {
								Text(verbatim: .localized("Expires %@").replacingOccurrences(of: "%@", with: expiration.formatted(date: .abbreviated, time: .omitted)))
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
					} else {
						_iconWell("questionmark.folder", tint: BS.accentText)
						Text(.localized("Choose Certificate"))
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(.primary)
					}

					Spacer(minLength: 8)
					_chevron()
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(.localized(cert == nil ? "Choose Certificate" : "Certificate"))
			.accessibilityValue(cert.map { $0.nickname ?? .localized("Certificate") } ?? "")
			.accessibilityHint(.localized("Opens the certificate list."))
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	// MARK: Rows

	/// One navigation row: accent icon well, title, optional trailing value,
	/// chevron. The same object ConfigurationView's dict rows are built from,
	/// so a push target reads identically wherever the row lives.
	@ViewBuilder
	private func _navRow<Destination: View>(
		_ title: String,
		icon: String,
		value: String?,
		@ViewBuilder destination: () -> Destination
	) -> some View {
		NavigationLink {
			destination()
		} label: {
			HStack(spacing: 12) {
				_iconWell(icon)

				Text(title)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)

				Spacer(minLength: 8)

				if let value {
					Text(value)
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				_chevron()
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(title)
		.accessibilityValue(value ?? "")
	}

	/// The 42 pt icon well every card row in the app wears.
	@ViewBuilder
	private func _iconWell(_ systemName: String, tint: Color = BS.accentText, background: Color? = nil) -> some View {
		Image(systemName: systemName)
			.font(.system(size: 17, weight: .semibold))
			.foregroundStyle(tint)
			.frame(width: 42, height: 42)
			.background(
				(background ?? BS.chipFill),
				in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
			)
			.accessibilityHidden(true)
	}

	/// The chevron every pushable row ends with.
	private func _chevron() -> some View {
		Image(systemName: "chevron.right")
			.font(.system(size: 13, weight: .semibold))
			.foregroundStyle(.tertiary)
			.accessibilityHidden(true)
	}

	/// The half-point hairline that separates rows inside a card. Not a
	/// `Divider` — that draws a full-weight system rule, which is the wrong
	/// language on a card surface.
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}
}

// MARK: - Extension: View (import)
extension SigningView {
	private func _start() {
		guard
			_selectedCert() != nil || _temporaryOptions.signingOption != .default
		else {
			BSHaptics.error()
			_isNoCertificateAlertPresenting = true
			return
		}

		BSHaptics.tap()
		_isSigning = true

		var signedAppID: String?
		BSCore.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert(),
			onSigned: { signedAppID = $0 }
		) { error in
			if let error {
				// The stack behind this alert is `.disabled(_isSigning)`; if the
				// flag stayed up the alert would inherit a disabled environment
				// and its Dismiss button — the only way out — would be inert.
				// The UIKit build never had to think about this because the alert
				// lived above the SwiftUI hierarchy entirely.
				_isSigning = false
				_signingErrorMessage = error.localizedDescription
			} else {
				guard let signedAppID, !signedAppID.isEmpty else {
					_isSigning = false
					_signingErrorMessage = String.localized("The signed result could not be identified. Open Library and select the app to install.")
					return
				}
				if
					_temporaryOptions.post_deleteAppAfterSigned,
					!app.isSigned
				{
					Storage.shared.deleteApp(for: app)
				}

				if _temporaryOptions.post_installAppAfterSigned {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
						BSTabSelection.shared.requestSignedInstall(signedAppID)
					}
				}
				dismiss()
			}
		}
	}
}
