import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
function runSwift(source, args = [], strict = true) {
 const temp = mkdtempSync(join(tmpdir(), 'batsign-refresh-stall-'));
 try {
  const file = join(temp, 'runtime.swift'), binary = join(temp, 'runtime');
  writeFileSync(file, source);
  const build = spawnSync('swiftc', ['-parse-as-library', ...(strict ? ['-strict-concurrency=complete', '-warnings-as-errors'] : []), file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
  assert.equal(build.status, 0, build.stderr);
  const run = spawnSync(binary, args, { encoding: 'utf8', timeout: 15000 });
  assert.equal(run.status, 0, run.stdout + run.stderr);
  process.stdout.write(run.stdout);
 } finally { rmSync(temp, { recursive: true, force: true }); }
}

test('a gated cache decode must not prevent an unrelated completed network feed from publishing', () => {
 const hub = read('BatSign/Views/Sources/SourcesHubView.swift');
 const loader = hub.slice(hub.indexOf('actor SourceFeedLoader {'), hub.indexOf('/// Uses the same Nuke')).replace(/^.*Logger\.misc\.error\(.*$/gm, '');
 const fixture = read('Tests/source-cache-runtime.swift').split('@main struct SourceCacheRuntime')[0];
 runSwift('import CryptoKit\n' + loader + '\n' + read('BatSign/Views/Sources/RepositoryRefreshPolicy.swift') + '\n' + fixture + `
 actor Completion { var done = false; func finish() { done = true } }
 @main struct StallTests {
  static func main() async throws {
   let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
   try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
   defer { try? FileManager.default.removeItem(at: root) }
   let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [GatedProtocol.self]
   let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
   let loader = SourceFeedLoader(session: session, cacheDirectory: root, legacyCacheDirectory: root.appendingPathComponent("legacy"))
   let slowKey = "https://slow.test/feed", fastKey = "https://fast.test/feed"
   let filename = SHA256.hash(data: Data(slowKey.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
   try Data("{\\"name\\":\\"gated\\"}".utf8).write(to: root.appendingPathComponent(filename))
   let slow = Task { await loader.cachedRepository(for: slowKey) }
   await waitFor { DecodeGate.hasEntered() }
   let completion = Completion()
   let fast = Task { let result = await loader.fetch(from: fastKey); await completion.finish(); return result }
   await waitFor { GatedProtocol.counts().0 == 1 }
   let start = Date()
   GatedProtocol.release()
   for _ in 0..<150 { if await completion.done { break }; try? await Task.sleep(nanoseconds: 2_000_000) }
   let publishedBeforeRelease = await completion.done
   DecodeGate.resume.signal()
   _ = await slow.value; _ = await fast.value
   precondition(publishedBeforeRelease, "completed network feed waited behind unrelated gated cache decode (>300ms)")
   print("PASS: unrelated network published during gated cache decode; elapsed=\\(Date().timeIntervalSince(start))s; network budget=\\(SourceFeedLoader.maxConcurrentRequests)")
  }
 }
 `);
});

test('sustained progressive revisions publish an index before the stream ends, without dropping apps', () => {
 const index = read('BatSign/Views/Common/BSAppList.swift');
 const apps = read('BatSign/Views/Apps/BSAppsView.swift');
 const method = name => {
  const start = apps.indexOf('private func ' + name + '('), brace = apps.indexOf('{', start);
  let end = brace + 1, depth = 1;
  while (depth) { depth += (apps[end] === '{') - (apps[end] === '}'); end++; }
  return apps.slice(start, end).replace('private func', 'func');
 };
 const existing = read('Tests/catalog-search-runtime.test.mjs');
 let seam = existing.slice(existing.indexOf('const fixture = `') + 'const fixture = `'.length, existing.indexOf('@main struct SearchTests'));
 seam = seam.replaceAll('${method(\'_buildIndex\')}', method('_buildIndex')).replaceAll('${method(\'_debouncedSearch\')}', method('_debouncedSearch'));
 // The harness uses the same serialized request drain as the view when present.
 const requestStart = apps.indexOf('private func _requestIndex(');
 if (requestStart >= 0) {
  seam = seam.replace('var _searchTask: Task<Void, Never>?', 'var _searchTask: Task<Void, Never>?\n var _indexTask: Task<Void, Never>?\n var _indexRequested = false');
  seam = seam.replace('@MainActor final class AppsHarness {', '@MainActor final class AppsHarness {\n' + method('_requestIndex'));
 }
 const request = requestStart >= 0 ? 'harness._requestIndex()' : 'previous?.cancel(); previous = Task { await harness._buildIndex() }';
 const productionIndex = index.slice(index.indexOf('private enum BSFold'), index.indexOf('// MARK: - Row')).replace('func check() throws {', 'IndexGate.pauseIfArmed()\n\t\tfunc check() throws {');
 runSwift(productionIndex + seam + `
 enum IndexGate {
  static let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), lock = NSLock()
  static var armed = false
  static func arm() { lock.lock(); armed = true; lock.unlock() }
  static func pauseIfArmed() {
   lock.lock(); let pause = armed; armed = false; lock.unlock()
   if pause { entered.signal(); release.wait() }
  }
  static func hasEntered() -> Bool { entered.wait(timeout: .now()) == .success }
 }
 @main struct RevisionTests {
  @MainActor static func awaitWorker() async {
   for _ in 0..<500 { if IndexGate.hasEntered() { return }; try? await Task.sleep(nanoseconds: 2_000_000) }
   preconditionFailure("index worker never entered gate")
  }
  @MainActor static func main() async throws {
   let source = AltSource("one.test"), harness = AppsHarness()
   harness._catalogSources = [source]
   let rows = (0..<20000).map { ASRepository.App(id: "app.\\($0)", currentName: "App \\($0)", developer: nil, category: nil, currentDate: nil) }
   harness._viewModel.sources = [source: ASRepository(name: "Repo", apps: rows)]
   harness._indexKey = "initial"
   await harness._buildIndex()
   let initialGeneration = harness._indexGeneration
   let start = Date()
   ${requestStart < 0 ? 'var previous: Task<Void, Never>?' : ''}
   var latestRevision = 0
   // Keep revisions arriving until publication (max 3s), rather than imposing
   // a machine-speed bound on an unoptimized 20k-row build under other compilers.
   for revision in 0..<150 {
    latestRevision = revision
    harness._indexKey = "revision-\\(revision)"
    ${request}
    try await Task.sleep(nanoseconds: 20_000_000)
    if revision >= 29 && harness._indexGeneration > initialGeneration { break }
   }
   let progressed = harness._indexGeneration > initialGeneration
   ${requestStart < 0 ? 'await previous?.value' : 'await harness._indexTask?.value'}
   precondition(progressed, "continuous revisions every 20ms starved index publication for entire bounded stream")
   precondition(harness._index.count == 20000, "must retain every loaded offering without a cap")
   precondition(harness._indexedKey == "revision-\\(latestRevision)", "latest revision must eventually publish")
   print("PASS: 20,000 offerings; progressive publications=\\(harness._indexGeneration - initialGeneration); elapsed=\\(Date().timeIntervalSince(start))s")
   let snapshotStart = Date()
   let values = BSAppIndex.snapshot(sources: [source], repositories: harness._viewModel.sources)
   let snapshotMS = Date().timeIntervalSince(snapshotStart) * 1000
   let prepared = try await Task.detached { try BSAppIndex.prepare(values) }.value
   let bindStart = Date()
   let bound = BSAppIndex.bind(prepared, sources: [source])
   let bindMS = Date().timeIntervalSince(bindStart) * 1000
   precondition(bound.count == 20000)
   print("MEASURE: main-actor 20k snapshot=\\(snapshotMS)ms bind=\\(bindMS)ms")
   ${requestStart >= 0 ? `
   // Worker gates are immediately inside the extracted production prepare().
   // Changes happen while it holds an old complete value snapshot.
   for scenario in ["content-burst", "source-set", "retirement", "cancellation"] {
    let h = AppsHarness()
    h._catalogSources = [source]; h._viewModel.sources = harness._viewModel.sources
    h._index = harness._index; h._searchBlobs = harness._searchBlobs
    h._indexedKey = "held"; h._indexKey = scenario + "-old"
    IndexGate.arm(); h._requestIndex()
    await awaitWorker()
    let originalTask = h._indexTask
    for _ in 0..<100 { h._requestIndex() }
    precondition(h._indexTask != nil && originalTask != nil, "coalescer must have one owned drain")
    let newer = AltSource("replacement.test")
    if scenario == "source-set" { h._catalogSources = [newer]; h._viewModel.sources = [:] }
    if scenario == "retirement" { h._viewModel.sources = [:] }
    h._indexKey = scenario + "-new"
    if scenario == "cancellation" { h._indexRequested = false; h._indexTask?.cancel() }
    else { h._requestIndex() }
    IndexGate.release.signal()
    await originalTask?.value
    precondition(h._indexTask == nil, "completed drain must not leave waiting tasks")
    if scenario == "cancellation" {
     precondition(h._indexedKey == "held" && h._indexGeneration == 0, "cancelled worker cannot publish")
    } else if scenario == "content-burst" {
     precondition(h._index.count == 20000 && h._indexGeneration == 2, "100 content revisions must not cancel active publication or spawn more than one follow-up")
     precondition(h._indexedKey == scenario + "-new")
    } else {
     precondition(h._index.isEmpty && h._indexGeneration == 1, "stale source or retired feed must never publish, only the follow-up")
     precondition(h._indexedKey == scenario + "-new")
    }
   }
   // Reappear before the cancelled worker has unwound its cancellation handler.
   let reappearing = AppsHarness()
   reappearing._catalogSources = [source]; reappearing._viewModel.sources = harness._viewModel.sources
   reappearing._index = harness._index; reappearing._searchBlobs = harness._searchBlobs
   reappearing._effectiveQuery = "App 19999"
   reappearing._indexedKey = "visible"; reappearing._indexKey = "disappearing"
   IndexGate.arm(); reappearing._requestIndex()
   await awaitWorker()
   reappearing._debouncedSearch(reappearing._effectiveQuery)
   reappearing._indexRequested = false
   reappearing._indexTask?.cancel(); reappearing._searchTask?.cancel()
   let cancelledDrain = reappearing._indexTask
   reappearing._indexKey = "reappeared"; reappearing._requestIndex()
   IndexGate.release.signal()
   await cancelledDrain?.value
   await reappearing._indexTask?.value
   await reappearing._searchTask?.value
   precondition(reappearing._indexTask == nil && !reappearing._isIndexing && !reappearing._isFiltering)
   precondition(reappearing._indexedKey == "reappeared" && reappearing._indexGeneration == 1, "reappearance must restart only after cancelled worker retires")
   precondition(reappearing._results.count == 1 && reappearing._results[0].app.currentName == "App 19999", "reappearance resumes same-query search, without clearing query")
   // Same-key reappearance also restarts a cancelled in-flight search.
   reappearing._publishedSearch = nil
   reappearing._debouncedSearch(reappearing._effectiveQuery); reappearing._searchTask?.cancel()
   reappearing._requestIndex()
   await reappearing._indexTask?.value; await reappearing._searchTask?.value
   precondition(!reappearing._isFiltering && reappearing._results.count == 1 && reappearing._indexGeneration == 1)
   print("PASS: gated source-set, retirement, disappear/reappear index+search; 100 revisions coalesced into one follow-up")
   ` : ''}
  }
 }
 `, [], false);
});
