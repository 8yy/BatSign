//
//  SigningOptionsMigrator.swift
//  BatSign
//
//  Created by samara on 14.10.2026.
//

import Foundation
import OSLog

// MARK: - SigningOptionsMigrator

/// Reads and writes `SigningOptions` as a versioned envelope, and nothing
/// else in the system touches the `UserDefaults` keys directly.
///
/// Three failure modes this layer exists to survive, in the order they would
/// cost the user the most:
///
/// 1. **A newer build wrote the options.** Reading a payload whose schema
///    version is above `SigningOptions.currentSchemaVersion` is safe (the
///    tolerant decoder ignores what it does not know) but writing it back is
///    not — this build would strip every field it has never heard of. Persist
///    calls are diverted to the superseded stash instead, and the first
///    attempt wins so repeated edits cannot bury it.
/// 2. **The stored bytes are unreadable.** Corrupt data is stashed verbatim
///    under `signing_options.corrupt` before any default is written — first
///    write wins, so the evidence outlives the reset that follows it.
/// 3. **The pre-envelope blob still exists.** The flat `signing_options`
///    value written by older builds is decoded through the same tolerant
///    reader, rewritten as an envelope, and left in place as a rollback trail
///    rather than deleted.
///
/// Field renames never happen in `SigningOptions` itself. They happen here,
/// against raw JSON, through the step table below: a rename rewrites the key
/// before the decoder ever sees it, which is the only way to move data
/// written months ago without orphaning it.
struct SigningOptionsMigrator {

	// MARK: Keys

	/// Versioned payload written by this and future builds.
	static let envelopeKey = "signing_options.envelope"
	/// The original flat blob. Read for migration, never written, never deleted.
	static let legacyKey = "signing_options"
	/// Unreadable bytes, stashed before the first reset. First write wins.
	static let corruptKey = "signing_options.corrupt"
	/// An edit this build wanted to make while newer data sat on disk.
	/// First write wins — the newest build's payload stays authoritative.
	static let supersededKey = "signing_options.superseded"
	/// Saved option profiles, as a JSON array.
	static let profilesKey = "signing_options.profiles"

	// MARK: Migration Steps

	/// Raw-key migration steps, applied in order to a payload before decode.
	///
	/// Each step runs only when the stored version equals its `from`, renames
	/// listed keys (an existing destination key always wins over the source —
	/// never destroy data that was written under the new name already), and
	/// advances the version to `to`. v1 → v2 is the envelope adoption itself:
	/// the flat blob's field names are the current ones, so the rename table
	/// is empty and the step only exists as the hook the next rename lands in.
	private static let steps: [(from: Int, to: Int, renames: [String: String])] = [
		(from: 1, to: 2, renames: [:])
	]

	// MARK: Load Results

	/// Where a load actually got its data from — surfaced so callers can log
	/// or surface a migration instead of silently serving defaults.
	enum Source: Sendable {
		/// Written by this build's schema.
		case envelope
		/// A legacy flat blob, decoded and rewritten as an envelope this launch.
		case legacyMigration
		/// Nothing on disk; defaults were written.
		case defaults
		/// The stored bytes were unreadable; originals stashed, defaults served.
		case recovered
	}

	struct LoadOutcome {
		let options: SigningOptions
		let source: Source
		/// Schema version found on disk (0 when nothing readable was there).
		let diskSchemaVersion: Int
		/// True when disk holds a *newer* build's data: persistence is frozen
		/// for the rest of this launch, writes go to the superseded stash.
		let persistenceFrozen: Bool
	}

	// MARK: Init

