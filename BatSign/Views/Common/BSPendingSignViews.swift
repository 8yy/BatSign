//
//  BSPendingSignViews.swift
//  BatSign
//
//  The two surfaces the collect system needs: the tray as a person sees it, and
//  the one question the whole mode exists to ask.
//
//  Both read from `BSPendingSign`, the way the run's strip reads from the run —
//  so the prompt, the tray and the run can never describe three different
//  states of the same thing.
//

import SwiftUI
import CoreData

// MARK: - What is waiting

/// The apps that have arrived and not been signed.
///
/// Shown wherever the apps live, and only while there are any. A run in
/// progress is already saying what it is doing, so this says nothing then: two
/// cards describing one job is one card too many.
struct BSPendingSignStrip: View {
	@ObservedObject private var _pending = BSPendingSign.shared
	@ObservedObject private var _bulk = BSBulkSign.shared

	var body: some View {
		if _pending.count > 0, _bulk.run == nil {
			_card
		}
	}

	private var _card: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 12) {
				ZStack {
					Circle()
						.fill(BS.accent.opacity(0.14))
					Image(systemName: "tray.and.arrow.down.fill")
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(BS.accent)
				}
				.frame(width: 26, height: 26)

				VStack(alignment: .leading, spacing: 2) {
					Text(_headline)
						.font(.subheadline.weight(.semibold))
						.fixedSize(horizontal: false, vertical: true)

					Text(_pending.names)
						.font(.caption)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}

				Spacer(minLength: 8)

				Button {
					BSHaptics.tap()
					_pending.signAll()
				} label: {
					Text("Sign All")
						.font(.caption.weight(.semibold))
						.padding(.horizontal, 14)
						.padding(.vertical, 7)
						.bsGlassCapsule(interactive: true)
				}
				.buttonStyle(.plain)
			}

			HStack(spacing: 10) {
				Text("Nothing is signed until you say so.")
					.font(.caption2)
					.foregroundStyle(.secondary)

				Spacer(minLength: 8)

				Button {
					BSHaptics.tap()
					_pending.clear()
				} label: {
					Text("Clear")
						.font(.caption2.weight(.semibold))
						.foregroundStyle(.secondary)
				}
				.buttonStyle(.plain)
			}
		}
		.padding(14)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsCard(cornerRadius: BS.radiusCard)
		.animation(.snappy(duration: 0.25), value: _pending.items)
	}

	private var _headline: String {
		_pending.count == 1 ? "1 app waiting" : "\(_pending.count) apps waiting"
	}
}

// MARK: - The question

/// The confirmation, attached once to the root view.
///
/// Attached at the root and not to a screen, because an arrival can happen
/// while the person is anywhere — the answer has to be able to find them. It is
/// an alert and not a sheet on purpose: it is one question with two honest
/// answers, and the answer that starts work has to be a deliberate tap.
private struct BSPendingSignPrompt: ViewModifier {
	@ObservedObject private var _pending = BSPendingSign.shared

	func body(content: Content) -> some View {
		content.alert(
			_pending.count == 1 ? "Sign this app?" : "Sign \(_pending.count) apps?",
			isPresented: Binding(
				get: { _pending.isAsking && _pending.count > 0 },
				set: { _pending.isAsking = $0 }
			)
		) {
			Button("Sign All") {
				BSHaptics.tap()
				_pending.signAll()
			}
			Button("Not Yet", role: .cancel) {
				_pending.isAsking = false
			}
		} message: {
			Text(
				_pending.count == 1
					? "\(_pending.names) is ready. Signing starts when you say so."
					: "\(_pending.names) are ready. They sign together, one after another, when you say so."
			)
		}
	}
}

private struct BSImportedAppChoicePrompt: ViewModifier {
	@ObservedObject private var selection = BSTabSelection.shared
	@State private var app: Imported?
	@State private var missingApp = false
	@State private var missingAppID: String?
	@State private var isChoiceSheetInFlight = false
	@State private var acceptedChoiceIDs: Set<String> = []
	@State private var choiceRemovalFailed = false
	// Above the sheet so both confirmed options and unsaved focused edits survive
	// a background/lock dismissal. These drafts do not outlive this root.
	@State private var drafts: [String: BSImportedAppChoiceDraft] = [:]

