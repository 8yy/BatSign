//
//  LibraryInfoView.swift
//  BatSign
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import BatSignEngine

// MARK: - View
/// One app, read: the icon and version at the top, then the groups that say
/// what it is, which identity signed it, what it carries and how to get at its
/// files.
///
/// Same split as the Certificates Info sheet — glass hero for the object being
/// presented, `bsCard` groups for the dense rows under it — so the two info
/// sheets in the app read as one screen family. This sheet only renders what
/// Storage and the certificate reader already know; it never re-reads a bundle.
struct LibraryInfoView: View {
	@Environment(\.dismiss) private var dismiss
	var app: AppInfoPresentable
	
	// MARK: Body
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 20) {
					VStack(spacing: 12) {
						BSAppIconView(app: app)
							.frame(width: 64, height: 64)
							.clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(64), style: .continuous))
							.accessibilityHidden(true)
						VStack(spacing: 4) {
							Text(app.name ?? .localized("App"))
								.font(.title3.weight(.bold))
								.multilineTextAlignment(.center)
								.fixedSize(horizontal: false, vertical: true)
							if let ver = app.version {
								Text("v\(ver)")
									.font(WSType.body)
									.foregroundStyle(.secondary)
							}
						}
					}
					.frame(maxWidth: .infinity, alignment: .center)
					.padding(WSSpacing.xl)
					.bsGlass(cornerRadius: BS.radiusCard)
					
					_infoSection(for: app)
					_certSection(for: app)
					_bundleSection(for: app)
					_executableSection(for: app)
					
					Button {
						BSHaptics.tap()
						guard
							let directory = Storage.shared.getUuidDirectory(for: app),
							let sharedURL = directory.toSharedDocumentsURL()
						else { return }
						UIApplication.open(sharedURL)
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
					.accessibilityHint(.localized("Opens this app's folder in Files."))
				}
				.padding(16)
			}
			.bsScreen()
			.scrollIndicators(.hidden)
			.navigationTitle(app.name ?? .localized("App Info"))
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
	}
}

// MARK: - Extension: View
extension LibraryInfoView {
	@ViewBuilder
	private func _infoSection(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(.localized("Info"))
			VStack(spacing: 0) {
				if let name = app.name {
					_infoCell(.localized("Name"), desc: name)
				}
				if let ver = app.version {
					_hairline()
					_infoCell(.localized("Version"), desc: ver)
				}
				if let id = app.identifier {
					_hairline()
					_infoCell(.localized("Identifier"), desc: id)
				}
				if let date = app.date {
					_hairline()
					_infoCell(.localized("Date Added"), desc: date.formatted())
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}
	
	@ViewBuilder
	private func _certSection(for app: AppInfoPresentable) -> some View {
		if let cert = Storage.shared.getCertificate(from: app) {
			VStack(alignment: .leading, spacing: 8) {
				BSSectionHeader(.localized("Certificate"))
				CertificatesCellView(cert: cert)
					.padding(16)
					.bsCard(cornerRadius: BS.radiusCard)
			}
		}
	}
	
	@ViewBuilder
	private func _bundleSection(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(.localized("Bundle"))
			VStack(spacing: 0) {
				NavigationLink {
					SigningAlternativeIconView(app: app, appIcon: .constant(nil), isModifing: .constant(false))
				} label: {
					_navRow(.localized("Alternative Icons"))
				}
				.buttonStyle(.plain)
				_hairline()
				NavigationLink {
					SigningFrameworksView(app: app, options: .constant(nil))
				} label: {
					_navRow(.localized("Frameworks & PlugIns"))
				}
				.buttonStyle(.plain)
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}
	
	@ViewBuilder
	private func _executableSection(for app: AppInfoPresentable) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(.localized("Executable"))
			NavigationLink {
				SigningDylibView(app: app, options: .constant(nil))
			} label: {
				_navRow(.localized("Dylibs"))
			}
			.buttonStyle(.plain)
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}
	
	/// A value and where it came from: label left, answer right, tap the answer
	/// to copy it. Both ends are `WSType.body`, so the row tracks Dynamic Type
	/// with the rest of the screen instead of pinning a size.
	@ViewBuilder
	private func _infoCell(_ title: String, desc: String) -> some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(WSType.body)
				.foregroundStyle(.primary)
			Spacer(minLength: 12)
			Text(desc)
				.font(WSType.body)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.trailing)
				.fixedSize(horizontal: false, vertical: true)
				.copyableText(desc)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, 12)
		.frame(minHeight: BS.controlHeight)
	}

	/// A disclosure row: the label, the chevron the system already draws, and
	/// the tap target. Padded to the same 44 pt the value rows above use — one
	/// row height for the whole app, so a link never sits taller than the
	/// information next to it.
	@ViewBuilder
	private func _navRow(_ title: String) -> some View {
		HStack {
			Text(title)
				.font(WSType.body)
				.foregroundStyle(.primary)
			Spacer()
			Image(systemName: "chevron.right")
				.font(.caption.weight(.semibold))
				.foregroundStyle(.tertiary)
				.accessibilityHidden(true)
		}
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, 12)
		.frame(minHeight: BS.controlHeight)
	}

	/// The only separator this app draws: a 0.5 pt hairline in the separator
	/// colour, inset to the card's own gutters. The system's stock divider is
	/// not used — it draws at a full point and cannot be inset to a rounded
	/// corner.
	@ViewBuilder
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.horizontal, WSSpacing.lg)
	}
}
