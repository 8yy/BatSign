//
//  CertHealthView.swift
//  BatSign
//
//  Certificate health dashboard: expiry rings, app counts, renew-all.
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
struct CertHealthView: View {
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>

	@State private var _renewMessage: String?
	@State private var _revocationMessage: String?
	@State private var _reinstallEverything = false

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				if _certificates.isEmpty {
					WSEmptyState(
						icon: "person.badge.key",
						title: .localized("No Certificates"),
						message: .localized("No certificates imported.")
					)
					.padding(.top, WSSpacing.xxl)
				} else {
					_certificatesCard()
					_maintenanceCard()
					_selfHealCard()

					if let message = _revocationMessage ?? _renewMessage {
						_notice(message)
					}
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Certificate Health"))
		.confirmationDialog(
			.localized("Reinstall all apps?"),
			isPresented: $_reinstallEverything,
			titleVisibility: .visible
		) {
			Button(.localized("Reinstall \(_signedApps.count) apps")) {
				let queued = _signedApps.filter { AutoSignManager.shared.enqueue(app: $0, reason: .renewal, force: true) }.count
				_renewMessage = .localized("%lld apps queued for reinstall.", arguments: queued)
			}
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Every installed app will be prepared for install again using its current certificate."))
		}
	}
}

// MARK: - Cards
private extension CertHealthView {
	@ViewBuilder
	func _certificatesCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Certificates"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				ForEach(Array(_certificates.enumerated()), id: \.element.uuid) { index, cert in
					_certRow(cert)

					if index < _certificates.count - 1 {
						_Divider()
					}
				}
			}
			.bsCard()

			Text(.localized("Apps are renewed automatically before a certificate expires, as long as a healthy certificate exists."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}

	@ViewBuilder
	func _maintenanceCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Maintenance"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_actionRow(
					title: .localized("Renew All Apps with Best Certificate"),
					systemImage: "checkmark.seal.fill",
					hint: .localized("Queues every app for renewal with the healthiest certificate."),
					isEnabled: _bestCertificate != nil && !_signedApps.isEmpty
				) {
					_renewAll()
				}

				_Divider()

				_actionRow(
					title: .localized("Check Revocation Status Now"),
					systemImage: "shield.lefthalf.filled",
					hint: .localized("Checks every certificate against Apple's revocation status."),
					isEnabled: !_certificates.isEmpty
				) {
					_checkRevocations()
				}

				_Divider()

				Button {
					_reinstallEverything = true
				} label: {
					_rowLabel(
						title: .localized("Reinstall Everything"),
						systemImage: "arrow.clockwise.circle.fill"
					)
				}
				.buttonStyle(.plain)
				.disabled(_signedApps.isEmpty)
				.opacity(_signedApps.isEmpty ? 0.4 : 1)
				.accessibilityLabel(.localized("Reinstall Everything"))
				.accessibilityHint(.localized("Queues every installed app for reinstall."))
			}
			.bsCard()
		}
	}

	@ViewBuilder
	func _selfHealCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Recovery"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				HStack(spacing: 12) {
					Image(systemName: "arrow.clockwise.heart")
						.font(.system(size: 17, weight: .semibold))
						.foregroundStyle(BS.accent)
						.frame(width: 42, height: 42)
						.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
						.accessibilityHidden(true)

					Text(.localized("Self-Heal Revoked Apps"))
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)

					Spacer(minLength: 8)

					Toggle(
						.localized("Self-Heal Revoked Apps"),
						isOn: Binding(
							get: { AutoUpdateManager.shared.isSelfHealEnabled },
							set: { AutoUpdateManager.shared.isSelfHealEnabled = $0 }
						)
					)
					.labelsHidden()
					.tint(BS.accent)
					.accessibilityValue(
						AutoUpdateManager.shared.isSelfHealEnabled ? .localized("On") : .localized("Off")
					)
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.accessibilityElement(children: .contain)
			}
			.bsCard()

			Text(.localized("When a certificate is revoked, affected apps are automatically re-signed with your healthiest certificate and prepared for install."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}

	@ViewBuilder
	func _notice(_ message: String) -> some View {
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
		.bsCard()
		.accessibilityElement(children: .combine)
	}
}

