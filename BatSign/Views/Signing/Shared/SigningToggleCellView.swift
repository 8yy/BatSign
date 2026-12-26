//
//  DylibToggleView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// One row inside a signing card: this file, kept or stripped.
///
/// The binding is deliberately inverted and that inversion *is* the contract —
/// `isOn` is true while the title is **absent** from the backing array, so
/// switching on removes it from `disInjectionFiles` / `removeFiles` and
/// switching off adds it. The data path is untouched; only the row around the
/// `Toggle` changed, from a stock form row to the app's own card row: the
/// 42 pt symbol well every card row wears (the symbol is read off the title's
/// extension, the same mapping `SigningTweaksView` uses for its file rows),
/// an accent switch, and the state spelled out for VoiceOver.
struct SigningToggleCellView<T>: View {
	let title: String
	@Binding var options: T?
	let arrayKeyPath: WritableKeyPath<T, [String]>

	private var _isOn: Bool {
		guard let options else { return false }
		return !options[keyPath: arrayKeyPath].contains(title)
	}

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: _symbol)
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			Text(title)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(2)
				.multilineTextAlignment(.leading)

			Spacer(minLength: 8)

			Toggle(title, isOn: Binding(
				get: {
					guard let options = options else { return false }
					return !options[keyPath: arrayKeyPath].contains(title)
				},
				set: { isOn in
					if isOn {
						_removeItem()
					} else {
						_addItem()
					}
				}
			))
			.labelsHidden()
			.tint(BS.accent)
			.disabled(options == nil)
			.accessibilityLabel(title)
			.accessibilityValue(_isOn ? .localized("Included") : .localized("Excluded"))
			.accessibilityHint(.localized("Keeps or strips this file when signing."))
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .contain)
	}

	/// The same symbol table `SigningTweaksView._symbol(for:)` reads: a path
	/// extension in, one `BSGlyph`-era system name out.
	private var _symbol: String {
		switch URL(fileURLWithPath: title).pathExtension.lowercased() {
		case "deb": return "shippingbox"
		case "dylib": return "cpu"
		case "framework": return "shippingbox.and.arrow.backward"
		case "bundle": return "folder.badge.gearshape"
		case "appex": return "app.badge"
		default: return "doc"
		}
	}

	private func _removeItem() {
		guard var opts = options else { return }
		opts[keyPath: arrayKeyPath].removeAll { $0 == title }
		options = opts
	}

	private func _addItem() {
		guard var opts = options else { return }
		if !opts[keyPath: arrayKeyPath].contains(title) {
			opts[keyPath: arrayKeyPath].append(title)
		}
		options = opts
	}
}
