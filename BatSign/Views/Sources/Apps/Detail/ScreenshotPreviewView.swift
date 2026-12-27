//
//  ScreenshotPreviewView.swift
//  BatSign
//
//  Native full-screen screenshot gallery, backed by the shared Nuke pipeline.
//

import SwiftUI
import Nuke
import NukeUI

struct ScreenshotPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int

    let screenshotURLs: [URL]

    init(screenshotURLs: [URL], initialIndex: Int = 0) {
        self.screenshotURLs = screenshotURLs
        self._currentIndex = State(initialValue: min(max(0, initialIndex), max(0, screenshotURLs.count - 1)))
    }

    // Match the card render exactly: opening the full-screen viewer reuses the
    // already-decoded image instead of starting a second network request.
    private static let renderWidth = BSAppShotCard.renderWidth

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(screenshotURLs.enumerated()), id: \.offset) { index, url in
                    LazyImage(request: ImageRequest(
                        url: AppStoreLookup.renderURL(url, width: Self.renderWidth),
                        processors: [ImageProcessors.Resize(width: CGFloat(Self.renderWidth), unit: .pixels)]
                    )) { state in
                        if let image = state.image {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .transition(.opacity)
                        } else if state.error != nil {
                            VStack(spacing: 10) {
                                Image(systemName: "photo")
                                    .font(.system(size: 30, weight: .light))
                                Text("Preview Unavailable")
                                    .font(.footnote)
                            }
                            .foregroundStyle(.white.opacity(0.75))
                        } else {
                            ProgressView()
                                .tint(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(.black.opacity(0.8), in: Circle())
                    }
                    .accessibilityLabel("Close preview")

                    Spacer()

                    Text("\(currentIndex + 1) / \(screenshotURLs.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.8), in: Capsule())
                        .accessibilityLabel("Screenshot \(currentIndex + 1) of \(screenshotURLs.count)")
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)

                Spacer()
            }
        }
        .statusBarHidden()
        .task {
            BSShotCache.warm(screenshotURLs.map { AppStoreLookup.renderURL($0, width: Self.renderWidth) })
        }
    }
}
