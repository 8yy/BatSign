//
//  BSDesign.swift — shared visual tokens and controls.
//
//  Opaque neutral surfaces: screen -> card -> input/elevated card.
//  primary/secondary/tertiary are readable text; accentText is a neutral-surface
//  link color, while accent/accentDeep are fills for white onAccent labels.
//  Status text and status Fill roles are separate. Raw user tint storage is
//  unchanged; dynamic UIKit providers derive accessible display shades.
//  controlStroke identifies controls; strokeSoft is a decorative separator.
//  Glass accessibility and the five app presets are centralized in BSSurface.
//  Design only: no signing, installing, downloading or model-data changes.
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
	/// Fill role: white labels retain at least 4.5:1; raw stored hex stays intact.
	static var accent: Color { BSAppearancePalette.accentFill() }
	static var accentDeep: Color { BSAppearancePalette.accentDeep() }
	/// Text/link role, resolved separately from the white-label fill.
	static var accentText: Color { BSAppearancePalette.accentText() }
	static let defaultTintHex = BSAppearancePalette.defaultTintHex
	static func accentUIColor(for hex: String?) -> UIColor { BSAppearancePalette.accentUIColor(for: hex) }
	static func accentTextUIColor(for hex: String?) -> UIColor { BSAppearancePalette.accentTextUIColor(for: hex) }
	static let onAccent = Color.white

	static let primary = BSAppearancePalette.color(light: 0x000000, dark: 0xFFFFFF)
	static let secondary = BSAppearancePalette.color(light: 0x444444, dark: 0xC7C7C7, highLight: 0x262626, highDark: 0xE6E6E6)
	static let tertiary = BSAppearancePalette.color(light: 0x595959, dark: 0xB5B5B5, highLight: 0x343434, highDark: 0xD9D9D9)
	static let onSurface = primary
	static let tabTint = primary

	/// Status text is readable on neutral surfaces; use the Fill roles under white labels.
	static let success = BSAppearancePalette.color(light: 0x176336, dark: 0x72DEA0, highLight: 0x0B4D26, highDark: 0xA2F3C2)
	static let warning = BSAppearancePalette.color(light: 0x785000, dark: 0xFFD080, highLight: 0x593A00, highDark: 0xFFE2AD)
	static let danger = BSAppearancePalette.color(light: 0xB42332, dark: 0xFF9BA6, highLight: 0x8C1322, highDark: 0xFFC3CA)
	static let successFill = BSAppearancePalette.color(light: 0x176336, dark: 0x176336, highLight: 0x0B4D26, highDark: 0x0B4D26)
	static let warningFill = BSAppearancePalette.color(light: 0x785000, dark: 0x785000, highLight: 0x593A00, highDark: 0x593A00)
	static let dangerFill = BSAppearancePalette.color(light: 0xB42332, dark: 0xB42332, highLight: 0x8C1322, highDark: 0x8C1322)

	/// Essential boundaries are opaque; decorative dividers intentionally remain quiet.
	static let controlStroke = BSAppearancePalette.color(light: 0x808080, dark: 0x989898, highLight: 0x444444, highDark: 0xD9D9D9)
	static let stroke = controlStroke
	static let strokeSoft = BSAppearancePalette.color(light: 0xDDDDDD, dark: 0x434343, highLight: 0x808080, highDark: 0x989898)
	static let cardFill = BSAppearancePalette.color(light: 0xFFFFFF, dark: BSAppearancePalette.darkCardHex)
	static let cardFillFaded = cardFill
	static var chipFill: Color { BSAppearancePalette.elevatedCard() }
	static let screen = BSAppearancePalette.color(light: 0xFFFFFF, dark: 0x000000)
	/// Grouped forms still separate white rows from the surrounding canvas.
	static let groupedScreen = BSAppearancePalette.color(light: 0xF2F2F2, dark: 0x000000)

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
			let hairline: CGFloat = 1
			let fill = BS.cardFill
			let stroke = BS.controlStroke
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
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.dismiss) private var dismiss
	@AppStorage(BSSurface.levelKey) private var storedLevel = BSGlassLevel.standard.rawValue
	var onOutsideTap: (() -> Void)?

	private var level: BSGlassLevel { BSGlassLevel(rawValue: storedLevel) ?? .standard }
	private var opaque: Bool { reduceTransparency || contrast == .increased || level == .fullyTinted }

	@ViewBuilder
	private var sheetSurface: some View {
		Group {
			if opaque {
				BS.cardFill
			} else {
				Rectangle().fill(BSSurface.material(at: level))
					.overlay(BSSurface.glassFill(at: level))
			}
		}
		.overlay {
			if contrast == .increased {
				RoundedRectangle(cornerRadius: 28, style: .continuous)
					.strokeBorder(BS.controlStroke, lineWidth: 1.5)
					.allowsHitTesting(false)
			}
		}
	}

	private func outsideTapContent(_ content: Content) -> some View {
		content.background {
			BSOutsideTapSheetBridge(onOutsideTap: onOutsideTap, dismiss: { dismiss() })
				.frame(width: 0, height: 0)
				.allowsHitTesting(false)
		}
	}

	@ViewBuilder
	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			// Keep the system sheet material and corner treatment on Liquid Glass systems.
			outsideTapContent(content)
				.environment(\.bsIsSheet, true)
				.scrollContentBackground(.hidden)
				.presentationDragIndicator(.visible)
		} else if #available(iOS 16.4, *) {
			outsideTapContent(content)
				.environment(\.bsIsSheet, true)
				.scrollContentBackground(.hidden)
				.toolbarBackground(.hidden, for: .navigationBar)
				.presentationBackground { sheetSurface }
				.presentationCornerRadius(28)
				.presentationDragIndicator(.visible)
		} else {
			outsideTapContent(content)
				.environment(\.bsIsSheet, true)
				.background { sheetSurface.ignoresSafeArea() }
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
	/// Centralizes the app preset, opaque accessibility fallback and essential
	/// interactive boundary in BSSurface.
	@ViewBuilder
	func bsGlass(cornerRadius: CGFloat = BS.radiusCard, interactive: Bool = false) -> some View {
		bsGlassPanel(cornerRadius: cornerRadius, interactive: interactive)
	}

	/// The same glass, cut as a circle — the shape every top-corner control on
	/// the storefront uses.
	@ViewBuilder
	func bsGlassCircle(interactive: Bool = false) -> some View {
		modifier(BSAccessibleGlassModifier(shape: Circle(), interactive: interactive))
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
		.modifier(BSCardBoundaryModifier(cornerRadius: cornerRadius))
	}

	/// The canonical search field's surface: 12/10 padding on shared native
	/// glass at a 14 corner, with opaque accessibility fallbacks and the same
	/// input rules (no autocap, no autocorrect) everywhere.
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
			.bsGlassPanel(cornerRadius: cornerRadius, interactive: true)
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
				.foregroundStyle(BS.secondary)
				.kerning(0.6)
			Spacer()
			if let trailing {
				Text(trailing)
					.font(.footnote.weight(.semibold))
					.textCase(.uppercase)
					.foregroundStyle(BS.tertiary)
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

			TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundColor(BS.tertiary))
				.foregroundStyle(BS.primary)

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

/// Actionable chips use native glass where available and mark selection with a checkmark.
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

	private var usesNativeGlass: Bool {
		if #available(iOS 26.0, *) { return action != nil }
		return false
	}

	private var _label: some View {
		let label = HStack(spacing: 6) {
			if usesNativeGlass && selected {
				Image(systemName: "checkmark")
					.font(.caption.weight(.semibold))
					.accessibilityHidden(true)
			}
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
		.frame(minHeight: usesNativeGlass ? BS.controlHeight : 34)
		let shape = RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
		return Group {
			if usesNativeGlass {
				label.foregroundStyle(BS.onSurface)
					.modifier(BSAccessibleGlassModifier(shape: shape, interactive: true))
			} else {
				label.foregroundStyle(selected ? BS.onAccent : BSStore.secondary)
					.background(shape.fill(selected ? BS.accent : BS.chipFill))
					.overlay {
						if action != nil {
							shape.strokeBorder(BS.controlStroke, lineWidth: 1).allowsHitTesting(false)
						}
					}
			}
		}
		.contentShape(shape)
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
			case .info: return BS.accentText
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
					.foregroundStyle(BS.secondary)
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
				.fill(BS.cardFill)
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
	var tint: Color = BS.accentText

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
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.colorSchemeContrast) private var contrast

	func makeBody(configuration: Configuration) -> some View {
		let shape = RoundedRectangle(cornerRadius: BS.radiusControl, style: .continuous)
		let label = configuration.label
			.font(.system(.headline, design: .rounded, weight: .semibold))
			.padding(.vertical, 15)
			.frame(maxWidth: .infinity)

		return Group {
			if #available(iOS 26.0, *) {
				label
					.foregroundStyle(BS.onSurface)
					.modifier(BSAccessibleGlassModifier(shape: shape, interactive: true))
			} else {
				label
					.foregroundStyle(BS.onAccent)
					.background(configuration.isPressed ? BS.accentDeep : BS.accent, in: shape)
					.overlay {
						if contrast == .increased {
							shape.strokeBorder(BS.controlStroke, lineWidth: 1.5)
								.allowsHitTesting(false)
						}
					}
			}
		}
		.scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
		.animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
	}
}

enum BSHaptics {
	static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
	static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
	static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}
