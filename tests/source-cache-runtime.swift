import Foundation

enum DecodeGate {
 static let entered = DispatchSemaphore(value: 0)
 static let resume = DispatchSemaphore(value: 0)
 static func hasEntered() -> Bool { entered.wait(timeout: .now()) == .success }
}
struct ASRepository: Sendable, Decodable, Equatable {
 let name: String
 let identity = UUID()
 enum CodingKeys: String, CodingKey { case name }
 init(from decoder: Decoder) throws {
  name = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .name)
  if name == "gated" { DecodeGate.entered.signal(); DecodeGate.resume.wait() }
 }
}
enum NBFetchService {
 enum NBFetchServiceError: Error {
  case invalidURL, noData, networkError(Error), parsingError(Error)
  case httpError(statusCode: Int, url: URL)
 }
}

// URLProtocol holds real URLSession requests until explicitly released by the test.
final class GatedProtocol: URLProtocol, @unchecked Sendable {
 private static let lock = NSLock()
 nonisolated(unsafe) private static var held: [GatedProtocol] = []
 nonisolated(unsafe) private static var total = 0
 nonisolated(unsafe) private static var peak = 0
 override class func canInit(with request: URLRequest) -> Bool { true }
 override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
 override func startLoading() {
  Self.lock.lock(); Self.held.append(self); Self.total += 1; Self.peak = max(Self.peak, Self.held.count); Self.lock.unlock()
 }
 override func stopLoading() {}
 static func counts() -> (Int, Int, Int) {
  lock.lock(); defer { lock.unlock() }; return (held.count, total, peak)
 }
 static func firstRequest() -> URLRequest? {
  lock.lock(); defer { lock.unlock() }; return held.first?.request
 }
 static func release(status: Int = 200, body: String = "{\"name\":\"live\"}", headers: [String: String] = [:]) {
  lock.lock(); let pending = held; held = []; lock.unlock()
  for item in pending {
   item.client?.urlProtocol(item, didReceive: HTTPURLResponse(url: item.request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
   item.client?.urlProtocol(item, didLoad: Data(body.utf8))
   item.client?.urlProtocolDidFinishLoading(item)
  }
 }
}
func waitFor(_ check: @Sendable () async -> Bool) async {
 for _ in 0..<500 { if await check() { return }; try? await Task.sleep(nanoseconds: 2_000_000) }
 preconditionFailure("gated operation did not reach expected state")
}
@main struct SourceCacheRuntime {
 static func main() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let current = root.appendingPathComponent("current"), legacy = root.appendingPathComponent("legacy")
  try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
  try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [GatedProtocol.self]
  let session = URLSession(configuration: config)
  defer { session.invalidateAndCancel() }
  let loader = SourceFeedLoader(session: session, cacheDirectory: current, legacyCacheDirectory: legacy)
  let key = "https://feed.test/catalog.json"
  let filename = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
  let currentFile = current.appendingPathComponent(filename), legacyFile = legacy.appendingPathComponent(filename)
  let old = Data("{\"name\":\"cached\"}".utf8)
  let scenario = CommandLine.arguments[1]
  switch scenario {
  case "unchanged", "not-modified", "validator-clear", "validator-retire", "not-modified-missing", "disk-unchanged", "offline-disabled", "validator-inflight-clear", "validator-inflight-retire":
   let body = "{\"name\":\"live\"}"
   let headers = ["ETag": "\"revision-1\"", "Last-Modified": "Wed, 02 Dec 2026 12:00:00 GMT"]
   if scenario == "offline-disabled" { UserDefaults.standard.set(false, forKey: "BatSign.sources.keepOffline") }
   defer { if scenario == "offline-disabled" { UserDefaults.standard.removeObject(forKey: "BatSign.sources.keepOffline") } }
   let original: ASRepository
   if scenario == "disk-unchanged" {
    try Data(body.utf8).write(to: currentFile)
    guard let cached = await loader.cachedRepository(for: key) else { preconditionFailure("disk cache missing") }
    original = cached
   } else {
    let first = Task { await loader.fetch(from: key) }
    await waitFor { GatedProtocol.counts().0 == 1 }
    GatedProtocol.release(body: body, headers: headers)
    original = try await first.value.get()
   }
   if scenario == "validator-clear" { await loader.clearCache() }
   if scenario == "validator-retire" { await loader.removeCachedRepository(for: key) }
   if scenario == "not-modified" { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: currentFile.path) }
   if scenario == "not-modified-missing" {
    await loader.clearCache()
   }
   let next = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   let request = GatedProtocol.firstRequest()!
   let expectsValidator = !["validator-clear", "validator-retire", "not-modified-missing", "disk-unchanged", "offline-disabled"].contains(scenario)
   precondition((request.value(forHTTPHeaderField: "If-None-Match") != nil) == expectsValidator, "validator must follow cached body lifecycle")
   if expectsValidator {
    precondition(request.value(forHTTPHeaderField: "If-None-Match") == headers["ETag"])
    precondition(request.value(forHTTPHeaderField: "If-Modified-Since") == headers["Last-Modified"])
   }
   if scenario == "validator-inflight-clear" { await loader.clearCache() }
   if scenario == "validator-inflight-retire" { await loader.removeCachedRepository(for: key) }
   let is304 = scenario == "not-modified" || scenario == "not-modified-missing" || scenario.hasPrefix("validator-inflight-")
   GatedProtocol.release(status: is304 ? 304 : 200, body: is304 ? "" : body)
   let result = await next.value
   if scenario.hasPrefix("validator-inflight-") {
    let cached = await loader.cachedRepository(for: key), size = await loader.cacheSize()
    precondition(cached == nil && size == 0, "in-flight 304 cannot resurrect a cleared/retired cache")
   }
   if scenario == "not-modified-missing" {
    guard case .failure = result else { preconditionFailure("304 without actual body accepted") }
   } else {
    let value = try result.get()
    if ["unchanged", "not-modified", "disk-unchanged"].contains(scenario) {
     precondition(value.identity == original.identity, "unchanged response must reuse decoded repository identity")
    }
    if scenario == "not-modified" {
     let fresh = await loader.isFreshRepository(for: key)
     precondition(fresh, "successful 304 must renew disk freshness")
    }
   }
   if scenario == "unchanged" {
    // A full response without validators replaces the previous validators.
    // Another identical unconditional pull must still reuse the decoded UUID.
    let third = Task { await loader.fetch(from: key) }
    await waitFor { GatedProtocol.counts().0 == 1 }
    precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-None-Match") == nil)
    precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-Modified-Since") == nil)
    GatedProtocol.release(body: body)
    let repository = try await third.value.get()
    precondition(repository.identity == original.identity, "unchanged unconditional response must preserve identity")
   }
  case "body-budget":
   let keys = (0..<3).map { "https://budget\($0).test/feed" }
   let body = "{\"name\":\"large\",\"padding\":\"" + String(repeating: "x", count: 9 * 1024 * 1024) + "\"}"
   var originals: [ASRepository] = []
   for index in 0..<3 {
    if index == 2 { _ = await loader.cachedRepository(for: keys[0]) }
    let fetch = Task { await loader.fetch(from: keys[index]) }
    await waitFor { GatedProtocol.counts().0 == 1 }
    GatedProtocol.release(body: body, headers: ["ETag": "\"large\"", "Last-Modified": "Wed, 02 Dec 2026 12:00:00 GMT"])
    originals.append(try await fetch.value.get())
   }
   // Touching the first body makes the second the least recently used.
   let saved = await loader.cachedRepository(for: keys[1])
   precondition(saved?.identity == originals[1].identity, "body eviction must preserve decoded offline snapshot")
   let evicted = Task { await loader.fetch(from: keys[1]) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-None-Match") == nil, "over-budget body must lose its ETag")
   precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-Modified-Since") == nil, "over-budget body must lose its Last-Modified")
   GatedProtocol.release(status: 304, body: "")
   guard case .failure = await evicted.value else { preconditionFailure("304 without retained body must fail") }
   let preserved = await loader.cachedRepository(for: keys[1])
   precondition(preserved?.identity == originals[1].identity)
   let replacement = Task { await loader.fetch(from: keys[1]) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   GatedProtocol.release(body: "{\"name\":\"changed\"}")
   let changed = try await replacement.value.get()
   precondition(changed.name == "changed", "full GET after eviction must decode changed body")
   let retained = Task { await loader.fetch(from: keys[0]) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-None-Match") == "\"large\"", "recently used body should survive eviction")
   GatedProtocol.release(status: 304, body: "")
   let reused = try await retained.value.get()
   precondition(reused.identity == originals[0].identity)
   // A single body larger than the entire budget must never be retained.
   let oversized = "{\"name\":\"huge\",\"padding\":\"" + String(repeating: "x", count: 25 * 1024 * 1024) + "\"}"
   let huge = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   GatedProtocol.release(body: oversized, headers: ["ETag": "\"huge\""])
   let hugeValue = try await huge.value.get()
   let hugeCached = await loader.cachedRepository(for: key)
   precondition(hugeCached?.identity == hugeValue.identity)
   let hugeAgain = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   precondition(GatedProtocol.firstRequest()!.value(forHTTPHeaderField: "If-None-Match") == nil, "oversized body must not retain validators")
   GatedProtocol.release()
   _ = await hugeAgain.value
  case "clear":
   try old.write(to: currentFile); try old.write(to: legacyFile)
   let request = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   await loader.clearCache()
   GatedProtocol.release()
   guard case .success = await request.value else { preconditionFailure("visible result should survive cache clear") }
   let cached = await loader.cachedRepository(for: key), size = await loader.cacheSize()
   precondition(cached == nil && size == 0, "clear must reject pre-clear suspended network writeback")
   precondition(!FileManager.default.fileExists(atPath: legacyFile.path))
  case "decode-clear", "migration-clear":
   let isMigration = scenario == "migration-clear"
   let gated = Data("{\"name\":\"gated\"}".utf8)
   let request: Task<ASRepository?, Never>
   if isMigration {
    try gated.write(to: legacyFile)
    request = Task { await loader.cachedRepository(for: key) }
   } else {
    request = Task { if case .success(let repository) = await loader.fetch(from: key) { return repository }; return nil }
    await waitFor { GatedProtocol.counts().0 == 1 }
    GatedProtocol.release(body: "{\"name\":\"gated\"}")
   }
   await waitFor { DecodeGate.hasEntered() }
   let clear = Task { await loader.clearCache() }
   // An actor hop must complete while decode is gated: the coordinator stays responsive.
   let invalid = await loader.fetch(from: "file:///invalid")
   guard case .failure = invalid else { preconditionFailure("invalid URL accepted") }
   try? await Task.sleep(nanoseconds: 20_000_000)
   DecodeGate.resume.signal()
   await clear.value; _ = await request.value
   let cached = await loader.cachedRepository(for: key), size = await loader.cacheSize()
   precondition(cached == nil && size == 0, "clear during decode/migration must reject memory and disk resurrection")
  case "failure":
   try old.write(to: currentFile)
   _ = await loader.cachedRepository(for: key)
   for (status, body) in [(503, "unavailable"), (200, "malformed")] {
    let request = Task { await loader.fetch(from: key) }
    await waitFor { GatedProtocol.counts().0 == 1 }
    GatedProtocol.release(status: status, body: body)
    guard case .failure = await request.value else { preconditionFailure("bad response accepted") }
    let cached = await loader.cachedRepository(for: key)
    precondition(cached?.name == "cached", "HTTP/parse failures preserve decoded last-known-good")
    let disk = try Data(contentsOf: currentFile); precondition(disk == old)
   }
  case "retire":
   try old.write(to: currentFile); try old.write(to: legacyFile)
   let request = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   await loader.removeCachedRepository(for: key)
   GatedProtocol.release(); _ = await request.value
   let cached = await loader.cachedRepository(for: key)
   precondition(cached == nil, "retirement must reject suspended writeback and legacy resurrection")
   precondition(!FileManager.default.fileExists(atPath: currentFile.path) && !FileManager.default.fileExists(atPath: legacyFile.path))
  case "budget":
   let requests = (0..<17).map { i in Task { await loader.fetch(from: "https://host\(i).test/feed") } }
   await waitFor { GatedProtocol.counts().1 >= SourceFeedLoader.maxConcurrentRequests }
   try? await Task.sleep(nanoseconds: 60_000_000)
   precondition(GatedProtocol.counts().0 == SourceFeedLoader.maxConcurrentRequests, "all available source request slots should be used promptly")
   while GatedProtocol.counts().1 < 17 { GatedProtocol.release(); try? await Task.sleep(nanoseconds: 10_000_000) }
   GatedProtocol.release()
   for task in requests { _ = await task.value }
   precondition(GatedProtocol.counts().2 <= SourceFeedLoader.maxConcurrentRequests)
  case "duplicate":
   let first = Task { await loader.fetch(from: key) }
   await waitFor { GatedProtocol.counts().0 == 1 }
   let second = Task { await loader.fetch(from: key) }
   first.cancel()
   try? await Task.sleep(nanoseconds: 60_000_000)
   precondition(GatedProtocol.counts().1 == 1, "duplicate callers must share request despite one caller cancelling")
   GatedProtocol.release()
   guard case .success = await first.value, case .success = await second.value else { preconditionFailure("caller cancellation must not cancel shared request") }
  case "migration":
   try old.write(to: legacyFile)
   let cached = await loader.cachedRepository(for: key)
   precondition(cached?.name == "cached", "legacy offline catalog must remain readable")
   precondition(FileManager.default.fileExists(atPath: currentFile.path))
   await loader.removeCachedRepository(for: key)
   let reloaded = await loader.cachedRepository(for: key)
   precondition(reloaded == nil, "retired legacy cache must never migrate again")
  case "size":
   try old.write(to: currentFile)
   try old.write(to: legacy.appendingPathComponent("legacy-only.json"))
   let size = await loader.cacheSize()
   precondition(size == Int64(old.count * 2), "reported size must include actual current and legacy storage")
   await loader.clearCache()
   let cleared = await loader.cacheSize(); precondition(cleared == 0)
  default: preconditionFailure("unknown scenario")
  }
  print("PASS: \(scenario)")
 }
}
