import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
function extract(source, marker) {
  const start = source.indexOf(marker);
  assert.notEqual(start, -1, `missing production seam: ${marker}`);
  const brace = source.indexOf('{', start);
  let end = brace + 1, depth = 1;
  while (depth && end < source.length) {
    depth += (source[end] === '{') - (source[end] === '}');
    end++;
  }
  assert.equal(depth, 0, `unbalanced production seam: ${marker}`);
  return source.slice(start, end);
}

test('extracted production search cancels actual scan work, not only publication', async t => {
  const apps = read('BatSign/Views/Apps/BSAppsView.swift');
  const common = read('BatSign/Views/Common/BSAppList.swift');
  const search = extract(apps, 'private func _debouncedSearch(').replace('private func', 'func');
  const matching = extract(common, 'static func matchingOffsets(');
  // Observe the existing row predicate only; never inject cancellation or a replacement matcher.
  assert.equal(matching.split('terms.allSatisfy').length, 2, 'one production row predicate');
  const observedMatching = matching.replace('terms.allSatisfy', 'ScanProbe.shared.visit(index, query: query) && terms.allSatisfy');
  const fold = extract(common, 'private enum BSFold');
  const snapshot = extract(common, 'struct BSSearchSnapshot:');
  const fixture = `
import Foundation
${fold}
${snapshot}
enum BSAppIndex { ${observedMatching} }
struct BSAppItem: Sendable { let id: Int }
enum FileLogger { static func log(_ message: String, category: String) {} }
enum BSPerformance {
 enum Stage { case search }; enum Outcome { case cancelled }
 final class Interval: Sendable { func finish(_ outcome: Outcome = .cancelled, count: Int = 0) {} }
 static func begin(_ stage: Stage) -> Interval { Interval() }
}
final class ScanProbe: @unchecked Sendable {
 static let shared = ScanProbe()
 private let lock = NSLock()
 private let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
 private var armed = false, visits = 0, cancelledAtResume = false
 func arm() { lock.lock(); armed = true; visits = 0; cancelledAtResume = false; lock.unlock() }
 func visit(_ index: Int, query: String) -> Bool {
  if query != "music" && query != "music google" { return true }
  lock.lock()
  visits += 1
  let pause = armed && index == 64
  if pause { armed = false }
  lock.unlock()
  if pause {
   entered.signal()
   guard release.wait(timeout: .now() + 5) == .success else { print("FAIL: scan gate timed out"); exit(1) }
   lock.lock(); cancelledAtResume = Task.isCancelled; lock.unlock()
  }
  return true
 }
 func hasEntered() -> Bool { entered.wait(timeout: .now()) == .success }
 func resume() { release.signal() }
 func result() -> (visits: Int, cancelled: Bool) {
  lock.lock(); defer { lock.unlock() }; return (visits, cancelledAtResume)
 }
}
@MainActor final class AppsHarness {
 var _index = (0..<30000).map { BSAppItem(id: $0) }
 var _searchBlobs = Array(repeating: "music google cafe player", count: 30000)
 var _results: [BSAppItem] = []
 var _isFiltering = false, _indexGeneration = 1
 var _publishedSearch: BSSearchSnapshot?
 var _searchTask: Task<Void, Never>?
 var _effectiveQuery = "music google"
 ${search}
}
@main struct CancellationTests {
 static func require(_ condition: Bool, _ message: String) {
  if !condition { print("FAIL: " + message); exit(1) }
 }
 static func awaitGate() async throws {
  for _ in 0..<1000 {
   if ScanProbe.shared.hasEntered() { return }
   try await Task.sleep(nanoseconds: 2_000_000)
  }
  print("FAIL: production row predicate never reached gate"); exit(1)
 }
 @MainActor static func main() async throws {
  let scenario = CommandLine.arguments[1]
  let probe = ScanProbe.shared
  let blobs = Array(repeating: "music google cafe player", count: 30000)
  if scenario == "complete" {
   for query in ["music google", "  CAFÉ—player ", "ＭＵＳＩＣ", "", "?!"] {
    require(BSAppIndex.matchingOffsets(blobs, query: query) == Array(blobs.indices), "uncapped ordered synchronous output for query=" + query)
   }
   require(BSAppIndex.matchingOffsets(blobs, query: "missing").isEmpty, "nonmatches must remain empty")
   require(BSAppIndex.matchingOffsets(["music", "google", "google music"], query: "music google") == [2], "all terms must occur in the same row")
   require(BSAppIndex.matchingOffsets([], query: "music").isEmpty, "empty catalog")
   let h = AppsHarness(); h._debouncedSearch(h._effectiveQuery); await h._searchTask?.value
   require(h._results.map(\\.id) == Array(0..<30000) && !h._isFiltering, "successful production publication remains complete and ordered")
   require(h._publishedSearch == BSSearchSnapshot(generation: 1, query: "music google"), "successful snapshot publication")
   print("PASS: complete synchronous matching and production publication, uncapped 30000 ordered rows")
   return
  }
  if scenario == "pre-cancelled" {
   let task = Task.detached {
    withUnsafeCurrentTask { $0?.cancel() }
    return BSAppIndex.matchingOffsets(blobs, query: "music")
   }
   let result = await task.value
   let observed = probe.result()
   print("OBSERVED: pre-cancelled visits=\\(observed.visits), offsets=\\(result.count)")
   require(result.isEmpty && observed.visits == 0, "pre-cancelled synchronous matcher must return [] without scanning")
   return
  }
  probe.arm()
  if scenario == "direct-mid-scan" {
   let task = Task.detached { BSAppIndex.matchingOffsets(blobs, query: "music") }
   try await awaitGate()
   task.cancel(); probe.resume()
   let result = await task.value
   let observed = probe.result()
   print("OBSERVED: direct cancellation visits=\\(observed.visits), cancelled=\\(observed.cancelled), offsets=\\(result.count)")
   require(result.isEmpty, "mid-scan cancellation must discard partial offsets")
   require(observed.cancelled && observed.visits <= 128, "scan must stop at the next 128-row checkpoint, not continue to 30000")
   return
  }
  let h = AppsHarness()
  h._debouncedSearch(h._effectiveQuery)
  let original = h._searchTask!
  try await awaitGate()
  switch scenario {
  case "parent-cancel": original.cancel() // Same handle cancelled by onDisappear and index publication.
  case "replacement": h._effectiveQuery = "missing"; h._debouncedSearch("missing")
  case "clear": h._effectiveQuery = ""; h._debouncedSearch("")
  case "stale-generation": h._indexGeneration += 1
  case "stale-query": h._effectiveQuery = "missing"
  default: require(false, "unknown scenario")
  }
  probe.resume()
  await original.value
  let observed = probe.result() // Capture old worker visits before a replacement debounce completes.
  print("OBSERVED: \\(scenario) visits=\\(observed.visits), workerCancelled=\\(observed.cancelled), published=\\(h._publishedSearch != nil)")
  require(h._results.isEmpty && h._publishedSearch == nil, "obsolete/cancelled worker must never publish")
  if scenario.hasPrefix("stale-") {
   require(!observed.cancelled && observed.visits == 30000, "generation/query guard must reject even uncancelled complete workers")
  } else {
   require(observed.cancelled, "parent cancellation must reach the real detached matching worker")
   require(observed.visits <= 128, "cancelled production worker must not continue a full 30000-row scan")
  }
  await h._searchTask?.value
  if scenario == "replacement" {
   require(h._results.isEmpty && !h._isFiltering && h._publishedSearch?.query == "missing", "replacement query must finish normally")
  }
  if scenario == "clear" { require(!h._isFiltering, "clearing query must leave filtering false") }
  print("PASS: " + scenario)
 }
}
`;
  const temp = mkdtempSync(join(tmpdir(), 'batsign-search-cancellation-'));
  try {
    const file = join(temp, 'cancellation.swift'), binary = join(temp, 'cancellation');
    writeFileSync(file, fixture);
    const build = spawnSync('swiftc', ['-O', '-parse-as-library', '-swift-version', '5', '-strict-concurrency=complete', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    for (const scenario of ['complete', 'pre-cancelled', 'direct-mid-scan', 'parent-cancel', 'replacement', 'clear', 'stale-generation', 'stale-query']) {
      await t.test(scenario, () => {
        const run = spawnSync(binary, [scenario], { encoding: 'utf8', timeout: 15000 });
        assert.equal(run.status, 0, `signal=${run.signal} ${run.error ?? ''}\n${run.stdout}\n${run.stderr}`);
        process.stdout.write(run.stdout);
      });
    }
  } finally { rmSync(temp, { recursive: true, force: true }); }
});

test('app detail warms only screenshots, leaving icon loading to thumbnail requests', () => {
  const detail = read('BatSign/Views/Sources/Apps/Detail/SourceAppsDetailView.swift');
  const task = extract(detail, '.task(id: app.id)');
  const warms = task.split('\n').map(line => line.trim()).filter(line => line.startsWith('BSShotCache.warm('));
  assert.deepEqual(warms, [
    'BSShotCache.warm(_shots.map { AppStoreLookup.renderURL($0.url, width: BSAppShotCard.renderWidth) })',
    'BSShotCache.warm(item?.screenshots.map { AppStoreLookup.renderURL($0.url, width: BSAppShotCard.renderWidth) } ?? [])',
  ], 'preserve both screenshot prewarms, but do not full-decode the icon');
  assert.match(detail, /WSAppIcon\(url: app.iconURL, size: 104/);
  assert.match(detail, /BSAppBarIcon\(url: app.iconURL, shows: _showsBarIdentity\)/);
  assert.match(read('BatSign/Views/Common/WSDesign.swift'), /userInfo: \[\.thumbnailKey: ImageRequest\.ThumbnailOptions/);
});
