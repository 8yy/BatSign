//
//  Decompression.swift
//  BatSign
//
//  Created by samara on 21.08.2024.
//  Copyright (c) 2024 Samara M (khcrysalis)
//

import Foundation
import SWCompression
import Compression

func boundedDecompress(_ input: Data, format: UInt8, maximumOutputBytes: Int) throws -> Data {
	var output: UnsafeMutablePointer<UInt8>?
	var outputLength = 0
	let status = input.withUnsafeBytes { bytes in
		bs_decompress_bounded(
			bytes.bindMemory(to: UInt8.self).baseAddress,
			bytes.count,
			format,
			maximumOutputBytes,
			&output,
			&outputLength
		)
	}
	guard status == 0 else {
		if status == -2 { throw TweakHandlerError.archiveLimitExceeded }
		throw TweakHandlerError.decompressionFailed("invalid or truncated compressed stream")
	}
	if outputLength == 0 {
		if let output { bs_decompress_free(output) }
		return Data()
	}
	guard let output else {
		throw TweakHandlerError.decompressionFailed("decompressor returned no output buffer")
	}
	return Data(
		bytesNoCopy: UnsafeMutableRawPointer(output),
		count: outputLength,
		deallocator: .custom { pointer, _ in bs_decompress_free(pointer) }
	)
}

func extractFile(at fileURL: inout URL) throws {
	let maximumCompressedBytes = Int64(128 * 1024 * 1024)
	let maximumExpandedBytes = 512 * 1024 * 1024
	let fileExtension = fileURL.pathExtension.lowercased()
	let fileManager = FileManager.default
	let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
	guard let fileSize = attributes[.size] as? NSNumber,
		fileSize.int64Value > 0,
		fileSize.int64Value <= (fileExtension == "tar" ? Int64(maximumExpandedBytes) : maximumCompressedBytes) else {
		throw TweakHandlerError.archiveLimitExceeded
	}
	
	if ["xz", "lzma"].contains(fileExtension) {
		throw TweakHandlerError.unsupportedFileExtension(fileExtension)
	}
	if ["bz2", "gz"].contains(fileExtension) {
		let compressed = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
		let expanded = try boundedDecompress(compressed, format: fileExtension == "gz" ? 1 : 2, maximumOutputBytes: maximumExpandedBytes)
		let outputURL = fileURL.deletingPathExtension()
		try expanded.write(to: outputURL, options: .atomic)
		fileURL = outputURL
		return
	}
	
	if fileExtension == "tar" {
		let tarData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
		do {
			try validateTarArchiveBounds(tarData, maximumEntries: 20_000, maximumExpandedBytes: maximumExpandedBytes)
		} catch TarArchiveBoundsError.archiveLimitExceeded {
			throw TweakHandlerError.archiveLimitExceeded
		} catch TarArchiveBoundsError.unsupportedEntryType(let name) {
			throw TweakHandlerError.unsupportedArchiveEntry(name)
		} catch {
			throw TweakHandlerError.decompressionFailed("invalid or truncated TAR archive")
		}
		let tarContainer = try TarContainer.open(container: tarData)
		
		let extractionDirectory = fileURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
		try fileManager.createDirectory(at: extractionDirectory, withIntermediateDirectories: true)
		var keepExtractionDirectory = false
		defer {
			if !keepExtractionDirectory {
				try? fileManager.removeItem(at: extractionDirectory)
			}
		}
		var expandedBytes = 0
		var entryCount = 0
		for entry in tarContainer {
			entryCount += 1
			guard entryCount <= 20_000 else { throw TweakHandlerError.archiveLimitExceeded }
			guard entry.info.type == .regular || entry.info.type == .directory else {
				// Reject symbolic links, hard links, devices, and unknown TAR types.
				throw TweakHandlerError.unsafeArchiveMember(entry.info.name)
			}
			if let entryData = entry.data {
				let total = expandedBytes.addingReportingOverflow(entryData.count)
				guard !total.overflow, total.partialValue <= maximumExpandedBytes else {
					throw TweakHandlerError.archiveLimitExceeded
				}
				expandedBytes = total.partialValue
			}
			// a tar entry names its own path, and one that climbs out of the
			// directory we just made would be written somewhere else entirely
			guard !isUnsafeArchiveMember(entry.info.name, base: extractionDirectory) else {
				throw TweakHandlerError.unsafeArchiveMember(entry.info.name)
			}
			
			let entryPath = extractionDirectory.appendingPathComponent(entry.info.name)
			guard !fileManager.fileExists(atPath: entryPath.path) else {
				throw TweakHandlerError.unsafeArchiveMember(entry.info.name)
			}
			
			if entry.info.type == .directory {
				try fileManager.createDirectory(at: entryPath, withIntermediateDirectories: true)
				} else if entry.info.type == .regular, let entryData = entry.data {
					// An archive need not include a record for every parent directory.
					try fileManager.createDirectory(
						at: entryPath.deletingLastPathComponent(),
						withIntermediateDirectories: true
					)
					if let attrs = try? fileManager.attributesOfItem(atPath: entryPath.path),
						attrs[.type] as? FileAttributeType == .typeSymbolicLink {
						throw TweakHandlerError.unsafeArchiveMember(entry.info.name)
					}
					try entryData.write(to: entryPath)
			}
		}
		
		fileURL = extractionDirectory
		keepExtractionDirectory = true
		return
	}
	
	throw TweakHandlerError.unsupportedFileExtension(fileExtension)
}
