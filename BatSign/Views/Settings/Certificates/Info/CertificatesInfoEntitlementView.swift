//
//  CertificatesInfoEntitlementView.swift
//  BatSign
//
//  Created by samara on 27.04.2025.
//

import SwiftUI

// MARK: - View
/// Every entitlement the provisioning profile grants, sorted, as one card of
/// hairline-separated rows — the same row grammar Certificates Info uses for
/// its value lists, so the drill-down reads as another page of the same sheet
/// rather than a different screen. Nothing is decoded here: the dictionary
/// arrives already parsed, and this view only renders it.
struct CertificatesInfoEntitlementView: View {
	let entitlements: [String: AnyCodable]
	
	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				let sortedKeys = entitlements.keys.sorted()
				VStack(spacing: 0) {
					ForEach(Array(sortedKeys.enumerated()), id: \.element) { index, key in
						if let value = entitlements[key]?.value {
							CertificatesInfoEntitlementCellView(key: key, value: value)
								.padding(.horizontal, 16)
								.padding(.vertical, 12)
							if index < sortedKeys.count - 1 {
								Rectangle()
									.fill(BS.strokeSoft.opacity(0.5))
									.frame(height: 0.5)
									.padding(.horizontal, 16)
							}
						}
					}
				}
				.bsCard(cornerRadius: BS.radiusCard)
			}
			.padding(16)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(String.localized("Entitlements"))
		.navigationBarTitleDisplayMode(.inline)
	}
}
