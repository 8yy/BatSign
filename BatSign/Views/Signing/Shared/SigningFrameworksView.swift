//
//  SigningFrameworksView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// The app's `Frameworks` and `PlugIns` folders, each entry toggled against
/// the `removeFiles` list — on means kept, off means stripped at sign time.
///
/// Nothing about the listing changed: `_listFrameworksAndPlugins` still reads
/// the two directories off the app's own bundle and the rows still drive
/// `SigningToggleCellView`. With `options == nil` the cards are disabled, the
/// way the old `Group.disabled` made them.
struct SigningFrameworksView: View {
	@State private var _frameworks: [String] = []
	@State private var _plugins: [String] = []

	private let _frameworksPath: String = .localized("Frameworks")
	private let _pluginsPath: String = .localized("PlugIns")

	var app: AppInfoPresentable
	@Binding var options: Options?

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				if !_frameworks.isEmpty {
					_fileSection(title: _frameworksPath, files: _frameworks)
				}

				if !_plugins.isEmpty {
					_fileSection(title: _pluginsPath, files: _plugins)
				}

				if _frameworks.isEmpty, _plugins.isEmpty {
					_emptyBlock(
						icon: "puzzle.piece.extension",
						message: .localized("No Frameworks or PlugIns Found.")
					)
				}
			}
			.padding(.horizontal, 16)
			.padding(.top, 14)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.bsScreen()
		.navigationTitle(.localized("Frameworks & PlugIns"))
		.onAppear(perform: _listFrameworksAndPlugins)
	}
}

// MARK: - Extension: View
extension SigningFrameworksView {
	/// One folder's worth of entries as an eyebrow plus a card.
	@ViewBuilder
	private func _fileSection(title: String, files: [String]) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: title)
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				ForEach(Array(files.enumerated()), id: \.element) { index, file in
					if index > 0 {
						_hairline()
					}
					SigningToggleCellView(
						title: "\(title)/\(file)",
						options: $options,
						arrayKeyPath: \.removeFiles
					)
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
			.disabled(options == nil)
		}
	}

	/// The editorial empty block — on the ground, not a system placeholder.
	@ViewBuilder
	private func _emptyBlock(icon: String, message: String) -> some View {
		VStack(spacing: 12) {
			Image(systemName: icon)
				.font(.system(size: 34, weight: .regular))
				.foregroundStyle(BSStore.tertiary)
				.accessibilityHidden(true)
			Text(verbatim: message)
				.font(.system(.title3, design: .rounded).weight(.bold))
				.multilineTextAlignment(.center)
			Text(.localized("This app ships without any injectable bundles."))
				.font(.system(size: 14))
				.foregroundStyle(BSStore.secondary)
				.multilineTextAlignment(.center)
				.padding(.horizontal, 24)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 48)
		.accessibilityElement(children: .combine)
	}

	/// Half-point hairline between toggle rows — not a `Divider`.
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}

	private func _listFrameworksAndPlugins() {
		guard let path = Storage.shared.getAppDirectory(for: app) else { return }

		_frameworks = _listFiles(at: path.appendingPathComponent(_frameworksPath))
		_plugins = _listFiles(at: path.appendingPathComponent(_pluginsPath))
	}

	private func _listFiles(at path: URL) -> [String] {
		(try? FileManager.default.contentsOfDirectory(atPath: path.path)) ?? []
	}
}
