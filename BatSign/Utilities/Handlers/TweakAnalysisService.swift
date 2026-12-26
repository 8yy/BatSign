//
//  TweakAnalysisService.swift
//  BatSign
//
//  Read-only analysis primitives for tweak binaries and Debian packages.
//  This intentionally does not share implementation with an upstream analyzer.
//

import Foundation
import SWCompression

struct TweakMachOAnalysis: Equatable {
    let fileName: String
    let linkedLibraries: [String]
    let rpaths: [String]
    let warnings: [String]

    var usesRPath: Bool { !rpaths.isEmpty }
}

struct TweakDebControl: Equatable {
    let package: String?
    let version: String?
    let architecture: String?
    let maintainer: String?
    let depends: [String]
    let description: String?
    let rawFields: [String: String]
}

struct TweakIPAExtraction {
    let workingDirectory: URL
    let payloadDirectory: URL
    let appDirectories: [URL]

    func cleanup() {
        try? FileManager.default.removeItem(at: workingDirectory)
    }
}

enum TweakAnalysisError: Error, LocalizedError {
    case unreadableFile
    case unsupportedMachO
    case malformedMachO
    case missingDebControl
    case missingDebData
    case invalidDebControl
    case unsafeArchiveEntry(String)
    case ipaPayloadNotFound
    case noTweakComponentsFound
    case archiveLimitExceeded

    var errorDescription: String? {
        switch self {
        case .unreadableFile: return "The selected file could not be read."
        case .unsupportedMachO: return "The file is not a supported Mach-O binary."
        case .malformedMachO: return "The Mach-O load commands are malformed or truncated."
        case .missingDebControl: return "The Debian package does not contain a control archive."
        case .missingDebData: return "The Debian package does not contain a data archive."
        case .invalidDebControl: return "The Debian control metadata is malformed."
        case .unsafeArchiveEntry(let name): return "The archive contains an unsafe path: \(name)"
        case .ipaPayloadNotFound: return "The IPA does not contain a Payload directory with an app."
        case .noTweakComponentsFound: return "The archive contains no supported tweak components (.dylib, .deb, .framework, .bundle or .appex)."
        case .archiveLimitExceeded: return "The package exceeds safe analysis limits."
        }
    }
}

/// Read-only counterpart to the analysis pieces of tweak-management tools.
/// Call from a background task; it does not access UI state or mutate signed apps.
enum TweakAnalysisService {
    private static let maximumBinaryBytes = 512 * 1024 * 1024
    private static let maximumDebBytes = AR.maximumPackageBytes
    private static let maximumControlBytes = 1024 * 1024
    private static let maximumTarBytes = 512 * 1024 * 1024
    private static let maximumExpandedControlArchiveBytes = 8 * 1024 * 1024
    private static let maximumTarMembers = 20_000

    // MARK: Mach-O load commands

    /// Lists dependencies with the bounded read-only Foundation reader and
    /// separately validates LC_RPATH for analysis warnings.
    static func analyzeMachO(at url: URL) throws -> TweakMachOAnalysis {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value > 0,
              size.int64Value <= Int64(maximumBinaryBytes) else {
            throw TweakAnalysisError.unreadableFile
        }
        let data: Data
        do { data = try Data(contentsOf: url, options: [.mappedIfSafe]) }
        catch { throw TweakAnalysisError.unreadableFile }

        let rpaths = try parseRPaths(in: data)
        let linked = MachOReader.dylibs(forExecutableAt: url)
        var warnings: [String] = []
        if linked.contains(where: { $0.hasPrefix("/") && !$0.hasPrefix("/System/Library/") && !$0.hasPrefix("/usr/lib/") }) {
            warnings.append("One or more linked libraries use absolute paths outside standard system-library roots.")
        }
        if linked.contains(where: { $0.hasPrefix("@rpath/") }) && rpaths.isEmpty {
            warnings.append("The binary links a library using @rpath but declares no LC_RPATH entries.")
        }
        let uniqueLinked = Array(NSOrderedSet(array: linked)) as? [String] ?? linked
        return TweakMachOAnalysis(fileName: url.lastPathComponent, linkedLibraries: uniqueLinked, rpaths: rpaths, warnings: warnings)
    }

