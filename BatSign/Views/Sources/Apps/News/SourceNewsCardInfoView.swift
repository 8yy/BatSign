//
//  SourceNewsCardInfoView.swift
//  BatSign
//
//  Created by samara on 8.06.2025.
//

import SwiftUI
import AltSourceKit
import NukeUI

// MARK: - View
struct SourceNewsCardInfoView: View {
	@Environment(\.dismiss) private var dismiss
	var new: ASRepository.News

	/// The stack is load-bearing rather than decoration: the Done control lives
	/// in a toolbar, and this is presented as a `.fullScreenCover`, which ships
	/// with no stack of its own to hang one on. Drop it and the sheet has no
	/// way out but a swipe.
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: WSSpacing.xl) {
					_hero

					VStack(alignment: .leading, spacing: WSSpacing.md) {
						Text(new.title)
							.font(WSType.sectionTitle)
							.foregroundStyle(.primary)
							.multilineTextAlignment(.leading)

						if let date = new.date?.date {
							Text(date.formatted(date: .abbreviated, time: .omitted))
								.font(WSType.eyebrow)
								.textCase(.uppercase)
								.kerning(0.6)
								.foregroundStyle(BSStore.secondary)
						}

						if !new.caption.isEmpty {
							Text(new.caption)
								.font(WSType.body)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.leading)
						}

						if let url = new.url {
							Button {
								BSHaptics.tap()
								UIApplication.shared.open(url)
							} label: {
								HStack {
									Label(.localized("Open"), systemImage: "arrow.up.right")
										.font(.subheadline.weight(.semibold))
										.foregroundStyle(BS.accent)
									Spacer()
									Image(systemName: "chevron.right")
										.font(.caption.weight(.semibold))
										.foregroundStyle(.tertiary)
								}
								.padding(WSSpacing.cardPadding)
								.bsCard()
							}
							.buttonStyle(.plain)
						}
					}
				}
				.frame(
					minWidth: 0,
					maxWidth: .infinity,
					minHeight: 0,
					maxHeight: .infinity,
					alignment: .topLeading
				)
				.padding(WSSpacing.screenPadding)
			}
			.bsScreen()
			.scrollIndicators(.hidden)
			.navigationTitle(.localized("News"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Done")) {
						BSHaptics.tap()
						dismiss()
					}
					.fontWeight(.semibold)
					.foregroundStyle(BS.accent)
				}
			}
		}
	}

	/// The hero: the article's own artwork, clipped to the card's corner and
	/// carried on a pane of glass. The artwork sits in the background so the
	/// panel's rim and lit top edge frame it — the same treatment the detail
	/// header and the download button get. With no artwork the glass is left
	/// empty and reads as the placeholder itself, which is why nothing opaque is
	/// painted behind it.
	private var _hero: some View {
		Color.clear
			.frame(height: 220)
			.frame(maxWidth: .infinity)
			.background {
				if let url = new.imageURL {
					LazyImage(url: url) { state in
						if let image = state.image {
							image
								.resizable()
								.aspectRatio(contentMode: .fill)
						}
					}
				}
			}
			.clipShape(RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous))
			.bsGlass(cornerRadius: BS.radiusCard)
	}
}
