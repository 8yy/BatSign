//
//  SigningOptionsStore.swift
//  BatSign
//
//  Created by samara on 14.10.2026.
//

import Combine
import Foundation
import OSLog

// MARK: - SigningOptionsProfile

/// A named, saved copy of the options, restorable in one step.
///
/// Decode is tolerant in the same spirit as `SigningOptions`: a profile with
/// a missing or mangled field keeps that field's default instead of making
/// the whole profile (and, through the old array decoder, every other
/// profile) unreadable.
struct SigningOptionsProfile: Codable, Equatable, Identifiable {
	let id: UUID
	var name: String
	var createdAt: Date
	var options: SigningOptions

	init(
		id: UUID = UUID(),
		name: String,
		createdAt: Date = Date(),
		options: SigningOptions = .defaultOptions
	) {
		self.id = id
		self.name = name
		self.createdAt = createdAt
		self.options = options
	}

	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
		self.name = (try? container.decode(String.self, forKey: .name)) ?? "Profile"
		self.createdAt = (try? container.decode(Date.self, forKey: .createdAt)) ?? Date()
		self.options = (try? container.decode(SigningOptions.self, forKey: .options)) ?? .defaultOptions
	}
}

// MARK: - SigningOptionsStore

/// The single owner of the current options value and its persistence.
///
/// The store exists so that exactly one code path decides when bytes reach
/// `UserDefaults`. `OptionsManager` publishes to the UI; this class reads,
/// replaces and writes. Every write goes through `SigningOptionsMigrator`,
/// so the schema-version, corrupt-stash and superseded-stash rules cannot be
/// bypassed by a caller who simply "saves".
///
/// Writes are debounced 250 ms: the settings surface saves on every keystroke
/// of the PPQ field and every toggle flip, and `UserDefaults.set` re-serializes
/// the whole plist each time. The debounce collapses a burst of edits into one
/// write of the final value; `flushPersistence()` collapses it immediately for
/// callers that need the value out the door now (app backgrounding, reset).
/// All writes run on one serial queue, so a debounced write can never land
/// after a flush that carries newer data.
final class SigningOptionsStore {

	private let _migrator: SigningOptionsMigrator
	private let _lock = NSLock()
	private let _debounceQueue = DispatchQueue(
		label: "app.batsign.signing-options.persistence",
		qos: .utility
	)
	private let _subject: CurrentValueSubject<SigningOptions, Never>

	private var _options: SigningOptions
	private var _profiles: [SigningOptionsProfile]
	private var _debounce: DispatchWorkItem?
	private var _dirty = false

	// MARK: Init

	init(migrator: SigningOptionsMigrator = SigningOptionsMigrator()) {
		let outcome = migrator.load()
		self._migrator = migrator
		self._options = outcome.options
		self._profiles = migrator.loadProfiles()
		self._subject = CurrentValueSubject(outcome.options)
		#if DEBUG
		SigningFieldID.assertFieldCount()
		#endif
	}

	deinit {
		let isDirty = _lock.withLock { () -> Bool in
			_debounce?.cancel()
			_debounce = nil
			return _dirty
		}
		if isDirty {
			_persistNow()
		}
	}

	// MARK: State

	/// The current snapshot. Read under the same lock `replace` writes under —
	/// callers include non-main signing code, and a torn read of two pointer
	/// fields is not a failure mode worth shipping.
	var options: SigningOptions {
		_lock.withLock { _options }
	}

	var profiles: [SigningOptionsProfile] {
		_lock.withLock { _profiles }
	}

	/// Emits the current value on subscription, then every accepted replacement.
	var optionsPublisher: AnyPublisher<SigningOptions, Never> {
		_subject.eraseToAnyPublisher()
	}

	// MARK: Options

	/// Adopt a new snapshot. Equal values are ignored — the facade's publisher
	/// and this store feed each other, and without the equality gate a round
	/// trip would echo forever.
	func replace(_ newOptions: SigningOptions) {
		let accepted: Bool = _lock.withLock {
			guard _options != newOptions else { return false }
			_options = newOptions
			_dirty = true
			return true
		}
		guard accepted else { return }
		_subject.send(newOptions)
		_schedulePersist()
	}

	/// Persist now: cancel the pending debounce and enqueue the write ahead of
	/// anything else the persistence queue has to do.
	func flushPersistence() {
		_lock.withLock {
			_debounce?.cancel()
			_debounce = nil
		}
		_debounceQueue.async { [weak self] in
			self?._persistNow()
		}
	}

	private func _schedulePersist() {
		let item = DispatchWorkItem { [weak self] in
			self?._persistNow()
		}
		_lock.withLock {
			_debounce?.cancel()
			_debounce = item
		}
		_debounceQueue.asyncAfter(deadline: .now() + .milliseconds(250), execute: item)
	}

	/// Writes only if something actually changed since the last write.
	///
	/// A superseded debounce that fires anyway finds nothing to do, so a
	/// cancelled item that slips through costs nothing but a cancelled flag.
	private func _persistNow() {
		let snapshot: SigningOptions? = _lock.withLock {
			guard _dirty else { return nil }
			_dirty = false
			return _options
		}
		guard let snapshot else { return }
		_migrator.persist(snapshot)
	}

	// MARK: Profiles

	/// Save the list as given — the edit path for rename, reorder and any
	/// bulk change a profile screen performs before it persists once.
	func saveProfiles(_ newProfiles: [SigningOptionsProfile]) {
		_lock.withLock { _profiles = newProfiles }
		_migrator.persistProfiles(newProfiles)
	}

	@discardableResult
	func addProfile(named name: String, options: SigningOptions? = nil) -> SigningOptionsProfile {
		let profile = SigningOptionsProfile(name: name, options: options ?? self.options)
		let updated = _lock.withLock { () -> [SigningOptionsProfile] in
			_profiles.append(profile)
			return _profiles
		}
		_migrator.persistProfiles(updated)
		return profile
	}

	@discardableResult
	func deleteProfile(id: UUID) -> Bool {
		let updated: [SigningOptionsProfile]? = _lock.withLock {
			guard let index = _profiles.firstIndex(where: { $0.id == id }) else { return nil }
			_profiles.remove(at: index)
			return _profiles
		}
		guard let updated else { return false }
		_migrator.persistProfiles(updated)
		return true
	}
}
