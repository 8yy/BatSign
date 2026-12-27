//
//  ExpandableText.swift
//  BatSign
//
//  Created by samsam on 7/26/25.
//


import SwiftUI

/// The rendered height of the text as the reader is looking at it — clamped to
/// `lineLimit` while collapsed, natural once expanded.
private struct BSVisibleHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 0
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

/// The height the same text wants with no line limit at all. The gap between
/// this and the visible height is the whole answer to "did this clip?".
private struct BSFullHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 0
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

struct ExpandableText: View {
	let text: String
	let lineLimit: Int
	var moreTitle: String = "More"
	var lessTitle: String = "Less"

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var expanded: Bool = false
	@State private var truncated: Bool = false
	@State private var _visibleHeight: CGFloat = 0
	@State private var _fullHeight: CGFloat = 0

	/// The comparison runs only while collapsed. Once expanded the visible copy
	/// is the full copy, so re-evaluating then would clear `truncated` and the
	/// "Less" affordance would vanish exactly when it is needed.
	private func _compare(_ visible: CGFloat, _ full: CGFloat) {
		guard !expanded else { return }
		truncated = full > visible + 1
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(text)
				.lineLimit(expanded ? nil : lineLimit)
				.background {
					// Keep this reader separate: an unlimited sibling in the same
					// background expands its layout and masks the visible height.
					GeometryReader { proxy in
						Color.clear
							.preference(key: BSVisibleHeightKey.self, value: proxy.size.height)
					}
				}
				.background {
					Text(text)
						.lineLimit(nil)
						.fixedSize(horizontal: false, vertical: true)
						.background(
							GeometryReader { proxy in
								Color.clear
									.preference(key: BSFullHeightKey.self, value: proxy.size.height)
							}
						)
						.hidden()
						.accessibilityHidden(true)
						.allowsHitTesting(false)
				}
				.onPreferenceChange(BSVisibleHeightKey.self) { visible in
					_visibleHeight = visible
					_compare(visible, _fullHeight)
				}
				.onPreferenceChange(BSFullHeightKey.self) { full in
					_fullHeight = full
					_compare(_visibleHeight, full)
				}
				.onTapGesture {
					withAnimation(reduceMotion ? nil : .default) {
						expanded.toggle()
					}
				}

			if truncated {
				Button(action: {
					BSHaptics.tap()
					withAnimation(reduceMotion ? nil : .default) {
						expanded.toggle()
					}
				}) {
					Text(.localized(expanded ? lessTitle : moreTitle))
						.font(.body)
						.foregroundStyle(BS.accentText)
				}
			}
		}
		.onChange(of: text) { _ in
			expanded = false
			truncated = false
			_visibleHeight = 0
			_fullHeight = 0
		}
	}
}
