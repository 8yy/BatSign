//
//  StatusViewModel.swift
//  BatSign
//
//  Created by samara on 24.04.2025.
//

import Foundation
import Combine

/// Install progress shared by the archive handler, the local server and the
/// install sheet. Kept in the app now that the pairing-tunnel installer is gone.
final class InstallerStatusViewModel: ObservableObject {
	enum InstallerStatus {
		case none
		case ready
		case sendingManifest
		case sendingPayload
		case installing
		case completed(Result<Void, Error>)
		case broken(Error)
	}

	@Published var status: InstallerStatus
	@Published var uploadProgress: Double = 0
	@Published var packageProgress: Double = 0
	@Published var installProgress: Double = 0

	var isIDevice: Bool = false

	var overallProgress: Double {
		(installProgress + packageProgress) / 2
	}

	var isCompleted: Bool {
		if case .completed = status { return true }
		return false
	}

	init(status: InstallerStatus = .none, isIdevice: Bool = false) {
		self.status = status
	}
}

extension InstallerStatusViewModel {
	var statusImage: String {
		switch status {
		case .none: "archivebox.fill"
		case .ready: "app.gift"
		case .sendingManifest, .sendingPayload: "paperplane.fill"
		case .installing: "square.and.arrow.down"
		case .completed: "app.badge.checkmark"
		case .broken: "exclamationmark.triangle.fill"
		}
	}
	
	var statusLabel: String {
		switch status {
		case .none: .localized("Packaging")
		case .ready: .localized("Ready")
		case .sendingManifest: .localized("Sending Manifest")
		case .sendingPayload: .localized("Sending Payload")
		case .installing: .localized("Installing")
			case .completed: .localized("Completed")
			case let .broken(error): error.localizedDescription
		}
	}
}
