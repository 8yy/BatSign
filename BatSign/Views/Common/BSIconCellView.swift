//
//  BSIconCellView.swift
//  NimbleKit
//
//  Created by samara on 3.05.2025.
//
//  The shared icon-plus-two-lines cell the Sources list composes from. The
//  icon slot is always the cell's full `size` — placeholder while the URL is
//  unfetched, a spinner over the placeholder while Nuke works, the real
//  artwork when it lands — so a row never changes height or jumps sideways
//  as its images arrive mid-scroll.
//
//  Cancellation is NukeUI's: `LazyImage` owns the pipeline task and cancels
//  it when its URL changes or the cell leaves the window, so a reused cell
//  cannot finish late and paint the previous row's icon.
//

import SwiftUI
import NukeUI
import NimbleViews

// MARK: - Placeholder

/// The icon slot's resting state: the unknown-app asset at the cell's own
/// size, with the Bat spinner over it while a load is in flight. Fixed frame
/// both ways — the placeholder and the artwork are the same size by
/// construction, so nothing reflows when the image arrives.
struct BSIconPlaceholder: View {
	var size: CGFloat = 56
	var isCircle: Bool = false
	var isLoading: Bool = false

	var body: some View {
		Image("App_Unknown")
			.appIconStyle(size: size, isCircle: isCircle)
			.overlay {
				if isLoading {
					BSSpinner(size: max(14, size * 0.3), lineWidth: 2)
				}
			}
			.accessibilityHidden(true)
	}
}

// MARK: - View

struct BSIconCellView: View {
	var title: String
	var subtitle: String
	var iconUrl: URL?
	var size: CGFloat = 56
	var isCircle: Bool = false

	// MARK: Body
	var body: some View {
		HStack(spacing: 18) {
			_icon

			NBTitleWithSubtitleView(
				title: title,
				subtitle: subtitle,
				linelimit: 0
			)
		}
		// One element for VoiceOver: the title and subtitle read together,
		// and the icon stays out of the way — it carries no words the text
		// has not already said.
		.accessibilityElement(children: .combine)
		.accessibilityLabel(Text(verbatim: subtitle.isEmpty ? title : "\(title), \(subtitle)"))
	}

	@ViewBuilder
	private var _icon: some View {
		if let iconURL = iconUrl {
			LazyImage(url: iconURL) { state in
				if let image = state.image {
					image.appIconStyle(size: size, isCircle: isCircle)
				} else {
					BSIconPlaceholder(size: size, isCircle: isCircle, isLoading: state.isLoading)
				}
			}
			// The URL is the identity: Nuke cancels the in-flight task when it
			// changes or when the cell scrolls away, so the completion handler
			// above can only ever paint this row's own artwork.
			.id(iconURL)
		} else {
			BSIconPlaceholder(size: size, isCircle: isCircle)
		}
	}
}
