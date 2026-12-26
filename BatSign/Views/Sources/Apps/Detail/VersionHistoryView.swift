//
//  VersionHistoryView.swift
//  BatSign
//
//  Created by Nagata Asami on 27/7/25.
//

import SwiftUI
import AltSourceKit

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@Environment(\.dismiss) var dismiss
	
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	let versions: [ASRepository.App.Version]

	/// Newest build first, always — the source decides what order it writes
	/// its history in, and the screen does not inherit that. A nil date sorts
	/// last so a history with no dates at all stays in its source order.
	private var _ordered: [ASRepository.App.Version] {
		versions.enumerated().sorted { lhs, rhs in
			let l = lhs.element.date?.date ?? .distantPast
			let r = rhs.element.date?.date ?? .distantPast
			if l != r { return l > r }
			return lhs.offset < rhs.offset
		}.map(\.element)
	}

	var body: some View {
		ScrollView {
			LazyVStack(spacing: 12) {
				ForEach(_ordered) { version in
					AppVersionInfo(
						version: version.version,
						date: version.date?.date,
						description: version.localizedDescription ?? .localized("No release notes available")
					)
					.padding(.horizontal)
					.background(Color.clear)
					.contextMenu {
						if let downloadURL = version.downloadURL {
							Button {
								_ = DownloadManager.shared.startDownload(
									from: downloadURL,
									id: app.currentUniqueId,
									sourceProvenance: SourceAppProvenance(
										sourceURL: sourceURL,
										repository: source,
										app: app,
										version: version
									),
									expectedBytes: app.size ?? 0,
									artworkURL: app.iconURL
								)
								dismiss()
							} label: {
								Label(version.version, systemImage: "arrow.down")
							}
                            
							Button {
								UIPasteboard.general.string = downloadURL.absoluteString
							} label: {
								Label(.localized("Copy Download URL"), systemImage: "doc.on.clipboard")
							}
						}
					}
                    
					Rectangle()
						.fill(BS.strokeSoft)
						.frame(height: 0.5)
						.padding(.horizontal)
				}
			}
			.padding(.top, 8)
		}
		.bsScreen()
		.navigationBarTitleDisplayMode(.large)
		.toolbar(.visible, for: .navigationBar)
	}
}
