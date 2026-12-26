//
//  ActivityLog.swift
//  BatSign
//
//  Persistent timeline of everything BatSign does automatically.
//

import Foundation
import Combine

// MARK: - Model
struct ActivityEntry: Codable, Identifiable, Equatable {
	enum Kind: String, Codable {
		case checked
		case downloaded
		case installRequested
		case installUnconfirmed
		case installDeferred
		case installed
		case updated
		case renewed
		case failed

		var title: String {
			switch self {
			case .checked: return "Checked for Updates"
			case .downloaded: return "Downloaded"
			case .installRequested: return "Install Requested"
			case .installUnconfirmed: return "Install Unconfirmed"
			case .installDeferred: return "Install Deferred"
			case .installed: return "Installed"
			case .updated: return "Updated"
			case .renewed: return "Renewed"
			case .failed: return "Failed"
			}
		}

		var symbol: String {
			switch self {
			case .checked: return "arrow.triangle.2.circlepath"
			case .downloaded: return "arrow.down.circle.fill"
			case .installRequested: return "paperplane"
			case .installUnconfirmed: return "questionmark.circle"
			case .installDeferred: return "pause.circle"
			case .installed: return "app.badge.checkmark"
			case .updated: return "arrow.up.circle.fill"
			case .renewed: return "checkmark.seal.fill"
			case .failed: return "exclamationmark.triangle.fill"
			}
		}
	}

	var id: UUID
	let date: Date
	let kind: Kind
	let app: String
	let detail: String?

	private enum CodingKeys: String, CodingKey { case id, date, kind, app, detail }

	init(id: UUID = UUID(), date: Date, kind: Kind, app: String, detail: String?) {
		self.id = id
		self.date = date
		self.kind = kind
		self.app = app
		self.detail = detail
	}

	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		date = try values.decode(Date.self, forKey: .date)
		let storedKind = try values.decode(Kind.self, forKey: .kind)
		app = try values.decode(String.self, forKey: .app)
		let storedDetail = try values.decodeIfPresent(String.self, forKey: .detail)
		// Only reclassify known automatic-install messages. Keep confirmed and
		// older installed entries without one of these exact details intact.
		switch (storedKind, storedDetail) {
		case (.installed, "install prompt asked for"):
			kind = .installRequested
			detail = "Requested from iOS"
		case (.installed, "install prompt asked for in the background"):
			kind = .installRequested
			detail = "Requested from iOS in the background"
		case (.installed, "install prompt offered again"):
			kind = .installRequested
			detail = "Retried the iOS install request"
		case (.installed, "install prompt shown"):
			kind = .installRequested
			detail = "Requested from an install notification"
		case (.installed, "install prompt never answered"):
			kind = .installUnconfirmed
			detail = "No install progress observed"
		case (.installed, "Signed successfully; installation paused until charging"):
			kind = .installDeferred
			detail = storedDetail
		default:
			kind = storedKind
			detail = storedDetail
		}
	}
}

// MARK: - Log
@MainActor
final class ActivityLog: ObservableObject {
	static let shared = ActivityLog()

	@Published private(set) var entries: [ActivityEntry] = []

	private let _key = "BatSign.activityLog"
	private let _maxEntries = 200

	private init() {
		if
			let data = UserDefaults.standard.data(forKey: _key),
			let decoded = try? JSONDecoder().decode([ActivityEntry].self, from: data)
		{
			entries = decoded
		}
	}

	func log(_ kind: ActivityEntry.Kind, app: String, detail: String? = nil) {
		let entry = ActivityEntry(date: Date(), kind: kind, app: app, detail: detail)
		entries.insert(entry, at: 0)
		if entries.count > _maxEntries {
			entries = Array(entries.prefix(_maxEntries))
		}
		persist()
	}

	private func persist() {
		if let data = try? JSONEncoder().encode(entries) {
			UserDefaults.standard.set(data, forKey: _key)
		}
	}
}
