//
//  ServerView.swift
//  BatSign
//
//  Created by samara on 6.05.2025.
//

import SwiftUI

struct ServerView: View {
	@State private var _isUpdatingCertificates = false
	@State private var _sslNoticeText = ""
	@State private var _isSSLNoticePresenting = false
	@State private var _hasIdentity = false
	@State private var _isTrusted = false

	@Environment(\.scenePhase) private var _scenePhase

	var body: some View {
		VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
			_certificateCard()
		}
		// Trust is granted in Settings, not here. Re-reading it when the app
		// comes back is the only way this screen can tell the truth after the
		// user flips the switch.
		.onAppear(perform: _refreshTrustState)
		.onChange(of: _scenePhase) { phase in
			if phase == .active { _refreshTrustState() }
		}
		.alert(.localized("SSL Certificates"), isPresented: $_isSSLNoticePresenting) {
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(_sslNoticeText)
		}
	}
}

// MARK: - Cards
private extension ServerView {
	/// The identity is issued here now. There is no pack to fetch and no host
	/// that can expire out from under an install; the only manual step iOS
	/// insists on is trusting the root once.
	@ViewBuilder
	func _certificateCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("SSL"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_row(
					systemImage: "checkmark.seal",
					title: .localized("Local certificate"),
					value: _certificateState
				) {
					EmptyView()
				}

				_divider()

				if _hasIdentity, !_isTrusted {
					Button {
						BSHaptics.tap()
						_openTrustPage()
					} label: {
						_row(
							systemImage: "hand.raised",
							title: .localized("Trust this iPhone")
						) {
							Image(systemName: "arrow.up.right")
								.font(.system(size: 12, weight: .semibold))
								.foregroundStyle(.tertiary)
						}
					}
					.buttonStyle(.plain)
					.accessibilityHint(.localized("Opens the profile that lets iOS trust the install server."))

					_divider()
				}

				Button {
					BSHaptics.tap()
					_updateSSLCertificates()
				} label: {
					_row(
						systemImage: "arrow.triangle.2.circlepath",
						title: _isUpdatingCertificates ? .localized("Regenerating certificate…") : .localized("Regenerate certificate")
					) {
						if _isUpdatingCertificates {
							ProgressView()
								.controlSize(.small)
								.tint(BS.accent)
						}
					}
				}
				.buttonStyle(.plain)
				.disabled(_isUpdatingCertificates)
				.accessibilityHint(.localized("Issues a new leaf for the current address."))
			}
			.bsCard()

			Text("These controls manage BatSign’s locally generated certificate. The installer separately requires a matching, trusted identity for install.0xx.si in Documents/InstallTLS and loopback DNS. If local HTTPS is unavailable, it uses a public HTTPS manifest with the IPA served on this iPhone. Trusting this certificate alone does not enable fully local installation.")
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}

	var _certificateState: String {
		guard _hasIdentity else { return .localized("Not issued") }
		return _isTrusted
			? .localized("Trusted on this iPhone")
			: .localized("Trust required")
	}

	func _refreshTrustState() {
		_hasIdentity = LocalTLSIdentity.hasIdentity
		_isTrusted = _hasIdentity && LocalTLSIdentity.isRootSystemTrusted()
	}

	func _openTrustPage() {
		try? LocalCertificateProfileServer.open()
	}

	/// Icon well, title, optional subtitle, then the caller's control. One
	/// shape for every row on this screen — same construction as
	/// `SigningOptionsContent._row`.
	@ViewBuilder
	func _row(
		systemImage: String,
		title: String,
		value: String? = nil,
		@ViewBuilder trailing: () -> some View
	) -> some View {
		HStack(spacing: 12) {
			Image(systemName: systemImage)
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
				if let value {
					Text(value)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}

			Spacer(minLength: 8)

			trailing()
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}

	func _divider() -> some View {
		Divider()
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}

	func _updateSSLCertificates() {
		guard !_isUpdatingCertificates else { return }
		_isUpdatingCertificates = true

		BSCore.ensureLocalSSLCertificate(forceRenewal: true) { result in
			DispatchQueue.main.async {
				_isUpdatingCertificates = false

				switch result {
				case .success:
					_refreshTrustState()
					_sslNoticeText = .localized("A new certificate was issued for this iPhone's current address.")
				case .failure(let error):
					_sslNoticeText = "Certificate issuance failed.\n\n\(error.localizedDescription)"
				}
				_isSSLNoticePresenting = true
			}
		}
	}
}
