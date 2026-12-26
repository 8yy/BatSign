//
//  BSDesign.swift
//  BatSign
//
//  ══════════════════════════════════════════════════════════════════════════
//  THE BAT DESIGN TOKEN SHEET — the authoritative reference.
//  Every screen is built from what is written here. Read this before you
//  touch a view file: it is the whole rule set, and it is short on purpose.
//  ══════════════════════════════════════════════════════════════════════════
//
//  COLOUR — `BS.*`, in this file. Never write a raw `Color`, never write the
//  system accent colour, never write a hex literal or a system green. If a
//  colour is missing, it is added here — not invented at the call site.
//
//    accent      0x0088FF light / 0x0091FF dark, overridden wholesale by the
//                user's tint (`BatSign.userTintColor`); accentDeep is derived
//                from whatever that resolves to. onAccent = white.
//    tabTint     .primary — the bar marks selection with weight, not colour.
//    success     0x34C759 / 0x30D158     warning   0xFF8D28 / 0xFF9230
//    danger      0xFF383C / 0xFF4245     info      = accent
//    stroke / strokeSoft   separator colour, drawn as a 0.5 pt hairline
//    cardFill secondarySystemBackground (the grouped cell) · cardFillFaded
//    chipFill tertiarySystemBackground — chips, wells, inputs
//    screen systemBackground — every screen's ground, edge to edge
//    controlHeight 44 — the height of every list row
//
//    `WSSemantic.success / .warning / .error / .info` is an ALIAS over the
//    four above (it used to leak .green / .orange / .red / .blue). Existing
//    screens may keep calling it; new code says `BS.…` directly.
//
//  RADII — glass 34 · card 20 · control 16 · small 12 · pill 100
//    (`BS.radiusGlass / .radiusCard / .radiusControl / .radiusSmall /
//    .radiusPill`, backed by BSSurface). Icon tiles: 0.225 × size — 60 → 13.5
//    — via `BS.iconRadius(_:)`; photographic app images go through
//    `Image.appIconStyle`, which owns its own OS-aware multiplier.
//    Established legacy exceptions, used ONLY where that file already uses
//    them: 10 / 10.5 / 13.5 / 14 / 18 / 22 / 24. No new ad-hoc radius.
//
//  SPACING — `WSSpacing`: xs 4 · sm 8 · md 12 · lg 16 · xl 20 · xxl 28 ·
//    sectionGap 30 · cardPadding 14 · screenPadding 16.
//
//  TYPE — `WSType`: heroTitle 34 bold · sectionTitle title2 bold ·
//    cardTitle headline · cardSubtitle caption · body subheadline ·
//    micro caption2 · eyebrow footnote bold.
//
//  EYEBROW / SECTION HEADER CANON — one element, one answer, two names:
//    UPPER-CASE `Font.footnote.weight(.semibold)` at `.kerning(0.6)` in the
//    secondary label (trailing text goes tertiary). `BSSectionHeader` and
//    `WSSectionHeader` both draw exactly this now; sheet eyebrows ("IMPORT",
//    "DOWNLOAD") use the same recipe — `.tracking(0.6)` where a call site
//    already has it measures the same. Do not invent a third tracking value.
//    The display eyebrow over a hero title (`WSType.eyebrow`, drawn by
//    `WSHeroHeader`) is this same shape at `.bold` — that is the type-scale
//    token, not a second header answer.
//
//  HAIRLINE — `RoundedRectangle(cornerRadius: …, style: .continuous)`
//    `.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)`. That is the
//    only separator this app draws. `Divider()` is not used — it cannot be
//    inset to a card's own corner and it draws at 1 pt on its own.
//
//  SHEETS — BatSign-owned sheets use `.bsLiquidGlassSheet()` for a shared,
//    theme-aware material, rounded presentation and visible drag indicator.
//    Keep file pickers and system share sheets native. Choose detents for the
//    content: a certificate form needs the large stop; a compact chooser may not.
//
//  BUTTONS — `BSPrimaryButtonStyle` (accent gradient, full width) is the call
//    to action; `BSGlassButtonStyle` (BSSurface) is cancel/secondary;
//    `WSActionButton` is GET-style chrome; `BSCornerButton` + `BSGlyph` are
//    the top-corner controls. Chips are `BSChip` / `BSChipPicker`.
//
//  HAPTICS — `BSHaptics.tap()` on every discrete selection, `.success()` when
//    something completes, `.error()` when it fails. The controls above fire
//    it themselves; do not fire a second one at the call site. Never
//    instantiate a UIImpactFeedbackGenerator in a screen.
//
//  SEARCH — `BSSearchField(placeholder:text:)` is the canonical field; the
//    surface it wears is available on any content as `.bsSearchField()`.
//
//  PROGRESS — determinate: `BSProgressRing(fraction:size:lineWidth:)`;
//    indeterminate: `BSSpinner(size:lineWidth:tint:)`. No bare `ProgressView()`
//    and never Color.black / Color.white in a progress drawing.
//
//  ─────────────────────────────────────────────────────────────────────────
//  This file is design only: colours, the ground, the card and glass shapes,
//  the shared headings and the shared controls. Nothing here signs, installs,
//  downloads or stores anything, so the engine underneath is untouched by it.
//
//  The palette is deliberately *semantic* rather than a fixed set of hexes.
//  The App Store is a black ground with #1C1E1E cards in dark mode and the
//  same layout in light greys in light mode, and the system's own colours are
//  the only way to get both right without maintaining two palettes. The story
//  card and pill get their exact values in BSStore.
//

