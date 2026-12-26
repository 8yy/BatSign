//
//  LocalCertificateProfileServer.swift
//  BatSign
//
//  Ported 1:1 from RyukSign. Safari only installs profiles it fetches itself.
//

import Foundation
import UIKit
import Vapor
import OSLog

@MainActor
enum LocalCertificateProfileServer {
	private static let log = Logger(subsystem: "app.batsign.ios", category: "profile-server")
	private static let profilePath = "BatSign.mobileconfig"

	private static var _server: Application?
	private static var _keepAlive: BackgroundTaskManager?

	static func open() throws {
		let profile = try LocalCertificate.profile()
		stop()

		var lastError: Error?

		for _ in 0..<5 {
			let port = Int.random(in: 4000...8000)
			let server = Application(ServerInstaller.env)
			server.http.server.configuration.address = .hostname("127.0.0.1", port: port)
			server.get(.constant(profilePath)) { _ in
				Response(
					status: .ok,
					headers: [
						"Content-Type": "application/x-apple-aspen-config",
						"Content-Disposition": "attachment; filename=\"\(profilePath)\"",
						"Cache-Control": "no-store",
					],
					body: .init(data: profile)
				)
			}

			do {
				try server.server.start()
			} catch {
				lastError = error
				server.shutdown()
				continue
			}

			_server = server

			let keepAlive = BackgroundTaskManager(
				taskName: "LocalCertificateProfile",
				expirationTitle: "Certificate",
				expirationBody: "Open BatSign again to finish installing the certificate."
			)
			keepAlive.start()
			_keepAlive = keepAlive

			UIApplication.shared.open(URL(string: "http://127.0.0.1:\(port)/\(profilePath)")!)

			DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
				if _server === server { stop() }
			}
			return
		}

		log.error("Profile server failed: \(lastError?.localizedDescription ?? "unknown", privacy: .public)")
		throw lastError ?? LocalCertificateError.profileFailed
	}

	static func stop() {
		_server?.server.shutdown()
		_server?.shutdown()
		_server = nil
		_keepAlive?.stop()
		_keepAlive = nil
	}
}
