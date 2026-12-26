import SwiftUI
import Combine
import NimbleExtensions
import UIKit
import ImageIO

/// The Activity tab hosts the real Library directly below live job status.
struct BSActivityView: View {
	@ObservedObject private var downloadManager = DownloadManager.shared

	var body: some View {
		NavigationStack {
			BSDownloadActivityContent(downloadManager: downloadManager)
		}
	}
}

/// Shared content for a standalone Activity destination or the compact tray sheet.
struct BSDownloadActivityContent: View {
	var downloadManager: DownloadManager = .shared

	var body: some View {
		LibraryView(embeddedInActivity: true)
	}
}

struct DownloadItemView: View {
	let download: Download
	var downloadManager: DownloadManager = .shared
	@State private var progress: Double = 0
	@State private var bytesDownloaded: Int64 = 0
	@State private var totalBytes: Int64 = 0
	@State private var unpackageProgress: Double = 0
	@State private var customIcon: UIImage?

	private var presentation: BSDownloadPresentation {
		BSDownloadPresentation(
			bytes: bytesDownloaded,
			expectedBytes: totalBytes > 0 ? totalBytes : download.declaredBytes,
			transferProgress: progress,
			unpackProgress: unpackageProgress,
			isProcessing: download.onlyArchiving || download.didStartProcessing
		)
	}

	var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { _ in
			VStack(alignment: .leading, spacing: 8) {
				HStack(spacing: 10) {
					Group {
						if let customIcon {
							Image(uiImage: customIcon)
								.resizable()
								.scaledToFill()
								.frame(width: 48, height: 48)
								.clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(48), style: .continuous))
						} else {
							WSAppIcon(url: download.artworkURL, size: 48, cornerRadius: BS.iconRadius(48))
						}
					}
					.accessibilityHidden(true)
					Text(download.cardName)
						.font(.subheadline.weight(.semibold))
						.lineLimit(2)
					Spacer(minLength: 4)
					if let fraction = presentation.fraction {
						Text(fraction, format: .percent.precision(.fractionLength(0)))
							.font(.caption.monospacedDigit())
							.foregroundStyle(.secondary)
					}
				}
				if let fraction = presentation.fraction {
					ProgressView(value: fraction)
						.progressViewStyle(BSActivityDownloadProgressStyle())
						.accessibilityLabel(statusText)
				} else {
					ProgressView()
						.controlSize(.small)
						.tint(BS.onSurface)
						.frame(maxWidth: .infinity, alignment: .leading)
						.accessibilityLabel(statusText)
				}
				HStack(alignment: .center, spacing: 8) {
					VStack(alignment: .leading, spacing: 3) {
						Text(statusText)
						if !download.onlyArchiving {
							Text(verbatim: presentation.byteText)
								.monospacedDigit()
						}
						if presentation.phase == .downloading, let speed = download.formattedSpeed {
							Text(verbatim: [speed, download.formattedETA].compactMap { $0 }.joined(separator: " · "))
						}
					}
					.font(.caption)
					.foregroundStyle(.secondary)
					Spacer(minLength: 4)
					if presentation.phase != .processing {
						if download.task?.state == .suspended {
							Button {
								BSHaptics.tap()
								downloadManager.resumeDownload(download)
							} label: {
								Image(systemName: "play.fill").frame(width: 44, height: 44)
							}
							.buttonStyle(.borderless)
							.accessibilityLabel("Resume Download")
						}
						Button(role: .destructive) {
							BSHaptics.tap()
							downloadManager.cancelDownload(download)
						} label: {
							Image(systemName: "xmark.circle").frame(width: 44, height: 44)
						}
						.buttonStyle(.borderless)
						.accessibilityLabel("Cancel Download")
					}
				}
			}
		}
		.task {
			guard let data = download.signingIconData, data.count <= 4 * 1024 * 1024 else { return }
			customIcon = await Task.detached(priority: .utility) {
				guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
				      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
					kCGImageSourceCreateThumbnailFromImageAlways: true,
					kCGImageSourceCreateThumbnailWithTransform: true,
					kCGImageSourceThumbnailMaxPixelSize: 144
				] as CFDictionary) else { return nil as UIImage? }
				return UIImage(cgImage: thumbnail)
			}.value
		}
		.onReceive(download.$progress) { progress = $0 }
		.onReceive(download.$bytesDownloaded) { bytesDownloaded = $0 }
		.onReceive(download.$totalBytes) { totalBytes = $0 }
		.onReceive(download.$unpackageProgress) { unpackageProgress = $0 }
	}

	private var statusText: String {
		if presentation.phase != .processing, download.task?.state == .suspended {
			return .localized("Paused")
		}
		switch presentation.phase {
		case .connecting: return .localized("Connecting…")
		case .downloading: return .localized("Downloading")
		case .processing: return .localized("Processing Package")
		}
	}
}

struct BSActivityDownloadProgressStyle: ProgressViewStyle {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func makeBody(configuration: Configuration) -> some View {
		let fraction = configuration.fractionCompleted ?? 0
		let progress = fraction.isFinite ? min(1, max(0, fraction)) : 0
		GeometryReader { geometry in
			Capsule()
				.fill(BS.onSurface.opacity(0.08))
				.overlay(alignment: .leading) {
					Capsule()
						.fill(BS.onSurface)
						.frame(width: geometry.size.width * progress)
				}
				.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: progress)
		}
		.frame(height: 7)
		.accessibilityElement(children: .ignore)
		.accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
	}
}
