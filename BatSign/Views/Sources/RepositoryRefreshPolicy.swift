import Foundation

/// Stale-while-revalidate policy shared by Today, Apps, Sources and Sources Hub.
/// A cached catalogue is displayable at any age; the age only decides whether to
/// request a replacement in the background.
enum RepositoryRefreshPolicy {
	static var freshnessInterval: TimeInterval {
		let defaults = UserDefaults.standard
		return defaults.object(forKey: "BatSign.sources.refreshSeconds") == nil ? 900 : defaults.double(forKey: "BatSign.sources.refreshSeconds")
	}

	static func shouldRefresh(cachedAt: Date?, now: Date = Date(), forced: Bool = false) -> Bool {
		guard !forced, let cachedAt else { return true }
		let interval = freshnessInterval
		guard interval >= 0 else { return false }
		let age = now.timeIntervalSince(cachedAt)
		return age < 0 || age >= interval
	}

	/// A transient failure never proves that a feed has disappeared. Only a
	/// definitive missing/gone response retires the last-known-good snapshot.
	static func shouldRetireCachedFeed(statusCode: Int?) -> Bool {
		statusCode == 404 || statusCode == 410
	}
}
