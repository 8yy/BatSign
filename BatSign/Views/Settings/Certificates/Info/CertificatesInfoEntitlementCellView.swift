//
//  CertificatesInfoEntitlementCellView.swift
//  BatSign
//
//  Created by samara on 27.04.2025.
//

import SwiftUI

// MARK: - View
/// One entitlement, at whatever depth it arrives: a plain value is a
/// key/answer row, a dictionary or an array is a disclosure that renders its
/// children as rows of this same view.
///
/// Only the leaf rows carry the copy affordance — a container's own value is
/// meaningless next to what is inside it — and each leaf is one key/answer
/// pair, so VoiceOver reads a row as a row rather than as two loose strings.
struct CertificatesInfoEntitlementCellView: View {
	let key: String
	let value: Any
	@State private var _isExpanded = false
	
	// MARK: Body
	var body: some View {
		if let dict = value as? [String: Any] {
			_makeDisclosureGroup(items: dict.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 })
		} else if let array = value as? [Any] {
			_makeDisclosureGroup(items: array.enumerated().map { ("\($0)", $1) })
		} else {
			HStack(alignment: .firstTextBaseline) {
				Text(key)
					.font(.subheadline)
					.foregroundStyle(.primary)
				Spacer(minLength: 8)
				Text(_formatted(value))
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.trailing)
					.copyableText(_formatted(value))
			}
		}
	}
	
	private func _makeDisclosureGroup(items: [(String, Any)]) -> some View {
		DisclosureGroup(isExpanded: $_isExpanded) {
			VStack(alignment: .leading, spacing: 8) {
				ForEach(items, id: \.0) { item in
					CertificatesInfoEntitlementCellView(key: item.0, value: item.1)
				}
			}
			.padding(.leading, 8)
			.padding(.top, 4)
		} label: {
			Text(key)
				.font(.subheadline)
				.foregroundStyle(.primary)
		}
	}
	
	private func _formatted(_ value: Any) -> String {
		switch value {
		case let bool as Bool: return bool ? "✓" : "✗"
		case let number as NSNumber: return number.stringValue
		case let string as String: return string
		default: return String(describing: value)
		}
	}
}
