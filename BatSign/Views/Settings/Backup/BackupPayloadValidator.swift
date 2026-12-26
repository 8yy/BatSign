import Foundation
import CoreFoundation

enum BackupPayloadValidator {
    static let format = "signos-backup"
    static let currentVersion = 1
    static let maximumBackupBytes = 5 * 1024 * 1024
    static let maximumSourceCount = 100
    static let maximumSourceURLLength = 2_048
    static let maximumSettingsCount = 64
    static let maximumSettingStringLength = 16_384
    static let maximumRecentSearchCount = 500

    struct Payload {
        let sources: [String]
        let settings: [String: Any]
    }

    enum ValidationError: LocalizedError {
        case backupTooLarge
        case invalidJSON
        case invalidFormatOrVersion
        case invalidSources
        case invalidSettings

        var errorDescription: String? {
            switch self {
            case .backupTooLarge: return "Backup file exceeds the 5 MB limit."
            case .invalidJSON: return "Backup file contains malformed JSON."
            case .invalidFormatOrVersion: return "Backup format or version is unsupported."
            case .invalidSources: return "Backup source list is invalid."
            case .invalidSettings: return "Backup settings are invalid."
            }
        }
    }

    static func validate(data: Data, managedKeys: [String]) throws -> Payload {
        guard data.count <= maximumBackupBytes else { throw ValidationError.backupTooLarge }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ValidationError.invalidJSON
        }

        guard
            let dictionary = object as? [String: Any],
            dictionary["format"] as? String == format,
            let version = dictionary["version"] as? NSNumber,
            CFGetTypeID(version) != CFBooleanGetTypeID(),
            version.doubleValue.isFinite,
            version.doubleValue == Double(currentVersion),
            let exportedAt = dictionary["exportedAt"] as? String,
            ISO8601DateFormatter().date(from: exportedAt) != nil,
            let sourceValues = dictionary["sources"] as? [Any],
            let rawSettings = dictionary["settings"] as? [String: Any]
        else {
            throw ValidationError.invalidFormatOrVersion
        }

        guard sourceValues.count <= maximumSourceCount else { throw ValidationError.invalidSources }
        var sources: [String] = []
        var seenSources = Set<String>()
        for value in sourceValues {
            guard
                let source = value as? String,
                !source.isEmpty,
                source.utf8.count <= maximumSourceURLLength,
                let url = URL(string: source),
                let scheme = url.scheme?.lowercased(),
                ["http", "https"].contains(scheme),
                let host = url.host, !host.isEmpty
            else { throw ValidationError.invalidSources }
            guard seenSources.insert(source).inserted else { throw ValidationError.invalidSources }
            sources.append(source)
        }

        guard rawSettings.count <= maximumSettingsCount else { throw ValidationError.invalidSettings }
        let allowedKeys = Set(managedKeys)
        var settings: [String: Any] = [:]
        for (key, value) in rawSettings {
            guard allowedKeys.contains(key), isValidSetting(value, key: key) else {
                throw ValidationError.invalidSettings
            }
            settings[key] = value
        }

        return Payload(sources: sources, settings: settings)
    }

    private static func isValidSetting(_ value: Any, key: String) -> Bool {
        let booleanKeys: Set<String> = [
            "BatSign.autoUpdateEnabled", "BatSign.autoUpdateWifiOnly",
            "BatSign.autoUpdateNightOnly", "BatSign.autoSignEnabled",
            "BatSign.autoRenewEnabled", "BatSign.autoDeleteOldVersions",
            "BatSign.notificationsEnabled", "BatSign.badgeUpdates",
            "BatSign.biometricLock", "BatSign.sources.keepOffline",
            "BatSign.removeWatchPlaceholder", "BatSign.removeSupportedDevices",
            "BatSign.selfHealRevoked", "BatSign.useShareSheetForArchiving"
        ]
        if booleanKeys.contains(key) { return isJSONBoolean(value) }
        if key == "islandSkin" {
            return (value as? String).map { ["pixel", "bat", "minimal", "block"].contains($0) } ?? false
        }
        if key == "BatSign.userInterfaceStyle" || key == "BatSign.liquidGlassLevel" || key == "BatSign.compressionMode" {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
            let allowed: [Double] = key == "BatSign.userInterfaceStyle" ? [0, 1, 2] : (key == "BatSign.liquidGlassLevel" ? [0, 0.25, 0.5, 0.75, 1] : [-1, 0, 1, 9])
            return allowed.contains(number.doubleValue)
        }
        if key == "BatSign.defaultTab" {
            guard let tab = value as? String else { return false }
            return ["activity", "apps", "settings", "sources", "today", "library", "search", "updates"].contains(tab)
        }
        if key == "BatSign.sources.refreshSeconds" {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
            return [-1.0, 0, 900, 1800, 3600, 21600, 86400].contains(number.doubleValue)
        }
        if key == "BatSign.builtInSourceOptOutURLs" {
            guard let urls = value as? [String], urls.count <= maximumSourceCount else { return false }
            return urls.allSatisfy { text in
                guard text.utf8.count <= maximumSourceURLLength, let url = URL(string: text) else { return false }
                return ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
            }
        }
        if key == "BatSign.autoUpdateInterval" {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
            let interval = number.doubleValue
            return interval.isFinite && interval >= 0 && interval <= 24 * 7 && interval.rounded() == interval
        }
        if key == "BatSign.perAppAutoUpdate" || key == "BatSign.sourceAutoUpdate" {
            guard let dictionary = value as? [String: Any], dictionary.count <= 500 else { return false }
            return dictionary.allSatisfy { entry in
                !entry.key.isEmpty && entry.key.utf8.count <= 512 && isJSONBoolean(entry.value)
            }
        }
        if key == "BatSign.recentSearches" {
            guard let array = value as? [Any], array.count <= maximumRecentSearchCount else { return false }
            return array.allSatisfy { element in
                guard let string = element as? String else { return false }
                return string.utf8.count <= maximumSettingStringLength
            }
        }
        if key == "BatSign.selectedCert" {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
            let index = number.doubleValue
            return index.isFinite && index >= 0 && index.rounded() == index
        }
        if key == "BatSign.userTintColor" {
            guard let string = value as? String else { return false }
            return string.utf8.count <= maximumSettingStringLength
        }
        if value is NSNull { return false }
        if let values = value as? [String: Any] {
            guard key == "BatSign.perAppAutoUpdate", values.count <= 500 else { return false }
            return values.allSatisfy { entry in
                !entry.key.isEmpty && entry.key.utf8.count <= 512 && isJSONBoolean(entry.value)
            }
        }
        if let values = value as? [String] {
            guard values.count <= maximumRecentSearchCount else { return false }
            return values.allSatisfy { $0.utf8.count <= maximumSettingStringLength }
        }
        if let string = value as? String {
            return string.utf8.count <= maximumSettingStringLength
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return true }
            return number.doubleValue.isFinite
        }
        return false
    }

    private static func isJSONBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