import SwiftUI
import UIKit

// MARK: - Colour helper

extension Color {
	/// The hex initialiser this palette is authored in. Kept separate from the
	/// string-based `Color(hex:)` the app already has, so neither shadows the
	/// other.
	init(bsHex: UInt32, alpha: Double = 1) {
		self.init(
			.sRGB,
			red: Double((bsHex >> 16) & 0xFF) / 255,
			green: Double((bsHex >> 8) & 0xFF) / 255,
			blue: Double(bsHex & 0xFF) / 255,
			opacity: alpha
		)
	}
}

// MARK: - Tokens

enum BS {
	/// The accent ramp, iOS 27 values: #0088ff light, #0091ff dark — unless the
	/// user chose a tint of their own, which then is the accent everywhere the
	/// accent is used. One colour, so the storefront's blue and the app's own
	/// blue can never drift apart.
	static var accent: Color {
		if let hex = UserDefaults.standard.string(forKey: "BatSign.userTintColor"),
		   let user = Color(bsHexString: hex) {
			return user
		}
		return Color(bsLight: 0x0088FF, bsDark: 0x0091FF)
	}

	/// The deeper end of the accent ramp. Derived from the accent itself, so a
	/// user-chosen tint gets a ramp that belongs to it rather than to the
	/// default blue.
	static var accentDeep: Color {
		let base = UIColor(accent)
		var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
		base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
		return Color(
			hue: Double(hue),
			saturation: Double(min(saturation + 0.08, 1)),
			brightness: Double(brightness * 0.78)
		)
	}

	static let onAccent = Color.white

	/// Foreground for BatSign's own mark on a neutral surface. Keeping this
	/// semantic makes the bat silhouette read clearly in both appearances.
	static let onSurface = Color.primary

	/// What the bar's *selected* item is drawn in — the label and the glyph on
	/// it. Not an accent: the bar indicates where you are by weight and by the
	/// system's own selection capsule, so a colour there was the only blue on an
	/// otherwise neutral screen.
	static let tabTint = Color.primary

	// Semantics — the iOS 27 system accents.
	static let success = Color(bsLight: 0x34C759, bsDark: 0x30D158)
	static let warning = Color(bsLight: 0xFF8D28, bsDark: 0xFF9230)
	static let danger = Color(bsLight: 0xFF383C, bsDark: 0xFF4245)

	// Glass
	static let stroke = Color(uiColor: .separator)
	static let strokeSoft = Color(uiColor: .separator)

	/// What a card is filled with. The store's grouped cell: #f2f2f7 light,
	/// #1c1c1e dark — the measured grouped secondary background.
	static let cardFill = Color(uiColor: .secondarySystemBackground)
	static let cardFillFaded = Color(uiColor: .secondarySystemBackground)

	/// Chips, wells and search fields — one level above a card.
	static let chipFill = Color(uiColor: .tertiarySystemBackground)

	/// What the screens sit on: the system background, edge to edge.
	static let screen = Color(uiColor: .systemBackground)

	// Radii — the kit's scale, through the surface system.
	static let radiusCard: CGFloat = BSSurface.radiusCard
	static let radiusSmall: CGFloat = BSSurface.radiusSmall
	static let radiusControl: CGFloat = BSSurface.radiusControl
	static let radiusGlass: CGFloat = BSSurface.radiusGlass
	static let radiusPill: CGFloat = BSSurface.radiusPill

