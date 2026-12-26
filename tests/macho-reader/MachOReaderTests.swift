import Foundation

@main
struct MachOReaderTests {
    static var checks = 0
    static func expect(_ condition: Bool, _ label: String) {
        checks += 1
        guard condition else { fatalError("FAIL: \(label)") }
    }
    static func word(_ value: UInt64, bytes: Int = 4, big: Bool = false) -> Data {
        Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> ((big ? bytes - 1 - $0 : $0) * 8)) })
    }
    static func put(_ value: UInt64, at offset: Int, into data: inout Data, bytes: Int = 4, big: Bool = false) {
        data.replaceSubrange(offset..<(offset + bytes), with: word(value, bytes: bytes, big: big))
    }
    static func command(_ name: String, id: UInt64 = 0xc, big: Bool = false) -> Data {
        var data = Data(repeating: 0, count: ((24 + name.utf8.count + 1 + 7) / 8) * 8)
        put(id, at: 0, into: &data, big: big)
        put(UInt64(data.count), at: 4, into: &data, big: big)
        put(24, at: 8, into: &data, big: big)
        data.replaceSubrange(24..<(24 + name.utf8.count), with: name.utf8)
        return data
    }
    static func thin(_ commands: [Data], big: Bool = false, is64: Bool = true) -> Data {
        var data = Data(repeating: 0, count: is64 ? 32 : 28)
        put(is64 ? 0xfeedfacf : 0xfeedface, at: 0, into: &data, big: big)
        put(is64 ? 0x0100000c : 12, at: 4, into: &data, big: big)
        put(6, at: 12, into: &data, big: big)
        put(UInt64(commands.count), at: 16, into: &data, big: big)
        put(UInt64(commands.reduce(0) { $0 + $1.count }), at: 20, into: &data, big: big)
        commands.forEach { data.append($0) }
        return data
    }
    static func fat(_ slices: [Data], is64: Bool = false, big: Bool = true) -> Data {
        let entrySize = is64 ? 32 : 20
        var data = Data(repeating: 0, count: 8 + slices.count * entrySize)
        put(is64 ? 0xcafebabf : 0xcafebabe, at: 0, into: &data, big: big)
        put(UInt64(slices.count), at: 4, into: &data, big: big)
        for (index, slice) in slices.enumerated() {
            let entry = 8 + index * entrySize
            put(index == slices.count - 1 ? 0x0100000c : 0x01000007, at: entry, into: &data, big: big)
            put(UInt64(data.count), at: entry + 8, into: &data, bytes: is64 ? 8 : 4, big: big)
            put(UInt64(slice.count), at: entry + (is64 ? 16 : 12), into: &data, bytes: is64 ? 8 : 4, big: big)
            data.append(slice)
        }
        return data
    }
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.dylib")
        func read(_ data: Data) throws -> [String] {
            try data.write(to: url)
            return MachOReader.dylibs(forExecutableAt: url)
        }
        let name = "@rpath/Example.framework/Example"
        let system = "/usr/lib/libSystem.B.dylib"
        let valid = thin([command(name), command(system, id: 0x80000018), command(name)])
        expect(try read(valid) == [name, system], "ordered array deduplicates strong and weak dependencies")
        for big in [false, true] {
            for is64 in [false, true] {
                expect(try read(thin([command(name, big: big)], big: big, is64: is64)) == [name], "thin endian/width")
                expect(try read(fat([thin([command(system)]), valid], is64: is64, big: big)) == [name, system], "FAT endian/width selects arm64")
            }
        }
        for length in 0..<valid.count {
            expect(try read(Data(valid.prefix(length))).isEmpty, "truncated thin rejects complete partial output")
        }
        expect(try read(Data("not a Mach-O".utf8)).isEmpty, "non-Mach-O")
        var fallback = fat([valid])
        put(0x01000007, at: 8, into: &fallback, big: true)
        expect(try read(fallback) == [name, system], "FAT first-slice fallback without arm64")
        var shortCommand = command(name)
        put(8, at: 4, into: &shortCommand)
        expect(try read(thin([shortCommand])).isEmpty, "dylib command requires complete 24-byte header")
        var invalidUTF8 = command(name)
        invalidUTF8[24] = 0xff
        expect(try read(thin([invalidUTF8])).isEmpty, "invalid UTF8 rejected")
        var emptyName = command(name)
        emptyName[24] = 0
        expect(try read(thin([emptyName])).isEmpty, "empty name rejected")
        var broken = valid
        put(7, at: 36, into: &broken)
        expect(try read(broken).isEmpty, "cmdsize below header")
        put(UInt64(UInt32.max), at: 36, into: &broken)
        expect(try read(broken).isEmpty, "oversized cmdsize")
        for offset: UInt64 in [0, 8, 23, UInt64(command(name).count), UInt64(UInt32.max)] {
            broken = valid
            put(offset, at: 40, into: &broken)
            expect(try read(broken).isEmpty, "name offset stays inside dylib command payload")
        }
        var unterminated = command(name)
        for index in 24..<unterminated.count { unterminated[index] = 65 }
        expect(try read(thin([unterminated])).isEmpty, "unterminated name rejected")
        broken = valid
        put(8, at: 20, into: &broken)
        expect(try read(broken).isEmpty, "commands cannot escape sizeofcmds")
        broken = valid
        put(UInt64(UInt32.max), at: 16, into: &broken)
        expect(try read(broken).isEmpty, "command count bounded by region")
        for is64 in [false, true] {
            var universal = fat([valid], is64: is64)
            let sizeField = is64 ? 24 : 20
            put(32, at: sizeField, into: &universal, bytes: is64 ? 8 : 4, big: true)
            expect(try read(universal).isEmpty, "commands cannot escape FAT slice size")
            put(UInt64.max >> (is64 ? 0 : 32), at: 16, into: &universal, bytes: is64 ? 8 : 4, big: true)
            expect(try read(universal).isEmpty, "FAT huge offset cannot overflow")
        }
        let universal = fat([valid])
        for length in 0..<universal.count {
            expect(try read(Data(universal.prefix(length))).isEmpty, "truncated FAT")
        }
        expect(MachOReader.dylibs(forExecutableAt: directory.appendingPathComponent("missing")).isEmpty, "unreadable file")
        let realisticURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let realistic = MachOReader.dylibs(forExecutableAt: realisticURL)
        expect(realistic.contains(system), "clang-built realistic dylib links libSystem")
        expect(!realistic.contains("@rpath/ReaderFixture.dylib"), "LC_ID_DYLIB excluded")
        print("PASS: \(checks) MachOReader checks, including clang-built dylib")
    }
}