    /// Parse only the LC_RPATH commands in a synthetic/loaded Mach-O data blob.
    /// Kept internal to support unit tests without invoking the engine on a real file.
    static func rpaths(inMachOData data: Data) throws -> [String] {
        try parseRPaths(in: data)
    }

    /// Parses thin 32/64-bit Mach-O and FAT/FAT64 slices. Bounds checks happen
    /// before dereferencing every header, command, and string.
    private static func parseRPaths(in data: Data) throws -> [String] {
        guard data.count >= 4, let magic = u32(data, 0, littleEndian: false) else {
            throw TweakAnalysisError.unsupportedMachO
        }
        var slices: [(Int, Int)] = []
        switch magic {
        case 0xfeedface, 0xcefaedfe, 0xfeedfacf, 0xcffaedfe:
            slices = [(0, data.count)]
        case 0xcafebabe, 0xbebafeca:
            let little = magic == 0xbebafeca
            guard let count = u32(data, 4, littleEndian: little), count > 0, count <= 128,
                  8 + Int(count) * 20 <= data.count else { throw TweakAnalysisError.malformedMachO }
            for index in 0..<Int(count) {
                let base = 8 + index * 20
                guard let offset = u32(data, base + 8, littleEndian: little),
                      let size = u32(data, base + 12, littleEndian: little),
                      size >= 28, UInt64(offset) + UInt64(size) <= UInt64(data.count) else {
                    throw TweakAnalysisError.malformedMachO
                }
                slices.append((Int(offset), Int(size)))
            }
        case 0xcafebabf, 0xbfbafeca:
            let little = magic == 0xbfbafeca
            guard let count = u32(data, 4, littleEndian: little), count > 0, count <= 128,
                  8 + Int(count) * 32 <= data.count else { throw TweakAnalysisError.malformedMachO }
            for index in 0..<Int(count) {
                let base = 8 + index * 32
                guard let offset = u64(data, base + 8, littleEndian: little),
                      let size = u64(data, base + 16, littleEndian: little),
                      size >= 28, offset <= UInt64(Int.max), size <= UInt64(Int.max),
                      offset + size <= UInt64(data.count) else { throw TweakAnalysisError.malformedMachO }
                slices.append((Int(offset), Int(size)))
            }
        default:
            throw TweakAnalysisError.unsupportedMachO
        }

        var result: [String] = []
        for (start, length) in slices {
            let slice = data.subdata(in: start..<(start + length))
            guard let sliceMagic = u32(slice, 0, littleEndian: false) else { throw TweakAnalysisError.malformedMachO }
            let little: Bool
            let headerSize: Int
            switch sliceMagic {
            case 0xfeedface: little = false; headerSize = 28
            case 0xcefaedfe: little = true; headerSize = 28
            case 0xfeedfacf: little = false; headerSize = 32
            case 0xcffaedfe: little = true; headerSize = 32
            default: throw TweakAnalysisError.unsupportedMachO
            }
            guard let ncmds = u32(slice, 16, littleEndian: little),
                  let sizeofcmds = u32(slice, 20, littleEndian: little),
                  ncmds <= 100_000,
                  UInt64(headerSize) + UInt64(sizeofcmds) <= UInt64(slice.count) else {
                throw TweakAnalysisError.malformedMachO
            }
            var cursor = headerSize
            let commandEnd = cursor + Int(sizeofcmds)
            for _ in 0..<Int(ncmds) {
                guard cursor <= commandEnd - 8,
                      let command = u32(slice, cursor, littleEndian: little),
                      let commandSize = u32(slice, cursor + 4, littleEndian: little),
                      commandSize >= 8,
                      UInt64(cursor) + UInt64(commandSize) <= UInt64(commandEnd) else {
                    throw TweakAnalysisError.malformedMachO
                }
                if command == 0x8000001c {
                    guard commandSize >= 12,
                          let pathOffset = u32(slice, cursor + 8, littleEndian: little),
                          pathOffset >= 12, pathOffset < commandSize else {
                        throw TweakAnalysisError.malformedMachO
                    }
                    let pathStart = cursor + Int(pathOffset)
                    let pathEnd = cursor + Int(commandSize)
                    guard let nul = slice[pathStart..<pathEnd].firstIndex(of: 0),
                          let path = String(data: slice.subdata(in: pathStart..<nul), encoding: .utf8),
                          !path.isEmpty else { throw TweakAnalysisError.malformedMachO }
                    if !result.contains(path) { result.append(path) }
                }
                cursor += Int(commandSize)
            }
            guard cursor <= commandEnd else { throw TweakAnalysisError.malformedMachO }
        }
        return result
    }