	/// An app icon tile's own corner: 0.225 × the tile's side, so 60 pt lands
	/// on 13.5 pt — the measure the store's tiles are drawn at. Photographic
	/// app images do NOT come through here; they go through
	/// `Image.appIconStyle`, which owns the OS-aware multiplier.
	static func iconRadius(_ size: CGFloat) -> CGFloat { size * 0.225 }

	/// The height every list row in the app is built to. One value, so a
	/// settings screen, a picker and a tray row never disagree about how tall
	/// a row is.
	static let controlHeight: CGFloat = 44

	/// The canonical search field's surface — the numbers behind
	/// `.bsSearchField()` and `BSSearchField`. Held as one namespace so the
	/// two screens that used to draw this by hand cannot drift again.
	struct SearchFieldTokens {
		/// 14, NOT `radiusControl` (16): this field is compact — it carries no
		/// `controlHeight`, so a 16 corner reads rounder than the box it sits
		/// on. 14 is also the value the Library's field was already using, and
		/// the value `WSRadius.md` has always held, so legacy call sites keep
		/// the same corner when they migrate to this field.
		let radius: CGFloat = 14
		/// The converged padding of the two hand-built bars (Sources drew
		/// 13/11, Library drew 12/10). 12/10 wins — it is the one on the
		/// taller, denser screen.
		let paddingHorizontal: CGFloat = 12
		let paddingVertical: CGFloat = 10
		let hairline: CGFloat = 0.5
		let fill = BS.cardFill
		let stroke = BS.strokeSoft
		let iconTint = BSStore.secondary
		let placeholderTint = BSStore.tertiary
	}
	static let searchField = SearchFieldTokens()
}

private struct BSSheetEnvironmentKey: EnvironmentKey {
	static let defaultValue = false
}

extension EnvironmentValues {
	var bsIsSheet: Bool {
		get { self[BSSheetEnvironmentKey.self] }
		set { self[BSSheetEnvironmentKey.self] = newValue }
	}
}

private struct BSGlassSheetModifier: ViewModifier {
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.dismiss) private var dismiss
	var onOutsideTap: (() -> Void)?

	private func outsideTapContent(_ content: Content) -> some View {
		content.background {
			BSOutsideTapSheetBridge(onOutsideTap: onOutsideTap, dismiss: { dismiss() })
				.frame(width: 0, height: 0)
				.allowsHitTesting(false)
		}
	}

	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			outsideTapContent(content)
				.environment(\.bsIsSheet, true)
				.scrollContentBackground(.hidden)
				.toolbarBackground(.hidden, for: .navigationBar)
				.presentationBackground(reduceTransparency ? AnyShapeStyle(BSStore.ground) : AnyShapeStyle(.regularMaterial))
				.presentationCornerRadius(28)
				.presentationDragIndicator(.visible)
		} else {
			outsideTapContent(content).environment(\.bsIsSheet, true)
		}
	}
}

private enum BSSheetOutsideTapPolicy {
	static func isOutside(_ point: CGPoint, presentedFrame: CGRect, containerBounds: CGRect) -> Bool {
		!presentedFrame.isEmpty && containerBounds.contains(point) && !presentedFrame.contains(point)
	}

	static func allowsDefaultDismissal(isModalInPresentation: Bool, delegateAllowsDismissal: Bool?) -> Bool {
		!isModalInPresentation && delegateAllowsDismissal != false
	}
}

private struct BSOutsideTapSheetBridge: UIViewControllerRepresentable {
	var onOutsideTap: (() -> Void)?
	var dismiss: () -> Void

	func makeUIViewController(context: Context) -> BSOutsideTapSheetController {
		let controller = BSOutsideTapSheetController()
		controller.onOutsideTap = onOutsideTap
		controller.dismissSheet = dismiss
		return controller
	}

	func updateUIViewController(_ controller: BSOutsideTapSheetController, context: Context) {
		controller.onOutsideTap = onOutsideTap
		controller.dismissSheet = dismiss
		controller.attachIfVisible()
	}

	static func dismantleUIViewController(_ controller: BSOutsideTapSheetController, coordinator: ()) {
		controller.detach()
		controller.onOutsideTap = nil
		controller.dismissSheet = nil
	}
}

