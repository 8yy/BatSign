//
//  SigningTweaksView.swift
//  BatSign
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// Injection settings, the chosen files, the managed library and the vault —
/// the four things that decide what gets loaded into the binary.
///
/// Pure presentation rewrite. `_toggleManagedTweak` and
/// `_applyAutomaticManagedTweaks` still read and write `injectionFiles` and
/// `injectionFileConfigurations` exactly as they did, the picker rows still
/// bind `injectPath` / `injectFolder`, the importer still stores its picked
/// files, and the `+` still opens it. What changed is that the four
/// section headers are now four Bat eyebrow + card groups, the stock picker
/// styles are menu rows in the same shape `SigningOptionsContent` draws, and
/// the two bare green/blue state marks are `BS.success : BS.accent`.
struct SigningTweaksView: View {
	@State private var _isAddingPresenting = false
	@StateObject private var _libraryStore = TweakLibraryStore.shared

	@Binding var options: Options

	// MARK: Body
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 20) {
				_injectionSection()
				_filesSection()
				_librarySection()
				_vaultSection()
			}
			.padding(.horizontal, 16)
			.padding(.top, 14)
			.padding(.bottom, 20)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.bsScreen()
		.navigationTitle(.localized("Tweaks"))
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				BSCornerButton(glyph: .plus, label: .localized("Add Tweak File")) {
					_isAddingPresenting = true
				}
			}
		}
		.sheet(isPresented: $_isAddingPresenting) {
			FileImporterRepresentableView(
					allowedContentTypes: [.dylib, .deb, .framework, .tweakBundle, .appExtension],
				allowsMultipleSelection: true,
				onDocumentsPicked: { urls in
					guard !urls.isEmpty else { return }

					for url in urls {
						FileManager.default.moveAndStore(url, with: "BatSignTweak") { url in
							options.injectionFiles.append(url)
						}
					}
				}
			)
			.ignoresSafeArea()
		}
		.animation(.smooth, value: options.injectionFiles)
		.onAppear { _applyAutomaticManagedTweaks() }
		.onChange(of: options.appIdentifier) { _ in _applyAutomaticManagedTweaks() }
	}
}

// MARK: - Extension: View
extension SigningTweaksView {
	// MARK: Sections

