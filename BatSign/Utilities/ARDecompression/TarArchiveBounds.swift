import Foundation

enum TarArchiveBoundsError: Error, Equatable {
	case archiveLimitExceeded
	case malformedArchive
	case unsupportedEntryType(String)
}

/// Performs a small, allocation-light TAR header scan before using a parser
/// that materializes every member. The downstream parser remains responsible
/// for validating TAR checksums and full archive semantics.
func validateTarArchiveBounds(
	_ data: Data,
	maximumEntries: Int,
	maximumExpandedBytes: Int
) throws {
	let blockSize = 512
	var offset = 0
	var entryCount = 0
	var declaredPayloadBytes = 0

	while offset + blockSize <= data.count {
		let header = data[offset..<(offset + blockSize)]
		if header.allSatisfy({ $0 == 0 }) { return }

		entryCount += 1
		guard entryCount <= maximumEntries else { throw TarArchiveBoundsError.archiveLimitExceeded }

		// This extractor only permits regular files and directories. Rejecting
		// metadata/extension records also prevents PAX size overrides from making
		// this preflight disagree with the parser that follows it.
		let typeFlag = data[offset + 156]
		guard typeFlag == 0 || typeFlag == 48 || typeFlag == 53 else {
			let nameBytes = data[offset..<(offset + 100)].prefix { $0 != 0 }
			let name = String(bytes: nameBytes, encoding: .utf8) ?? "unknown member"
			throw TarArchiveBoundsError.unsupportedEntryType(name)
		}

		// TAR's size field is a 12-byte octal value. Reject base-256 and malformed
		// variants rather than guessing at a value before the actual parser runs.
		var size = 0
		var startedDigits = false
		var endedDigits = false
		for index in (offset + 124)..<(offset + 136) {
			let byte = data[index]
			if byte == 0 {
				endedDigits = true
				continue
			}
			if byte == 0x20 {
				if startedDigits { endedDigits = true }
				continue
			}
			guard !endedDigits, byte >= 48, byte <= 55 else {
				throw TarArchiveBoundsError.malformedArchive
			}
			startedDigits = true
			let (multiplied, multiplyOverflow) = size.multipliedReportingOverflow(by: 8)
			let (next, addOverflow) = multiplied.addingReportingOverflow(Int(byte - 48))
			guard !multiplyOverflow, !addOverflow else { throw TarArchiveBoundsError.archiveLimitExceeded }
			size = next
		}

		if typeFlag == 53 && size != 0 { throw TarArchiveBoundsError.malformedArchive }
		let (declaredTotal, totalOverflow) = declaredPayloadBytes.addingReportingOverflow(size)
		guard !totalOverflow, declaredTotal <= maximumExpandedBytes else {
			throw TarArchiveBoundsError.archiveLimitExceeded
		}
		declaredPayloadBytes = declaredTotal

		let payloadStart = offset + blockSize
		let (payloadEnd, payloadOverflow) = payloadStart.addingReportingOverflow(size)
		let (roundedSize, roundingOverflow) = size.addingReportingOverflow(blockSize - 1)
		guard !payloadOverflow, !roundingOverflow else { throw TarArchiveBoundsError.archiveLimitExceeded }
		let paddedSize = roundedSize & ~(blockSize - 1)
		let (nextOffset, offsetOverflow) = payloadStart.addingReportingOverflow(paddedSize)
		guard !offsetOverflow, payloadEnd <= data.count, nextOffset <= data.count else {
			throw TarArchiveBoundsError.malformedArchive
		}
		offset = nextOffset
	}

	guard offset == data.count else { throw TarArchiveBoundsError.malformedArchive }
}