private final class BSOutsideTapSheetController: UIViewController, UIGestureRecognizerDelegate {
	var onOutsideTap: (() -> Void)?
	var dismissSheet: (() -> Void)?
	private weak var sheetPresentation: UIPresentationController?
	private var isVisible = false
	private lazy var outsideTap: UITapGestureRecognizer = {
		let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleOutsideTap))
		recognizer.delegate = self
		recognizer.cancelsTouchesInView = false
		recognizer.delaysTouchesBegan = false
		recognizer.delaysTouchesEnded = false
		return recognizer
	}()

	override func loadView() {
		view = UIView()
		view.backgroundColor = .clear
		view.isUserInteractionEnabled = false
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		isVisible = true
		attachIfVisible()
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		attachIfVisible()
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		isVisible = false
		detach()
	}

	func attachIfVisible() {
		guard isVisible, viewIfLoaded?.window != nil else { return }
		// Walk only this controller's containment chain, never global windows.
		var ancestor = parent
		while let controller = ancestor {
			if controller.presentingViewController != nil,
			   let presentation = controller.presentationController,
			   presentation.presentedViewController === controller,
			   let container = presentation.containerView {
				if outsideTap.view !== container {
					detach()
					container.addGestureRecognizer(outsideTap)
				}
				sheetPresentation = presentation
				return
			}
			ancestor = controller.parent
		}
		detach()
	}

	func detach() {
		outsideTap.view?.removeGestureRecognizer(outsideTap)
		sheetPresentation = nil
	}

	private func hasOverlay(_ controller: UIViewController) -> Bool {
		// Child navigation/hosting controllers can present pickers and alerts too.
		controller.presentedViewController != nil || controller.children.contains { hasOverlay($0) }
	}

	private func accepts(_ point: CGPoint, in container: UIView, presentation: UIPresentationController) -> Bool {
		let sheet = presentation.presentedViewController
		guard presentation.containerView === container,
		      !sheet.isBeingDismissed, !sheet.isBeingPresented,
		      !hasOverlay(sheet),
		      let presentedView = presentation.presentedView,
		      let superview = presentedView.superview else { return false }
		let frame = container.convert(presentedView.frame, from: superview)
		return BSSheetOutsideTapPolicy.isOutside(point, presentedFrame: frame, containerBounds: container.bounds)
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard let presentation = sheetPresentation, let container = outsideTap.view else { return false }
		return accepts(touch.location(in: container), in: container, presentation: presentation)
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		true
	}

	@objc private func handleOutsideTap() {
		guard outsideTap.state == .ended,
		      let presentation = sheetPresentation, let container = outsideTap.view,
		      accepts(outsideTap.location(in: container), in: container, presentation: presentation) else { return }
		if let onOutsideTap {
			onOutsideTap()
			return
		}
		let sheet = presentation.presentedViewController
		guard BSSheetOutsideTapPolicy.allowsDefaultDismissal(
			isModalInPresentation: sheet.isModalInPresentation,
			delegateAllowsDismissal: presentation.delegate?.presentationControllerShouldDismiss?(presentation)
		) else { return }
		dismissSheet?()
	}
}

private struct BSSheetContentHeightKey: PreferenceKey {
	static let defaultValue: CGFloat = 0
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

private struct BSFittedSheetModifier: ViewModifier {
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@State private var contentHeight: CGFloat = 0

	func body(content: Content) -> some View {
		content
			.onPreferenceChange(BSSheetContentHeightKey.self) { height in
				guard height.isFinite, height > 0 else { return }
				let measured = height.rounded(.up)
				if abs(contentHeight - measured) > 1 { contentHeight = measured }
			}
			.presentationDetents(dynamicTypeSize.isAccessibilitySize
				? [.large]
				: [.height(min(580, max(300, contentHeight + 72))), .large])
			.presentationDragIndicator(.visible)
	}
}

// MARK: - Ground

extension View {
	/// Shared presentation treatment for BatSign-owned sheets. The system material
	/// adapts to the active appearance and becomes native Liquid Glass on current
	/// iOS releases; older supported releases retain a readable frosted surface.
	/// Outside taps respect interactive dismissal unless an explicit action owns
	/// cancellation (for example, an import chooser's Not Now or an editor's Cancel).
	func bsLiquidGlassSheet(onOutsideTap: (() -> Void)? = nil) -> some View {
		modifier(BSGlassSheetModifier(onOutsideTap: onOutsideTap))
	}

	func bsFittedSheet() -> some View {
		modifier(BSFittedSheetModifier())
	}

