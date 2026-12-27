//
//  DownloadButtonView.swift
//  BatSign
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews

struct DownloadButtonView: View {
	let sourceURL: URL?
	let source: ASRepository?
	let app: ASRepository.App
	@ObservedObject private var downloadManager = DownloadManager.shared

	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?

	var body: some View {
		ZStack {
			if let currentDownload = downloadManager.getDownload(by: app.currentUniqueId) {
				Button {
					BSHaptics.tap()
					if downloadProgress <= 0.75 {
						downloadManager.cancelDownload(currentDownload)
					}
				} label: {
						ZStack {
							Circle()
								.trim(from: 0, to: downloadProgress)
								.stroke(BS.accentText, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
								.rotationEffect(.degrees(-90))
								.frame(width: 31, height: 31)
								.animation(.smooth, value: downloadProgress)

							Image(systemName: downloadProgress >= 0.75 ? "archivebox" : "square.fill")
								.foregroundStyle(BS.accentText)
								.font(.footnote).bold()
						}
					}
					.buttonStyle(.plain)
					.disabled(downloadProgress > 0.75)
					.accessibilityLabel(.localized(downloadProgress > 0.75 ? "Preparing Download" : "Cancel Download"))
					.accessibilityValue("\(Int(downloadProgress * 100))%")
					.accessibilityAddTraits(.updatesFrequently)
				.compatTransition()
			} else {
				Button {
					BSHaptics.tap()
					if let url = app.currentDownloadUrl {
						_ = downloadManager.startDownload(
							from: url,
							id: app.currentUniqueId,
							sourceProvenance: _sourceProvenance(),
							expectedBytes: app.size ?? 0,
							artworkURL: app.iconURL
						)
					}
				} label: {
					Text(.localized("Get"))
						.lineLimit(0)
						.font(.headline.bold())
						.foregroundStyle(BS.accentText)
						.padding(.horizontal, 24)
						.padding(.vertical, 6)
						// One surface, and the system's own where there is one. The
						// storefront's most-tapped control was the last place still
						// painting a flat system fill where the rest of the app draws
						// real glass — a grey pill beside glass pills.
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.borderless)
				.compatTransition()
			}
		}
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			setupObserver()
		}
		.animation(.easeInOut(duration: 0.3), value: downloadManager.getDownload(by: app.currentUniqueId) != nil)
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download = downloadManager.getDownload(by: app.currentUniqueId) else {
			downloadProgress = 0
			return
		}
		downloadProgress = download.overallProgress

		let publisher = Publishers.CombineLatest(
			download.$progress,
			download.$unpackageProgress
		)

		cancellable = publisher.sink { _, _ in
			downloadProgress = download.overallProgress
		}
	}
	
	private func _sourceProvenance() -> SourceAppProvenance? {
		guard let source else { return nil }
		return SourceAppProvenance(sourceURL: sourceURL, repository: source, app: app)
	}
}