	func body(content: Content) -> some View {
		content
			.task(id: selection.pendingImportChoiceIDs) {
				presentNext()
			}
			.onChange(of: selection.isImportPresentationReady) { ready in
				if ready { presentNext() } else { suspendPresentation() }
			}
			.onChange(of: selection.isSigningEditorPresented) { presented in
				if presented { suspendPresentation() } else { presentNext() }
			}
			.onChange(of: selection.isImportFilePickerPresented) { presented in
				if presented { suspendPresentation() } else { presentNext() }
			}
			.sheet(item: $app, onDismiss: choiceSheetDidDismiss) { imported in
				BSImportedAppChoiceSheet(
					app: imported,
					draft: draftBinding(for: imported),
					choiceRemovalFailed: $choiceRemovalFailed,
					proceed: { customization in
						guard selection.isImportPresentationReady else { return false }
						guard customization.isValid else { return false }
						let id = imported.uuid ?? ""
						if !acceptedChoiceIDs.contains(id) {
							let accepted = AutoSignManager.shared.enqueueImported(
								uuid: imported.uuid ?? "",
								reason: .autoSign,
								force: true,
								options: customization.signingOptions,
								iconData: customization.iconData
							)
							guard accepted else { return false }
							acceptedChoiceIDs.insert(id)
						}
						guard selection.consumeImportChoice(imported.uuid ?? "") else {
							choiceRemovalFailed = true
							return true // Work was accepted; this is a save failure, not a signing refusal.
						}
						acceptedChoiceIDs.remove(id)
						drafts[imported.uuid ?? ""] = nil
						app = nil
						return true
					},
					notNow: { deferImportChoice(imported) }
				)
				.bsLiquidGlassSheet(onOutsideTap: { deferImportChoice(imported) })
				.interactiveDismissDisabled()
				.onAppear { isChoiceSheetInFlight = true }
			}
			.alert("App unavailable", isPresented: $missingApp) {
				Button("OK", role: .cancel) {
					guard selection.isImportPresentationReady, let id = missingAppID else { return }
					guard selection.consumeImportChoice(id) else {
						missingApp = false
						choiceRemovalFailed = true
						return
					}
					drafts[id] = nil
					missingApp = false
					missingAppID = nil
					presentNext()
				}
			} message: {
				Text("This imported app is no longer in your Library.")
			}
			.alert("Couldn’t save your choice", isPresented: Binding(
				get: { choiceRemovalFailed && app == nil && selection.isImportPresentationReady },
				set: { choiceRemovalFailed = $0 }
			)) {
				Button("OK", role: .cancel) {
					choiceRemovalFailed = false
					presentNext()
				}
			} message: {
				Text("The request is still waiting. Free some storage and try again.")
			}
	}

	private func deferImportChoice(_ imported: Imported) {
		guard selection.isImportPresentationReady else { return }
		guard selection.consumeImportChoice(imported.uuid ?? "") else {
			choiceRemovalFailed = true
			return
		}
		acceptedChoiceIDs.remove(imported.uuid ?? "")
		drafts[imported.uuid ?? ""] = nil
		app = nil
	}

	private func presentNext() {
		guard selection.isImportPresentationReady, !selection.isImportFilePickerPresented,
		      app == nil, !missingApp, !isChoiceSheetInFlight, !selection.isSigningEditorPresented else { return }
		guard let id = selection.pendingImportChoiceIDs.first else {
			// Queue publication happens before the options sheet dismisses. Retry
			// automated news only once this presenter is actually free as well.
			AutoSignManager.shared.presentPendingInstallOutcomeIfPossible()
			return
		}
		let request: NSFetchRequest<Imported> = Imported.fetchRequest()
		request.fetchLimit = 1
		request.predicate = NSPredicate(format: "uuid == %@", id)
		guard let imported = try? Storage.shared.context.fetch(request).first else {
			missingAppID = id
			missingApp = true
			return
		}
		if drafts[id] == nil { drafts[id] = BSImportedAppChoiceDraft(app: imported) }
		// A requested sheet may be cancelled before it reaches the screen (for
		// example by inactivity). Only onAppear can arm the onDismiss barrier.
		app = imported
	}

	private func suspendPresentation() {
		// Clearing presentation is not a user answer. Never dequeue here.
		app = nil
		missingApp = false
		missingAppID = nil
	}

	private func choiceSheetDidDismiss() {
		isChoiceSheetInFlight = false
		presentNext()
	}

	private func draftBinding(for imported: Imported) -> Binding<BSImportedAppChoiceDraft> {
		let id = imported.uuid ?? ""
		return Binding(
			get: { drafts[id] ?? BSImportedAppChoiceDraft(app: imported) },
			set: { drafts[id] = $0 }
		)
	}
}

