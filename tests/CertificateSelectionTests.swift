import Foundation

@main
struct CertificateSelectionTests {
	static func main() {
		let cba: [String?] = ["C", "B", "A"]
		let selection = CertificateSelectionSnapshot(identities: cba, selectedIndex: 1)
		expect(selection.index(in: ["D", "C", "B", "A"]) == 2, "newest-first insertion must keep B selected")
		expect(selection.index(in: ["B", "A"]) == 0, "deleting C must keep B selected")
		expect(selection.index(in: ["C", "B"]) == 1, "deleting A must keep B selected")
		expect(selection.index(in: ["C", "A"]) == -1, "deleting selected B must require explicit reselection")
		expect(selection.index(in: []) == -1, "deleting all certificates must clear selection")
		let persisted = CertificateSelectionSnapshot(identities: cba, selectedIndex: 2)
		let temporary = CertificateSelectionSnapshot(identities: cba, selectedIndex: 0)
		expect(persisted.index(in: ["B", "A"]) == 1, "persisted A must be repaired independently")
		expect(temporary.index(in: ["B", "A"]) == -1, "removed temporary C must not inherit persisted A")
		for index in [-1, 3, Int.max] {
			let invalid = CertificateSelectionSnapshot(identities: cba, selectedIndex: index)
			expect(invalid.index(in: ["D", "C", "B", "A"]) == -1, "invalid prior selection must not select arbitrary identity")
		}
		let empty = CertificateSelectionSnapshot(identities: [], selectedIndex: 0)
		expect(empty.index(in: ["A"], initialIdentity: "A") == 0, "first successful import establishes valid initial selection")
		expect(empty.index(in: ["A"]) == -1, "no implicit initial fallback")
		expect(selection.index(in: ["C", "A"], initialIdentity: "C") == -1, "initial fallback must never replace removed selected identity")
		let missingUUID = CertificateSelectionSnapshot(identities: [nil, "A"], selectedIndex: 0)
		expect(missingUUID.index(in: [nil, "A"]) == -1, "missing identity cannot safely follow an index")
		expect(selection.index(in: ["B", "B", "A"]) == -1, "ambiguous duplicate identity must fail closed")
		print("PASS: certificate selection insertion/deletion, independent bindings, initial and invalid selection")
	}

	private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
		guard condition() else { fatalError(message) }
	}
}
