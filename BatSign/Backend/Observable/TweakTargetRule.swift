import Foundation

/// How a managed tweak's app bundle-ID list is interpreted for automatic injection.
enum TweakTargetRule: String, Codable, CaseIterable, Identifiable {
	case allApps
	case allowlist
	case exclusionList

	var id: String { rawValue }
	var title: String {
		switch self {
		case .allApps: return "All apps"
		case .allowlist: return "Only listed apps"
		case .exclusionList: return "All except listed apps"
		}
	}

	func permits(bundleIdentifier: String?, targets: [String]) -> Bool {
		switch self {
		case .allApps:
			return true
		case .allowlist:
			guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
			return targets.contains(bundleIdentifier)
		case .exclusionList:
			guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
			return !targets.contains(bundleIdentifier)
		}
	}
}