    private static func u32(_ data: Data, _ offset: Int, littleEndian: Bool) -> UInt32? {
        guard offset >= 0, offset <= data.count, data.count - offset >= 4 else { return nil }
        var value: UInt32 = 0
        for index in 0..<4 {
            let sourceIndex = littleEndian ? (3 - index) : index
            value = (value << 8) | UInt32(data[offset + sourceIndex])
        }
        return value
    }

    private static func u64(_ data: Data, _ offset: Int, littleEndian: Bool) -> UInt64? {
        guard offset >= 0, offset <= data.count, data.count - offset >= 8 else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            let sourceIndex = littleEndian ? (7 - index) : index
            value = (value << 8) | UInt64(data[offset + sourceIndex])
        }
        return value
    }

    // MARK: Debian control metadata

    /// Reads and parses control metadata from a .deb without writing archive
    /// members to disk. It only reports dependency declarations; it does not
    /// attempt dependency resolution or extraction of the data payload.
    static func readDebControl(at url: URL) async throws -> TweakDebControl {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value > 0,
              size.int64Value <= Int64(maximumDebBytes) else {
            throw TweakAnalysisError.archiveLimitExceeded
        }
        let members = try await AR(with: url).extract()
        var controlMembers: [ARFileModel] = []
        var hasData = false
        var names = Set<String>()
        for member in members {
            guard names.insert(member.name).inserted else { throw TweakAnalysisError.invalidDebControl }
            if member.name == "control.tar" || member.name.hasPrefix("control.tar.") { controlMembers.append(member) }
            if member.name == "data.tar" || member.name.hasPrefix("data.tar.") { hasData = true }
        }
        guard !controlMembers.isEmpty else { throw TweakAnalysisError.missingDebControl }
        guard hasData else { throw TweakAnalysisError.missingDebData }
        let controlData = try firstControlData(from: controlMembers)
        guard controlData.count <= maximumControlBytes,
              let text = String(data: controlData, encoding: .utf8) else {
            throw TweakAnalysisError.invalidDebControl
        }
        let fields = try parseControlFields(text)
		let depends = DebianDependencyParser.groups(fields["Depends"] ?? "")
        return TweakDebControl(
            package: fields["Package"], version: fields["Version"], architecture: fields["Architecture"],
            maintainer: fields["Maintainer"], depends: depends, description: fields["Description"], rawFields: fields
        )
    }

    private static func firstControlData(from members: [ARFileModel]) throws -> Data {
        for member in members where member.name.hasPrefix("control.tar") {
            let tarData: Data?
            switch member.name {
            case "control.tar": tarData = member.content
				case "control.tar.gz":
					tarData = try boundedDecompress(member.content, format: 1, maximumOutputBytes: maximumExpandedControlArchiveBytes)
				case "control.tar.bz2":
					tarData = try boundedDecompress(member.content, format: 2, maximumOutputBytes: maximumExpandedControlArchiveBytes)
				case "control.tar.xz", "control.tar.lzma":
					throw TweakAnalysisError.archiveLimitExceeded
            default: continue
            }
            guard let archive = tarData,
                  archive.count <= maximumExpandedControlArchiveBytes,
                  archive.count <= maximumTarBytes else {
                if let archive = tarData, archive.count > maximumExpandedControlArchiveBytes {
                    throw TweakAnalysisError.archiveLimitExceeded
                }
                continue
            }
            let entries: [TarEntry]
            do { entries = try TarContainer.open(container: archive) }
            catch { continue }
            guard entries.count <= maximumTarMembers else { throw TweakAnalysisError.archiveLimitExceeded }
            for entry in entries where entry.info.type == .regular && (entry.info.name == "./control" || entry.info.name == "control") {
                guard let data = entry.data, data.count <= maximumControlBytes else {
                    throw TweakAnalysisError.archiveLimitExceeded
                }
                return data
            }
        }
        throw TweakAnalysisError.missingDebControl
    }

    private static func parseControlFields(_ text: String) throws -> [String: String] {
        var fields: [String: String] = [:]
        var currentKey: String?
        var currentLines: [String] = []

        func commit() {
            guard let key = currentKey else { return }
            fields[key] = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for line in text.components(separatedBy: .newlines) {
            if line.isEmpty {
                commit()
                currentKey = nil
                currentLines = []
                continue
            }
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                guard currentKey != nil else { throw TweakAnalysisError.invalidDebControl }
                currentLines.append(String(line.dropFirst()))
                continue
            }
            commit()
            guard let colon = line.firstIndex(of: ":") else { throw TweakAnalysisError.invalidDebControl }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  key.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" }) else {
                throw TweakAnalysisError.invalidDebControl
            }
            currentKey = key
            currentLines = [value]
        }
        commit()
        guard !fields.isEmpty, fields["Package"] != nil else { throw TweakAnalysisError.invalidDebControl }
        return fields
    }

    // MARK: IPA extraction

	/// Stages an IPA/TIPA or a ZIP containing an IPA-like Payload directory or
	/// standalone tweak components. AppFileHandler validates central-directory
	/// paths, entry sizes/counts and refuses links before extraction. Caller must
	/// remove workingDirectory after copying selected candidates into the Vault.
	static func extractIPAForAnalysis(_ ipaURL: URL) async throws -> TweakIPAExtraction {
		let fileExtension = ipaURL.pathExtension.lowercased()
		guard ["ipa", "tipa", "zip"].contains(fileExtension) else {
			throw TweakAnalysisError.ipaPayloadNotFound
		}
		let archiveAttributes = try? FileManager.default.attributesOfItem(atPath: ipaURL.path)
		guard let archiveSize = archiveAttributes?[.size] as? NSNumber,
			archiveSize.int64Value > 0, archiveSize.int64Value <= 1024 * 1024 * 1024 else {
			throw TweakAnalysisError.archiveLimitExceeded
		}
		let handler = AppFileHandler(file: ipaURL, install: false)
		do {
			try await handler.copy()
			try await handler.extract()
			guard let stagedPayload = handler.uniqueWorkDirPayload else { throw TweakAnalysisError.ipaPayloadNotFound }
			let manager = FileManager.default
			let hasPayload = manager.fileExists(atPath: stagedPayload.path)
			let root = hasPayload ? stagedPayload : stagedPayload.deletingLastPathComponent()
			let apps = hasPayload ? try manager.contentsOfDirectory(
				at: stagedPayload, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
			).filter { $0.pathExtension.lowercased() == "app" } : []
			if fileExtension != "zip" && apps.isEmpty { throw TweakAnalysisError.ipaPayloadNotFound }
				if fileExtension == "zip" && apps.isEmpty {
					let rootEntries = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
					// A valid component ZIP can group files under a directory (e.g.
					// Tweaks/Package/Tweak.dylib). Do not require a component extension
					// at the archive root; the Vault's bounded, symlink-rejecting recursive
					// discovery pass decides whether anything importable exists.
					guard !rootEntries.isEmpty else { throw TweakAnalysisError.noTweakComponentsFound }
				}
			return TweakIPAExtraction(
				workingDirectory: stagedPayload.deletingLastPathComponent(), payloadDirectory: root, appDirectories: apps.isEmpty ? [root] : apps
			)
        } catch {
            try? await handler.clean()
            throw error
        }
    }
}
