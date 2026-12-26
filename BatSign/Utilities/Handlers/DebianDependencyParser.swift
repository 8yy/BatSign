import Foundation

/// Splits Debian relationship fields into comma-separated dependency groups
/// without breaking commas inside version constraints. This parses declarations
/// only; it does not resolve alternatives, versions, architecture qualifiers or
/// transitive dependencies against a package index.
enum DebianDependencyParser {
	static func groups(_ expression: String) -> [String] {
		let source = expression.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !source.isEmpty else { return [] }
		var result: [String] = []
		var start = source.startIndex
		var depth = 0
		for index in source.indices {
			switch source[index] {
			case "(": depth += 1
			case ")":
				depth -= 1
				if depth < 0 { return [source] }
			case "," where depth == 0:
				let item = source[start..<index].trimmingCharacters(in: .whitespacesAndNewlines)
				guard !item.isEmpty else { return [source] }
				result.append(item)
				start = source.index(after: index)
			default: break
			}
		}
		guard depth == 0 else { return [source] }
		let tail = source[start...].trimmingCharacters(in: .whitespacesAndNewlines)
		guard !tail.isEmpty else { return [source] }
		result.append(tail)
		return result
	}
}
