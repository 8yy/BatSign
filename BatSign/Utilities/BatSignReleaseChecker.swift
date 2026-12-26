// Original BatSign release discovery. No download, signing, or installation capability.
import Foundation

struct BatSignVersion: Comparable {
    private let components: [String]

    init?(_ raw: String) {
        guard raw.utf8.count <= 256 else { return nil }
        let value = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 16,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var normalized = parts.map { part -> String in
            let digits = part.drop(while: { $0 == "0" })
            return digits.isEmpty ? "0" : String(digits)
        }
        while normalized.count > 1 && normalized.last == "0" { normalized.removeLast() }
        components = normalized
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : "0"
            let right = index < rhs.components.count ? rhs.components[index] : "0"
            if left.count != right.count { return left.count < right.count }
            if left != right { return left < right }
        }
        return false
    }
}

enum BatSignReleasePolicy {
    static let endpoint = URL(string: "https://api.github.com/repos/8yy/BatSign/releases?per_page=100")!

    static func releaseURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 2_048,
              let parts = URLComponents(string: raw), parts.scheme == "https",
              parts.host == "github.com", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let segments = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count == 6, segments[0].isEmpty,
              segments[1] == "8yy", segments[2] == "BatSign",
              segments[3] == "releases", segments[4] == "tag",
              let tag = String(segments[5]).removingPercentEncoding,
              !tag.isEmpty, tag != ".", tag != "..",
              !tag.contains("/"), !tag.contains("\\"),
              !tag.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return parts.url
    }
}

struct BatSignRelease: Equatable {
    let tag: String
    let name: String
    let version: BatSignVersion
    let publishedAt: Date?
    let url: URL
}

enum BatSignReleaseError: LocalizedError {
    case responseTooLarge, invalidResponse, unsupportedVersion, untrustedLink, http(Int)

    var errorDescription: String? {
        switch self {
        case .responseTooLarge: return "GitHub's release response exceeded the safety limit. Try again later."
        case .invalidResponse: return "GitHub returned release information that BatSign could not read."
        case .unsupportedVersion: return "The published release uses an unsupported version format. No update comparison was made."
        case .untrustedLink: return "The release link was not an HTTPS release page in the official BatSign repository."
        case .http(let status):
            if status == 403 || status == 429 { return "GitHub denied the check or its rate limit was reached. Try again later." }
            if status == 404 { return "The official release list is unavailable or private (GitHub 404)." }
            return "GitHub returned HTTP \(status). No update result is available."
        }
    }
}

private final class BatSignReleaseRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct BatSignReleaseChecker {
    static let maximumBytes = 1_048_576

    func check() async throws -> BatSignRelease? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: BatSignReleaseRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: BatSignReleasePolicy.endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("BatSign-Release-Discovery", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == BatSignReleasePolicy.endpoint else {
            throw BatSignReleaseError.invalidResponse
        }
        guard http.statusCode == 200 else { throw BatSignReleaseError.http(http.statusCode) }
        guard response.expectedContentLength <= Int64(Self.maximumBytes) else { throw BatSignReleaseError.responseTooLarge }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < Self.maximumBytes else { throw BatSignReleaseError.responseTooLarge }
            data.append(byte)
        }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> BatSignRelease? {
        guard data.count <= maximumBytes else { throw BatSignReleaseError.responseTooLarge }
        let payload: BoundedReleases
        do { payload = try JSONDecoder().decode(BoundedReleases.self, from: data) }
        catch { throw BatSignReleaseError.invalidResponse }
        let formatter = ISO8601DateFormatter()
        var latest: BatSignRelease?
        for entry in payload.entries where !entry.draft && !entry.prerelease {
            guard entry.tag_name.utf8.count <= 256, (entry.name?.utf8.count ?? 0) <= 512,
                  (entry.published_at?.utf8.count ?? 0) <= 64 else { throw BatSignReleaseError.invalidResponse }
            guard let version = BatSignVersion(entry.tag_name) else { throw BatSignReleaseError.unsupportedVersion }
            guard let url = BatSignReleasePolicy.releaseURL(entry.html_url) else { throw BatSignReleaseError.untrustedLink }
            let date = entry.published_at.flatMap { formatter.date(from: $0) }
            if entry.published_at != nil && date == nil { throw BatSignReleaseError.invalidResponse }
            let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let release = BatSignRelease(tag: entry.tag_name, name: name?.isEmpty == false ? name! : entry.tag_name,
                                        version: version, publishedAt: date, url: url)
            if latest == nil || latest!.version < version { latest = release }
        }
        return latest
    }

    private struct Entry: Decodable {
        let tag_name: String
        let name: String?
        let html_url: String
        let published_at: String?
        let draft: Bool
        let prerelease: Bool
    }

    private struct BoundedReleases: Decodable {
        var entries: [Entry] = []
        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            while !container.isAtEnd {
                guard entries.count < 100 else { throw BatSignReleaseError.responseTooLarge }
                entries.append(try container.decode(Entry.self))
            }
        }
    }
}

final class BatSignReleasePreferences {
    private let defaults: UserDefaults
    private let key = "BatSign.discovery.ignoredReleaseTag"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var ignoredTag: String? {
        get { defaults.string(forKey: key) }
        set {
            if let newValue { defaults.set(newValue, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
}