	func bsFittedSheetContent() -> some View {
		background {
			GeometryReader { geometry in
				Color.clear.preference(key: BSSheetContentHeightKey.self, value: geometry.size.height)
			}
		}
	}

	/// Every screen sits on the App Store's ground. A flat system background
	/// rather than a wash: the storefront reads as a product, not as a gradient.
	func bsScreen() -> some View {
		self.background { BSStoreGround() }
	}

	/// Kept so screens that used to draw their own backdrop have one call site
	/// to change rather than a modifier that quietly does nothing.
	func bsAuroraScreen() -> some View {
		bsScreen()
	}

	/// The bar and the lists are see-through, so the ground is what the whole
	/// screen is drawn on rather than a slab with panels on top.
	func bsChrome() -> some View {
		self
			.scrollContentBackground(.hidden)
			.toolbarBackground(.hidden, for: .navigationBar)
			.toolbarBackground(.hidden, for: .tabBar)
	}

	/// A floating pane on the system's own glass.
	///
	/// On iOS 26 and later this is one call and one layer: the system's glass is
	/// a single material with its own edge treatment, and adding a stroke over it
	/// would draw a second outline just inside the first. Below 26 the iOS 27
	/// recipe is built by hand from the measured material, fill, rim and lit
	/// edge — see BSSurface.
	@ViewBuilder
	func bsGlass(cornerRadius: CGFloat = BS.radiusCard, interactive: Bool = false) -> some View {
		bsGlassPanel(cornerRadius: cornerRadius, interactive: interactive)
	}

	/// The same glass, cut as a circle — the shape every top-corner control on
	/// the storefront uses.
	@ViewBuilder
	func bsGlassCircle(interactive: Bool = false) -> some View {
		if #available(iOS 26.0, *) {
			self.glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
		} else {
			self
				.background(BSSurface.glassMaterial, in: Circle())
				.background(Circle().fill(BSSurface.glassFill))
				.overlay(Circle().strokeBorder(BSSurface.rim, lineWidth: 0.6))
		}
	}

	/// Glass in a shape of the caller's choosing — a capsule for the storefront's
	/// pills. Same single-surface rule as above.
	@ViewBuilder
	func bsGlassCapsule(interactive: Bool = false) -> some View {
		bsGlassPill(interactive: interactive)
	}

	/// The card surface: a grouped cell, flat and quiet, with a hairline.
	@ViewBuilder
	func bsCard(cornerRadius: CGFloat = BS.radiusCard, padding: CGFloat? = nil) -> some View {
		Group {
			if let padding {
				self.padding(padding)
			} else {
				self
			}
		}
		.background(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.fill(BS.cardFill)
		)
		.overlay(
			RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
				.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
		)
	}

	/// The canonical search field's SURFACE, on any content: 12/10 padding on
	/// `BS.cardFill` at a 14 corner, a 0.5 pt hairline, and the two input
	/// rules (no autocap, no autocorrect) so the field behaves the same way
	/// everywhere.
	///
	/// This is the styling half of the search field. Screens want the whole
	/// control — leading glyph, field, clear button — and that is
	/// `BSSearchField(placeholder:text:)`. Reach for this modifier only when
	/// you are keeping your own `TextField` (a trailing accessory, a custom
	/// keyboard action) and still want the Bat box around it.
	///
	/// The modifier owns the padding: do not add your own on top of it, or the
	/// field ends up a third taller than the other two.
	func bsSearchField(cornerRadius: CGFloat = BS.searchField.radius) -> some View {
		self
			.padding(.horizontal, BS.searchField.paddingHorizontal)
			.padding(.vertical, BS.searchField.paddingVertical)
			.background(
				RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
					.fill(BS.searchField.fill)
			)
			.overlay(
				RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
					.strokeBorder(
						BS.searchField.stroke.opacity(0.5),
						lineWidth: BS.searchField.hairline
					)
			)
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
	}
}

// MARK: - Corner control

