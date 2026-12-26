//
//  BatSignActivityBundle.swift
//  BatSignLiveActivity
//
//  Bat-style pixel Live Activity: pixel sprites in every island presentation,
//  with frame animation sampled locally by TimelineView. Sprite motion is
//  intentionally independent of download progress and ActivityKit updates.
//
//  Four things are deliberate:
//
//  * Pixel art is the live mark in compact, minimal, expanded, and Lock Screen
//    presentations. Each phase uses its own authored frame set.
//
//  * Each region is sized to the region. The island's compact halves are one
//    line tall; a `.title2` glyph or a padded percentage is what pushes a pill
//    wider than the island it came out of.
//
//  * Sprite timelines are local to WidgetKit and do not require extra ActivityKit
//    pushes. iOS controls their cadence; every frame must also work as a still.
//
//  * Nothing on this card states a figure nobody measured. The bar fills only
//    against a real fraction and passes a band of light through itself when there
//    is none, because a bar that cannot move is a bar that lies — and a job that
//    is over says so, since the card ends on the landing rather than on a timer.
//

import ActivityKit
import OSLog
import SwiftUI
import WidgetKit

#if DEBUG
/// Reports the size a compact half is laid out at, once, when the island draws it.
///
/// "It fits" is a measurement or it is nothing: the island's compact regions are
/// sized by the system, and the only place that knows what they were given is the
/// extension that filled them. Debug only — the shipping build carries neither the
/// probe nor its log line.
private struct IslandFitProbe: ViewModifier {
	@State private var reported = false
	let name: String

	func body(content: Content) -> some View {
		content.background(
			GeometryReader { proxy in
				Color.clear.onAppear {
					guard !reported else { return }
					reported = true
					Logger(subsystem: "app.batsign.ios.status", category: "islandfit")
						.notice("islandfit: \(name, privacy: .public) drew at \(Int(proxy.size.width.rounded()))x\(Int(proxy.size.height.rounded())) pt")
				}
			}
		)
	}
}

extension View {
	func islandFit(_ name: String) -> some View {
		modifier(IslandFitProbe(name: name))
	}
}
#else
extension View {
	/// Nothing is measured in a shipping build: the call sites stay in place so
	/// the two builds lay out exactly the same view tree, and the probe — which
	/// is the only thing that differs — is not compiled at all.
	func islandFit(_ name: String) -> some View { self }
}
#endif

@main
struct BatSignActivityBundle: WidgetBundle {
	var body: some Widget {
		BatSignDownloadActivity()
	}
}

