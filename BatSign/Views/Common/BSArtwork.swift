//
//  BSArtwork.swift
//  BatSign
//
//  What the storefront needs to know about a piece of remote artwork *before*
//  it decides how to draw it: how wide it really is, and which colour it leads
//  with.
//
//  Both answers exist because of one AltStore quirk: a source's `headerURL`
//  slot is meant for a wide banner, but most sources republish the square app
//  icon in it. Stretching that across a 330-pt story card is what turns the
//  Today feed into a wall of blown-up app icons. So the card measures the
//  image instead of trusting the slot, and falls back to the App Store's
//  blurred-artwork ground when the artwork is not genuinely wide.
//
//  Neither answer needs a decoded bitmap. Width and height come from the
//  ImageIO property list — a header parse, no decode at all — and the
//  leading colour is drawn from a 64-px thumbnail rather than from the full
//  screenshot. The old path decoded every artwork at full resolution just to
//  measure it, which was the largest single decode a Today card could ask
//  for and the reason a fast scroll through the feed hitched.
//

import SwiftUI
import UIKit

actor BSArtwork {
	static let shared = BSArtwork()

	private var sizes: [URL: CGSize] = [:]
	private var tints: [URL: Color] = [:]
	/// One in-flight *download* per URL, shared by every card that asks for
	/// the same artwork. The task carries raw `Data` — nothing decoded — so
	/// awaiting it costs the network, not a decode.
	private var inflight: [URL: Task<Data?, Never>] = [:]

	/// Anything at least this much wider than it is tall reads as a banner.
	/// 1.35 is the point where a 330-pt card is no longer padded with blur on
	/// both sides; below it the blurred ground is the better-looking choice.
	private static let bannerAspect: CGFloat = 1.35

	/// The maps above are tiny per entry — a CGSize and a Color — but a long
	/// session across many sources can still walk them into the tens of
	/// thousands. Clearing at this line keeps them bounded with no LRU to
	/// maintain; the next asks simply re-parse a header they already have the
	/// bytes for in the URL cache.
	private static let mapLimit = 2048

	/// True when the image is genuinely wide. A square icon in the banner slot
	/// answers `false`, which is exactly the point.
	func isWide(_ url: URL) async -> Bool {
		guard let size = await _size(url), size.height > 0 else { return false }
		return size.width / size.height >= Self.bannerAspect
	}

	/// The artwork's leading colour, so a card with no tint of its own still
	/// reads as *that* app instead of defaulting to a blue panel.
	func dominantColor(_ url: URL) async -> Color? {
		if let cached = tints[url] { return cached }
		guard
			let data = await _data(url),
			let thumbnail = Self._thumbnail(from: data),
			let color = Self.leadingColor(of: thumbnail)
		else { return nil }
		_store(&tints, color, for: url)
		return color
	}

	// MARK: - Internals

	private func _size(_ url: URL) async -> CGSize? {
		if let cached = sizes[url] { return cached }
		guard let data = await _data(url), let size = Self._pixelSize(from: data) else { return nil }
		_store(&sizes, size, for: url)
		return size
	}

	/// One download per URL, shared by every card that asks for the same
	/// artwork. The bytes stay raw — size and colour extract from them on
	/// demand — and the entry is removed as soon as the awaiters have it, so
	/// nothing here holds a large buffer past its use.
	private func _data(_ url: URL) async -> Data? {
		if let existing = inflight[url] { return await existing.value }

		let task = Task<Data?, Never> {
			var request = URLRequest(url: url)
			request.timeoutInterval = 12
			request.cachePolicy = .returnCacheDataElseLoad
			guard
				let (data, response) = try? await URLSession.shared.data(for: request),
				let http = response as? HTTPURLResponse,
				(200..<300).contains(http.statusCode),
				!data.isEmpty
			else { return nil }
			return data
		}

		inflight[url] = task
		let data = await task.value
		inflight[url] = nil
		return data
	}

	/// The image's pixel dimensions, read from the ImageIO header. No bitmap
	/// is decoded: this is the answer `isWide` actually needs, and asking a
	/// full decode for it was the whole cost of the old path.
	private static func _pixelSize(from data: Data) -> CGSize? {
		guard
			let source = CGImageSourceCreateWithData(data as CFData, nil),
			let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
			let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
			width > 0, height > 0
		else { return nil }
		return CGSize(width: width, height: height)
	}

	/// A 64-px thumbnail of the artwork — the only decode this actor ever
	/// asks for, and small enough that a row of story cards cannot feel it.
	private static func _thumbnail(from data: Data) -> CGImage? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: 64,
			kCGImageSourceShouldCacheImmediately: true
		]
		return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
	}

	/// Write-through with the bound described on `mapLimit`.
	private func _store<Value>(_ map: inout [URL: Value], _ value: Value, for url: URL) {
		if map.count >= Self.mapLimit {
			map.removeAll(keepingCapacity: true)
		}
		map[url] = value
	}

	/// The artwork reduced to a single pixel, with the extremes pulled in.
	///
	/// A plain average over a whole screenshot lands on mud, and the darkest or
	/// lightest single pixel is a highlight or a shadow rather than the colour
	/// the app is recognised by. Rendering the image down to 1×1 is what the
	/// system does for a colour-matching tint, so the card ends up agreeing
	/// with the rest of the OS.
	private static func leadingColor(of cgImage: CGImage) -> Color? {
		var pixel: [UInt8] = [0, 0, 0, 0]
		guard
			let space = CGColorSpace(name: CGColorSpace.sRGB),
			let context = CGContext(
				data: &pixel,
				width: 1, height: 1,
				bitsPerComponent: 8,
				bytesPerRow: 4,
				space: space,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
		else { return nil }

		context.interpolationQuality = .medium
		context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

		let red = Double(pixel[0]) / 255
		let green = Double(pixel[1]) / 255
		let blue = Double(pixel[2]) / 255

		// A near-black or near-white average carries no identity — the callers
		// are better off with their own fallback than with a grey card.
		let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
		guard luminance > 0.06, luminance < 0.94 else { return nil }

		return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
	}
}

// MARK: - Deterministic fallback tint

extension Color {
	/// A stable colour for an app that has no artwork tint at all: the same name
	/// always yields the same hue, so a card never changes colour between
	/// launches. Blue is skipped — it is the accent, and a card tinted with the
	/// accent reads as a button rather than as a brand.
	static func bsIdentifierTint(_ seed: String) -> Color {
		var hash: UInt64 = 5381
		for byte in seed.utf8 {
			hash = (hash &* 33) &+ UInt64(byte)
		}
		let hue = Double(hash % 360) / 360
		let adjusted = hue > 0.53 && hue < 0.72 ? hue + 0.25 : hue
		return Color(hue: adjusted.truncatingRemainder(dividingBy: 1),
		             saturation: 0.62,
		             brightness: 0.72)
	}
}