/// A screen's top-right control, the way the App Store draws its own: a small
/// circular glyph on real Liquid Glass on iOS 26, and on a material below it.
///
/// It is shared so Today's gear, Today's refresh, Sources' "+" and any future
/// corner action are the same object rather than three near-copies that drift —
/// and it takes a `BSGlyph`, so the whole app's chrome is drawn from the one
/// icon set instead of borrowing a symbol per control.
struct BSCornerButton: View {
	let glyph: BSGlyph
	var label: String
	/// Whether this control stands on its own surface.
	///
	/// The toolbar on iOS 26 draws one shared Liquid Glass background around
	/// *adjacent* items and groups them into a single capsule — so two corner
	/// controls side by side (Today's Updates and Settings) used to render as one
	/// button holding two glyphs, measured at 128 pt across on the simulator
	/// where a lone control is a 46 pt circle. Positions that show more than one
	/// corner control opt in here and hide the shared surface at the call site
	/// (`.sharedBackgroundVisibility(.hidden)`), and this control then draws the
	/// same circle it draws below iOS 26 — one button per control, each the size
	/// of Sources' single "+".
	var standalone: Bool = false
	var action: () -> Void

	/// The circle's diameter. A lone control's system-drawn surface measures
	/// 46 pt on iOS 26; below it this control has always drawn a 38 pt circle.
	private var _diameter: CGFloat {
		if standalone, #available(iOS 26.0, *) { return 44 }
		return 38
	}

	var body: some View {
		Button {
			BSHaptics.tap()
			action()
		} label: {
			if standalone {
				BSGlyphView(kind: glyph, size: 19)
					.foregroundStyle(Color.primary)
					.frame(width: _diameter, height: _diameter)
					.bsGlassCircle(interactive: true)
			} else if #available(iOS 26.0, *) {
				// The toolbar already draws its own Liquid Glass around its items
				// on 26 — and groups adjacent items into one capsule. Painting a
				// second glass inside the label stacks glass on glass, which is
				// exactly what renders as a washed-out white square next to a
				// correct circle. The glyph alone lets the system draw the one surface.
				BSGlyphView(kind: glyph, size: 19)
					.foregroundStyle(Color.primary)
					.frame(width: 38, height: 38)
			} else {
				BSGlyphView(kind: glyph, size: 19)
					.foregroundStyle(Color.primary)
					.frame(width: 38, height: 38)
					.bsGlassCircle(interactive: true)
			}
		}
		.buttonStyle(.plain)
		.accessibilityLabel(label)
	}
}

/// A card container, for the places that want the shape without a modifier.
struct BSCard<Content: View>: View {
	var cornerRadius: CGFloat = BS.radiusCard
	var padding: CGFloat = 16
	@ViewBuilder var content: Content

	init(cornerRadius: CGFloat = BS.radiusCard, padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
		self.cornerRadius = cornerRadius
		self.padding = padding
		self.content = content()
	}

	var body: some View {
		content
			.padding(padding)
			.frame(maxWidth: .infinity, alignment: .leading)
			.bsCard(cornerRadius: cornerRadius)
	}
}

// MARK: - Headings, pills, buttons

/// A quiet section heading, uppercase and tracked.
struct BSSectionHeader: View {
	let title: String
	var trailing: String?

	init(_ title: String, trailing: String? = nil) {
		self.title = title
		self.trailing = trailing
	}

	init(title: String, trailing: String? = nil) {
		self.title = title
		self.trailing = trailing
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline) {
			Text(title)
				.font(.footnote.weight(.semibold))
				.textCase(.uppercase)
				.foregroundStyle(.secondary)
				.kerning(0.6)
			Spacer()
			if let trailing {
				Text(trailing)
					.font(.footnote.weight(.semibold))
					.textCase(.uppercase)
					.foregroundStyle(.tertiary)
					.kerning(0.6)
			}
		}
		.padding(.horizontal, 4)
	}
}

/// A status pill: a capsule, coloured by state, on the system's glass rather
/// than under a tint and an outline stacked on top of each other.
struct BSStatusPill: View {
	let title: String
	var tint: Color = BS.success
	var glyph: BSGlyph? = nil

	var body: some View {
		HStack(spacing: 6) {
			if let glyph {
				BSGlyphView(kind: glyph, size: 11)
			}
			Text(title)
				.font(.caption.weight(.semibold))
		}
		.foregroundStyle(tint)
		.padding(.horizontal, 12)
		.padding(.vertical, 7)
		.bsGlassCapsule()
	}
}

// MARK: - Search field

/// The one search field: leading glyph, the field itself, and the clear
/// button when there is something to clear — on the canonical surface.
///
/// This is the API screens should use:
///
///     @State private var query = ""
///     BSSearchField(placeholder: .localized("Search apps"), text: $query)
///
/// The box it wears lives in `.bsSearchField()`, which exists for the case
/// where a screen needs to keep its own `TextField` (a trailing accessory, a
/// keyboard action) and only wants the Bat surface. One surface, one padding
/// answer, one corner — the two hand-built bars this replaces disagreed on all
/// three.
struct BSSearchField: View {
	/// The placeholder, as a plain string: `String.localized("Search apps")`
	/// or a literal.
	let placeholder: String
	@Binding var text: String
	/// Whether the trailing ✕ is drawn while the field has text. On by
	/// default — both bars it replaces had it.
	var showsClearButton: Bool = true

