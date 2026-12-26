import Foundation

/// Exact persisted signing ownership carried across the delayed sheet handoff.
enum BSSignedInstallHandoff {
	static func notification(signedAppID: String) -> Notification {
		Notification(name: Notification.Name("BatSign.installApp"), userInfo: ["signedAppID": signedAppID])
	}

	static func signedAppID(from notification: Notification, availableIDs: Set<String>) -> String? {
		guard let id = notification.userInfo?["signedAppID"] as? String,
		      !id.isEmpty, availableIDs.contains(id) else { return nil }
		return id
	}
}

/// Immutable identity of the signed bundle actually copied into this package.
struct BSInstallReceipt: Sendable {
	let signedAppID: String
	let bundleID: String
	let expected: BuildIdentity

	init(signedAppID: String, stagedBundle: URL?) throws {
		guard !signedAppID.isEmpty, let stagedBundle,
		      let data = try? Data(contentsOf: stagedBundle.appendingPathComponent("Info.plist")),
		      let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
		      let bundleID = Self.nonempty(info["CFBundleIdentifier"]) else {
			throw ReceiptError.invalidMetadata
		}
		self.signedAppID = signedAppID
		self.bundleID = bundleID
		self.expected = BuildIdentity(
			version: Self.nonempty(info["CFBundleShortVersionString"]),
			build: Self.nonempty(info["CFBundleVersion"])
		)
	}

	/// Reuse the shared landing policy, requiring exact build evidence first.
	/// A shared marketing version or disappearing progress cannot prove replacement.
	func verdict(baseline: BSAppReading, reading: BSAppReading, baselineStamp: String? = nil, sawProgress: Bool = false) -> InstallVerdict {
		if reading.isInstalling { return .installing(fraction: reading.installFraction) }
		guard reading.registryAnswered, reading.isInRegistry,
		      let build = expected.build, reading.identity.build == build,
		      expected.agrees(with: reading.identity) else { return .waiting }
		return BSInstallVerdict.decide(InstallEvidence(
			wasInstalled: baseline.status != .absent,
			baselineStamp: baselineStamp,
			baselineIdentity: baseline.identity,
			expected: expected,
			reading: reading,
			sawProgress: sawProgress,
			sawInFlight: false,
			sawInstallAtEnd: false
		))
	}

	private static func nonempty(_ value: Any?) -> String? {
		guard let value = value as? String,
		      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
		return value
	}

	enum ReceiptError: LocalizedError {
		case invalidMetadata
		var errorDescription: String? {
			"The signed result or staged bundle identity is missing. Sign the app again and retry."
		}
	}
}
