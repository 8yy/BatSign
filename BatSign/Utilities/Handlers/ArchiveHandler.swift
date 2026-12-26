//
//  ArchiveHandler.swift
//  BatSign
//
//  Created by samara on 22.04.2025.
//

import Foundation
import Zip
import SwiftUI

final class ArchiveHandler: NSObject {
	@ObservedObject var viewModel: InstallerStatusViewModel
	
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _payloadUrl: URL?
	private(set) var stagedBundle: URL?
	
	private var _app: AppInfoPresentable
	private let _uniqueWorkDir: URL
	
	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.viewModel = viewModel
		self._app = app
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("BatSignInstall_\(_uuid)", isDirectory: true)
		
		super.init()
	}
	
	func move() async throws {
		let measurement = BSPerformance.begin(.archiveCopy)
		defer { measurement.finish(Task.isCancelled ? .cancelled : .failed) }
		// Everything that must run on the caller's executor is read into locals
		// first: the lookup touches Storage, and every caller of this on the
		// install path is @MainActor. The copy of a full .app runs detached,
		// the same shape `archive()` below already uses — a multi-hundred-MB
		// copyItem on the main thread is the freeze between bulk installs.
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}

		let payloadUrl = _uniqueWorkDir.appendingPathComponent("Payload")
		let movedAppURL = payloadUrl.appendingPathComponent(appUrl.lastPathComponent)

		try await Task.detached(priority: .userInitiated) {
			let fileManager = FileManager.default
			try fileManager.createDirectoryIfNeeded(at: payloadUrl)

			try fileManager.copyItem(at: appUrl, to: movedAppURL)
		}.value
		_payloadUrl = payloadUrl
		stagedBundle = movedAppURL
		measurement.finish()
	}
	
	func archive() async throws -> URL {
		let measurement = BSPerformance.begin(.archivePackage)
		defer { measurement.finish(Task.isCancelled ? .cancelled : .failed) }
		guard let payloadUrl = _payloadUrl else {
			throw SigningFileHandlerError.appNotFound
		}
		let zipUrl = _uniqueWorkDir.appendingPathComponent("Archive.zip")
		let ipaUrl = _uniqueWorkDir.appendingPathComponent("Archive.ipa")
		let compression = Self.compression()
		let viewModel = viewModel
		let package = try await Task.detached(priority: .userInitiated) {
			try Zip.zipFiles(
				paths: [payloadUrl],
				zipFilePath: zipUrl,
				password: nil,
				compression: compression,
				progress: { progress in
					Task { @MainActor in
						viewModel.packageProgress = progress
					}
				})
			
			try FileManager.default.moveItem(at: zipUrl, to: ipaUrl)
			return ipaUrl
		}.value
		measurement.finish()
		return package
	}
	
	func moveToArchive(_ package: URL) async throws -> URL {
		// A package with no `CFBundleShortVersionString` — which is legal, and
		// which a partially imported record always has — used to trap here on the
		// way out of the share sheet. The name is a file name; it does not need to
		// be perfect, it needs to be there.
		let name = _app.name ?? "App"
		let version = _app.version ?? "1.0"
		let appendingString = "\(name)_\(version)_\(Int(Date().timeIntervalSince1970)).ipa"
		let dest = _fileManager.archives.appendingPathComponent(appendingString)

		// `try? removeItem` followed by `try moveItem` is not the same as a
		// replace: if the removal fails the move throws, and the archive is left
		// half-written with the old one gone.
		if _fileManager.fileExists(atPath: dest.path) {
			_ = try _fileManager.replaceItemAt(dest, withItemAt: package)
		} else {
			try _fileManager.createDirectoryIfNeeded(at: _fileManager.archives)
			try _fileManager.moveItem(at: package, to: dest)
		}

		return dest
	}

	/// Throw away the working copy.
	///
	/// The archive built here is what the install server streams from, so this is
	/// only ever called once that stream is over. Left behind, every install in a
	/// session leaves a full copy of the package in the temporary directory.
	func clean() {
		try? _fileManager.removeItem(at: _uniqueWorkDir)
	}

	/// Set while a background signing pass is running: the package is thrown away
	/// straight after the install, so it is built at the lightest setting instead
	/// of whatever the user chose for packages they keep.
	static var fastestCompressionOverride: Bool = false

	static func compression() -> ZipCompression {
		if fastestCompressionOverride { return CompressionMode.speed.zip }
		return CompressionMode.stored.zip
	}
}

