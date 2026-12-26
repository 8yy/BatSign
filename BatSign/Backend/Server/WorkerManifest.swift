import Foundation

enum WorkerManifest {
    enum ValidationError: LocalizedError {
        case invalidEndpoint
        case unavailable
        case invalidResponse
        case invalidManifest

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: "The OTA manifest service is not configured with a valid HTTPS URL."
            case .unavailable: "The OTA manifest service is unreachable. Check your internet connection and try again."
            case .invalidResponse: "The OTA manifest service did not return a successful response. Try again."
            case .invalidManifest: "The OTA manifest does not match the requested app. Try again."
            }
        }
    }

    private static let limit = 16 * 1024

    static func installURL(
        endpoint: URL?, bundleID: String, name: String, version: String, payload: URL,
        transport: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await fetch($0) }
    ) async throws -> URL {
        let measurement = BSPerformance.begin(.manifestValidation)
        defer { measurement.finish(Task.isCancelled ? .cancelled : .failed) }
        guard let endpoint,
              var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.path == "/genPlist", components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw ValidationError.invalidEndpoint
        }
        components.queryItems = [
            URLQueryItem(name: "bundleid", value: bundleID),
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "fetchurl", value: payload.absoluteString),
        ]
        // URLSearchParams on the Worker decodes a bare plus as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let manifestURL = components.url else { throw ValidationError.invalidEndpoint }
        let request = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as ValidationError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw ValidationError.unavailable
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.absoluteString == manifestURL.absoluteString else {
            throw ValidationError.invalidResponse
        }

        var format = PropertyListSerialization.PropertyListFormat.xml
        guard data.count < limit,
              let root = try? PropertyListSerialization.propertyList(from: data, format: &format) as? [String: Any],
              format == .xml, let items = root["items"] as? [[String: Any]], items.count == 1,
              let assets = items[0]["assets"] as? [[String: String]], assets == [[
                "kind": "software-package", "url": payload.absoluteString,
              ]],
              let metadata = items[0]["metadata"] as? [String: String], metadata == [
                "bundle-identifier": bundleID, "bundle-version": version, "kind": "software", "title": name,
              ] else {
            throw ValidationError.invalidManifest
        }

        var handoff = URLComponents()
        handoff.scheme = "itms-services"
        handoff.host = ""
        handoff.queryItems = [
            URLQueryItem(name: "action", value: "download-manifest"),
            URLQueryItem(name: "url", value: manifestURL.absoluteString),
        ]
        guard let url = handoff.url else { throw ValidationError.invalidEndpoint }
        measurement.finish(count: data.count)
        return url
    }

    private static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.absoluteString == request.url?.absoluteString else {
            throw ValidationError.invalidResponse
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit - 1 else { throw ValidationError.invalidManifest }
            data.append(byte)
        }
        return (data, response)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