// MARK: - Rows
private extension CertHealthView {
	@ViewBuilder
	func _actionRow(
		title: String,
		systemImage: String,
		hint: String,
		isEnabled: Bool,
		action: @escaping () -> Void
	) -> some View {
		Button {
			action()
		} label: {
			_rowLabel(title: title, systemImage: systemImage)
		}
		.buttonStyle(.plain)
		.disabled(!isEnabled)
		.opacity(isEnabled ? 1 : 0.4)
		.accessibilityLabel(title)
		.accessibilityHint(hint)
	}

	func _rowLabel(title: String, systemImage: String) -> some View {
		HStack(spacing: 12) {
			Image(systemName: systemImage)
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(BS.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
				.accessibilityHidden(true)

			Text(title)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)

			Spacer(minLength: 8)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}

	func _Divider() -> some View {
		Divider()
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}

	@ViewBuilder
	func _certRow(_ cert: CertificatePair) -> some View {
		let days = cert.expiration.map {
			Int($0.timeIntervalSinceNow / 86400)
		}

		HStack(spacing: 14) {
			ExpiryRingView(
				fraction: _ringFraction(days: days, revoked: cert.revoked),
				color: _ringColor(days: days, revoked: cert.revoked)
			)

			VStack(alignment: .leading, spacing: 3) {
				Text(cert.nickname ?? "Certificate")
					.font(.body.weight(.semibold))
					.lineLimit(1)

				if cert.revoked {
					Text(.localized("Revoked"))
						.font(.caption.weight(.semibold))
						.foregroundStyle(BS.danger)
				} else if let days {
					Text(verbatim: days < 0
						? .localized("Expired")
						: .localized("Expires in %lld days", arguments: days))
						.font(.caption)
						.foregroundStyle(days <= 3 ? BS.warning : Color.secondary)
				} else {
					Text(.localized("No expiry information"))
						.font(.caption)
						.foregroundStyle(.secondary)
				}

				Text(verbatim: _appCount(cert))
					.font(.caption2)
					.foregroundStyle(.tertiary)
			}

			Spacer(minLength: 8)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .combine)
	}

	struct ExpiryRingView: View {
		let fraction: Double
		let color: Color

		var body: some View {
			ZStack {
				Circle()
					.stroke(BS.chipFill, lineWidth: 4)
				Circle()
					.trim(from: 0, to: max(0.02, min(fraction, 1)))
					.stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
					.rotationEffect(.degrees(-90))
			}
			.frame(width: 42, height: 42)
		}
	}

	func _ringFraction(days: Int?, revoked: Bool) -> Double {
		guard let days, days > 0 else { return 0.02 }
		return min(Double(days) / 30.0, 1.0)
	}

	func _ringColor(days: Int?, revoked: Bool) -> Color {
		if revoked { return BS.danger }
		guard let days else { return Color.secondary }
		if days <= 0 { return BS.danger }
		if days <= 3 { return BS.warning }
		return BS.success
	}

	func _appCount(_ cert: CertificatePair) -> String {
		let count = _signedApps.filter { $0.certificate == cert }.count
		return count == 1 ? "1 app uses this" : "\(count) apps use this"
	}

	var _bestCertificate: CertificatePair? {
		_certificates
			.filter { !$0.revoked && ($0.expiration.map { $0.timeIntervalSinceNow > 86400 } ?? true) }
			.max { ($0.expiration ?? .distantPast) < ($1.expiration ?? .distantPast) }
	}

	func _checkRevocations() {
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()
		let certs = Storage.shared.getAllCertificates()
		for cert in certs {
			Storage.shared.revokagedCertificate(for: cert)
		}
		_revocationMessage = certs.isEmpty
			? .localized("No certificates to check.")
			: .localized("Requested revocation checks for %lld certificates. Results update asynchronously; a failed request does not confirm validity.", arguments: certs.count)
	}

	func _renewAll() {
		guard let best = _bestCertificate else { return }
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()

		var queued = 0
		for app in _signedApps {
			if AutoSignManager.shared.enqueue(app: app, reason: .renewal, certificate: best, force: true) {
				queued += 1
			}
		}

		_renewMessage = queued == 1
			? .localized("1 app queued for renewal.")
			: .localized("%lld apps queued for renewal.", arguments: queued)
	}
}
