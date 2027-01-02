//
//  CertificatesAddView.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import OSLog
import UniformTypeIdentifiers
import NimbleViews

// MARK: - View
/// Native grouped certificate import with text-only file actions.
struct CertificatesAddView: View {
	@Environment(\.dismiss) private var dismiss

	@State private var _p12URL: URL? = nil
	@State private var _provisionURL: URL? = nil
	@State private var _p12Password: String = ""
	@State private var _certificateName: String = ""

	@State private var _p12Data: Data? = nil
	@State private var _provisionData: Data? = nil
	@State private var _isFromKsign: Bool = false

	@State private var _isImportingP12Presenting = false
	@State private var _isImportingMobileProvisionPresenting = false
	@State private var _isImportingKsignPresenting = false
	@State private var _errorMessage: String = ""
	@State private var _isAlertPresenting = false
	@State private var _errorKind: ImportErrorKind = .general
	@State private var _isSavingCertificate = false

	private enum ImportErrorKind: Equatable {
		case cannotOpen
		case general
	}

	var saveButtonDisabled: Bool {
		if _isFromKsign {
			return _p12Data == nil || _provisionData == nil
		} else {
			return _p12URL == nil || _provisionURL == nil
		}
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			Form {
				Section {
					_importButton(.localized("Import Certificate File"), file: _p12URL) {
						_isImportingP12Presenting = true
					}
					.sheet(isPresented: $_isImportingP12Presenting) {
						FileImporterRepresentableView(allowedContentTypes: [UTType.p12]) { urls in
							_isImportingP12Presenting = false
							guard let selectedFileURL = urls.first else { return }
							_p12URL = selectedFileURL
							_isFromKsign = false
						}
						.ignoresSafeArea()
					}
					_importButton(.localized("Import Provisioning File"), file: _provisionURL) {
						_isImportingMobileProvisionPresenting = true
					}
					.sheet(isPresented: $_isImportingMobileProvisionPresenting) {
						FileImporterRepresentableView(allowedContentTypes: [UTType.mobileProvision]) { urls in
							_isImportingMobileProvisionPresenting = false
							guard let selectedFileURL = urls.first else { return }
							_provisionURL = selectedFileURL
							_isFromKsign = false
						}
						.ignoresSafeArea()
					}
				} header: {
					Text(.localized("Files"))
				}
				Section {
					SecureField(.localized("Enter Password"), text: $_p12Password)
						.textContentType(.password)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				} header: {
					Text(.localized("Password"))
				} footer: {
					Text(.localized("Leave blank when the certificate has no password."))
				}
				Section {
					TextField(.localized("Nickname (Optional)"), text: $_certificateName)
						.textContentType(.nickname)
						.textInputAutocapitalization(.words)
				} header: {
					Text(.localized("Certificate name"))
				}
			}
.scrollContentBackground(.hidden)
				.background(Color(uiColor: .systemGroupedBackground))
				.disabled(_isSavingCertificate)
			.tint(BS.onSurface)
			.navigationTitle(String.localized("Add certificate"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(.localized("Cancel")) { dismiss() }
						.disabled(_isSavingCertificate)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(.localized("Save")) {
						BSHaptics.tap()
						_saveCertificate()
					}
					.fontWeight(.semibold)
					.disabled(saveButtonDisabled || _isSavingCertificate)
					.accessibilityLabel(.localized("Save"))
					.accessibilityValue(saveButtonDisabled || _isSavingCertificate ? String.localized("Unavailable") : String.localized("Available"))
				}
			}
			.alert(isPresented: $_isAlertPresenting) {
				Alert(
					title: Text(.localized(_errorKind == .cannotOpen ? "Couldn’t Open Certificate" : "Import Error")),
					message: Text(_errorMessage),
					dismissButton: .default(Text(.localized("OK")))
				)
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesAddView {
	private func _presentImportError(_ message: String, kind: ImportErrorKind = .general) {
		_errorMessage = message
		_errorKind = kind
		_isAlertPresenting = false
		DispatchQueue.main.async {
			_isAlertPresenting = true
		}
	}

	private func _importButton(
		_ title: String,
		file: URL?,
		action: @escaping () -> Void
	) -> some View {
		Button {
			BSHaptics.tap()
			action()
		} label: {
			VStack(alignment: .leading, spacing: 4) {
				Text(title)
				if let file {
					Text(verbatim: file.lastPathComponent)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
			.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.accessibilityValue(file?.lastPathComponent ?? String.localized("Not selected"))
		.accessibilityHint(.localized("Opens Files to choose the signing file."))
	}
}

// MARK: - Extension: View (import)
extension CertificatesAddView {
	private func _saveCertificate() {
		guard !_isSavingCertificate,
		      let p12URL = _p12URL,
		      let provisionURL = _provisionURL else { return }

		_isSavingCertificate = true
		let password = _p12Password
		let certificateName = _certificateName
		Logger.misc.info("certificate import: Save started")
		Task { @MainActor in
			let certificateCanBeOpened = await Task.detached(priority: .userInitiated) {
				BSCore.checkPasswordForCertificate(for: p12URL, with: password, using: provisionURL)
			}.value
			guard certificateCanBeOpened else {
				_isSavingCertificate = false
				_presentImportError(.localized("Check the password or reselect the certificate file and try again."), kind: .cannotOpen)
				return
			}

			BSCore.handleCertificateFiles(
				p12URL: p12URL,
				provisionURL: provisionURL,
				p12Password: password,
				certificateName: certificateName
			) { error in
				_isSavingCertificate = false
				if let error {
					_presentImportError(error.localizedDescription)
				} else {
					dismiss()
				}
			}
		}
	}
}
