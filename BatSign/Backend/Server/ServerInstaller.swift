//
//  Server.swift
//  BatSign
//
//  Ported 1:1 from RyukSign's working server install.
//  Created by samara on 22.08.2024. Copyright © 2024 Lakr Aream.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR BATSIGN
//

import Foundation
import Vapor
import NIOSSL
import NIOTLS
import SwiftUI

// MARK: - Class
class ServerInstaller: Identifiable, ObservableObject {
	let id = UUID()
	let port = Int.random(in: 4000...8000)
	private var _needsShutdown = false

	var packageUrl: URL?
	var localManifest: Data?
	var installHost = InstallTLSConfiguration.hostname
	var installScheme = "https"
	private(set) var startupError: Error?
	private(set) var lifecycleGeneration = 0
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	private var _server: Application?

	private var backgroundTaskManager: BackgroundTaskManager?

	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.app = app
		self.viewModel = viewModel

		FileLogger.log("installer starting: host=\(sni()) port=\(port)", category: "install")

		do {
			let server = try setupApp(port: port)
			_server = server
			try _configureRoutes()
			try server.server.start()
			_needsShutdown = true
			FileLogger.log("server listening on \(sni()):\(port), payload=\(payloadEndpoint.absoluteString)", category: "install")
		} catch {
			FileLogger.log("Local HTTPS unavailable; trying loopback compatibility transport.", category: "install")
			do { try startCompatibilityServer() }
			catch {
				FileLogger.error("server failed to start: \(error)", category: "install")
				startupError = error
				_server = nil
			}
		}
	}

	func startCompatibilityServer() throws {
		if _needsShutdown { _shutdownServer() }
		else { _server?.shutdown() }
		_server = nil
		let server = setupCompatibilityApp(port: port)
		_server = server
		do {
			try _configureRoutes()
			try server.server.start()
			_needsShutdown = true
			startupError = nil
			FileLogger.log("Loopback compatibility server ready; public HTTPS manifest required.", category: "install")
		} catch {
			server.shutdown()
			_server = nil
			throw error
		}
	}

	/// Whether the local install server came up.
	var isAvailable: Bool { _server != nil }

	deinit {
		_shutdownServer()
		backgroundTaskManager?.stop()
	}

	func stop() {
		lifecycleGeneration &+= 1
		_shutdownServer()
		backgroundTaskManager?.stop()
		backgroundTaskManager = nil
		_server = nil
		packageUrl = nil
		localManifest = nil
	}

	private func _configureRoutes() throws {
		_server?.get("*") { [weak self] req in
			guard let self else { return Response(status: .badGateway) }

			FileLogger.log("request: \(req.method.rawValue) \(req.url.path)", category: "install")

			switch req.url.path {
			case manifestEndpoint.path:
				guard let localManifest, packageUrl != nil else { return Response(status: .notFound) }
				self._updateStatus(.sendingManifest)
				return Response(status: .ok, headers: ["Content-Type": "text/xml", "Cache-Control": "no-store"], body: .init(data: localManifest))
			case payloadEndpoint.path:
				guard let packageUrl = packageUrl else {
					return Response(status: .notFound)
				}

				self._updateStatus(.sendingPayload)

				return req.fileio.streamFile(
					at: packageUrl.path
				) { result in
					switch result {
					case .success:
						self._updateStatus(.installing)
					case .failure(let error):
						// iOS drops and resumes long downloads, so the install watch decides the outcome.
						FileLogger.error("payload stream ended early: \(error)", category: "install")
						self._updateStatus(.installing)
					}
				}
			case "/healthz":
				return Response(status: .ok)
			default:
				return Response(status: .notFound)
			}
		}
	}

	// installd fails silently when unreachable, so prove it first — but not for Semi Local, where probing a LAN address would prompt for local network access.
	func selfCheck() async -> Error? {

		let host = sni()
		let addresses = Self.resolve(host)
		FileLogger.log("\(host) resolves to \(addresses.isEmpty ? "nothing" : addresses.joined(separator: ", "))", category: "install")

		var comps = URLComponents()
		comps.scheme = installScheme
		comps.host = host
		comps.port = port
		comps.path = "/healthz"

		guard let url = comps.url else { return nil }

		do {
			let (_, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10))
			guard (response as? HTTPURLResponse)?.statusCode == 200 else { return OTAError.payloadUnavailable }
			FileLogger.log("self check reached the server: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)", category: "install")
			return nil
		} catch {
			FileLogger.error("self check could not reach \(url.absoluteString): \(error.localizedDescription)", category: "install")
			return error
		}
	}

	private func _shutdownServer() {
		guard _needsShutdown else { return }

		_needsShutdown = false
		_server?.server.shutdown()
		_server?.shutdown()
	}

	private func _updateStatus(_ newStatus: InstallerStatusViewModel.InstallerStatus) {
		let generation = lifecycleGeneration
		DispatchQueue.main.async {
			// A queued route/stream callback must not revive a stopped or finished install.
			guard generation == self.lifecycleGeneration, self.isAvailable else { return }
			switch self.viewModel.status {
			case .completed, .broken:
				return
			default:
				self.viewModel.status = newStatus
			}
		}
	}

	func getServerMethod() -> Int {
		UserDefaults.standard.integer(forKey: "BatSign.serverMethod")
	}

	func getIPFix() -> Bool {
		UserDefaults.standard.bool(forKey: "BatSign.ipFix")
	}
}
