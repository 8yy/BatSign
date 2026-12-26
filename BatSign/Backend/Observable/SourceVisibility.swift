import Foundation
import Combine

/// Persistent visibility preferences for repositories in the global Apps catalogue.
/// Hiding a source never removes the repository or prevents browsing it from Sources.
@MainActor
final class SourceVisibility: ObservableObject {
	static let shared = SourceVisibility()
	private static let storageKey = "BatSign.hiddenSourceIdentifiers"

	@Published private(set) var hiddenIdentifiers: Set<String>

	private init() {
		hiddenIdentifiers = Set(UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? [])
	}

	func isVisible(_ source: AltSource) -> Bool {
		!hiddenIdentifiers.contains(identifier(for: source))
	}

	func setVisible(_ visible: Bool, for source: AltSource) {
		let identifier = identifier(for: source)
		guard !identifier.isEmpty else { return }
		if visible {
			hiddenIdentifiers.remove(identifier)
		} else {
			hiddenIdentifiers.insert(identifier)
		}
		UserDefaults.standard.set(hiddenIdentifiers.sorted(), forKey: Self.storageKey)
	}

	func visibleSources<S: Sequence>(_ sources: S) -> [AltSource] where S.Element == AltSource {
		sources.filter { isVisible($0) }
	}

	private func identifier(for source: AltSource) -> String {
		let value = source.identifier ?? source.sourceURL?.absoluteString ?? ""
		return value.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}