private struct BSImportedAppChoiceDraft {
	var customization: BSInstallCustomization
	var focusedCustomization: BSInstallCustomization?
	var editingField: BSInstallCustomizationField?

	mutating func updateFocusedCustomization(_ updated: BSInstallCustomization?) {
		focusedCustomization = updated
		if updated == nil { editingField = nil }
	}

	init(app: Imported) {
		let saved = UserDefaults.standard.data(forKey: "BatSign.importCustomization.\(app.uuid ?? "")")
			.flatMap { try? JSONDecoder().decode(BSInstallCustomization.self, from: $0) }
		customization = saved ?? BSInstallCustomization(
			name: app.name ?? "Imported App", bundleIdentifier: app.identifier ?? ""
		)
	}
}

private struct BSImportedAppChoiceSheet: View {
	let app: Imported
	let proceed: (BSInstallCustomization) -> Bool
	let notNow: () -> Void
	@Binding var draft: BSImportedAppChoiceDraft
	@Binding var choiceRemovalFailed: Bool
	@ObservedObject private var selection = BSTabSelection.shared
	@State private var editingField: BSInstallCustomizationField?
	@State private var signingRefused = false

	private var customization: BSInstallCustomization { draft.customization }

	init(app: Imported, draft: Binding<BSImportedAppChoiceDraft>, choiceRemovalFailed: Binding<Bool>, proceed: @escaping (BSInstallCustomization) -> Bool, notNow: @escaping () -> Void) {
		self.app = app
		_draft = draft
		_choiceRemovalFailed = choiceRemovalFailed
		self.proceed = proceed
		self.notNow = notNow
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 12) {
					BSInstallOptionsSummary(
						customization: customization,
						subtitle: "Applied when you tap Proceed",
						onEdit: {
							draft.focusedCustomization = nil
							draft.editingField = $0
							editingField = $0
						}
					)

					Button {
						BSHaptics.tap()
						if !proceed(customization) { signingRefused = true }
					} label: {
						Text("Proceed")
							.font(.body.weight(.medium))
							.frame(maxWidth: .infinity, minHeight: BS.controlHeight)
					}
					.buttonStyle(.plain)
					.foregroundStyle(customization.isValid ? BS.onSurface : Color.secondary)
					.disabled(!customization.isValid)
					.accessibilityHint("Signs this imported app with the options above.")

					Button("Not Now", action: notNow)
						.frame(maxWidth: .infinity, minHeight: BS.controlHeight)
				}
				.padding(.horizontal, 16)
				.padding(.top, 8)
				.padding(.bottom, 16)
				.bsFittedSheetContent()
			}
			.bsScreen()
			.navigationTitle("Install Options")
			.navigationBarTitleDisplayMode(.inline)
			.sheet(item: $editingField) { field in
				BSInstallCustomizationView(
					field: field,
					initialCustomization: draft.focusedCustomization ?? customization,
					onDraftChange: { draft.updateFocusedCustomization($0) }
				) { updated in
					draft.customization = updated
					draft.focusedCustomization = nil
					draft.editingField = nil
					if let id = app.uuid, let data = try? JSONEncoder().encode(updated) {
						UserDefaults.standard.set(data, forKey: "BatSign.importCustomization.\(id)")
					}
				}
				.bsLiquidGlassSheet(onOutsideTap: {
					draft.updateFocusedCustomization(nil)
					editingField = nil
				})
				.interactiveDismissDisabled()
			}
			.alert("Couldn’t save your choice", isPresented: $choiceRemovalFailed) {
				Button("OK", role: .cancel) { }
			} message: {
				Text("The request is still waiting. Free some storage and try again. Already accepted signing continues without interruption.")
			}
			.alert("Couldn’t start signing", isPresented: $signingRefused) {
				Button("OK", role: .cancel) { }
			} message: {
				Text("Check the app and selected certificate, then try again. Your install options are kept here.")
			}
		}
		.bsFittedSheet()
		.onAppear {
			// A resumed focused editor belongs on top of this sheet, not beside it.
			if selection.isImportPresentationReady { editingField = draft.editingField }
		}
	}
}

extension View {
	/// Ask before signing anything that has arrived.
	func bsPendingSignPrompt() -> some View {
		modifier(BSPendingSignPrompt())
	}

	func bsImportedAppChoicePrompt() -> some View {
		modifier(BSImportedAppChoicePrompt())
	}
}
