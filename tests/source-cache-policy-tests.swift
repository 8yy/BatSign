import Foundation

@main struct SourceCachePolicyTests {
 static func main() {
  let defaults = UserDefaults.standard
  let key = "BatSign.sources.refreshSeconds"
  let original = defaults.object(forKey: key)
  defer { if let original { defaults.set(original, forKey: key) } else { defaults.removeObject(forKey: key) } }
  let now = Date(timeIntervalSince1970: 100000)
  defaults.set(900, forKey: key)
  precondition(!RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(-899), now: now))
  precondition(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(-900), now: now))
  defaults.set(-1, forKey: key)
  precondition(!RepositoryRefreshPolicy.shouldRefresh(cachedAt: now.addingTimeInterval(-99999), now: now))
  precondition(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now, now: now, forced: true))
  precondition(RepositoryRefreshPolicy.shouldRefresh(cachedAt: nil, now: now))
  defaults.set(0, forKey: key)
  precondition(RepositoryRefreshPolicy.shouldRefresh(cachedAt: now, now: now))
  precondition(RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 404))
  precondition(!RepositoryRefreshPolicy.shouldRetireCachedFeed(statusCode: 503))
  print("PASS: cache cadence, manual mode, forced refresh, missing snapshot and transient preservation")
 }
}