	/// Where injected code lands, and whether extensions come along.
	@ViewBuilder
	private func _injectionSection() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Injection"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				_pickerRow(
					.localized("Injection Path"),
					systemImage: "doc.badge.gearshape",
					selection: $options.injectPath,
					values: Options.InjectPath.allCases
				)

				_hairline()

				_pickerRow(
					.localized("Injection Folder"),
					systemImage: "folder.badge.gearshape",
					selection: $options.injectFolder,
					values: Options.InjectFolder.allCases
				)

				_hairline()

				_toggleRow(
					.localized("Inject into Extensions"),
					subtitle: .localized("Injects tweaks into app extensions and plug-ins."),
					systemImage: "syringe",
					isOn: $options.injectIntoExtensions
				)
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	/// The files this job will carry, each removable. The row used to rely on
	/// a `List` swipe; in a card the trash is on the row and in its context
	/// menu, and the delete still runs `FileManager.deleteStored` and drops
	/// the URL from `injectionFiles`.
	@ViewBuilder
	private func _filesSection() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(
				title: .localized("Tweaks"),
				trailing: options.injectionFiles.isEmpty
					? nil
					: String(options.injectionFiles.count)
			)
			.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				if options.injectionFiles.isEmpty {
					_emptyBlock(
						icon: "shippingbox",
						message: .localized("No files chosen.")
					)
				} else {
					ForEach(Array(options.injectionFiles.enumerated()), id: \.element.absoluteString) { index, tweak in
						if index > 0 {
							_hairline()
						}
						_file(tweak: tweak)
					}
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)
		}
	}

	/// The managed library: one row per enabled tweak with a chosen version,
	/// adding or dropping every one of its component files at once.
	@ViewBuilder
	private func _librarySection() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Managed Tweak Library"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				let managed = _libraryStore.tweaks.filter { $0.isEnabled && $0.selectedVersion != nil }

				if _libraryStore.tweaks.isEmpty {
					_emptyBlock(
						icon: "puzzle.piece.extension",
						message: .localized("Your managed library is empty. Add and organize files in Settings → Tweak Vault.")
					)
				} else if managed.isEmpty {
					_emptyBlock(
						icon: "puzzle.piece.extension",
						message: .localized("No managed tweak is enabled with a version chosen.")
					)
				} else {
					ForEach(Array(managed.enumerated()), id: \.element.id) { index, tweak in
						let urls = _libraryStore.fileURLs(for: tweak)
						let isIncluded = !urls.isEmpty && urls.allSatisfy { url in options.injectionFiles.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) }
						if index > 0 {
							_hairline()
						}
						Button { _toggleManagedTweak(tweak) } label: {
							HStack(spacing: 12) {
								Image(systemName: isIncluded ? "checkmark.circle.fill" : "plus.circle")
									.font(.system(size: 17, weight: .semibold))
									.foregroundStyle(isIncluded ? BS.success : BS.accent)
									.frame(width: 42, height: 42)
									.background(
										(isIncluded ? BS.success : BS.accent).opacity(0.12),
										in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
									)
									.accessibilityHidden(true)

								VStack(alignment: .leading, spacing: 2) {
									Text(tweak.name)
										.font(.subheadline.weight(.semibold))
										.foregroundStyle(.primary)
										.lineLimit(1)
									Text("\(tweak.selectedVersion?.label ?? "No version") · \(tweak.selectedVersion?.enabledComponents.count ?? 0) enabled components")
										.font(.caption)
										.foregroundStyle(.secondary)
										.lineLimit(1)
								}

							Spacer(minLength: 8)
						}
						.padding(.horizontal, 16)
						.padding(.vertical, 12)
						.frame(maxWidth: .infinity, alignment: .leading)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityLabel(tweak.name)
						.accessibilityValue(isIncluded ? .localized("Included") : .localized("Not Included"))
						.accessibilityHint(.localized("Adds or removes this tweak from the signing job."))
					}
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)

			Text(.localized("Managed entries add their enabled files to this signing job and retain their library settings."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
				.accessibilityLabel(.localized("Managed entries add their enabled files to this signing job and retain their library settings."))
		}
	}

	/// One-tap picks from the vault.
	@ViewBuilder
	private func _vaultSection() -> some View {
		VStack(alignment: .leading, spacing: 8) {
			BSSectionHeader(title: .localized("Tweak Vault"))
				.accessibilityAddTraits(.isHeader)

			VStack(spacing: 0) {
				let vault = TweakVaultView.vaultFiles()
				if vault.isEmpty {
					_emptyBlock(
						icon: "folder",
						message: .localized("Save your favorite tweaks in Settings → Tweak Vault for one-tap access here.")
					)
				} else {
					ForEach(Array(vault.enumerated()), id: \.element.absoluteString) { index, file in
						if index > 0 {
							_hairline()
						}
						let isIncluded = options.injectionFiles.contains(where: { $0 == file })
						Button {
							BSHaptics.tap()
							if isIncluded {
								if let index = options.injectionFiles.firstIndex(where: { $0 == file }) {
									options.injectionFiles.remove(at: index)
								}
							} else {
								options.injectionFiles.append(file)
							}
						} label: {
							HStack(spacing: 12) {
								Image(systemName: isIncluded ? "checkmark.circle.fill" : "plus.circle")
									.font(.system(size: 17, weight: .semibold))
									.foregroundStyle(isIncluded ? BS.success : BS.accent)
									.frame(width: 42, height: 42)
									.background(
										(isIncluded ? BS.success : BS.accent).opacity(0.12),
										in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
									)
									.accessibilityHidden(true)

								Text(file.lastPathComponent)
									.font(.subheadline.weight(.semibold))
									.foregroundStyle(.primary)
									.lineLimit(2)
									.multilineTextAlignment(.leading)

								Spacer(minLength: 8)
							}
							.padding(.horizontal, 16)
							.padding(.vertical, 12)
							.frame(maxWidth: .infinity, alignment: .leading)
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						.accessibilityLabel(file.lastPathComponent)
						.accessibilityValue(isIncluded ? .localized("Included") : .localized("Not Included"))
						.accessibilityHint(.localized("Adds or removes this tweak from the signing job."))
					}
				}
			}
			.bsCard(cornerRadius: BS.radiusCard)

			Text(.localized("One tap adds or removes a vault tweak from this signing."))
				.font(.caption)
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 4)
				.accessibilityLabel(.localized("One tap adds or removes a vault tweak from this signing."))
		}
	}

	// MARK: Rows

	/// The generic card row: icon well, title, optional subtitle, trailing
	/// control — the same object `SigningOptionsContent` builds its rows from.
	@ViewBuilder
	private func _row(
		icon: String,
		title: String,
		subtitle: String? = nil,
		accessibilityHint hint: String? = nil,
		@ViewBuilder trailing: () -> some View
	) -> some View {
		HStack(spacing: 12) {
			Image(systemName: icon)
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
				if let subtitle {
					Text(subtitle)
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			Spacer(minLength: 8)

			trailing()
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .contain)
		.accessibilityHint(hint ?? "")
	}

	/// Menu-based picker showing the current value — never a stock `Picker`
	/// style; the screens draw their own menu rows throughout.
	@ViewBuilder
	private func _pickerRow<SelectionValue: Hashable, T: Hashable & LocalizedDescribable>(
		_ title: String,
		systemImage: String,
		selection: Binding<SelectionValue>,
		values: [T]
	) -> some View {
		let selected = values.first(where: { ($0 as? SelectionValue) == selection.wrappedValue })

		_row(
			icon: systemImage,
			title: title,
			accessibilityHint: .localized("Changes %@.").replacingOccurrences(of: "%@", with: title)
		) {
			Menu {
				Picker(selection: selection) {
					ForEach(values, id: \.self) { value in
						Text(value.localizedDescription).tag(value)
					}
				} label: {
					Text(title)
				}
			} label: {
				HStack(spacing: 5) {
					Text(selected?.localizedDescription ?? "")
						.font(.subheadline)
						.foregroundStyle(.secondary)
					Image(systemName: "chevron.up.chevron.down")
						.font(.system(size: 11, weight: .bold))
						.foregroundStyle(.secondary)
				}
			}
			.accessibilityLabel(title)
			.accessibilityValue(selected?.localizedDescription ?? "")
		}
	}

	@ViewBuilder
	private func _toggleRow(
		_ title: String,
		subtitle: String,
		systemImage: String,
		isOn: Binding<Bool>
	) -> some View {
		_row(
			icon: systemImage,
			title: title,
			subtitle: subtitle
		) {
			Toggle(title, isOn: isOn)
				.labelsHidden()
				.tint(BS.accent)
				.accessibilityLabel(title)
				.accessibilityValue(isOn.wrappedValue ? .localized("On") : .localized("Off"))
		}
	}

	/// The editorial empty block: straight on the card, no pane, no system
	/// placeholder.
	@ViewBuilder
	private func _emptyBlock(icon: String, message: String) -> some View {
		VStack(spacing: 8) {
			Image(systemName: icon)
				.font(.system(size: 22, weight: .regular))
				.foregroundStyle(BSStore.tertiary)
				.accessibilityHidden(true)
			Text(verbatim: message)
				.font(.caption)
				.foregroundStyle(BSStore.secondary)
				.multilineTextAlignment(.center)
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, 18)
		.padding(.horizontal, 16)
		.accessibilityElement(children: .combine)
	}

	/// Rows inside a card are separated by a half-point hairline, not by the
	/// system's full-weight `Divider`.
	private func _hairline() -> some View {
		Rectangle()
			.fill(BS.strokeSoft.opacity(0.5))
			.frame(height: 0.5)
			.padding(.leading, 70)
			.padding(.trailing, 16)
	}
}

