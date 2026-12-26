import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('production catalog matches all query terms and keeps distinct offerings from every source', () => {
  const temp = mkdtempSync(join(tmpdir(), 'batsign-search-'));
  try {
    const source = read('BatSign/Views/Common/BSAppList.swift');
    const index = source.slice(source.indexOf('private enum BSFold'), source.indexOf('// MARK: - Row'));
    const apps = read('BatSign/Views/Apps/BSAppsView.swift');
    const method = name => {
      const start = apps.indexOf('private func ' + name + '(');
      const brace = apps.indexOf('{', start);
      let end = brace + 1, depth = 1;
      while (depth) { depth += (apps[end] === '{') - (apps[end] === '}'); end++; }
      return apps.slice(start, end).replace('private func', 'func');
    };
    const fixture = `
import Foundation
struct ObjectID { let value: String; func uriRepresentation() -> URL { URL(string: "test://" + value)! } }
final class AltSource: Hashable {
 let sourceURL: URL?; let identifier: String?; let objectID: ObjectID
 init(_ name: String) { sourceURL = URL(string: "https://" + name); identifier = name; objectID = ObjectID(value: name) }
 static func ==(a: AltSource, b: AltSource) -> Bool { a.identifier == b.identifier }
 func hash(into hasher: inout Hasher) { hasher.combine(identifier) }
}
struct ASRepository: Hashable, Sendable {
 let name: String?; let apps: [App]
 struct ParsedDate: Hashable, Sendable { let date: Date }
 struct App: Hashable, Sendable {
  let id: String?; let currentName: String; let developer: String?; let category: String?; let currentDate: ParsedDate?
  let uuid = UUID()
  var currentUniqueId: String { (id ?? "") + uuid.uuidString }
 }
}
enum BSPerformance {
 enum Stage { case catalogIndex, search }; enum Outcome { case cancelled }
 final class Interval: @unchecked Sendable { func finish(_ outcome: Outcome = .cancelled, count: Int = 0) {} }
 static func begin(_ stage: Stage) -> Interval { Interval() }
}
enum FileLogger { static func log(_ text: String, category: String) {} }
@MainActor final class Model { var sources: [AltSource: ASRepository] = [:] }
@MainActor final class AppsHarness {
 var _index: [BSAppItem] = [], _results: [BSAppItem] = []
 var _searchBlobs: [String] = []
 var _isFiltering = false, _isIndexing = false
 var _indexGeneration = 0, _buildGeneration = 0
 var _indexedKey: String?, _publishedSearch: BSSearchSnapshot?
 var _searchTask: Task<Void, Never>?
 var _catalogSources: [AltSource] = []
 var _viewModel = Model()
 var _indexKey = "", _effectiveQuery = ""
 ${method('_buildIndex')}
 ${method('_debouncedSearch')}
}
@main struct SearchTests {
 @MainActor static func main() async throws {
  let a = AltSource("one.test"), b = AltSource("two.test")
  let youtube = ASRepository.App(id: "com.google.youtube", currentName: "YouTube Music", developer: "Google", category: "Audio", currentDate: nil)
  let variant = ASRepository.App(id: "com.google.youtube", currentName: "uYou Enhanced", developer: "Community", category: "Video", currentDate: nil)
  let accent = ASRepository.App(id: "org.cafe", currentName: "Café—Player", developer: "Équipe", category: "Audio", currentDate: nil)
  let repositories = [a: ASRepository(name: "First Repo", apps: [youtube, youtube, variant, accent]), b: ASRepository(name: "Second Repo", apps: [youtube])]
  let items = BSAppIndex.build(sources: [a, b], repositories: repositories)
  precondition(items.count == 4, "different named offerings sharing a bundle ID must survive; identical historical names collapse")
  let decodedAgain = ASRepository.App(id: "com.google.youtube", currentName: "YouTube Music", developer: "Google", category: "Audio", currentDate: nil)
  let redecoded = BSAppIndex.build(sources: [a], repositories: [a: ASRepository(name: "First Repo", apps: [decodedAgain])])
  precondition(items.first { $0.storedSource == a && $0.app.currentName == "YouTube Music" }!.id == redecoded[0].id, "selection must survive feed re-decode with a different UUID")
  let older = ASRepository.App(id: "org.history", currentName: "History", developer: nil, category: nil, currentDate: .init(date: Date(timeIntervalSince1970: 1)))
  let newer = ASRepository.App(id: "org.history", currentName: "History", developer: nil, category: nil, currentDate: .init(date: Date(timeIntervalSince1970: 2)))
  let noID = ASRepository.App(id: nil, currentName: "Named Offering", developer: nil, category: nil, currentDate: nil)
  let noIDAgain = ASRepository.App(id: nil, currentName: "Named Offering", developer: nil, category: nil, currentDate: nil)
  let datedFeeds = [a: ASRepository(name: "First Repo", apps: [older, newer, noID, noIDAgain, variant]), b: ASRepository(name: "Second Repo", apps: [older])]
  let expected = BSAppIndex.build(sources: [a, b], repositories: datedFeeds)
  precondition(expected.count == 4 && expected.first!.app.currentDate!.date == newer.currentDate!.date, "keep newest build, unnamed-ID offering once, variants and both sources")
  let values = BSAppIndex.snapshot(sources: [a, b], repositories: datedFeeds)
  let prepared = try await Task.detached { try BSAppIndex.prepare(values) }.value
  let bound = BSAppIndex.bind(prepared, sources: [a, b])
  precondition(bound.map(\\.id) == expected.map(\\.id), "sync and detached builds must have identical order and IDs")
  precondition(bound.map(\\.searchBlob) == expected.map(\\.searchBlob) && bound.map(\\.subtitle) == expected.map(\\.subtitle), "sync and detached presentation/search parity")
  precondition(zip(bound, expected).allSatisfy { $0.storedSource === $1.storedSource && $0.app == $1.app }, "main binding must retain exact managed source and winning app")
  // Cancellation is deterministic: a cancelled preparation must throw rather than return a partial catalog.
  let cancelled = Task.detached {
   withUnsafeCurrentTask { $0?.cancel() }
   return try BSAppIndex.prepare(values)
  }
  do { _ = try await cancelled.value; preconditionFailure("cancelled preparation published a catalog") }
  catch is CancellationError {} catch { throw error }
  let stale = BSCatalogSnapshot(generation: 1, key: "old")
  precondition(!stale.accepts(generation: 2, key: "old") && !stale.accepts(generation: 1, key: "new"), "obsolete generation or key cannot publish")
  precondition(stale.accepts(generation: 1, key: "old"))
  precondition(BSAppIndex.coalescingNanoseconds(hasIndex: false) == 0, "cold index must start immediately")
  precondition((1...100_000_000).contains(BSAppIndex.coalescingNanoseconds(hasIndex: true)), "warm burst coalescing is bounded to 100ms")
  let harness = AppsHarness()
  harness._catalogSources = [a, b]; harness._viewModel.sources = datedFeeds
  harness._index = expected; harness._searchBlobs = expected.map(\\.searchBlob)
  harness._results = BSAppIndex.filter(expected, query: "history")
  harness._effectiveQuery = "history"; harness._indexGeneration = 9
  harness._publishedSearch = BSSearchSnapshot(generation: 9, query: "history")
  harness._indexedKey = "initial"; harness._indexKey = "burst-one"
  let retained = harness._results.map(\\.id)
  let oldBuild = Task { await harness._buildIndex() }
  await Task.yield()
  precondition(harness._results.map(\\.id) == retained, "warm build must retain unchanged-query results")
  oldBuild.cancel()
  harness._indexKey = "burst-two"
  let latestBuild = Task { await harness._buildIndex() }
  await oldBuild.value; await latestBuild.value
  precondition(harness._indexedKey == "burst-two" && harness._indexGeneration == 10, "cancelled burst cannot publish or advance visible generation")
  precondition(harness._results.map(\\.id) == retained, "publication retains unchanged-query results while search updates")
  await harness._searchTask?.value
  precondition(harness._publishedSearch == BSSearchSnapshot(generation: 10, query: "history"))
  let noOpGeneration = harness._indexGeneration
  await harness._buildIndex()
  precondition(harness._indexGeneration == noOpGeneration && !harness._isFiltering, "same-key update preserves completed search")
  // A changed key rejects an uncancelled old worker too.
  harness._indexKey = "obsolete"
  let obsolete = Task { await harness._buildIndex() }
  await Task.yield()
  harness._indexKey = "replacement"
  await obsolete.value
  precondition(harness._indexedKey == "burst-two", "outdated key cannot replace visible index")
  // Query generation guards must reject old query work against the same index.
  harness._effectiveQuery = "history"; harness._debouncedSearch("history")
  harness._effectiveQuery = "enhanced"; harness._debouncedSearch("enhanced")
  await harness._searchTask?.value
  precondition(harness._results.count == 1 && harness._results[0].app.currentName == "uYou Enhanced")
  func matches(_ query: String) -> [BSAppItem] {
   let direct = BSAppIndex.filter(items, query: query)
   let offsets = BSAppIndex.matchingOffsets(items.map(\\.searchBlob), query: query)
   precondition(direct.map(\\.id) == offsets.map { items[$0].id }, "cached and background search must agree")
   return direct
  }
  precondition(matches("music google").count == 2, "terms may appear out of order across fields")
  precondition(matches("youtube second").count == 1, "terms must match the same source offering")
  precondition(matches("  CAFÉ  player ").count == 1, "whitespace, punctuation and accents")
  precondition(matches("ＹｏｕＴｕｂｅ").count == 3, "full-width query must match names and bundle IDs")
  precondition(matches("no such app").isEmpty)
  precondition(matches("").count == 4)
  let blobs = Array(repeating: items.first { $0.app.currentName == "YouTube Music" }!.searchBlob, count: 30000)
  let start = Date()
  precondition(BSAppIndex.matchingOffsets(blobs, query: "music google").count == 30000, "nonempty search must never cap results")
  print("PASS: production matching, variants, all sources, uncapped 30000 rows; scan ms=\\(Date().timeIntervalSince(start) * 1000)")
  if let directory = ProcessInfo.processInfo.environment["BATSIGN_CATALOG_FIXTURE_DIR"] {
   var feeds: [AltSource: ASRepository] = [:]
   var rawCount = 0
   for file in try! FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: directory), includingPropertiesForKeys: nil) where file.pathExtension == "json" {
    let data = try! Data(contentsOf: file)
    let json = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    let entries = json["apps"] as? [[String: Any]] ?? []
    rawCount += entries.count
    let apps = entries.map { app in ASRepository.App(id: app["bundleIdentifier"] as? String, currentName: app["name"] as? String ?? "Unknown", developer: app["developerName"] as? String, category: app["category"] as? String, currentDate: nil) }
    feeds[AltSource(file.deletingPathExtension().lastPathComponent + ".test")] = ASRepository(name: json["name"] as? String, apps: apps)
   }
   let syncStarted = Date()
   let index = BSAppIndex.build(sources: Array(feeds.keys), repositories: feeds)
   let syncMilliseconds = Date().timeIntervalSince(syncStarted) * 1000
   let realValues = BSAppIndex.snapshot(sources: Array(feeds.keys), repositories: feeds)
   let prepareStarted = Date()
   let realPrepared = try await Task.detached { try BSAppIndex.prepare(realValues) }.value
   let prepareMilliseconds = Date().timeIntervalSince(prepareStarted) * 1000
   let bindStarted = Date()
   let realBound = BSAppIndex.bind(realPrepared, sources: Array(feeds.keys))
   print("REAL sync_build_ms=\\(syncMilliseconds) detached_prepare_ms=\\(prepareMilliseconds) bind_ms=\\(Date().timeIntervalSince(bindStarted) * 1000)")
   precondition(index.map(\\.id) == realBound.map(\\.id) && index.map(\\.searchBlob) == realBound.map(\\.searchBlob), "real-feed sync/detached order and search parity")
   let realBlobs = index.map(\\.searchBlob)
   precondition(Set(index.map(\\.id)).count == index.count, "all source offerings need unique row IDs")
   for (source, feed) in feeds {
    let expected = Set(feed.apps.map { BSAppIndex.offeringKey(sourceKey: BSAppIndex.sourceKey(source), app: $0, foldedName: BSFold.fold($0.currentName)) }).count
    precondition(index.filter { $0.storedSource == source }.count == expected, "source lost a named offering")
   }
   for query in ["youtube", "music google", "telegram", "cafe", "alan youtube", "nonexistent query 869254"] {
    let started = Date()
    let offsets = BSAppIndex.matchingOffsets(realBlobs, query: query)
    let elapsed = Date().timeIntervalSince(started) * 1000
    precondition(BSAppIndex.filter(index, query: query).map(\\.id) == offsets.map { index[$0].id })
    print("REAL query=\\(query) results=\\(offsets.count) ms=\\(elapsed)")
   }
   print("PASS: real feeds=\\(feeds.count), raw entries=\\(rawCount), distinct named source offerings=\\(index.count), no missing offerings")
  }
 }
}
`;
    const file = join(temp, 'search.swift'), binary = join(temp, 'search');
    writeFileSync(file, fixture + '\n' + index);
    const build = spawnSync('swiftc', ['-O', '-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, `signal=${run.signal} ${run.error ?? ''}\n${run.stdout}\n${run.stderr}`);
    console.log(run.stdout.trim());
  } finally { rmSync(temp, { recursive: true, force: true }); }
});

test('Apps search uses newest ordering and reports partial source coverage without Today', () => {
  const hub = read('BatSign/Views/Apps/BSAppsHubView.swift');
  assert.doesNotMatch(hub, /case \.today:/);
  assert.match(hub, /case \.apps:[\s\S]*?BSAppsView\(embeddedQuery: query, embeddedSort: "newest"\)/);
  assert.match(hub, /case \.library:\s*LibraryView\(embeddedInAppsHub: true\)/);
  const apps = read('BatSign/Views/Apps/BSAppsView.swift');
  assert.match(apps, /Searching Sources/);
  assert.match(apps, /Search Incomplete/);
  assert.match(apps, /_pendingSourceCount/);
  assert.match(apps, /case \.newest:\s*return items\s*case \.name:/);
});
