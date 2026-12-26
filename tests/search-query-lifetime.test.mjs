import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import test from 'node:test';

test('a captured view publishes the new bound query and rejects an actually superseded query', () => {
  const root = new URL('../', import.meta.url);
  const view = readFileSync(new URL('BatSign/Views/Apps/BSAppsView.swift', root), 'utf8');
  const common = readFileSync(new URL('BatSign/Views/Common/BSAppList.swift', root), 'utf8');
  const effective = view.slice(view.indexOf('private var _effectiveQuery:'), view.indexOf('private var _effectiveSort:'));
  const search = view.slice(view.indexOf('private func _debouncedSearch('), view.lastIndexOf('\n}'));
  const snapshot = common.slice(common.indexOf('struct BSSearchSnapshot:'), common.indexOf('// MARK: - Index'));
  const fixture = `
import Foundation
final class Box<T> { var value: T; init(_ value: T) { self.value = value } }
@propertyWrapper struct State<T> {
 let box: Box<T>
 init(wrappedValue: T) { box = Box(wrappedValue) }
 var wrappedValue: T { get { box.value } nonmutating set { box.value = newValue } }
}
enum FileLogger { static func log(_ message: String, category: String) {} }
enum BSPerformance {
 enum Stage { case search }
 enum Outcome { case completed, cancelled }
 final class Interval { func finish(_ outcome: Outcome = .completed, count: Int = 0) {} }
 static func begin(_ stage: Stage) -> Interval { Interval() }
}
struct BSAppItem { let name: String }
enum BSAppIndex {
 static func matchingOffsets(_ blobs: [String], query: String) -> [Int] { blobs.indices.filter { blobs[$0].contains(query) } }
}
struct CapturedSearchView {
 let embeddedQuery: String? = ""
 @State var _query = ""
 @State var _results: [BSAppItem] = []
 @State var _isFiltering = false
 @State var _indexGeneration = 1
 @State var _searchTask: Task<Void, Never>?
 @State var _publishedSearch: BSSearchSnapshot?
 let _index = [BSAppItem(name: "youtube"), BSAppItem(name: "telegram")]
 let _searchBlobs = ["youtube", "telegram"]
 ${effective}
 ${search}
 func type(_ value: String) { _query = value; _debouncedSearch(value) }
 func wait() async { await _searchTask?.value }
}
@main struct QueryLifetimeTests {
 static func main() async {
  let captured = CapturedSearchView()
  captured.type("youtube")
  await captured.wait()
  guard captured._results.map(\\.name) == ["youtube"] else { print("FAIL: changed query was rejected using captured embeddedQuery; results=\\(captured._results.count)"); exit(1) }
  captured.type("youtube")
  guard captured._results.map(\\.name) == ["youtube"], !captured._isFiltering else { print("FAIL: returning to an unchanged search cleared the visible results"); exit(1) }
  await captured.wait()
  captured._indexGeneration += 1
  captured.type("youtube")
  guard captured._results.map(\\.name) == ["youtube"] else { print("FAIL: same-query catalog refresh cleared visible results"); exit(1) }
  await captured.wait()
  captured.type("telegram")
  captured.type("youtube")
  await captured.wait()
  guard captured._results.map(\\.name) == ["youtube"] else { print("FAIL: changing away and back reused an invalidated result"); exit(1) }
  captured.type("you")
  captured.type("telegram")
  await captured.wait()
  guard captured._results.map(\\.name) == ["telegram"] else { print("FAIL: latest query lost"); exit(1) }
  captured.type("")
  await captured.wait()
  guard captured._results.isEmpty, !captured._isFiltering else { exit(1) }
  print("PASS: live query, unchanged-query navigation, retained refresh results, fast replacement, cancellation and clearing")
 }
}
`;
  const temp = mkdtempSync(join(tmpdir(), 'batsign-query-lifetime-'));
  try {
    const file = join(temp, 'query.swift'), binary = join(temp, 'query');
    writeFileSync(file, fixture + '\n' + snapshot);
    const build = spawnSync('swiftc', ['-parse-as-library', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    console.log(run.stdout.trim());
  } finally { rmSync(temp, { recursive: true, force: true }); }
});