	var body: some View {
		HStack(spacing: 8) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 15, weight: .regular))
				.foregroundStyle(BS.searchField.iconTint)
				.accessibilityHidden(true)

			TextField(placeholder, text: $text)
				// The placeholder is tertiary and the text is type: the field
				// says "empty" without the whole control going dim.
				.foregroundStyle(text.isEmpty ? BS.searchField.placeholderTint : Color.primary)

			if showsClearButton, !text.isEmpty {
				Button {
					text = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.foregroundStyle(BS.searchField.placeholderTint)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(Text(.localized("Clear search")))
			}
		}
		.bsSearchField()
	}
}

// MARK: - Chip selector

/// One chip: `BS.chipFill` on a 12-corner box, `BSStore.secondary` type, and
/// when it is the selected one — solid `BS.accent` with `BS.onAccent` type, so
/// selection reads as colour and not as a tint someone mixed at the call site.
///
/// The chip fires `BSHaptics.tap()` itself. Do not add a second one where you
/// place it.
struct BSChip: View {
	let title: String
	/// An optional leading symbol, drawn at the chip's own weight.
	var symbol: String? = nil
	var selected: Bool = false
	/// `nil` renders the chip as a plain tag with nothing to tap.
	var action: (() -> Void)? = nil

	@ViewBuilder
	var body: some View {
		if let action {
			Button {
				BSHaptics.tap()
				action()
			} label: {
				_label
			}
			.buttonStyle(.plain)
			.accessibilityAddTraits(selected ? .isSelected : [])
		} else {
			_label
				.accessibilityAddTraits(selected ? .isSelected : [])
		}
	}

	private var _label: some View {
		HStack(spacing: 6) {
			if let symbol {
				Image(systemName: symbol)
					.font(.system(size: 12, weight: .semibold))
					.accessibilityHidden(true)
			}
			Text(title)
				.font(.subheadline.weight(.semibold))
				.lineLimit(1)
		}
		.padding(.horizontal, 14)
		.frame(minHeight: 34)
		.foregroundStyle(selected ? BS.onAccent : BSStore.secondary)
		.background(
			RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				.fill(selected ? BS.accent : BS.chipFill)
		)
		.contentShape(
			RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
		)
	}
}

/// A row of chips over one binding — the segmented choice the screens were
/// hand-building out of the system accent at the call site.
///
///     BSChipPicker(labels: ["All", "Installed", "Imports"], selection: $scope)
///     BSChipPicker(items: modes, selection: $mode, title: { $0.title })
///
/// Horizontally scrollable by default so the row is never truncated; pass
/// `horizontalScroll: false` for a set that fits. Selection goes through
/// `BSChip`, so the haptic and the `.isSelected` trait are already handled.
struct BSChipPicker<Item: Hashable>: View {
	let items: [Item]
	@Binding var selection: Item
	/// Set when `Item` is not `String` — how a chip's title is drawn.
	let title: (Item) -> String
	/// Set when a chip carries a leading symbol; `nil` means no symbols.
	let symbol: ((Item) -> String?)?
	var horizontalScroll: Bool = true

	init(
		items: [Item],
		selection: Binding<Item>,
		horizontalScroll: Bool = true,
		title: @escaping (Item) -> String,
		symbol: ((Item) -> String?)? = nil
	) {
		self.items = items
		self._selection = selection
		self.horizontalScroll = horizontalScroll
		self.title = title
		self.symbol = symbol
	}

	var body: some View {
		if horizontalScroll {
			ScrollView(.horizontal, showsIndicators: false) {
				_row
			}
		} else {
			_row
		}
	}

	private var _row: some View {
		HStack(spacing: 8) {
			ForEach(items, id: \.self) { item in
				BSChip(
					title: title(item),
					symbol: symbol?(item),
					selected: item == selection
				) {
					selection = item
				}
			}
		}
		.padding(.horizontal, 2)
	}
}