	private let _defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self._defaults = defaults
	}

	// MARK: Load

	/// Envelope first, legacy blob second, defaults last.
	func load() -> LoadOutcome {
		if let envelopeData = _defaults.data(forKey: Self.envelopeKey) {
			return _loadEnvelope(envelopeData)
		}
		if let legacyData = _defaults.data(forKey: Self.legacyKey) {
			return _migrateLegacy(legacyData)
		}
		let options = SigningOptions.defaultOptions
		persist(options)
		return LoadOutcome(options: options, source: .defaults, diskSchemaVersion: 0, persistenceFrozen: false)
	}

	private func _loadEnvelope(_ data: Data) -> LoadOutcome {
		guard
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let storedVersion = object["version"] as? Int,
			let storedPayload = object["payload"] as? [String: Any]
		else {
			_stashCorrupt(data, reason: "envelope is not a {version, payload} object")
			return _recovered()
		}

		var payload = storedPayload
		var version = storedVersion
		var didMigrate = false
		while let step = Self.steps.first(where: { $0.from == version }) {
			for (source, destination) in step.renames where payload[destination] == nil {
				if let value = payload[source] {
					payload[destination] = value
					payload.removeValue(forKey: source)
				}
			}
			version = step.to
			didMigrate = true
		}

		guard
			let payloadData = try? JSONSerialization.data(withJSONObject: payload),
			let options = try? JSONDecoder().decode(SigningOptions.self, from: payloadData)
		else {
			_stashCorrupt(data, reason: "payload does not decode")
			return _recovered()
		}

		if didMigrate {
			persist(options)
		}

		let frozen = storedVersion > SigningOptions.currentSchemaVersion
		if frozen {
			Logger.storage.warning(
				"Signing options on disk are schema \(storedVersion, privacy: .public); this build writes \(SigningOptions.currentSchemaVersion, privacy: .public). Persistence frozen — edits stash, disk stays authoritative."
			)
		}
		return LoadOutcome(options: options, source: .envelope, diskSchemaVersion: storedVersion, persistenceFrozen: frozen)
	}

	/// Decode the pre-envelope blob through the same tolerant reader, then
	/// rewrite it as an envelope. The original stays put: if the migration is
	/// ever wrong, the data it came from is still there to re-run it from.
	private func _migrateLegacy(_ data: Data) -> LoadOutcome {
		guard let options = try? JSONDecoder().decode(SigningOptions.self, from: data) else {
			_stashCorrupt(data, reason: "legacy blob does not decode")
			return _recovered()
		}
		persist(options)
		Logger.storage.info("Migrated legacy signing options to schema \(SigningOptions.currentSchemaVersion, privacy: .public)")
		return LoadOutcome(options: options, source: .legacyMigration, diskSchemaVersion: 1, persistenceFrozen: false)
	}

	private func _recovered() -> LoadOutcome {
		LoadOutcome(options: .defaultOptions, source: .recovered, diskSchemaVersion: 0, persistenceFrozen: false)
	}

	// MARK: Persist

	/// Write the envelope, unless a newer build's version is sitting on disk.
	///
	/// The on-disk version is re-read on every call rather than cached from
	/// `load()`: a newer build can write between our load and our save, and
	/// the check has to see that.
	func persist(_ options: SigningOptions) {
		if let diskVersion = _diskSchemaVersion(), diskVersion > SigningOptions.currentSchemaVersion {
			_stashSuperseded(options, diskVersion: diskVersion)
			return
		}
		guard let data = _encodeEnvelope(options) else {
			Logger.storage.error("Could not encode signing options envelope")
			return
		}
		_defaults.set(data, forKey: Self.envelopeKey)
	}

	/// Schema version of the stored envelope, nil when absent or unreadable.
	private func _diskSchemaVersion() -> Int? {
		guard
			let data = _defaults.data(forKey: Self.envelopeKey),
			let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
		else { return nil }
		return object["version"] as? Int
	}

	private func _encodeEnvelope(_ options: SigningOptions) -> Data? {
		guard
			let payloadData = try? JSONEncoder().encode(options),
			let payload = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any]
		else { return nil }
		let envelope: [String: Any] = [
			"version": SigningOptions.currentSchemaVersion,
			"payload": payload
		]
		return try? JSONSerialization.data(withJSONObject: envelope)
	}

	/// Preserve the bytes that could not be read, before anything resets them.
	private func _stashCorrupt(_ data: Data, reason: String) {
		guard _defaults.data(forKey: Self.corruptKey) == nil else {
			Logger.storage.error("Signing options unreadable (\(reason, privacy: .public)); earlier stash kept.")
			return
		}
		_defaults.set(data, forKey: Self.corruptKey)
		Logger.storage.error(
			"Signing options unreadable (\(reason, privacy: .public)); original bytes stashed under \(Self.corruptKey, privacy: .public)."
		)
	}

	/// A newer build owns the disk; remember this build's edit instead of
	/// overwriting it. First attempt wins — later edits are the same intent.
	private func _stashSuperseded(_ options: SigningOptions, diskVersion: Int) {
		guard _defaults.data(forKey: Self.supersededKey) == nil else { return }
		guard let data = _encodeEnvelope(options) else { return }
		_defaults.set(data, forKey: Self.supersededKey)
		Logger.storage.warning(
			"Edit stashed: disk holds schema \(diskVersion, privacy: .public), this build writes \(SigningOptions.currentSchemaVersion, privacy: .public). Original kept, edit under \(Self.supersededKey, privacy: .public)."
		)
	}

	// MARK: Profiles

	/// Decodes entry by entry — one profile with a bad payload must not take
	/// the rest of the list down with it.
	func loadProfiles() -> [SigningOptionsProfile] {
		guard let data = _defaults.data(forKey: Self.profilesKey) else { return [] }
		guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
			Logger.storage.error("Signing options profiles unreadable — returning empty list, bytes kept.")
			return []
		}
		var profiles: [SigningOptionsProfile] = []
		for entry in entries {
			guard
				let object = entry as? [String: Any],
				let entryData = try? JSONSerialization.data(withJSONObject: object),
				let profile = try? JSONDecoder().decode(SigningOptionsProfile.self, from: entryData)
			else {
				Logger.storage.error("Dropping one unreadable signing options profile.")
				continue
			}
			profiles.append(profile)
		}
		return profiles
	}

	func persistProfiles(_ profiles: [SigningOptionsProfile]) {
		guard let data = try? JSONEncoder().encode(profiles) else {
			Logger.storage.error("Could not encode signing options profiles")
			return
		}
		_defaults.set(data, forKey: Self.profilesKey)
	}
}