struct BatSignDownloadActivity: Widget {
var body: some WidgetConfiguration {
			ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
				LockScreenStatusView(state: context.state, stale: context.isStale)
					.activityBackgroundTint(Color.black.opacity(0.55))
					.activitySystemActionForegroundColor(.white)
					.widgetURL(URL(string: "batsign://activity"))
			} dynamicIsland: { context in
				let state = context.state
				// Whether the app behind this card has stopped reporting. Every live
				// state is stamped with a freshness date a minute out and the app
				// re-stamps it as it works, so a card the system calls stale is a
				// card whose app is gone — suspended past the window, or killed.
				//
				// What it must not do then is keep printing the last fraction it was
				// handed. A number frozen at 90% with a light still drifting round it
				// is the island claiming work that nobody is doing, and "it stops at a
				// random number" is what that reads as. The phase is what the job got
				// to, and the phase is still true; the number is not, so the number is
				// what goes.
				let stale = context.isStale
				// The one change a stale card gets: no figure. `progressKnown` is what
				// every number-bearing view reads — the percentage, the compact text
				// and the bar's fill — so clearing it here turns all three back into
				// the phase at once, with one edit and no chance of the three
				// disagreeing about whether the number still stands.
				var display = state
				if stale { display.progressKnown = false }
				let glide = BatAura.glide(state)

			return DynamicIsland {
				DynamicIslandExpandedRegion(.leading) {
				ActivityPhaseIcon(state: state, stale: stale)
					.frame(width: 24, height: 20)
					.accessibilityLabel("\(state.appName), \(state.phase.title)")
					.padding(.leading, 2)
				}

				DynamicIslandExpandedRegion(.trailing) {
					// Show a number only when ActivityKit has a meaningful fraction.
					Group {
						if display.hasFraction {
							Text(display.percentText)
								.font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
								.foregroundStyle(BatAura.tint(state.phase))
								.lineLimit(1)
								.fixedSize(horizontal: true, vertical: false)
								.minimumScaleFactor(0.8)
								.accessibilityLabel("Progress")
								.accessibilityValue(display.percentText)
						} else {
							Image(systemName: state.phase == .failed ? "xmark.circle.fill" : state.phase == .finished ? "checkmark.circle.fill" : "circle.dashed")
								.font(.subheadline.weight(.semibold))
								.foregroundStyle(BatAura.tint(state.phase))
								.accessibilityHidden(true)
						}
					}
					.islandFit("expandedTrailing")
				}

				DynamicIslandExpandedRegion(.center) {
					VStack(alignment: .leading, spacing: 2) {
						// A long name shrinks a little before it is cut. The tail of a
						// name is the least useful part of it, but "FitbittoAppleHeal…"
						// is easier to place than "FitbittoAppleHealth 3.3.0 Pro @t…"
						// is, and the name is the only thing on this card that says
						// *which* app the job is about.
						Text(state.appName)
							.font(.subheadline.weight(.semibold))
							.lineLimit(1)
							.minimumScaleFactor(0.8)
						HStack(spacing: 4) {
							// A dot in the phase's colour, so the phase is legible
							// at a glance and in one place, the way the keyline and
							// the bar already agree with it.
							Circle()
								.fill(BatAura.tint(state.phase))
								.frame(width: 5, height: 5)
								.accessibilityHidden(true)
							Text(state.phase.title)
								.font(.caption2)
								.textCase(.uppercase)
								.foregroundStyle(.secondary)
								.lineLimit(1)
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)
						.islandFit("expandedCenter")
				}

				DynamicIslandExpandedRegion(.bottom) {
					VStack(alignment: .leading, spacing: 5) {
						// A measured bar while there is a fraction, and a band of
						// light crossing the track while there is not. Signing has
						// no percentage, and a bar parked at 100% for its length
						// reads as a stall.
						AuraBar(
							phase: state.phase,
							wave: state.wavePhase,
							progress: display.clampedProgress,
							known: display.hasFraction,
							height: 6,
							glide: glide
						)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel("\(state.appName), \(state.phase.title)")
						.accessibilityValue(display.hasFraction ? display.percentText : "In progress")

						HStack(spacing: 6) {
							Text(stale ? "Waiting for BatSign…" : (state.subtitle.isEmpty ? state.phase.title : state.subtitle))
								.font(.caption2)
								.foregroundStyle(.secondary)
								.lineLimit(1)
								.truncationMode(.tail)
							Spacer(minLength: 0)
							// One app of a run says which one it is — "2 of 5" —
							// which is the truer count of what is left than the
							// old "+N", so the position wins when there is one.
							if let position = state.runPosition {
								Text(position)
									.font(.caption2.weight(.semibold).monospacedDigit())
									.foregroundStyle(.secondary)
									.fixedSize(horizontal: true, vertical: false)
									.accessibilityLabel("App \(position) in this run")
							} else if state.queued > 0 {
								Text("+\(state.queued)")
									.font(.caption2.weight(.semibold))
									.foregroundStyle(.secondary)
									.fixedSize(horizontal: true, vertical: false)
									.accessibilityLabel("\(state.queued) queued")
							}
						}

					}
				}
			} compactLeading: {
				ActivityPhaseIcon(state: state, stale: stale)
					.frame(width: 24, height: 18)
					.accessibilityLabel("\(state.appName), \(state.phase.title)")
				.islandFit("compactLeading")
			} compactTrailing: {
				// The trailing half is bounded rather than merely small. Four
				// glyphs is the most any phase can ask for ("100%", "UPDT"), and
				// measured at this font the widest of them is 30.4 pt — so 31 pt is
				// the bound, and the text scales rather than pushing at the island's
				// edge. Nothing here is truncated: a squeezed label still reads, a
				// clipped one does not.
				Text(stale ? display.phase.compact : display.compactText)
					.font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
					.lineLimit(1)
					.minimumScaleFactor(0.85)
					.frame(maxWidth: 31)
					.foregroundStyle(BatAura.tint(state.phase))
					.accessibilityLabel("\(state.appName), \(state.phase.title)")
					.accessibilityValue(display.runPositionCompact ?? (display.hasFraction ? display.percentText : state.phase.title))
					.islandFit("compactTrailing")
				} minimal: {
					// One glyph, for when another activity is sharing the island. The
					// same bounded square as the compact half, so it cannot be the
					// thing that does not fit.
					// Keep the bat mark unchanged, but let VoiceOver distinguish a
					// stale card from a job that is still reporting live state.
						ActivityPhaseIcon(state: state, stale: stale)
							.frame(width: 23, height: 18)
							.accessibilityLabel(stale ? "BatSign background job, waiting for update" : "BatSign background job")
							.accessibilityValue(stale ? "Waiting for BatSign to update" : "\(state.appName), \(state.phase.title)")
				}
			// The island's own edge. The light inside is the card's; this is the
			// keyline the system draws around it, tinted to the phase so the edge
			// and the bar agree about what is happening.
			.widgetURL(URL(string: "batsign://activity"))
			.keylineTint(BatAura.tint(state.phase))
		}
	}
}

