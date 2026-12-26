import Foundation

/// Shared subscription inventory. Definitions are not decoded or validated feeds.
enum BuiltInSourceCatalog {
	enum SourceKind: String, Sendable {
		case sideload = "Sideload library"
		case jailbreak = "Jailbreak / package manager"
		case signing = "Signing app"
	}

	struct SourceDefinition: Identifiable, Sendable {
		let name: String
		let urlString: String
		let kind: SourceKind
		let note: String
		var isBuiltIn: Bool = false
		var id: String { urlString }
		var url: URL? { URL(string: urlString) }
	}

	static let definitions: [SourceDefinition] = [
		.init(name: "BatSign Repository", urlString: "https://raw.githubusercontent.com/8yy/BatSign/main/app-repo.json", kind: .signing, note: "Official BatSign updates and app metadata.", isBuiltIn: true),
		.init(name: "OwO Network", urlString: "https://repo.owo.network/", kind: .sideload, note: "Large IPA library for sideloading."),
		.init(name: "Alan’s Gigantic Repo (FastSign)", urlString: "https://fastsign.dev/repo.json", kind: .sideload, note: "Very large, broad IPA catalogue; fetch may be slower."),
		.init(name: "AppTesters IPA Repo", urlString: "https://repository.apptesters.org", kind: .sideload, note: "Large third-party IPA library."),
		.init(name: "CyPwn Repository", urlString: "https://ipa.cypwn.xyz/cypwn.json", kind: .jailbreak, note: "Includes jailbreak tools, tweaks, themes and regular IPAs; not every package is a stock-iOS app."),
		.init(name: "TTJB IPA Repo", urlString: "https://ipa.thuthuatjb.com/repo", kind: .sideload, note: "Large IPA catalogue."),
		.init(name: "Neoncat-OG IPA Library (ESign)", urlString: "https://raw.githubusercontent.com/Neoncat-OG/TrollStore-IPAs/main/apps_esign.json", kind: .sideload, note: "ESign-format IPA library; the repository name mentions TrollStore, so individual packages may have install-method requirements."),
		.init(name: "iKiraPlus IPA Store", urlString: "https://ikiraplus.pages.dev/IPA-EN.json", kind: .sideload, note: "IPA catalogue."),
		.init(name: "IPA Vault", urlString: "https://repo.ipavault.app", kind: .sideload, note: "IPA library; URL appeared twice in the supplied list and is shown once.")
	]

    private static let optOutKey = "BatSign.builtInSourceOptOutURLs"

    static func urlKey(_ value: String) -> String {
        let legacyVault = "https://raw.githubusercontent.com/927tx/IPA-Vault/refs/heads/main/ipavaultsource.json"
        if value.trimmingCharacters(in: .whitespacesAndNewlines) == legacyVault { return "https://repo.ipavault.app" }
        guard var components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return value }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        components.fragment = nil
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.string ?? value
    }

    static func definition(for urlString: String) -> SourceDefinition? {
        definitions.first { urlKey($0.urlString) == urlKey(urlString) }
    }

    static func isOptedOut(_ urlString: String, defaults: UserDefaults = .standard) -> Bool {
        Set(defaults.stringArray(forKey: optOutKey) ?? []).contains(urlKey(urlString))
    }

    static func setOptedOut(_ optedOut: Bool, urlString: String, defaults: UserDefaults = .standard) {
        guard definition(for: urlString) != nil else { return }
        var urls = Set(defaults.stringArray(forKey: optOutKey) ?? [])
        let key = urlKey(urlString)
        if optedOut { urls.insert(key) } else { urls.remove(key) }
        defaults.set(urls.sorted(), forKey: optOutKey)
    }

    static func missingSources(existingURLs: Set<String>, existingIdentifiers: Set<String>, defaults: UserDefaults = .standard) -> [SourceDefinition] {
        let urls = Set(existingURLs.map(urlKey))
        return definitions.filter {
            !urls.contains(urlKey($0.urlString)) && !existingIdentifiers.contains($0.id) && !isOptedOut($0.urlString, defaults: defaults)
        }
    }
}
