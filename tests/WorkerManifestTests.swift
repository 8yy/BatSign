import Foundation

private let endpoint = URL(string: "https://batsign-install.example/genPlist")!
private let payload = URL(string: "https://127.0.0.1:4321/123e4567-e89b-12d3-a456-426614174000.ipa")!
private let bundleID = "app.batsign.fixture"
private let name = "Test & <\"App\"> + 📱"
private let version = "1.2.3"

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func check(_ success: Bool, _ message: String) throws {
    if !success { throw Failure(message) }
}

private func rejected(_ error: WorkerManifest.ValidationError, _ action: @Sendable () async throws -> URL) async throws {
    do {
        _ = try await action()
        throw Failure("Expected rejection: \(error)")
    } catch let actual as WorkerManifest.ValidationError {
        try check(actual == error, "Expected \(error), got \(actual)")
    }
}

private func plist(
    asset: String = payload.absoluteString,
    title: String = name,
    extraAsset: Bool = false,
    format: PropertyListSerialization.PropertyListFormat = .xml
) throws -> Data {
    let package = ["kind": "software-package", "url": asset]
    let value: [String: Any] = ["items": [[
        "assets": extraAsset ? [package, package] : [package],
        "metadata": ["bundle-identifier": bundleID, "bundle-version": version, "kind": "software", "title": title],
    ]]]
    return try PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0)
}

private func run(
    at endpoint: URL? = endpoint,
    transport: @Sendable (URLRequest) async throws -> (Data, URLResponse)
) async throws -> URL {
    try await WorkerManifest.installURL(endpoint: endpoint, bundleID: bundleID, name: name,
        version: version, payload: payload, transport: transport)
}

private func response(for request: URLRequest, status: Int = 200, at url: URL? = nil) -> HTTPURLResponse {
    HTTPURLResponse(url: url ?? request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
}

@main
struct WorkerManifestTests {
    static func main() async throws {
        let valid = try plist()
        let link = try await run { request in
            try check(request.timeoutInterval == 10, "Unexpected timeout")
            try check(request.cachePolicy == .reloadIgnoringLocalCacheData, "Unexpected cache policy")
            let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            let values = Dictionary(uniqueKeysWithValues: parts.queryItems!.map { ($0.name, $0.value ?? "") })
            try check(values == ["bundleid": bundleID, "name": name, "version": version, "fetchurl": payload.absoluteString], "Query did not round-trip")
            try check(parts.percentEncodedQuery!.contains("%2B") && !parts.percentEncodedQuery!.contains("+"), "Worker form decoding needs literal plus escaped")
            return (valid, response(for: request))
        }
        let handoff = URLComponents(url: link, resolvingAgainstBaseURL: false)!
        try check(handoff.scheme == "itms-services", "Wrong handoff scheme")
        try check(handoff.queryItems?.first?.value == "download-manifest", "Wrong action")
        let manifest = handoff.queryItems?.first(where: { $0.name == "url" })?.value
        try check(manifest?.hasPrefix(endpoint.absoluteString + "?") == true && manifest?.contains("%2B") == true, "Wrong nested URL")

        for invalid in [nil, URL(string: "http://batsign-install.example/genPlist"),
                        URL(string: "https://user:secret@batsign-install.example/genPlist"),
                        URL(string: "https://batsign-install.example/genPlist?old=1"),
                        URL(string: "https://batsign-install.example/genPlist#fragment")] {
            try await rejected(.invalidEndpoint) {
                try await run(at: invalid) { _ in throw Failure("Unexpected request without valid configuration") }
            }
        }
        for status in [302, 503] {
            try await rejected(.invalidResponse) { try await run { (valid, response(for: $0, status: status)) } }
        }
        try await rejected(.invalidResponse) {
            try await run { (valid, response(for: $0, at: URL(string: "https://other.example/genPlist")!)) }
        }
        for bad in [Data("not a plist".utf8), Data(repeating: 0x20, count: 16_384),
                    try plist(format: .binary), try plist(extraAsset: true), try plist(title: "Wrong title"),
                    try plist(asset: "https://other.example/example.ipa")] {
            try await rejected(.invalidManifest) { try await run { (bad, response(for: $0)) } }
        }
        for code in [URLError.timedOut, URLError.notConnectedToInternet] {
            try await rejected(.unavailable) { try await run { _ in throw URLError(code) } }
        }
        print("Swift manifest contract passed: 17 cases")
    }
}