// MARK: - Lock screen

private struct LockScreenStatusView: View {
	let state: DownloadActivityAttributes.ContentState
	var stale: Bool = false

	private var display: DownloadActivityAttributes.ContentState {
		var copy = state
		if stale { copy.progressKnown = false }
		return copy
	}

	private var tint: Color { BatAura.tint(state.phase) }

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .center, spacing: 12) {
				ActivityPhaseIcon(state: state, stale: stale)
					.frame(width: 44, height: 38)
					.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 3) {
					Text(state.appName)
						.font(.headline)
						.lineLimit(1)
						.truncationMode(.tail)
					Text(state.phase.title)
						.font(.caption.weight(.medium))
						.foregroundStyle(tint)
						.lineLimit(1)
				}

				Spacer(minLength: 8)

				Text(display.hasFraction ? display.percentText : state.phase.title)
					.font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
					.foregroundStyle(tint)
					.lineLimit(1)
					.minimumScaleFactor(0.8)
					.layoutPriority(1)
					.accessibilityLabel(display.hasFraction ? "Progress" : "Status")
					.accessibilityValue(display.hasFraction ? display.percentText : state.phase.title)
			}

			AuraBar(
				phase: state.phase,
				wave: state.wavePhase,
				progress: display.clampedProgress,
				known: display.hasFraction,
				height: 7,
				glide: 0
			)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("\(state.appName), \(state.phase.title)")
			.accessibilityValue(display.hasFraction ? display.percentText : "In progress")

			HStack(spacing: 6) {
				Text(stale ? "Waiting for BatSign…" : (state.subtitle.isEmpty ? state.phase.title : state.subtitle))
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.tail)
				Spacer(minLength: 0)
				if let position = state.runPosition {
					Text(position)
						.font(.caption.weight(.semibold).monospacedDigit())
						.foregroundStyle(.secondary)
						.accessibilityLabel("App \(position) in this run")
				} else if state.queued > 0 {
					Text("+\(state.queued)")
						.font(.caption.weight(.semibold).monospacedDigit())
						.foregroundStyle(.secondary)
						.accessibilityLabel("\(state.queued) queued")
				}
			}
		}
		.padding(15)
		.accessibilityElement(children: .contain)
	}
}

// MARK: - Bat-style pixel artwork