extension BSChipPicker where Item == String {
	/// The plain-text case: `BSChipPicker(labels: ["All", "Installed"], …)`.
	init(labels: [String], selection: Binding<String>, horizontalScroll: Bool = true) {
		self.init(
			items: labels,
			selection: selection,
			horizontalScroll: horizontalScroll,
			title: { $0 }
		)
	}
}

// MARK: - Inline alert

/// The sheet's own error row: a `BS.danger`-tinted box, hairline and all, in
/// place of a `UIAlertController.showAlertWithOk` that tears the user out of
/// the sheet they were filling in.
///
///     if let error { BSAlertRow(error.localizedDescription, onDismiss: { self.error = nil }) }
///
/// Defaults to `.error` (danger). `tone:` picks the other three semantic
/// colours; the title, when given, is the eyebrow canon.
struct BSAlertRow: View {
	enum Tone {
		case error, warning, success, info

		var tint: Color {
			switch self {
			case .error: return BS.danger
			case .warning: return BS.warning
			case .success: return BS.success
			case .info: return BS.accent
			}
		}

		var glyph: String {
			switch self {
			case .error: return "exclamationmark.circle.fill"
			case .warning: return "exclamationmark.triangle.fill"
			case .success: return "checkmark.circle.fill"
			case .info: return "info.circle.fill"
			}
		}
	}

	var tone: Tone = .error
	var title: String? = nil
	let message: String
	/// When set, a ✕ is drawn that dismisses the row.
	var onDismiss: (() -> Void)? = nil

	init(
		_ message: String,
		tone: Tone = .error,
		title: String? = nil,
		onDismiss: (() -> Void)? = nil
	) {
		self.message = message
		self.tone = tone
		self.title = title
		self.onDismiss = onDismiss
	}

	var body: some View {
		HStack(alignment: .top, spacing: 10) {
			Image(systemName: tone.glyph)
				.font(.footnote.weight(.semibold))
				.foregroundStyle(tone.tint)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 3) {
				if let title {
					Text(title)
						.font(.footnote.weight(.semibold))
						.textCase(.uppercase)
						.kerning(0.6)
						.foregroundStyle(tone.tint)
				}
				Text(message)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: .infinity, alignment: .leading)
			}

			if let onDismiss {
				Button {
					BSHaptics.tap()
					onDismiss()
				} label: {
					Image(systemName: "xmark")
						.font(.caption2.weight(.bold))
						.foregroundStyle(BSStore.tertiary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(Text(.localized("Dismiss")))
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 10)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(
			RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				.fill(tone.tint.opacity(0.12))
		)
		.overlay(
			RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				.strokeBorder(tone.tint.opacity(0.3), lineWidth: 0.5)
		)
	}
}

// MARK: - Progress

/// The indeterminate Bat spinner: an arc of the accent turning over the same
/// track `BSProgressRing` uses. This is what replaces the bare `ProgressView()`
/// the screens were drawing — one size, Bat's colour, and a reduce-motion
/// fallback that stops it turning. For work with a fraction, `BSProgressRing`
/// in BSStore is still the answer.
struct BSSpinner: View {
	var size: CGFloat = 18
	var lineWidth: CGFloat = 2.4
	var tint: Color = BS.accent

	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@State private var _turning = false

	var body: some View {
		Circle()
			.trim(from: 0, to: 0.72)
			.stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
			.frame(width: size, height: size)
			.rotationEffect(.degrees(_turning ? 360 : 0))
			.animation(
				_reduceMotion
					? nil
					: .linear(duration: 0.9).repeatForever(autoreverses: false),
				value: _turning
			)
			.onAppear { _turning = true }
			.accessibilityLabel(Text(.localized("Loading")))
	}
}

struct BSPrimaryButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.system(.headline, design: .rounded, weight: .semibold))
			.foregroundStyle(BS.onAccent)
			.padding(.vertical, 15)
			.frame(maxWidth: .infinity)
			.background(
				LinearGradient(colors: [BS.accent, BS.accentDeep],
							   startPoint: .topLeading, endPoint: .bottomTrailing),
				in: RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
			)
			.overlay(
				// The lit rim — the one detail that moves a blue slab into the
				// same light as the glass around it.
				LinearGradient(
					colors: [Color.white.opacity(0.22), .clear],
					startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.42)
				)
				.clipShape(RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous))
			)
			.opacity(configuration.isPressed ? 0.82 : 1)
			.scaleEffect(configuration.isPressed ? 0.97 : 1)
			.animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
	}
}

enum BSHaptics {
	static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
	static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
	static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
