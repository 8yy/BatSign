//
//  SourceAppsCellView.swift
//  BatSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import Combine
import NukeUI

/// One row in a source's app list: the app's own icon with the repository's
/// mark notched into its bottom-trailing corner, the name and the one-line
/// description, and the download control.
///
/// `BatSign.storeCellAppearance` decides whether the long description is drawn
/// under the row. The key is read verbatim because it is shared with the rest
/// of the storefront — renaming it strands every user's stored preference.
struct SourceAppsCellView: View {
	@AppStorage("BatSign.storeCellAppearance") private var _storeCellAppearance: Int = 0
	
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	
	var body: some View {
		VStack {
			HStack(spacing: 14) {
				ZStack(alignment: .bottomTrailing) {
					if let iconURL = app.iconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image.appIconStyle(size: 56, isCircle: false)
							} else {
								Image("App_Unknown").appIconStyle(size: 56, isCircle: false)
							}
						}
					} else {
						Image("App_Unknown").appIconStyle(size: 56, isCircle: false)
					}

					if let iconURL = source.currentIconURL {
						LazyImage(url: iconURL) { state in
							if let image = state.image {
								image
									.appIconStyle(size: 20, isCircle: true, background: BS.cardFill)
									.offset(x: 3, y: 3)
							}
						}
					}
				}

				VStack(alignment: .leading, spacing: 3) {
					Text(app.currentName)
						.font(WSType.cardTitle)
						.foregroundStyle(.primary)
						.lineLimit(1)
					Text(Self.appDescription(app: app))
						.font(WSType.cardSubtitle)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				DownloadButtonView(sourceURL: sourceURL, source: source, app: app)
			}
			
			if
				_storeCellAppearance != 0,
				let desc = app.localizedDescription
			{
				Text(desc)
					.frame(maxWidth: .infinity, alignment: .leading)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.padding(.top, 2)
			}
		}
	}
	
	static func appDescription(app: ASRepository.App) -> String {
		let optionalComponents: [String?] = [
			app.currentVersion,
			app.currentDescription ?? .localized("An awesome application")
		]
		
		let components: [String] = optionalComponents.compactMap { value in
			guard
				let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
				!trimmed.isEmpty
			else {
				return nil
			}
			
			return trimmed
		}
		
		return components.joined(separator: " • ")
	}
}
