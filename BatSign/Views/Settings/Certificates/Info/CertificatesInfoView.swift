//
//  CertificatesInfoView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import BatSignEngineKit

// MARK: - View
/// One certificate, read: the identity at the top, then the groups that say
/// what it is allowed to do, what platform it covers and where its files live.
///
/// The hero block is glass — it is the object being presented — and every
/// group under it is a `bsCard` of rows, the same split Certificates' list
/// draws. Reading is all this sheet does: no certificate is written, parsed
/// or validated here, only rendered from what `CertificateReader` already
/// decoded.
struct CertificatesInfoView: View {
	@Environment(\.dismiss) var dismiss
	@State var data: Certificate?
	
	var cert: CertificatePair
	
	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					VStack(spacing: 12) {
						Image(systemName: "checkmark.seal.fill")
							.font(.system(size: 52, weight: .regular))
							.foregroundStyle(BS.accentText)
							.accessibilityHidden(true)
						Text(cert.nickname ?? data?.Name ?? .localized("Certificate"))
							.font(.title3.weight(.bold))
							.multilineTextAlignment(.center)
							.fixedSize(horizontal: false, vertical: true)
						if let team = data?.TeamName {
							Text(team)
								.font(WSType.body)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.center)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
					.frame(maxWidth: .infinity, alignment: .center)
					.padding(WSSpacing.xl)
					.bsGlass(cornerRadius: BS.radiusCard)
					
					if let data {
						_infoSection(data: data)
						_entitlementsSection(data: data)
						_miscSection(data: data)
					}
					
					Button {
						BSHaptics.tap()
						guard let directory = Storage.shared.getUuidDirectory(for: cert),
							  let url = directory.toSharedDocumentsURL() else { return }
						UIApplication.open(url)
					} label: {
						HStack {
							Label(.localized("Open in Files"), systemImage: "folder")
								.font(.subheadline.weight(.medium))
							Spacer()
							Image(systemName: "arrow.up.forward.app")
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.accessibilityHidden(true)
						}
						.padding(WSSpacing.lg)
						.bsCard(cornerRadius: BS.radiusCard)
					}
					.buttonStyle(.plain)
					.accessibilityHint(.localized("Opens this certificate's folder in Files."))
				}
				.padding(16)
			}
			.bsScreen()
			.scrollIndicators(.hidden)
			.navigationTitle(cert.nickname ?? .localized("Certificate Info"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Done")) {
						dismiss()
					}
					.fontWeight(.semibold)
					.foregroundStyle(BS.accentText)
				}
			}
		}
		.onAppear {
			data = Storage.shared.getProvisionFileDecoded(for: cert)
		}
	}
}

// MARK: - Extension: View
extension CertificatesInfoView {
	@ViewBuilder
	private func _infoSection(data: Certificate) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(.localized("Info"))
			VStack(spacing: 0) {
				_infoRow(.localized("Name"), description: data.Name)
				_hairline()
				_infoRow(.localized("AppID Name"), description: data.AppIDName)
				_hairline()
				_infoRow(.localized("Team Name"), description: data.TeamName)
				_hairline()
				let expInfo = data.ExpirationDate.expirationInfo()
				_infoRow(
					.localized("Expires"),
					description: expInfo.formatted,
					descColor: expInfo.color == .red ? BS.danger : (expInfo.color == .orange ? BS.warning : (expInfo.color == .green ? BS.success : BS.accentText))
				)
				_hairline()
				_infoRow(.localized("Revoked"), description: cert.revoked ? "✓" : "✗", descColor: cert.revoked ? BS.danger : BS.success)
				if let ppq = data.PPQCheck {
					_hairline()
					_infoRow(.localized("PPQCheck"), description: ppq ? "✓" : "✗")
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}
	
	@ViewBuilder
	private func _entitlementsSection(data: Certificate) -> some View {
		if let entitlements = data.Entitlements {
			VStack(alignment: .leading, spacing: 8) {
				BSSectionHeader(.localized("Entitlements"))
				NavigationLink {
					CertificatesInfoEntitlementView(entitlements: entitlements)
				} label: {
					HStack {
						Text(.localized("View Entitlements"))
							.font(WSType.body)
							.foregroundStyle(.primary)
						Spacer()
						Text("\(entitlements.count)")
							.font(WSType.body)
							.foregroundStyle(.secondary)
						Image(systemName: "chevron.right")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.tertiary)
							.accessibilityHidden(true)
					}
					.padding(.horizontal, WSSpacing.lg)
					.frame(minHeight: BS.controlHeight)
					.bsCard(cornerRadius: BS.radiusCard)
				}
				.buttonStyle(.plain)
			}
		}
	}
	
	@ViewBuilder
	private func _miscSection(data: Certificate) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(.localized("Misc"))
			VStack(spacing: 0) {
				_disclosureRow(.localized("Platform"), keys: data.Platform)
				if let all = data.ProvisionsAllDevices {
					_hairline()
					_infoRow(.localized("Provision All Devices"), description: all.description)
				}
				if let devices = data.ProvisionedDevices {
					_hairline()
					_disclosureRow(.localized("Provisioned Devices"), keys: devices)
				}
				_hairline()
				_disclosureRow(.localized("Team Identifiers"), keys: data.TeamIdentifier)
				if let prefix = data.ApplicationIdentifierPrefix {
					_hairline()
					_disclosureRow(.localized("Identifier Prefix"), keys: prefix)
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}
	
	/// A value and where it came from: label left, answer right, tap the answer
	/// to copy it. Both ends are `WSType.body` and the row never sits under the
	/// 44 pt every other row in the app uses — same metrics as the App Info
	/// sheet, so the two info sheets line up row for row.
	@ViewBuilder
	private func _infoRow(_ title: String, description: String, descColor: Color = .secondary) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(WSType.body)
				.foregroundStyle(.primary)
			Spacer(minLength: 12)
			Text(description)
				.font(WSType.body)
				.foregroundStyle(descColor)
				.multilineTextAlignment(.trailing)
				.fixedSize(horizontal: false, vertical: true)
				.copyableText(description)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, WSSpacing.md)
		.frame(minHeight: BS.controlHeight)
	}

	@ViewBuilder
	private func _disclosureRow(_ title: String, keys: [String]) -> some View {
		DisclosureGroup {
			VStack(alignment: .leading, spacing: 8) {
				ForEach(keys, id: \.self) { key in
					Text(key)
						.font(WSType.cardSubtitle)
						.foregroundStyle(.secondary)
						.copyableText(key)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
			}
			.padding(.top, WSSpacing.xs)
		} label: {
			Text(title)
				.font(WSType.body)
				.foregroundStyle(.primary)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, WSSpacing.md)
		.frame(minHeight: BS.controlHeight)
	}

	@ViewBuilder
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.horizontal, WSSpacing.lg)
	}
}
