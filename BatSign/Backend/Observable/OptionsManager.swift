//
//  OptionsManager.swift
//  BatSign
//
//  Created by samara on 15.04.2025.
//

import Combine
import Foundation
import UIKit

// MARK: - OptionsManager

/// The published face of the signing options — and nothing else.
///
/// Persistence, schema migration and debounce all live behind
/// `SigningOptionsStore` / `SigningOptionsMigrator`; this class exists so the
/// app's existing surface (`OptionsManager.shared.options`,
/// `saveOptions()`, `resetToDefaults()`, the `@StateObject` bindings in the
/// settings screens) keeps working unchanged while the storage underneath
/// got rewritten.
///
/// Two directions of truth are kept from looping: local edits push into the
/// store through `didSet`, and anything that replaces the store's value
/// (a future sync path, a profile apply) comes back through
/// `SigningOptionsStore.optionsPublisher`. Both sides compare before writing,
/// so a round trip settles instead of echoing.
class OptionsManager: ObservableObject {
	static let shared = OptionsManager()

	@Published var options: SigningOptions {
		didSet {
			if options != _store.options {
				_store.replace(options)
			}
		}
	}

	/// Saved option profiles, kept in step with the store's persisted list.
	@Published private(set) var profiles: [SigningOptionsProfile]

	private let _store: SigningOptionsStore
	private var _cancellable: AnyCancellable?

	init(store: SigningOptionsStore = SigningOptionsStore()) {
		self._store = store
		self.options = store.options
		self.profiles = store.profiles
		self._cancellable = store.optionsPublisher
			.sink { [weak self] updated in
				guard let self, self.options != updated else { return }
				self.options = updated
			}
	}

	/// Saves options
	///
	/// Flushes the store's pending debounce so the value is queued for write
	/// before this call returns, then republishes — the settings screens call
	/// this from `onChange`, and the ones watching `objectWillChange` for
	/// unrelated state still get their tick.
	func saveOptions() {
		_store.flushPersistence()
		objectWillChange.send()
	}

	/// Resets options to default
	func resetToDefaults() {
		options = SigningOptions.defaultOptions
		saveOptions()
	}

	// MARK: Profiles

	/// Saves a snapshot of `options` under `name` and returns the stored copy.
	@discardableResult
	func addProfile(named name: String, options: SigningOptions? = nil) -> SigningOptionsProfile {
		let profile = _store.addProfile(named: name, options: options)
		profiles = _store.profiles
		return profile
	}

	/// Removes a profile. Returns whether anything was removed.
	@discardableResult
	func deleteProfile(id: UUID) -> Bool {
		let removed = _store.deleteProfile(id: id)
		if removed {
			profiles = _store.profiles
		}
		return removed
	}

	/// Applies a wholesale profile list (reorder, rename, bulk edits) and
	/// persists it once.
	func saveProfiles(_ newProfiles: [SigningOptionsProfile]) {
		_store.saveProfiles(newProfiles)
		profiles = _store.profiles
	}
}
