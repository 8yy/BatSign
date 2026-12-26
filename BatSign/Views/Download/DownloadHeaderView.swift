//
//  DownloadHeaderView.swift
//  BatSign
//
//  Created by samara on 16.05.2025.
//

import SwiftUI
import Combine
import NimbleExtensions

struct DownloadHeaderView: View {
	@ObservedObject var downloadManager: DownloadManager
	@ObservedObject private var tabSelection = BSTabSelection.shared
	@State private var isActivityPresented = false

	var body: some View {
		Group {
			if !downloadManager.downloads.isEmpty, tabSelection.selection != .activity {
				Button {
					BSHaptics.tap()
					isActivityPresented = true
				} label: {
					HStack(spacing: 10) {
						Image(systemName: "arrow.down.circle.fill")
							.font(.title3)
							.foregroundStyle(.tint)
						VStack(alignment: .leading, spacing: 2) {
							Text("Downloads (\(downloadManager.downloads.count))")
								.font(.footnote.weight(.semibold))
							if let download = downloadManager.downloads.first {
								BSDownloadTraySummary(download: download)
							}
						}
						Spacer(minLength: 8)
						Image(systemName: "chevron.up")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.secondary)
					}
					.padding(.horizontal, 16)
					.padding(.vertical, 10)
					.frame(minHeight: 44)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Show \(downloadManager.downloads.count) Active Downloads")
				.accessibilityHint("Opens download progress and controls.")
				.bsGlass(cornerRadius: BS.radiusCard, interactive: true)
				.padding(.horizontal, 12)
				.transition(.move(edge: .top).combined(with: .opacity))
			}
		}
		.animation(.spring(), value: downloadManager.downloads.count)
			.sheet(isPresented: $isActivityPresented) {
				NavigationStack {
					LibraryView(embeddedInActivity: true)
						.toolbar {
							ToolbarItem(placement: .topBarTrailing) {
								Button("Done") { isActivityPresented = false }
							}
						}
				}
				.presentationDetents([.medium, .large])
			.bsLiquidGlassSheet()
		}
	}
}

private struct BSDownloadTraySummary: View {
	let download: Download
	@State private var bytes: Int64 = 0
	@State private var total: Int64 = 0
	@State private var progress: Double = 0
	@State private var unpackProgress: Double = 0

	var body: some View {
		let presentation = BSDownloadPresentation(
			bytes: bytes,
			expectedBytes: total > 0 ? total : download.declaredBytes,
			transferProgress: progress,
			unpackProgress: unpackProgress,
			isProcessing: download.onlyArchiving || download.didStartProcessing
		)
		HStack(spacing: 6) {
			Text(download.cardName).lineLimit(1)
			if presentation.phase == .processing {
				Text("Processing")
			} else {
				Text(verbatim: presentation.byteText).lineLimit(1)
			}
		}
		.font(.caption)
		.foregroundStyle(.secondary)
		.onReceive(download.$bytesDownloaded) { bytes = $0 }
		.onReceive(download.$totalBytes) { total = $0 }
		.onReceive(download.$progress) { progress = $0 }
		.onReceive(download.$unpackageProgress) { unpackProgress = $0 }
	}
}
