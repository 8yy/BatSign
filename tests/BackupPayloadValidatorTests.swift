import Foundation

@main
struct BackupPayloadValidatorTests {
    static func main() throws {
        let keys = [
            "BatSign.autoUpdateEnabled",
            "BatSign.autoUpdateInterval",
            "BatSign.perAppAutoUpdate",
            "BatSign.recentSearches"
        ]
        try testValidPayload(keys: keys)
        try testRejectsMalformedJSON(keys: keys)
        try testRequiresKnownVersion(keys: keys)
        try testRejectsInvalidSourcesAtomically(keys: keys)
        try testRejectsUnknownAndMalformedSettings(keys: keys)
        try testRejectsExcessiveCollections(keys: keys)
        try testRejectsOversizedInput(keys: keys)
        try testNewSettings()
        print("PASS: backup payload validation including source cache, launch tab and signing preferences")
    }

    private static func testValidPayload(keys: [String]) throws {
        let payload = try BackupPayloadValidator.validate(data: fixture(), managedKeys: keys)
        try expect(payload.sources == ["https://example.com/repo.json"], "valid source is preserved")
        try expect(payload.settings["BatSign.autoUpdateEnabled"] as? Bool == true, "boolean setting is preserved")
        try expect(payload.settings["BatSign.autoUpdateInterval"] as? Int == 60, "numeric setting is preserved")
        try expect(payload.settings["BatSign.perAppAutoUpdate"] as? [String: Bool] == ["com.example.app": true], "per-app map is preserved")
    }

    private static func testRejectsMalformedJSON(keys: [String]) throws {
        try expectFailure(Data("{\"format\": \"signos-backup\"".utf8), keys: keys, "malformed JSON fails")
    }

    private static func testRequiresKnownVersion(keys: [String]) throws {
        for version in [0, 2, -1] {
            try expectFailure(fixture(version: version), keys: keys, "unsupported version \(version) fails")
        }
        try expectFailure(fixture(version: nil), keys: keys, "missing version fails")
        try expectFailure(fixture(versionNumber: 1.9), keys: keys, "fractional version must not truncate to a supported integer")
    }

    private static func testRejectsInvalidSourcesAtomically(keys: [String]) throws {
        for source in ["file:///etc/passwd", "javascript:alert(1)", "https:///missing-host"] {
            try expectFailure(fixture(sources: ["https://example.com/repo.json", source]), keys: keys, "invalid source \(source) fails whole payload")
        }
        try expectFailure(fixture(sources: ["https://example.com/repo.json", "https://example.com/repo.json"]), keys: keys, "duplicate sources fail")
    }

    private static func testRejectsUnknownAndMalformedSettings(keys: [String]) throws {
        try expectFailure(fixture(settings: ["BatSign.unmanaged": true]), keys: keys, "unknown key fails whole payload")
        try expectFailure(fixture(settings: ["BatSign.autoUpdateEnabled": "yes"]), keys: keys, "wrong primitive type fails")
        try expectFailure(fixture(settings: ["BatSign.perAppAutoUpdate": ["com.example.app": "yes"]]), keys: keys, "wrong map value type fails")
        try expectFailure(fixture(settings: ["BatSign.recentSearches": Array(repeating: "search", count: 501)]), keys: keys, "oversized search history fails")
        try expectFailure(fixture(settings: ["BatSign.userTintColor": String(repeating: "x", count: BackupPayloadValidator.maximumSettingStringLength + 1)]), keys: keys + ["BatSign.userTintColor"], "oversized tint string fails")
        try expectFailure(fixture(settings: ["BatSign.autoUpdateInterval": 169]), keys: keys, "unreasonably large auto-update interval fails")
    }

    private static func testRejectsExcessiveCollections(keys: [String]) throws {
        try expectFailure(fixture(sources: Array(repeating: "https://example.com/\(UUID().uuidString)", count: BackupPayloadValidator.maximumSourceCount + 1)), keys: keys, "too many sources fail")
    }

    private static func testRejectsOversizedInput(keys: [String]) throws {
        let data = Data(repeating: 0x20, count: BackupPayloadValidator.maximumBackupBytes + 1)
        do {
            _ = try BackupPayloadValidator.validate(data: data, managedKeys: keys)
            throw TestFailure(description: "oversized bytes should fail before JSON parsing")
        } catch BackupPayloadValidator.ValidationError.backupTooLarge {
            // Expected.
        }
    }

    private static func testNewSettings() throws {
        let valid: [String: Any] = [
            "BatSign.sources.keepOffline": true,
            "BatSign.userInterfaceStyle": 2,
            "BatSign.liquidGlassLevel": 0.75,
            "BatSign.compressionMode": 9,
            "BatSign.useShareSheetForArchiving": true,
            "BatSign.selfHealRevoked": false,
            "islandSkin": "minimal",
            "BatSign.sources.refreshSeconds": -1,
            "BatSign.removeWatchPlaceholder": false,
            "BatSign.removeSupportedDevices": true,
            "BatSign.defaultTab": "activity",
            "BatSign.builtInSourceOptOutURLs": ["https://example.com/repo.json"]
        ]
        let keys = Array(valid.keys)
        let payload = try BackupPayloadValidator.validate(data: fixture(settings: valid), managedKeys: keys)
        try expect(payload.settings.count == valid.count, "new settings survive backup validation")
        for (key, value) in [
            ("BatSign.sources.keepOffline", "yes" as Any),
            ("BatSign.sources.refreshSeconds", 123 as Any),
            ("BatSign.defaultTab", "unknown-tab" as Any),
            ("BatSign.builtInSourceOptOutURLs", ["file:///private/secret"] as Any)
        ] {
            try expectFailure(fixture(settings: [key: value]), keys: keys, "invalid setting rejected: \(key)")
        }
    }

    private static func fixture(
        version: Int? = 1,
        versionNumber: Double? = nil,
        sources: [String] = ["https://example.com/repo.json"],
        settings: [String: Any] = [
            "BatSign.autoUpdateEnabled": true,
            "BatSign.autoUpdateInterval": 60,
            "BatSign.perAppAutoUpdate": ["com.example.app": true] as [String: Bool]
        ]
    ) -> Data {
        var object: [String: Any] = [
            "format": BackupPayloadValidator.format,
            "exportedAt": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_750_000_000)),
            "sources": sources,
            "settings": settings
        ]
        object["version"] = versionNumber ?? version.map(Double.init)
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func expectFailure(_ data: Data, keys: [String], _ message: String) throws {
        do {
            _ = try BackupPayloadValidator.validate(data: data, managedKeys: keys)
        } catch {
            return
        }
        throw TestFailure(description: message)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw TestFailure(description: message) }
    }
}

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(description: String) { self.description = description }
}
