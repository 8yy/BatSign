//
//  BSAppIconView.swift
//  BatSign
//
//  Created by samara on 18.04.2025.
//
//  The icon of a *local* app — an install, an import, an update row — drawn
//  from the bundle on disk rather than from a URL. Generation runs off the
//  main actor through `iconTest`, and the result is cached by bundle *and*
//  appearance *and* tint, so flipping the tint setting re-generates instead
//  of painting yesterday's colour.
//
//  Two races this file used to carry, both closed here:
//
//  * A loader whose `.task(id:)` did not include which app it was loading.
//    A cell that SwiftUI reused for a different app kept the old published
//    image and never re-ran the task — the row painted the previous app's
//    icon. The load key now includes the bundle path, and the loader only
//    accepts a completion whose key still matches the one it is serving.
//
//  * A cache hit that returned early without cancelling the in-flight
//    generation underneath it. The stale task would finish later and
//    overwrite the fresh image. Every `load` now cancels first, no matter
//    which path it takes.
//

import SwiftUI

enum BSIconAppearance: Int {
	case light = 0
	case dark = 1
}

/// The generated-icon memory cache. `NSCache` is already thread-safe and
/// evicts under memory pressure; the limits make eviction cost-based rather
/// than pressure-only, so a long Library scroll cannot pin an unbounded set
/// of tinted icons.
final class BSIconCache {
	static let shared = BSIconCache()
	private init() {
		// ~48 MB of RGBA: a 180-pt icon at 3× is ~390 KB of pixels, so this
		// holds a few hundred rendered icons before the oldest go — the
		// Library plus the Updates list, with headroom.
		cache.totalCostLimit = 48 * 1024 * 1024
		cache.countLimit = 512
	}

	private let cache = NSCache<NSString, UIImage>()

	private func key(url: URL, appearance: BSIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) -> NSString {
		"\(url.path)#\(appearance.rawValue)#\(tint)#\(isTinted)#\(dynamic)" as NSString
	}

	/// The cost of a cached icon in decoded bytes — what `totalCostLimit`
	/// measures against.
	private func cost(of image: UIImage) -> Int {
		let pixelWide = Int(image.size.width * image.scale)
		let pixelHigh = Int(image.size.height * image.scale)
		return pixelWide * pixelHigh * 4
	}

	func image(for url: URL, appearance: BSIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) -> UIImage? {
		cache.object(forKey: key(url: url, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic))
	}

	func insert(_ image: UIImage, for url: URL, appearance: BSIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) {
		cache.setObject(image, forKey: key(url: url, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic), cost: cost(of: image))
	}

	func invalidateAll() {
		cache.removeAllObjects()
	}
}

@MainActor
final class BSAppIconLoader: ObservableObject {
	@Published private(set) var image: UIImage?
	/// True from the moment a generation starts until it lands or fails —
	/// the cell draws its skeleton from this, not from "image is nil", so a
	/// cancelled-then-restarted load does not flash a second placeholder.
	@Published private(set) var isLoading = false

	private var task: Task<Void, Never>?
	/// The key of the load this loader is currently serving. A completion
	/// from an older generation checks against it and drops out instead of
	/// painting a reused cell with the wrong icon.
	private var servingKey: String?

	func load(bundleURL: URL, appearance: BSIconAppearance, tint: String, isTinted: Bool, dynamic: Bool) {
		let key = "\(bundleURL.path)#\(appearance.rawValue)#\(tint)#\(isTinted)#\(dynamic)"

		// Always cancel first — including on the cache-hit path. The early
		// return below used to leave an older generation running, and its
		// completion would overwrite the cached image this cell just showed.
		task?.cancel()
		task = nil

		if let cached = BSIconCache.shared.image(for: bundleURL, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic) {
			servingKey = key
			image = cached
			isLoading = false
			return
		}

		// A cell reused for a different app (or a tint change) must not keep
		// showing the image that belonged to the previous key while the new
		// one generates — that is the wrong-icon flash.
		if servingKey != key {
			image = nil
		}
		servingKey = key
		isLoading = true

		task = Task {
			let generated = await Task.detached(priority: .userInitiated) {
				iconTest(bundleURL)
			}.value

			guard !Task.isCancelled else { return }

			if let generated {
				BSIconCache.shared.insert(generated, for: bundleURL, appearance: appearance, tint: tint, isTinted: isTinted, dynamic: dynamic)
			}
			// Only the load this loader is still serving may publish. A
			// completion that raced a newer `load` loses here rather than
			// painting over it.
			guard self.servingKey == key else { return }
			self.image = generated
			self.isLoading = false
		}
	}

	func cancel() {
		task?.cancel()
		task = nil
	}
}

struct BSAppIconView: View {
	private let app: AppInfoPresentable?
	private let size: CGFloat

	@Environment(\.colorScheme) private var colorScheme
	@StateObject private var loader = BSAppIconLoader()

	@AppStorage("BatSign.userTintColor") private var selectedColorHex: String = BS.defaultTintHex
	@AppStorage("BatSign.shouldTintIcons") private var shouldTintIcons: Bool = false
	@AppStorage("BatSign.shouldChangeIconsBasedOffStyle") private var shouldChangeIconsBasedOffStyle: Bool = false

	init(app: AppInfoPresentable? = nil, size: CGFloat = 87) {
		self.app = app
		self.size = size
	}

	private var appearance: BSIconAppearance {
		colorScheme == .dark ? .dark : .light
	}

	/// The bundle this view draws, resolved the same way in the task key and
	/// in `_load`, so the two can never disagree about which app is loading.
	private var _bundleURL: URL? {
		guard let app else { return Bundle.main.bundleURL }
		return Storage.shared.getAppDirectory(for: app)
	}

	/// Everything the rendered icon depends on. Reused cells keep their
	/// `@StateObject` across an `app` swap, so the app's own bundle has to be
	/// part of this key — without it the task never re-ran and the cell kept
	/// painting the previous app.
	private var _loadKey: String {
		"\(_bundleURL?.path ?? "")|\(appearance.rawValue)|\(selectedColorHex)|\(shouldTintIcons)|\(shouldChangeIconsBasedOffStyle)"
	}

	var body: some View {
		Group {
			if let image = loader.image {
				Image(uiImage: image)
					.appIconStyle(size: size)
			} else {
				BSIconPlaceholder(size: size, isLoading: loader.isLoading)
			}
		}
		.task(id: _loadKey) {
			_load()
		}
		.onDisappear {
			loader.cancel()
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(verbatim: _accessibilityLabel))
		.accessibilityAddTraits(.isImage)
	}

	/// Name and version when the app has one; the generic icon word when the
	/// view is drawing the main bundle's own icon.
	private var _accessibilityLabel: String {
		guard let app, let name = app.name, !name.isEmpty else {
			return .localized("App icon")
		}
		if let version = app.version, !version.isEmpty {
			return "\(name), " + String.localized("Version %@", arguments: version)
		}
		return name
	}

	private func _load() {
		guard let bundleURL = _bundleURL else { return }

		loader.load(
			bundleURL: bundleURL,
			appearance: appearance,
			tint: selectedColorHex,
			isTinted: shouldTintIcons,
			dynamic: shouldChangeIconsBasedOffStyle
		)
	}
}
