//
//  SourceNewsCardView.swift
//  BatSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NukeUI

// MARK: - View
/// One news card in the source carousel: 260 × 160 on Bat's faded card, with
/// the repository's own artwork clipped into it.
///
/// The scrim is painted only once the artwork has actually landed. A URL in the
/// feed is a promise, not a picture — drawing a black gradient over an empty
/// card and setting the title in white on it is how a headline disappears into
/// light grey. Until the image is here, the card reads as a card: dark title,
/// label-grey date, one dot of the feed's colour.
struct SourceNewsCardView: View {
	var new: ASRepository.News

	@State private var _hasImage = false

	/// The eyebrow's dot: the repository's own tint, snapped onto Bat's palette
	/// so a feed cannot paint the carousel in a hex the token sheet never
	/// approved. Falls back to the accent when there is nothing to read.
	private var _dot: Color {
		new.tintColor?.bsPaletteMatch() ?? BS.accent
	}

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			BS.cardFillFaded

			if let iconURL = new.imageURL {
				LazyImage(url: iconURL) { state in
					if let image = state.image {
						image
							.resizable()
							.aspectRatio(contentMode: .fill)
							.frame(width: 260, height: 160)
							.clipped()
							.onAppear { _hasImage = true }
					} else {
						Color.clear
					}
				}
			}

			if _hasImage {
				LinearGradient(
					gradient: Gradient(colors: [.black.opacity(0.85), .black.opacity(0.4), .clear]),
					startPoint: .bottom,
					endPoint: .top
				)
				.frame(height: 90)
				.frame(maxWidth: .infinity, alignment: .bottom)
				.clipShape(RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous))
			}

			VStack(alignment: .leading, spacing: 5) {
				if let date = new.date?.date {
					HStack(spacing: 6) {
						Circle()
							.fill(_dot)
							.frame(width: 6, height: 6)
						Text(date.formatted(date: .abbreviated, time: .omitted))
							.font(WSType.eyebrow)
							.textCase(.uppercase)
							.kerning(0.6)
							.lineLimit(1)
					}
					.foregroundStyle(_hasImage ? BS.onAccent.opacity(0.85) : BSStore.secondary)
				}

				Text(new.title)
					.font(WSType.cardTitle)
					.foregroundStyle(_hasImage ? BS.onAccent : Color.primary)
					.lineLimit(2)
					.multilineTextAlignment(.leading)
			}
			.padding(WSSpacing.cardPadding)
		}
		.frame(width: 260, height: 160)
		.clipShape(RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous))
		.overlay(
			RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous)
				.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
		)
		.accessibilityElement(children: .combine)
	}
}
