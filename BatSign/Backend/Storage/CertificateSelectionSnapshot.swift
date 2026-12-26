/// Captures identity before a newest-first certificate list changes, while the
/// public signing API continues to accept a positional index.
struct CertificateSelectionSnapshot {
	private let identities: [String?]
	private let selectedIndex: Int

	init(identities: [String?], selectedIndex: Int) {
		self.identities = identities
		self.selectedIndex = selectedIndex
	}

	func index(in updatedIdentities: [String?], initialIdentity: String? = nil) -> Int {
		let identity: String?
		if identities.isEmpty {
			// Only the first successful import may establish an initial selection.
			identity = initialIdentity
		} else if identities.indices.contains(selectedIndex),
			let selected = identities[selectedIndex],
			identities.filter({ $0 == selected }).count == 1 {
			identity = selected
		} else {
			identity = nil
		}
		guard let identity else { return -1 }
		let matches = updatedIdentities.indices.filter { updatedIdentities[$0] == identity }
		// Removed, missing, or ambiguous identities require explicit reselection.
		return matches.count == 1 ? matches[0] : -1
	}
}
