import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

test('source rows render current decoded artwork after cache hydration and refresh', () => {
  const temp = mkdtempSync(join(tmpdir(), 'batsign-source-artwork-'));
  try {
    const manage = read('BatSign/Views/Sources/BSSourcesView.swift');
    const cell = read('BatSign/Views/Sources/SourcesCellView.swift');
    // Execute the production URL arguments, not a test reimplementation of selection.
    const manageURL = manage.match(/WSAppIcon\(url: (.*?), size:/)?.[1];
    const cellURL = cell.match(/iconUrl: ([^\n]+)/)?.[1];
    assert.ok(manageURL && cellURL, 'both production source row URL arguments must be found');
    const model = read('AltSourceKit/Sources/AltSourceKit/Models/ASRepository.swift').replace(/^import SwiftUI\n/m, '');
    const safeArray = read('AltSourceKit/Sources/AltSourceKit/Extensions/Array/Array+safe.swift');
    const vm = read('BatSign/Views/Sources/SourcesViewModel.swift').replace(/^import (?:AltSourceKit|SwiftUI|NimbleJSON)\n/gm, '');
    const fixture = `
import Foundation
public struct Color: Decodable, Hashable, Sendable {
  let value: String
  public init(from decoder: Decoder) throws { value = try decoder.singleValueContainer().decode(String.self) }
}
protocol ObservableObject {}
@propertyWrapper struct Published<Value> {
  var wrappedValue: Value
  init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
struct ObjectID: Hashable {
  let key: String
  func uriRepresentation() -> URL { URL(string: "test://" + key)! }
}
final class AltSource: Hashable {
  let objectID: ObjectID
  let sourceURL: URL?
  var iconURL: URL?
  init(_ key: String, iconURL: URL? = nil) {
    objectID = ObjectID(key: key)
    sourceURL = URL(string: "https://" + key + ".example.test/source.json")
    self.iconURL = iconURL
  }
  static func == (lhs: AltSource, rhs: AltSource) -> Bool { lhs.objectID == rhs.objectID }
  func hash(into hasher: inout Hasher) { hasher.combine(objectID) }
}
enum NBFetchService { enum NBFetchServiceError: Error { case httpError(Int, URL) } }
enum RepositoryRefreshPolicy {
  static func shouldRetireCachedFeed(statusCode: Int) -> Bool { statusCode == 404 || statusCode == 410 }
}
actor SourceFeedLoader {
  static let shared = SourceFeedLoader()
  static let maxConcurrentRequests = 4
  func cachedRepository(for: String) -> ASRepository? { nil }
  func isFreshRepository(for: String) -> Bool { false }
  func fetch(from: String) -> Result<ASRepository, Error> { .failure(URLError(.notConnectedToInternet)) }
  func removeCachedRepository(for: String) {}
}
@MainActor func manageArtwork(_ source: AltSource, _viewModel: SourcesViewModel) -> URL? { ${manageURL} }
@MainActor func cellArtwork(_ source: AltSource, _viewModel: SourcesViewModel) -> URL? { ${cellURL} }
func repository(_ icon: String? = nil, appIcon: String? = nil) throws -> ASRepository {
  var object: [String: Any] = ["identifier": "fixture", "name": "Fixture", "apps": []]
  if let icon { object["iconURL"] = icon }
  if let appIcon { object["apps"] = [["name": "Fixture App", "bundleIdentifier": "test.fixture.app", "iconURL": appIcon]] }
  return try JSONDecoder().decode(ASRepository.self, from: JSONSerialization.data(withJSONObject: object))
}
@MainActor func check(_ source: AltSource, _ vm: SourcesViewModel, _ expected: URL?, _ message: String) {
  for (name, result) in [("Settings Manage Sources", manageArtwork(source, _viewModel: vm)), ("SourcesCellView", cellArtwork(source, _viewModel: vm))] {
    guard result == expected else {
      print("FAIL: " + name + ": " + message + "; expected=" + (expected?.absoluteString ?? "nil") + "; actual=" + (result?.absoluteString ?? "nil"))
      exit(1)
    }
  }
}
@main struct SourceArtworkRuntimeTests {
  @MainActor static func main() async throws {
    let declared = URL(string: "https://images.example.test/repository.png")!
    let updated = URL(string: "https://images.example.test/updated.png")!
    let old = URL(string: "https://images.example.test/removed.png")!
    let app = URL(string: "https://images.example.test/app.png")!
    let cached = try repository(declared.absoluteString)
    let vm = SourcesViewModel(feeds: .init(cached: { _ in cached }, isFresh: { _ in true }, fetch: { _ in .failure(URLError(.notConnectedToInternet)) }, remove: { _ in }))
    let missing = AltSource("missing")
    await vm.fetchSources([missing])
    precondition(vm.sources[missing]?.currentIconURL == declared, "real coordinator must publish cache")
    check(missing, vm, declared, "cached repository icon must repair missing persisted metadata")
    precondition(missing.iconURL == nil, "rendering must not mutate persisted source metadata")
    let stale = AltSource("stale", iconURL: old)
    let fresh = try repository(updated.absoluteString)
    let refresh = SourcesViewModel(feeds: .init(cached: { _ in cached }, isFresh: { _ in false }, fetch: { _ in .success(fresh) }, remove: { _ in }))
    await refresh.fetchSources([stale], refresh: true)
    check(stale, refresh, updated, "successful refresh must replace stale artwork selection")
    precondition(stale.iconURL == old, "row selection must not rewrite storage")
    let fallback = AltSource("app-fallback")
    refresh.sources[fallback] = try repository(appIcon: app.absoluteString)
    check(fallback, refresh, app, "use repository currentIconURL first-app fallback")
    refresh.sources[fallback] = try repository(declared.absoluteString, appIcon: app.absoluteString)
    check(fallback, refresh, declared, "declared repository logo takes precedence over app icon")
    let offline = AltSource("offline", iconURL: old)
    let unavailable = SourcesViewModel(feeds: .init(cached: { _ in nil }, isFresh: { _ in false }, fetch: { _ in .failure(URLError(.notConnectedToInternet)) }, remove: { _ in }))
    check(offline, unavailable, old, "persisted artwork stays available before hydration")
    await unavailable.fetchSources([offline])
    check(offline, unavailable, old, "feed network error must preserve persisted artwork fallback")
    precondition(unavailable.feedErrors[offline.sourceURL!.absoluteString] != nil)
    let noMetadata = AltSource("no-metadata")
    refresh.sources[noMetadata] = try repository()
    check(noMetadata, refresh, nil, "absent icon metadata must remain nil, never guessed")
    let remoteFailure = AltSource("remote-failure")
    let broken = URL(string: "https://images.example.test/not-found.png")!
    refresh.sources[remoteFailure] = try repository(broken.absoluteString)
    check(remoteFailure, refresh, broken, "URL selection does not claim remote image delivery or decoding success")
    print("PASS: production source-row artwork selection, cache hydration, refreshed metadata, first-app fallback, offline and missing metadata")
  }
}
`;
    const file = join(temp, 'runtime.swift');
    const binary = join(temp, 'runtime');
    writeFileSync(file, model + '\n' + safeArray + '\n' + vm + '\n' + fixture);
    const build = spawnSync('swiftc', ['-parse-as-library', '-swift-version', '5', '-warnings-as-errors', file, '-o', binary], { encoding: 'utf8', timeout: 60000 });
    assert.equal(build.status, 0, build.stderr);
    const run = spawnSync(binary, [], { encoding: 'utf8', timeout: 15000 });
    assert.equal(run.status, 0, run.stdout + run.stderr);
    assert.match(run.stdout, /PASS: production source-row artwork selection/);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});
