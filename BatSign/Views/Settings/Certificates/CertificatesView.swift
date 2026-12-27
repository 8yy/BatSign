//
//  CertificatesView.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import CoreData

// MARK: - View
struct CertificatesView: View {
	@AppStorage("BatSign.selectedCert") private var _storedSelectedCert: Int = 0
	
	@State private var _isAddingPresenting = false
	@State private var _isRenamingPresenting = false
	@State private var _isSelectedInfoPresenting: CertificatePair?
	@State private var _certToRename: CertificatePair?
	@State private var _newNickname: String = ""
	@State private var _deletionError: String?
	@State private var _previousCertificateIDs: [String?] = []

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>
	
	//
	private var _bindingSelectedCert: Binding<Int>?
	private var _selectedCertBinding: Binding<Int> {
		_bindingSelectedCert ?? $_storedSelectedCert
	}
	
	init(selectedCert: Binding<Int>? = nil) {
		self._bindingSelectedCert = selectedCert
	}
	
	// MARK: Body
	var body: some View {
		ScrollView {
			_certificatesList
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Certificates"))
		.overlay {
			if _certificates.isEmpty {
				_emptyCard()
			}
		}
		.toolbar {
			_toolbarItems
		}
		.onAppear { _previousCertificateIDs = _certificates.map(\.uuid) }
		.onChange(of: _certificates.map(\.uuid)) { updated in
			let previous = _previousCertificateIDs
			_previousCertificateIDs = updated
			// Storage repairs the persisted preference. Never derive the signing
			// sheet's temporary choice from that independently selected identity.
			guard let temporary = _bindingSelectedCert else { return }
			let selection = CertificateSelectionSnapshot(
				identities: previous, selectedIndex: temporary.wrappedValue
			)
			temporary.wrappedValue = selection.index(in: updated)
		}
		.alert(.localized("Error"), isPresented: Binding(
			get: { _deletionError != nil },
			set: { if !$0 { _deletionError = nil } }
		)) {
			Button(.localized("OK"), role: .cancel) { _deletionError = nil }
		} message: {
			Text(_deletionError ?? "")
		}
		.sheet(item: $_isSelectedInfoPresenting) { cert in
				CertificatesInfoView(cert: cert)
					.bsLiquidGlassSheet()
		}
		.sheet(isPresented: $_isAddingPresenting) {
			CertificatesAddView()
					.presentationDetents([.large])
					.bsLiquidGlassSheet()
		}
		.alert(.localized("Change Nickname"), isPresented: $_isRenamingPresenting, presenting: _certToRename) { cert in
			TextField(.localized("Nickname"), text: $_newNickname)
			Button(.localized("Cancel"), role: .cancel) { }
			Button(.localized("OK")) {
				cert.nickname = _newNickname.isEmpty ? nil : _newNickname
				Storage.shared.saveContext()
			}
		}
	}
}

// MARK: - View extension
extension CertificatesView {
	/// The screen's hero panel: the one surface above the list that introduces
	/// what the list is for.
	///
	/// It is glass and the rows below it are `bsCard` grouped cells on purpose —
	/// the panel floats, the rows are the list. Two surfaces, two jobs, and the
	/// split is the same one the Certificates Info sheet draws, so both halves of
	/// this feature read as one design. The seal tile is cut with the icon rule
	/// (0.225 × 48) rather than a radius someone picked by eye.
	@ViewBuilder
	private var _headerCard: some View {
		HStack(spacing: 12) {
			Image(systemName: "checkmark.seal.fill")
				.font(.system(size: 24, weight: .medium))
				.foregroundStyle(BS.accentText)
				.accessibilityHidden(true)
				.frame(width: 48, height: 48)
				.background(BS.chipFill, in: RoundedRectangle(cornerRadius: BS.iconRadius(48), style: .continuous))
			VStack(alignment: .leading, spacing: 3) {
				Text(.localized("Signing identities")).font(.title3.weight(.bold))
				Text(.localized("Choose an identity for signing. Review expiry and revocation before use."))
					.font(WSType.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
			}
		}
		.padding(WSSpacing.lg)
		.frame(maxWidth: .infinity, alignment: .leading)
		.bsGlass(cornerRadius: BS.radiusCard)
	}

	@ViewBuilder
	private var _certificatesList: some View {
		LazyVStack(alignment: .leading, spacing: 14) {
			if !_certificates.isEmpty {
				_headerCard
			}
			ForEach(Array(_certificates.enumerated()), id: \.element.uuid) { index, cert in
				_cellButton(for: cert, at: index)
			}
		}
		.padding(16)
	}

	@ToolbarContentBuilder
	private var _toolbarItems: some ToolbarContent {
		if _bindingSelectedCert == nil {
			if _certificates.count > 0 {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						BSHaptics.tap()
						for cert in _certificates {
							Storage.shared.revokagedCertificate(for: cert)
						}
					} label: {
						Image(systemName: "arrow.counterclockwise")
							.font(.system(size: 15, weight: .semibold))
							.foregroundStyle(BS.accentText)
					}
					.accessibilityLabel("Check Revocations")
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				BSCornerButton(glyph: .plus, label: "Add Certificate") {
					_isAddingPresenting = true
				}
			}
		}
	}

