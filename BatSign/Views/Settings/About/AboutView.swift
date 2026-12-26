//
//  AboutView.swift
//  BatSign
//
//  What BatSign is, who made it, and where it lives. Nothing on this screen
//  points anywhere else: the app is its own thing, and the about page is the
//  one place that should read that way.
//

import SwiftUI
import NimbleViews
import UIKit

struct AboutView: View {
	@State private var copiedRepository = false
	@State private var copiedHandle = false

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.sectionGap) {
				_hero()
				_linksCard()
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("About BatSign"))
	}
}

// MARK: - Cards
private extension AboutView {
	/// The one block on this screen that is deliberately not a card: the app
	/// introduces itself straight on the screen's own ground, the way the
	/// Sources and Today screens let their headers breathe.
	@ViewBuilder
	func _hero() -> some View {
		VStack(spacing: 14) {
				Image("BatSignLogo")
					.resizable()
					.scaledToFit()
					.frame(width: 104, height: 104)
					.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
			.accessibilityLabel("BatSign app icon")

				Text(verbatim: "BatSign")
				.font(.largeTitle.weight(.bold))
					.foregroundStyle(BS.onSurface)
				.accessibilityAddTraits(.isHeader)

			Text(.localized("Your on-device app signing workspace"))
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)

			HStack(spacing: 4) {
				Text(.localized("Version"))
				Text(Bundle.main.version)
			}
			.font(.footnote.monospacedDigit())
			.foregroundStyle(.secondary)
		}
		.padding(.vertical, 20)
		.frame(maxWidth: .infinity)
	}

	@ViewBuilder
	func _linksCard() -> some View {
		VStack(alignment: .leading, spacing: WSSpacing.sm) {
			BSSectionHeader(title: .localized("Developer"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_copyRow(
					glyph: .bat,
					tint: BS.accent,
					title: Text(verbatim: "@ihateios"),
					subtitle: copiedHandle
						? .localized("Copied to Clipboard")
						: .localized("Made By @ihateios — tap to copy"),
					isCopied: copiedHandle
				) {
					UIPasteboard.general.string = "@ihateios"
					UIImpactFeedbackGenerator(style: .light).impactOccurred()
					copiedHandle = true
					DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
						copiedHandle = false
					}
				}
				.accessibilityHint(.localized("Copies the developer's handle"))
				.accessibilityValue(copiedHandle
									? .localized("Copied to Clipboard")
									: .localized("Copies the developer's handle"))

				_Divider()

				_copyRow(
					glyph: .link,
					tint: Color(bsHex: 0x5F7A91),
					title: Text(.localized("BatSign on GitHub")),
					subtitle: copiedRepository
						? .localized("Copied to Clipboard")
						: "github.com/8yy/BatSign",
					isCopied: copiedRepository
				) {
					UIPasteboard.general.string = "https://github.com/8yy/BatSign"
					UIImpactFeedbackGenerator(style: .light).impactOccurred()
					copiedRepository = true
					DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
						copiedRepository = false
					}
				}
				.accessibilityHint(.localized("Copies the BatSign repository address"))
				.accessibilityValue(copiedRepository
									? .localized("Copied to Clipboard")
									: .localized("Copies the BatSign repository address"))
			}
			.bsCard()

				Text(.localized("BatSign is a private project."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
		}
	}

}

// MARK: - Rows
private extension AboutView {
	/// One tap-to-copy row. The copy feedback lives in the subtitle and the
	/// trailing mark, so the row never reflows when the clipboard takes it.
	@ViewBuilder
	func _copyRow(
		glyph: BSGlyph,
		tint: Color,
		title: Text,
		subtitle: String,
		isCopied: Bool,
		action: @escaping () -> Void
	) -> some View {
		Button {
			action()
		} label: {
			HStack(spacing: 12) {
				BSIconTile(glyph: glyph, tint: tint, size: 42)
					.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 3) {
					title
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)

					Text(subtitle)
						.font(.footnote)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}

				Spacer(minLength: 8)

				if isCopied {
					Image(systemName: "checkmark.circle.fill")
						.foregroundStyle(BS.success)
						.accessibilityLabel(.localized("Copied to Clipboard"))
				} else {
					Image(systemName: "doc.on.doc")
						.font(.footnote.weight(.semibold))
						.foregroundStyle(.tertiary)
						.accessibilityHidden(true)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.animation(.smooth, value: isCopied)
	}

	func _Divider() -> some View {
		Divider()
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}
}
