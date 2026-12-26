//
//  MachOReader.swift
//  BatSign
//
//  Adapted from RyukSign, created by Ryuk (faroukbmiled).
//  https://github.com/faroukbmiled/RyukSign/blob/45c01bdeb6facf2ba317d3b045da58894a177767/RyukSign/Utilities/MachOReader.swift
//  SPDX-License-Identifier: GPL-3.0-only
//  Local hardening: bounded FAT slices, command regions, and terminated names.
//

import Foundation

/// Read-only dependency inspection. Invalid input fails closed without partial results.
enum MachOReader {
    private static let maximumFileBytes = 512 * 1024 * 1024
    private static let cpuTypeArm64: UInt32 = 0x0100000c

    /// Ordered, deduplicated LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB names.
    /// Universal binaries prefer arm64, falling back to their first slice.
    static func dylibs(forExecutableAt url: URL) -> [String] {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= maximumFileBytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= maximumFileBytes else { return [] }
        return dylibs(in: data)
    }

    private static func dylibs(in data: Data) -> [String] {
        guard let slice = slice(in: data),
              let magic = u32(data, at: slice.lowerBound, bigEndian: true) else { return [] }
        let bigEndian: Bool
        let headerSize: Int
        switch magic {
        case 0xfeedface: bigEndian = true; headerSize = 28
        case 0xcefaedfe: bigEndian = false; headerSize = 28
        case 0xfeedfacf: bigEndian = true; headerSize = 32
        case 0xcffaedfe: bigEndian = false; headerSize = 32
        default: return []
        }
        guard slice.count >= headerSize,
              let count = u32(data, at: slice.lowerBound + 16, bigEndian: bigEndian),
              let commandBytes = u32(data, at: slice.lowerBound + 20, bigEndian: bigEndian),
              Int(commandBytes) <= slice.count - headerSize,
              count <= commandBytes / 8 else { return [] }
        var cursor = slice.lowerBound + headerSize
        let commandsEnd = cursor + Int(commandBytes)
        var seen = Set<String>()
        var names: [String] = []
        for _ in 0..<Int(count) {
            guard commandsEnd - cursor >= 8,
                  let id = u32(data, at: cursor, bigEndian: bigEndian),
                  let size = u32(data, at: cursor + 4, bigEndian: bigEndian),
                  size >= 8, size % 4 == 0,
                  Int(size) <= commandsEnd - cursor else { return [] }
            let end = cursor + Int(size)
            if id == 0xc || id == 0x80000018 {
                guard size >= 24,
                      let offset = u32(data, at: cursor + 8, bigEndian: bigEndian),
                      offset >= 24, offset < size,
                      let name = cString(in: data, from: cursor + Int(offset), limit: end) else { return [] }
                if seen.insert(name).inserted { names.append(name) }
            }
            cursor = end
        }
        guard cursor == commandsEnd else { return [] }
        return names
    }

    private static func slice(in data: Data) -> Range<Int>? {
        guard let magic = u32(data, at: 0, bigEndian: true) else { return nil }
        let bigEndian: Bool
        let is64: Bool
        switch magic {
        case 0xcafebabe: bigEndian = true; is64 = false
        case 0xbebafeca: bigEndian = false; is64 = false
        case 0xcafebabf: bigEndian = true; is64 = true
        case 0xbfbafeca: bigEndian = false; is64 = true
        case 0xfeedface, 0xcefaedfe, 0xfeedfacf, 0xcffaedfe: return 0..<data.count
        default: return nil
        }
        let entrySize = is64 ? 32 : 20
        guard data.count >= 8,
              let count = u32(data, at: 4, bigEndian: bigEndian),
              count > 0, count <= 128,
              Int(count) <= (data.count - 8) / entrySize else { return nil }
        let tableEnd = 8 + Int(count) * entrySize
        var first: Range<Int>?
        var arm64: Range<Int>?
        for index in 0..<Int(count) {
            let entry = 8 + index * entrySize
            guard let cpu = u32(data, at: entry, bigEndian: bigEndian),
                  let offset = unsigned(data, at: entry + 8, bytes: is64 ? 8 : 4, bigEndian: bigEndian),
                  let size = unsigned(data, at: entry + (is64 ? 16 : 12), bytes: is64 ? 8 : 4, bigEndian: bigEndian),
                  offset >= UInt64(tableEnd), offset <= UInt64(data.count),
                  size >= 28, size <= UInt64(data.count) - offset else { return nil }
            let range = Int(offset)..<(Int(offset) + Int(size))
            if first == nil { first = range }
            if cpu == cpuTypeArm64, arm64 == nil { arm64 = range }
        }
        return arm64 ?? first
    }

    private static func cString(in data: Data, from start: Int, limit: Int) -> String? {
        guard start >= 0, start < limit, limit <= data.count else { return nil }
        let base = data.startIndex
        guard let nul = data[(base + start)..<(base + limit)].firstIndex(of: 0),
              nul > base + start else { return nil }
        return String(data: data[(base + start)..<nul], encoding: .utf8)
    }

    private static func u32(_ data: Data, at offset: Int, bigEndian: Bool) -> UInt32? {
        unsigned(data, at: offset, bytes: 4, bigEndian: bigEndian).map { UInt32($0) }
    }

    private static func unsigned(_ data: Data, at offset: Int, bytes: Int, bigEndian: Bool) -> UInt64? {
        guard offset >= 0, offset <= data.count, bytes <= data.count - offset else { return nil }
        var value: UInt64 = 0
        for index in 0..<bytes {
            let source = bigEndian ? index : bytes - 1 - index
            value = (value << 8) | UInt64(data[data.startIndex + offset + source])
        }
        return value
    }
}
