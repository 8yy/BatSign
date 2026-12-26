import Foundation

/// Fail-closed checks for ZIP central-directory metadata, run before extraction.
/// The parser intentionally rejects ZIP64 size sentinels and encrypted entries;
/// it never trusts a declared size that cannot be bounded with the central record.
enum ZipArchiveSafety {
	static func isSafeEntry(_ name: String, base: URL) -> Bool {
		let normalized = name.replacingOccurrences(of: "\\", with: "/")
		guard !normalized.isEmpty,
			!normalized.contains("\0"),
			!normalized.hasPrefix("/"),
			!(normalized.count >= 2 && normalized[normalized.index(after: normalized.startIndex)] == ":") else { return false }
		let basePath = base.standardized.path
		let resolved = base.appendingPathComponent(normalized).standardized.path
		return resolved == basePath || resolved.hasPrefix(basePath + "/")
	}

	static func entryNames(in directory: Data) -> [String]? {
		guard !directory.isEmpty, u32(directory, 0) == 0x02014b50 else { return nil }
		var names: [String] = []
		var normalizedNames = Set<String>()
		var totalExpanded: UInt64 = 0
		var offset = 0
		while offset < directory.count {
			guard names.count < 20_000, offset + 46 <= directory.count, u32(directory, offset) == 0x02014b50 else { return nil }
			guard let nameLength = u16(directory, offset + 28),
				let extraLength = u16(directory, offset + 30),
				let commentLength = u16(directory, offset + 32),
				46 + nameLength + extraLength + commentLength <= directory.count - offset else { return nil }
			let recordLength = 46 + nameLength + extraLength + commentLength
			guard let flags = u16(directory, offset + 8),
				let compressedSize = u32(directory, offset + 20),
				let expandedSize = u32(directory, offset + 24),
				let versionMadeBy = u16(directory, offset + 4),
				let externalAttributes = u32(directory, offset + 38),
				flags & 0x0001 == 0,
				compressedSize != UInt32.max,
				expandedSize != UInt32.max,
				expandedSize <= 512 * 1024 * 1024,
				totalExpanded <= 2 * 1024 * 1024 * 1024 - UInt64(expandedSize),
				(compressedSize > 0 || expandedSize == 0),
				(compressedSize == 0 || UInt64(expandedSize) <= UInt64(compressedSize) * 1000) else { return nil }
			let hostOS = versionMadeBy >> 8
			let unixMode = externalAttributes >> 16
			let unixType = unixMode & 0xF000
			// Only regular files and directories are safe to materialize.
			guard hostOS != 3 || unixType == 0 || unixType == 0x8000 || unixType == 0x4000 else { return nil }
			guard externalAttributes & 0x00000400 == 0 else { return nil } // DOS reparse point
			totalExpanded += UInt64(expandedSize)
			let nameData = directory.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
			let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
			let normalized = name.replacingOccurrences(of: "\\", with: "/").precomposedStringWithCanonicalMapping.lowercased()
			guard normalizedNames.insert(normalized).inserted else { return nil }
			names.append(name)
			offset += recordLength
		}
		guard offset == directory.count else { return nil }
		return names
	}

	private static func u16(_ data: Data, _ offset: Int) -> Int? {
		guard offset >= 0, offset + 2 <= data.count else { return nil }
		return Int(data[offset]) | (Int(data[offset + 1]) << 8)
	}

	private static func u32(_ data: Data, _ offset: Int) -> UInt32? {
		guard offset >= 0, offset + 4 <= data.count else { return nil }
		return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
	}
}
