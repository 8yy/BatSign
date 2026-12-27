//
//  CertificateCellView.swift
//  BatSign
//
//  Created by samara on 16.04.2025.
//

import SwiftUI

// MARK: - View
/// One certificate as the list draws it: what it is called, which App ID it
/// belongs to, and the state pills that say whether it is still usable.
///
/// The decoded profile is fetched when the row appears and the row re-renders
/// around it — reading and decoding stay in the certificate reader; this view
/// only decides how the result looks. Every pill is coloured from `BS`'s
/// semantic ramp (`danger / warning / success / accent`), never from a raw
/// system colour, so a revoked identity and an expiring one are the same
/// language in light mode and dark.
struct CertificatesCellView: View {
	@Environment(\.dynamicTypeSize) private var _dynamicTypeSize
	@State var data: Certificate?
	
	@ObservedObject var cert: CertificatePair
	
	// MARK: Body
	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			let title = {
				var title = cert.nickname ?? data?.Name ?? .localized("Unknown")
				
				if let getTaskAllow = data?.Entitlements?["get-task-allow"]?.value as? Bool, getTaskAllow == true {
					title = "\(title) (Debug)"
				}
				
				return title
			}()
			
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(WSType.cardTitle)
					.foregroundStyle(.primary)
					.fixedSize(horizontal: false, vertical: true)
				Text(data?.AppIDName ?? .localized("Unknown"))
					.font(WSType.cardSubtitle)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			
			_certInfoPill(data: cert)
		}
		.contentTransition(.opacity)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			withAnimation {
				data = Storage.shared.getProvisionFileDecoded(for: cert)
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesCellView {
	private struct _BadgeItem {
		let title: String
		let icon: String
		let color: Color
	}

	@ViewBuilder
	private func _certInfoPill(data: CertificatePair) -> some View {
		let items = _buildBadges(from: data)
		if !items.isEmpty {
			(_dynamicTypeSize.isAccessibilitySize
				? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
				: AnyLayout(HStackLayout(spacing: 6))) {
				ForEach(items.indices, id: \.self) { index in
					let item = items[index]
					HStack(spacing: 4) {
						Image(systemName: item.icon)
							.font(.caption.weight(.semibold))
							.accessibilityHidden(true)
						Text(item.title)
							.font(.caption.weight(.semibold))
							.fixedSize(horizontal: false, vertical: true)
					}
					.foregroundStyle(item.color)
					.padding(.horizontal, 8)
					.padding(.vertical, 3.5)
					.background(BS.chipFill, in: Capsule())
				}
			}
		}
	}
	
	private func _buildBadges(from cert: CertificatePair) -> [_BadgeItem] {
		var badges: [_BadgeItem] = []
		
		if cert.ppQCheck == true {
			badges.append(_BadgeItem(title: .localized("PPQCheck"), icon: "checkmark.shield", color: BS.danger))
		}
		
		if cert.revoked == true {
			badges.append(_BadgeItem(title: .localized("Revoked"), icon: "xmark.octagon", color: BS.danger))
		}
		
		if let info = cert.expiration?.expirationInfo() {
			let pillColor: Color = {
				switch info.color {
				case .red: return BS.danger
				case .orange: return BS.warning
				case .green: return BS.success
				default: return BS.accentText
				}
			}()
			badges.append(_BadgeItem(
				title: info.formatted,
				icon: info.icon,
				color: pillColor
			))
		}
		
		return badges
	}
}
