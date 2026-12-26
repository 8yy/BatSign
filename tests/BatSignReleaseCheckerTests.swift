import Foundation

@main
struct BatSignReleaseCheckerTests {
    static var checks = 0
    static func expect(_ value: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        precondition(value(), "FAIL: \(label)")
    }
    static func rejects(_ label: String, _ body: () throws -> Void) {
        checks += 1
        do { try body(); fatalError("FAIL: \(label)") } catch { }
    }
    static func release(_ tag: String, url: String? = nil, draft: Bool = false, prerelease: Bool = false) -> String {
        """
        {"tag_name":"\(tag)","name":"BatSign \(tag)","html_url":"\(url ?? "https://github.com/8yy/BatSign/releases/tag/" + tag)","published_at":"2026-01-02T03:04:05Z","draft":\(draft),"prerelease":\(prerelease)}
        """
    }
    static func main() throws {
        expect(BatSignVersion("v1.10")! > BatSignVersion("1.9")!, "numeric not lexical ordering")
        expect(BatSignVersion("1.0.0")! == BatSignVersion("1")!, "trailing zero equality")
        expect(BatSignVersion("1.0002")! == BatSignVersion("1.2")!, "leading zeros normalize")
        expect(BatSignVersion("99999999999999999999999999")! > BatSignVersion("2")!, "no integer overflow")
        for tag in ["", "1..2", "1.2-beta", "1.2+build", "-1", " 1.2", "version1", "١.٢"] {
            expect(BatSignVersion(tag) == nil, "reject ambiguous version \(tag)")
        }
        expect(BatSignReleasePolicy.releaseURL("https://github.com/8yy/BatSign/releases/tag/v1.2") != nil, "official HTTPS release")
        for url in ["http://github.com/8yy/BatSign/releases/tag/1", "https://github.com.evil/8yy/BatSign/releases/tag/1", "https://github.com/evil/BatSign/releases/tag/1", "https://github.com/8yy/BatSignOther/releases/tag/1", "https://user@github.com/8yy/BatSign/releases/tag/1", "https://github.com:443/8yy/BatSign/releases/tag/1", "https://github.com/8yy/BatSign/releases/tag/../evil", "https://github.com/8yy/BatSign/releases/tag/%2f..", "https://github.com/8yy/BatSign/releases/tag/1?redirect=evil", "https://github.com/8yy/BatSign/releases/download/1/a.ipa"] {
            expect(BatSignReleasePolicy.releaseURL(url) == nil, "reject unsafe URL \(url)")
        }
        let data = Data("[\(release("v1.9")),\(release("1.10")),\(release("99", draft: true)),\(release("100", prerelease: true))]".utf8)
        let latest = try BatSignReleaseChecker.parse(data)
        expect(latest?.tag == "1.10", "highest stable numeric release selected independent of API order")
        expect(latest?.name == "BatSign 1.10", "name preserved")
        expect(latest?.publishedAt != nil, "date decoded")
        let empty = try BatSignReleaseChecker.parse(Data("[]".utf8))
        expect(empty == nil, "empty response remains empty")
        let prereleases = try BatSignReleaseChecker.parse(Data("[\(release("2", prerelease: true))]".utf8))
        expect(prereleases == nil, "prerelease-only means no stable releases")
        rejects("unsupported tags not falsely up to date") { _ = try BatSignReleaseChecker.parse(Data("[\(release("nightly"))]".utf8)) }
        rejects("untrusted release link rejected") { _ = try BatSignReleaseChecker.parse(Data("[\(release("2", url: "https://evil.com"))]".utf8)) }
        rejects("malformed JSON") { _ = try BatSignReleaseChecker.parse(Data("{}".utf8)) }
        rejects("bounded response bytes") { _ = try BatSignReleaseChecker.parse(Data(repeating: 32, count: 1_048_577)) }
        rejects("bounded release count") { _ = try BatSignReleaseChecker.parse(Data(("[" + Array(repeating: release("1"), count: 101).joined(separator: ",") + "]").utf8)) }
        let missingDate = Data("[{\"tag_name\":\"2.0\",\"name\":null,\"html_url\":\"https://github.com/8yy/BatSign/releases/tag/2.0\",\"published_at\":null,\"draft\":false,\"prerelease\":false}]".utf8)
        let fallback = try BatSignReleaseChecker.parse(missingDate)
        expect(fallback?.name == "2.0", "missing release name uses tag")
        expect(fallback?.publishedAt == nil, "missing date remains unknown")
        rejects("invalid date fails honestly") {
            _ = try BatSignReleaseChecker.parse(Data("[\(release("2").replacingOccurrences(of: "2026-01-02T03:04:05Z", with: "not-a-date"))]".utf8))
        }
        rejects("oversized name rejected") {
            _ = try BatSignReleaseChecker.parse(Data("[\(release("2").replacingOccurrences(of: "BatSign 2", with: String(repeating: "x", count: 513)))]".utf8))
        }
        expect(BatSignVersion(String(repeating: "1", count: 257)) == nil, "version length bounded")
        expect(BatSignVersion(Array(repeating: "1", count: 17).joined(separator: ".")) == nil, "version component count bounded")
        expect(BatSignReleasePolicy.endpoint.host == "api.github.com", "fixed API origin")
        expect(BatSignReleasePolicy.endpoint.path == "/repos/8yy/BatSign/releases", "fixed repository API path")
        let suite = "BatSignReleaseTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = BatSignReleasePreferences(defaults: defaults)
        expect(preferences.ignoredTag == nil, "no ignored version initially")
        preferences.ignoredTag = "v1.10"
        expect(BatSignReleasePreferences(defaults: defaults).ignoredTag == "v1.10", "ignore persists")
        preferences.ignoredTag = nil
        expect(BatSignReleasePreferences(defaults: defaults).ignoredTag == nil, "resume persists")
        print("PASS: \(checks) BatSign release discovery assertions (compiled production source)")
    }
}