/// Hand-authored pixel frames are rendered inside the widget process. The
/// TimelineView cadence is deliberately unrelated to download byte updates, so
/// the sprite continues to animate while preparation, signing, or installation
/// has no percentage to report and does not consume ActivityKit update budget.
private enum PixelSpriteArt {
	private static let downloading: [[String]] = [
		["....XXXX....", "....XXXX....", "....XXXX....", "....XXXX....", "....XXXX....", "...XXXXXX...", "....XXXX....", ".....XX.....", "............", "...D....D...", "............"],
		["............", "....XXXX....", "....XXXX....", "....XXXX....", "....XXXX....", "...XXXXXX...", "....XXXX....", ".....XX.....", "...D....D...", "............", "............"],
		["............", "............", "....XXXX....", "....XXXX....", "....XXXX....", "...XXXXXX...", "....XXXX....", ".....XX.....", "...D....D...", "............", "............"],
		["............", "............", "............", "....XXXX....", "...XXXXXX...", ".XXXXXXXXXX.", "..XXXXXXXX..", "..........D.", "............", "............", "............"]
	]
	private static let unpacking: [[String]] = [
		["............", "....DDDD....", "...D....D...", "...D....D...", "..XXXXXXXX..", "..X.X..X.X..", "..X.X..X.X..", "..XXXXXXXX..", "............", "............"],
		["............", "...D.DD.D...", "...D....D...", ".E.D....D.E.", "..XXXXXXXX..", "..X.X..X.X..", "..X.X..X.X..", "..XXXXXXXX..", "............", "............"],
		["...D......D.", "....DD..DD..", ".....DDDD...", "..XXXXXXXX..", "..XXXXXXXX..", "..X.X..X.X..", "..X.X..X.X..", "..XXXXXXXX..", "............", "............"]
	]
	private static let signing: [[String]] = [
		["............", "..XX....XX..", "..XXX..XXX..", "...XXXXXX...", "....XXXX....", "...XX..XX...", "..XX.EE.XX..", "..XXXXXXXX..", "....XXXX....", "............"],
		["............", "...XX..XX...", "..XXXX.XXXX.", "..XXXXXXXX..", "...XXXXXX...", "....XXXX....", "..XX.EE.XX..", "...XXXXXX...", "....XXXX....", "............"],
		["...XX....XX.", "..XXX....XXX", "...XXXXXXXX.", "....XXXX....", "...XX..XX...", "..XX....XX..", "..XX.EE.XX..", "...XXXXXX...", "....XXXX....", "............"]
	]
	private static let updating: [[String]] = [
		["............", "..XX....XX..", ".XXXX..XXXX.", "..XXXXXXXX..", "...XXXXXX...", "....XXXX....", "..XX....XX..", ".XX......XX.", "............", "............"],
		["............", ".XX......XX.", "..XX....XX..", "...XXXXXX...", "..XXXXXXXX..", ".XXXX..XXXX.", "..XX....XX..", "...XXXXXX...", "............", "............"]
	]
	private static let installing: [[String]] = [
		["............", ".....XX.....", "...XXXXXX...", "..XXXXXXXX..", ".XX..XX..XX.", "....XXXX....", "....XXXX....", "....XXXX....", "............", "............"],
		["............", "....XXXX....", "...XXXXXX...", "..XXXXXXXX..", ".XX..XX..XX.", "...XX..XX...", "....XXXX....", ".....XX.....", "............", "............"],
		["....XXXX....", "...XXXXXX...", "..XX....XX..", "..XX....XX..", "..XXXXXXXX..", "....XXXX....", "....XXXX....", ".....XX.....", "............", "............"]
	]
	private static let finished: [[String]] = [
		["............", "........XX..", ".......XX...", "XX....XX....", ".XX..XX......", "..XXXX.......", "...XX........", "............", "............"],
		["............", "........XX..", "......XXX...", "XX...XXX.....", ".XX.XXX......", "..XXXX.......", "...XX........", "............", "............"]
	]
	private static let failed: [[String]] = [
		["............", "..XX....XX..", "..XX....XX..", "....XXXX....", "....XXXX....", "............", "....XXXX....", "....XXXX....", "............", "............"],
		["............", "...XX..XX...", "...XX..XX...", "....XXXX....", ".....XX.....", "............", "...XXXXXX...", "...XXXXXX...", "............", "............"]
	]
	private static let bat: [[String]] = [
		["............", ".X........X.", ".XX......XX.", ".XXXX..XXXX.", "..XXXXXXXX..", "...XXXXXX...", "....XEEEX...", "....XXXXX..."],
		["............", "............", ".X........X.", ".XXX....XXX.", ".XXXXXXXXXX.", "..XXXXXXXX..", "...XEEEEX...", "....XXXXX..."]
	]