	/// The editorial empty state — the same shape the Library draws: straight
	/// on the screen's own ground, no pane behind the words, and the one action
	/// that ends the emptiness.
	///
	/// The subtitle is inset 24 on each side so it wraps into two balanced
	/// lines at accessibility sizes instead of running under the icon above it.
	private func _emptyCard() -> some View {
		VStack(spacing: 12) {
			Image(systemName: "checkmark.seal")
				.font(.system(size: 34, weight: .regular))
				.foregroundStyle(BSStore.tertiary)
				.accessibilityHidden(true)
			Text(.localized("No Certificates Yet"))
				.font(.system(size: 20, weight: .bold, design: .rounded))
			Text(.localized("Get started signing by importing your first certificate."))
				.font(.system(size: 14))
				.foregroundStyle(BSStore.secondary)
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, 24)
		}
		.frame(maxWidth: .infinity)
		.padding(.horizontal, WSSpacing.lg)
		.padding(.vertical, 48)
	}

	/// One certificate, tappable: the row is what sets the signing identity.
	///
	/// The selection ring is `BS.accentText` at the card's own corner — same shape
	/// `bsCard` draws underneath, so the ring sits on the card instead of
	/// floating a few points outside it — and the trait below is what tells
	/// VoiceOver the row is the selected one rather than leaving the ring as
	/// the only signal a non-sighted user never sees.
	@ViewBuilder
	private func _cellButton(for cert: CertificatePair, at index: Int) -> some View {
		Button {
			BSHaptics.tap()
			_selectedCertBinding.wrappedValue = index
		} label: {
			CertificatesCellView(
				cert: cert
			)
			.padding(WSSpacing.lg)
			.bsCard(cornerRadius: BS.radiusCard)
			.overlay(
				RoundedRectangle(cornerRadius: BS.radiusCard, style: .continuous)
					.strokeBorder(
						_selectedCertBinding.wrappedValue == index ? BS.accentText : Color.clear,
						lineWidth: 2
					)
			)
			.contextMenu {
				_contextActions(for: cert)
				if cert.isDefault != true {
					Divider()
					_actions(for: cert)
				}
			}
			.transaction {
				$0.animation = nil
			}
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(_selectedCertBinding.wrappedValue == index ? .isSelected : [])
		.accessibilityHint(.localized("Selects this identity for signing."))
	}
	
	@ViewBuilder
	private func _actions(for cert: CertificatePair) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			_delete(cert)
		}
	}
	
	/// Storage repairs the persisted selection only after commit; the UUID-list
	/// observer independently repairs an optional temporary signing selection.
	/// Deleting the chosen identity clears it (-1), never selects another signer.
	private func _delete(_ cert: CertificatePair) {
		if let error = Storage.shared.deleteCertificate(for: cert) {
			_deletionError = error.localizedDescription
		}
	}
	
	@ViewBuilder
	private func _contextActions(for cert: CertificatePair) -> some View {
		Button(.localized("Get Info"), systemImage: "info.circle") {
			_isSelectedInfoPresenting = cert
		}
		Button(.localized("Change Nickname"), systemImage: "pencil") {
			_newNickname = cert.nickname ?? ""
			_certToRename = cert
			_isRenamingPresenting = true
		}
		Divider()
		Button(.localized("Check Revokage"), systemImage: "person.text.rectangle") {
			Storage.shared.revokagedCertificate(for: cert)
		}
	}
}