// MARK: - Extension: View (logic)
extension SigningTweaksView {
	private func _configurationKey(for url: URL) -> String {
		url.standardizedFileURL.absoluteString
	}

	private func _toggleManagedTweak(_ tweak: ManagedTweak) {
		guard let version = tweak.selectedVersion else { return }
		let components = version.enabledComponents
		let urls = components.compactMap { _libraryStore.fileURL(for: tweak.id, version: version, component: $0) }
		guard !urls.isEmpty else { return }
		let allIncluded = urls.allSatisfy { url in options.injectionFiles.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) }
		var configurations = options.injectionFileConfigurations ?? [:]
		if allIncluded {
			options.injectionFiles.removeAll { selected in urls.contains(where: { $0.standardizedFileURL == selected.standardizedFileURL }) }
			for url in urls { configurations.removeValue(forKey: _configurationKey(for: url)) }
		} else {
			for component in components {
				guard let url = _libraryStore.fileURL(for: tweak.id, version: version, component: component) else { continue }
				if !options.injectionFiles.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
					options.injectionFiles.append(url)
				}
				configurations[_configurationKey(for: url)] = component.configuration ?? tweak.configuration
			}
		}
		options.injectionFileConfigurations = configurations
		BSHaptics.tap()
	}

		/// Apply opt-in default tweaks only when their persisted app-target rule allows
		/// this signing target. Allow/exclusion rules fail closed until identity exists.
	private func _applyAutomaticManagedTweaks() {
		for tweak in _libraryStore.tweaks where tweak.isEnabled && tweak.injectByDefault {
				guard tweak.permitsAutomaticInjection(for: options.appIdentifier) else { continue }
				guard let version = tweak.selectedVersion else { continue }
				let components = version.enabledComponents
				var configurations = options.injectionFileConfigurations ?? [:]
				for component in components {
					guard let url = _libraryStore.fileURL(for: tweak.id, version: version, component: component) else { continue }
					if !options.injectionFiles.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
					options.injectionFiles.append(url)
				}
				configurations[_configurationKey(for: url)] = component.configuration ?? tweak.configuration
			}
			options.injectionFileConfigurations = configurations
		}
	}

		private func _symbol(for url: URL) -> String {
			switch url.pathExtension.lowercased() {
			case "deb": return "shippingbox"
			case "dylib": return "cpu"
			case "framework": return "shippingbox.and.arrow.backward"
			case "bundle": return "folder.badge.gearshape"
			case "appex": return "app.badge"
			default: return "doc"
			}
		}

	@ViewBuilder
	private func _file(tweak: URL) -> some View {
		HStack(spacing: 12) {
			Image(systemName: _symbol(for: tweak))
				.font(.system(size: 17, weight: .semibold))
				.foregroundStyle(BS.accent)
				.frame(width: 42, height: 42)
				.background(
					BS.accent.opacity(0.12),
					in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous)
				)
				.accessibilityHidden(true)

			Text(tweak.lastPathComponent)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(2)
				.multilineTextAlignment(.leading)

			Spacer(minLength: 8)

			Button(role: .destructive) {
				BSHaptics.error()
				_delete(tweak)
			} label: {
				Image(systemName: "trash")
					.font(.system(size: 15, weight: .semibold))
					.foregroundStyle(BS.danger)
					.frame(width: 34, height: 34)
					.background(BS.danger.opacity(0.12), in: Circle())
			}
			.buttonStyle(.plain)
			.accessibilityLabel(.localized("Delete"))
			.accessibilityValue(tweak.lastPathComponent)
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 12)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.contextMenu {
			_fileActions(tweak: tweak)
		}
		.accessibilityElement(children: .contain)
	}

	@ViewBuilder
	private func _fileActions(tweak: URL) -> some View {
		Button(role: .destructive) {
			_delete(tweak)
		} label: {
			Label(.localized("Delete"), systemImage: "trash")
		}
	}

	/// Removal, unchanged: the stored copy goes, the URL leaves the job.
	private func _delete(_ tweak: URL) {
		FileManager.default.deleteStored(tweak) { url in
			if let index = options.injectionFiles.firstIndex(where: { $0 == url }) {
				options.injectionFiles.remove(at: index)
			}
		}
	}
}
