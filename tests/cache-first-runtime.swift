import Foundation

// Minimal platform types for compiling the unmodified production coordinator on macOS.
protocol ObservableObject {}
@propertyWrapper struct Published<Value> {
 var wrappedValue: Value
 init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
struct ASRepository: Sendable, Equatable { let name: String }
struct ObjectID: Hashable { let key: String; func uriRepresentation() -> URL { URL(string: "test://" + key)! } }
final class AltSource: Hashable {
 let objectID: ObjectID
 let sourceURL: URL?
 init(_ key: String, url: String? = nil) { objectID = ObjectID(key: key); sourceURL = URL(string: url ?? "https://" + key) }
 static func == (l: AltSource, r: AltSource) -> Bool { l.objectID == r.objectID }
 func hash(into h: inout Hasher) { h.combine(objectID) }
}
enum NBFetchService { enum NBFetchServiceError: Error { case httpError(Int, URL) } }
enum RepositoryRefreshPolicy { static func shouldRetireCachedFeed(statusCode: Int) -> Bool { statusCode == 404 || statusCode == 410 } }
actor SourceFeedLoader {
 static let shared = SourceFeedLoader()
 static let maxConcurrentRequests = 4
 func cachedRepository(for: String) -> ASRepository? { nil }
 func isFreshRepository(for: String) -> Bool { false }
 func fetch(from: String) -> Result<ASRepository, Error> { .failure(URLError(.notConnectedToInternet)) }
 func removeCachedRepository(for: String) {}
}
actor Gate {
 var opened = false
 var waiters: [CheckedContinuation<Void, Never>] = []
 func wait() async { if !opened { await withCheckedContinuation { waiters.append($0) } } }
 func open() { opened = true; let pending = waiters; waiters = []; for w in pending { w.resume() } }
}
actor Fixture {
 let cacheB = Gate(), started = Gate(), network = Gate()
 var freshKeys: Set<String> = []
 var count = 0
 var failure = false
 var retired = false
 func cached(_ key: String) async -> ASRepository? {
  if key.hasSuffix("b") { await cacheB.wait() }
  return ASRepository(name: "cached-" + key)
 }
 func isFresh(_ key: String) -> Bool { freshKeys.contains(key) }
 func fetch(_ key: String) async -> Result<ASRepository, Error> {
  count += 1
  await started.open()
  await network.wait()
  if retired { return .failure(NBFetchService.NBFetchServiceError.httpError(404, URL(string: key)!)) }
  if failure { return .failure(URLError(.notConnectedToInternet)) }
  freshKeys.insert(key)
  return .success(ASRepository(name: "live-" + key))
 }
 func expireAll() { freshKeys.removeAll() }
 func setFailure() { failure = true }
 func setRetired() { retired = true }
}

actor RetirementFixture {
 let status: Int
 init(status: Int = 404) { self.status = status }
 let removing = Gate(), finishRemoval = Gate(), recoveredRequest = Gate(), finishRecovery = Gate()
 var count = 0
 func fetch(_ key: String) async -> Result<ASRepository, Error> {
  count += 1
  if count == 1 { return .failure(NBFetchService.NBFetchServiceError.httpError(status, URL(string: key)!)) }
  await recoveredRequest.open()
  await finishRecovery.wait()
  return .success(ASRepository(name: "recovered"))
 }
 func remove() async { await removing.open(); await finishRemoval.wait() }
}

@main struct CacheFirstRuntimeTests {
 @MainActor static func main() async {
  if CommandLine.arguments.contains("retirement-join") {
   let fixture = RetirementFixture(status: CommandLine.arguments.contains("410") ? 410 : 404)
   let vm = SourcesViewModel(feeds: .init(cached: { _ in nil }, isFresh: { _ in false }, fetch: { await fixture.fetch($0) }, remove: { _ in await fixture.remove() }))
   let a = AltSource("retiring"), alias = AltSource("retiring-alias", url: "https://retiring")
   vm.sources[a] = ASRepository(name: "old")
   let retiring = Task { await vm.fetchSources([a], refresh: true) }
   await fixture.removing.wait()
   // A newly supplied source may already have a last-known-good snapshot.
   vm.sources[alias] = ASRepository(name: "old")
   let retry = Task { await vm.fetchSources([a, alias], refresh: true) }
   for _ in 0..<100 { await Task.yield() }
   precondition(vm.sources[alias] == nil, "alias joining retirement must receive retirement publication")
   let before = await fixture.count
   precondition(before == 1, "follow-up must wait until retirement cleanup completes")
   await fixture.finishRemoval.open()
   for _ in 0..<200 {
    if await fixture.count == 2 { break }
    try? await Task.sleep(nanoseconds: 2_000_000)
   }
   let after = await fixture.count
   precondition(after == 2, "forced refresh after consumed retirement result must start fresh network work")
   precondition(vm.sources[a] == nil && vm.sources[alias] == nil, "retired snapshots remain absent while recovery waits")
   let activeJoin = Task { await vm.fetchSources([alias], refresh: true) }
   for _ in 0..<100 { await Task.yield() }
   let activeCount = await fixture.count
   precondition(activeCount == 2, "forced join during active request must continue sharing")
   await fixture.finishRecovery.open()
   await retiring.value; await retry.value; await activeJoin.value
   precondition(vm.sources[a]?.name == "recovered" && vm.sources[alias]?.name == "recovered")
   precondition(vm.pendingURLs.isEmpty && vm.isFinished)
   print("PASS: retirement join queues fresh work and retires aliases; active requests still share")
   return
  }
  if CommandLine.arguments.contains("refresh-wait") {
   let fixture = Fixture()
   let vm = SourcesViewModel(feeds: .init(cached: { await fixture.cached($0) }, isFresh: { await fixture.isFresh($0) }, fetch: { await fixture.fetch($0) }, remove: { _ in }))
   let source = AltSource("slow")
   let finished = await vm.refreshSources([source], waitNanoseconds: 20_000_000)
   precondition(!finished && !vm.pendingURLs.isEmpty, "interactive wait must report work continuing, not cancel or claim completion")
   precondition(vm.sources[source]?.name == "cached-https://slow", "visible cached rows must remain available")
   let joined = Task { await vm.fetchSources([source]) }
   await fixture.network.open()
   await joined.value
   precondition(vm.sources[source]?.name == "live-https://slow" && vm.pendingURLs.isEmpty)
   let instant = await vm.refreshSources([source], waitNanoseconds: 500_000_000)
   precondition(instant, "quick refresh should report actual completion")
   let cancelled = Task { await vm.refreshSources([source], waitNanoseconds: 500_000_000) }
   cancelled.cancel()
   let cancelledResult = await cancelled.value
   precondition(!cancelledResult, "cancelled gesture cannot report a completed refresh")
   print("PASS: bounded interactive refresh wait with continuing owned fetch and truthful completion")
   return
  }
  if CommandLine.arguments.contains("new-url") {
   let fixture = Fixture()
   let vm = SourcesViewModel(feeds: .init(cached: { await fixture.cached($0) }, isFresh: { await fixture.isFresh($0) }, fetch: { await fixture.fetch($0) }, remove: { _ in }))
   let slow = AltSource("slow"), custom = AltSource("custom")
   let first = Task { await vm.fetchSources([slow]) }
   await fixture.started.wait()
   let second = Task { await vm.fetchSources([custom]) }
   for _ in 0..<200 where vm.sources[custom] == nil { try? await Task.sleep(nanoseconds: 2_000_000) }
   precondition(vm.sources[custom]?.name == "cached-https://custom", "new cached URL must publish while unrelated network remains gated")
   precondition(!vm.isFinished, "overlapping URL operations remain pending")
   await fixture.network.open()
   await first.value; await second.value
   let count = await fixture.count
   precondition(count == 2, "each distinct URL fetches once")
   print("PASS: new cached URL admitted during unrelated gated network")
   return
  }
  let search = BSSearchSnapshot(generation: 4, query: "new query")
  precondition(search.accepts(generation: 4, query: "new query"))
  precondition(!search.accepts(generation: 4, query: "old query"), "same index cannot authorize stale query")
  precondition(!search.accepts(generation: 5, query: "new query"), "new revision invalidates pending result")
  precondition(!search.accepts(generation: 4, query: ""), "clearing query invalidates pending result")
  let fixture = Fixture()
  let vm = SourcesViewModel(feeds: .init(cached: { await fixture.cached($0) }, isFresh: { await fixture.isFresh($0) }, fetch: { await fixture.fetch($0) }, remove: { _ in }))
  let a = AltSource("a"), b = AltSource("b")
  let enteringView = Task { await vm.fetchSources([a, b], batchSize: 1) }
  await fixture.started.wait()
  precondition(vm.sources[a]?.name == "cached-https://a", "cache must publish before network finishes")
  precondition(vm.sources[b] == nil, "slow cache must not gate another source")
  precondition(!vm.isFinished)
  let alias = AltSource("alias", url: "https://a")
  let secondView = Task { await vm.fetchSources([a, b, alias], batchSize: 1) }
  for _ in 0..<100 where vm.sources[alias] == nil { await Task.yield() }
  precondition(vm.sources[alias]?.name == "cached-https://a", "new managed source for shared URL must hydrate immediately")
  enteringView.cancel()
  await fixture.cacheB.open()
  await fixture.network.open()
  await enteringView.value
  await secondView.value
  let sharedCount = await fixture.count
  precondition(sharedCount == 2, "overlapping callers must share network work")
  precondition(vm.sources[a]?.name == "live-https://a")
  precondition(vm.sources[b]?.name == "live-https://b")
  precondition(vm.isFinished, "view cancellation must not cancel shared fetch")
  precondition(vm.revision(for: a) == 2)
  let baseline = await fixture.count
  await vm.fetchSources([a, b])
  let freshCount = await fixture.count
  precondition(freshCount == baseline, "fresh feed should not refetch")
  let unchangedRevision = vm.revision(for: a)
  await fixture.expireAll()
  await vm.fetchSources([a, b])
  precondition(vm.revision(for: a) == unchangedRevision, "unchanged repository must not invalidate the catalog")
  let staleCount = await fixture.count
  precondition(staleCount == baseline + 2, "loaded memory does not imply freshness")
  await fixture.setFailure()
  let held = vm.sources[a]
  await vm.fetchSources([a], refresh: true)
  precondition(vm.sources[a] == held, "transient failure must preserve last known good")
  precondition(vm.feedErrors["https://a"] != nil)
  let retryBaseline = await fixture.count
  await vm.retrySource(a)
  let retryCount = await fixture.count
  precondition(retryCount == retryBaseline + 1, "per-source retry must perform a forced request")
  precondition(vm.pendingURLs.isEmpty, "pending coverage must settle even on failure")
  await fixture.setRetired()
  await vm.fetchSources([a], refresh: true)
  precondition(vm.sources[a] == nil, "retired feed must not retain invalid snapshot")
  print("PASS: progressive cache, independent network, cancellation ownership, revisions, real freshness, forced refresh, transient preservation, retirement")
 }
}
