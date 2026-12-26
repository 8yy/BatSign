import Foundation

private var checks = 0
func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    guard condition() else { fatalError("FAIL: \(label)") }
}

expect(UpdateCandidatePolicy.isRemoteNewer("1.10", than: "1.9"), "numeric components")
expect(!UpdateCandidatePolicy.isRemoteNewer("1.0", than: "1.0.0"), "zero padding equality")
expect(!UpdateCandidatePolicy.isRemoteNewer("1.9", than: "2.0"), "no downgrades")
expect(UpdateCandidatePolicy.isRemoteNewer("1.0", than: "1.0b9"), "release after prerelease")
expect(UpdateCandidatePolicy.isRemoteNewer("1.0b10", than: "1.0b9"), "natural prerelease order")
expect(!UpdateCandidatePolicy.isRemoteNewer("release", than: "1.0"), "unknown remote fails closed")
expect(!UpdateCandidatePolicy.isRemoteNewer("2.0", than: nil), "unknown baseline fails closed")
let a = URL(string: "HTTPS://EXAMPLE.COM/repo/#fragment")!
let b = URL(string: "https://example.com/repo")!
expect(UpdateCandidatePolicy.sourceKey(a) == UpdateCandidatePolicy.sourceKey(b), "both source URL sides canonicalized")
expect(UpdateCandidatePolicy.sourceKey(URL(string: "https://example.com/repo/?channel=a")!) == UpdateCandidatePolicy.sourceKey(URL(string: "https://example.com/repo?channel=a")!), "path slash normalized before query")
expect(UpdateCandidatePolicy.sourceKey(URL(string: "https://example.com/repo?channel=a")!) != UpdateCandidatePolicy.sourceKey(URL(string: "https://example.com/repo?channel=b")!), "query channels remain distinct")

func candidate(_ id: String, source: URL = b, installed: Bool = true) -> AppUpdate {
    AppUpdate(id: id, localUUID: id, localVersion: "1", remoteVersion: "2", appName: id,
              bundleIdentifier: id, downloadURL: b, sourceURL: source,
              sourceProvenance: SourceAppProvenance(), whatsNew: nil, usesInstalledVersion: installed, isSignedLibraryApp: true)
}
let c = URL(string: "https://other.example/repo")!
let previous = ["a": candidate("a"), "c": candidate("c", source: c)]
let partial = UpdateCandidatePolicy.reconcile(previous: previous, fresh: [:], configured: [b, c], successful: [b], localUUIDs: ["a", "c"])
expect(partial["a"] == nil, "successful source may remove old candidate")
expect(partial["c"]?.isStale == true, "failed source retains stale candidate")
expect(partial["c"]?.allowsAutomaticUpdate == false, "stale candidate never automatic")
expect(candidate("a").allowsAutomaticUpdate, "fresh installed baseline permits existing automation policy")
var imported = candidate("imported")
imported.isSignedLibraryApp = false
expect(!imported.allowsAutomaticUpdate, "imported row matching an installed app never adds automatic replacements")
expect(!candidate("a", installed: false).allowsAutomaticUpdate, "library fallback never automatic")
let complete = UpdateCandidatePolicy.reconcile(previous: partial, fresh: ["c": candidate("c", source: c)], configured: [b, c], successful: [b, c], localUUIDs: ["a", "c"])
expect(complete["c"]?.isStale == false, "successful retry clears stale state")
let removed = UpdateCandidatePolicy.reconcile(previous: previous, fresh: [:], configured: [b], successful: [], localUUIDs: ["a"])
expect(removed["c"] == nil, "removed source or library row not retained")
print("PASS: \(checks) UpdateCandidatePolicy assertions")