	static func frames(for phase: DownloadActivityAttributes.ContentState.Phase) -> [[String]] {
		switch phase {
		case .downloading: return downloading
		case .unpacking: return unpacking
		case .signing: return signing
		case .updating: return updating
		case .installing: return installing
		case .finished: return finished
		case .failed: return failed
		}
	}

	static func batFrames(for phase: DownloadActivityAttributes.ContentState.Phase) -> [[String]] {
		phase == .failed ? failed : (phase == .finished ? finished : bat)
	}
}

private enum BatPixelPalette {
	static let pearl = Color(red: 0.84, green: 0.87, blue: 0.91)
}

private struct ActivityPhaseIcon: View {
 let state: DownloadActivityAttributes.ContentState
 var stale = false
 @ViewBuilder var body: some View {
  switch state.skin ?? "pixel" {
  case "minimal":
   GeometryReader { geometry in
    Image(systemName: symbol)
     .font(.system(size: min(geometry.size.width, geometry.size.height) * 0.82, weight: .semibold))
     .foregroundStyle(BatAura.tint(state.phase))
     .frame(maxWidth: .infinity, maxHeight: .infinity)
   }
  case "bat":
   PixelSpriteView(frames: PixelSpriteArt.batFrames(for: state.phase), tint: BatAura.tint(state.phase), isActive: state.phase.isActive && !stale)
  case "block":
   GeometryReader { geometry in
    Image(systemName: symbol)
     .font(.system(size: min(geometry.size.width, geometry.size.height) * 0.6, weight: .bold))
     .foregroundStyle(BatAura.tint(state.phase))
     .frame(maxWidth: .infinity, maxHeight: .infinity)
     .background(RoundedRectangle(cornerRadius: min(geometry.size.width, geometry.size.height) * 0.25).fill(BatAura.tint(state.phase).opacity(0.17)))
   }
  default:
   PixelSpriteView(frames: PixelSpriteArt.frames(for: state.phase), tint: BatAura.tint(state.phase), isActive: state.phase.isActive && !stale)
  }
 }
 private var symbol: String {
  switch state.phase {
  case .downloading: "arrow.down"
  case .unpacking: "shippingbox"
  case .signing: "signature"
  case .updating: "arrow.triangle.2.circlepath"
  case .installing: "arrow.down.app"
  case .finished: "checkmark"
  case .failed: "exclamationmark"
  }
 }
}

private struct PixelSpriteView: View {
	let frames: [[String]]
	let tint: Color
	let isActive: Bool
	var fps: Double = 4
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / max(fps, 1), paused: !isActive || reduceMotion || frames.count < 2)) { timeline in
			Canvas { context, size in
				guard !frames.isEmpty,
				      let columns = frames.flatMap({ $0 }).map(\.count).max(), columns > 0,
				      let rows = frames.map(\.count).max(), rows > 0 else { return }
				let frameIndex = !isActive || reduceMotion ? 0 : Int(timeline.date.timeIntervalSinceReferenceDate * max(fps, 1)) % frames.count
				let frame = frames[frameIndex]
				let scale = min(size.width / CGFloat(columns), size.height / CGFloat(rows))
				let cell = max(0.5, floor(scale * 2) / 2)
				let originX = (size.width - cell * CGFloat(columns)) / 2
				let originY = (size.height - cell * CGFloat(rows)) / 2
				for (r, row) in frame.enumerated() {
					for (c, ch) in row.enumerated() where ch != "." {
						let color: Color
						switch ch {
						case "E": color = BatPixelPalette.pearl
						case "D": color = tint.opacity(0.45)
						default: color = tint
						}
						let rect = CGRect(x: originX + CGFloat(c) * cell + 0.35, y: originY + CGFloat(r) * cell + 0.35, width: max(0.5, cell - 0.7), height: max(0.5, cell - 0.7))
						context.fill(Path(rect), with: .color(color))
					}
				}
			}
		}
		.accessibilityHidden(true)
	}
}
