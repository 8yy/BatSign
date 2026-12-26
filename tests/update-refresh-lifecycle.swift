
 // Storage / candidate seam: preserve actual production reconciliation and lifecycle.
 var testWaiterCount: Int { _checkWaiters.count }
 var testDismissed: [String: AppUpdate] { _dismissedUpdates }
 func testDismiss(_ id: String) { _dismissedUpdates[id] = updates.removeValue(forKey: id) }
 private var _dismissedUpdates: [String: AppUpdate] = [:]
 private func _applySkips(_ found: [String: AppUpdate]) -> [String: AppUpdate] { found }
 private func _findUpdates(repositories: [(AltSource, ASRepository)], localApps: [AppInfoPresentable]) async -> [String: AppUpdate] {
  Dictionary(uniqueKeysWithValues: localApps.compactMap { app in
   guard let uuid = app.uuid, let (source, repository) = repositories.first(where: { $0.0.sourceURL == app.source }),
    repository.newer, let url = source.sourceURL else { return nil }
   return (uuid, AppUpdate(id: uuid, localUUID: uuid, localVersion: "1", remoteVersion: "2", appName: uuid,
    bundleIdentifier: uuid, downloadURL: url, sourceURL: url, sourceProvenance: SourceAppProvenance(), whatsNew: nil))
  })
 }
}

struct SourceAppProvenance: Equatable {}
final class AltSource: NSManagedObject {
 @NSManaged var sourceURL: URL?
 @NSManaged var hidden: Bool
 @MainActor convenience init(sourceURL: URL?, hidden: Bool = false) {
  self.init(entity: ManagedRows.model.entitiesByName["AltSource"]!, insertInto: ManagedRows.context)
  self.sourceURL = sourceURL; self.hidden = hidden
 }
}
final class ManagedApp: NSManagedObject, AppInfoPresentable {
 @NSManaged var uuid: String?
 @NSManaged var source: URL?
}
@MainActor enum ManagedRows {
 static let model: NSManagedObjectModel = {
  let model = NSManagedObjectModel()
  let source = NSEntityDescription(); source.name = "AltSource"; source.managedObjectClassName = NSStringFromClass(AltSource.self)
  let url = NSAttributeDescription(); url.name = "sourceURL"; url.attributeType = .URIAttributeType; url.isOptional = true
  let hidden = NSAttributeDescription(); hidden.name = "hidden"; hidden.attributeType = .booleanAttributeType; hidden.defaultValue = false
  source.properties = [url, hidden]
  let app = NSEntityDescription(); app.name = "ManagedApp"; app.managedObjectClassName = NSStringFromClass(ManagedApp.self)
  let uuid = NSAttributeDescription(); uuid.name = "uuid"; uuid.attributeType = .stringAttributeType; uuid.isOptional = true
  let appURL = NSAttributeDescription(); appURL.name = "source"; appURL.attributeType = .URIAttributeType; appURL.isOptional = true
  app.properties = [uuid, appURL]; model.entities = [source, app]; return model
 }()
 static let context: NSManagedObjectContext = {
  let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
  _ = try! coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
  let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType); context.persistentStoreCoordinator = coordinator; return context
 }()
}
struct ASRepository: Sendable { let newer: Bool }
protocol AppInfoPresentable { var uuid: String? { get }; var source: URL? { get } }
struct LocalApp: AppInfoPresentable { let uuid: String?; let source: URL? }

// A local in-memory request transport. Completion is deliberately withheld even
// after cancel, to exercise production cancellation without a helpful URLSession.
final class RequestGate: @unchecked Sendable {
 let lock = NSLock()
 var callbacks: [String: (Result<ASRepository, Error>) -> Void] = [:]
 var counts: [String: Int] = [:]
 var cancellations = 0
 func start(_ url: URL, completion: @escaping (Result<ASRepository, Error>) -> Void) {
  lock.lock(); defer { lock.unlock() }
  counts[url.absoluteString, default: 0] += 1
  callbacks[url.absoluteString] = completion
 }
 func cancel() { lock.lock(); cancellations += 1; lock.unlock() }
 func count(_ url: URL) -> Int { lock.lock(); defer { lock.unlock() }; return counts[url.absoluteString, default: 0] }
 func cancelled() -> Int { lock.lock(); defer { lock.unlock() }; return cancellations }
 func complete(_ url: URL, _ result: Result<ASRepository, Error>) {
  lock.lock(); let callback = callbacks.removeValue(forKey: url.absoluteString); lock.unlock()
  callback?(result)
 }
}
let requests = RequestGate()
final class GatedRequest: Sendable {
 func cancel() { requests.cancel() }
}
final class NBFetchService {
 func fetchCancellable(from url: URL, completion: @escaping (Result<ASRepository, Error>) -> Void) -> GatedRequest {
  requests.start(url, completion: completion)
  return GatedRequest()
 }
 func fetch(from url: URL, completion: @escaping (Result<ASRepository, Error>) -> Void) {
  _ = fetchCancellable(from: url, completion: completion)
 }
}

@main struct RefreshLifecycleTests {
 @MainActor static func until(_ message: String, _ predicate: () -> Bool) async {
  for _ in 0..<2000 {
   if predicate() { return }
   try? await Task.sleep(nanoseconds: 1_000_000)
  }
  fatalError("Timed out: \(message)")
 }
 @MainActor static func main() async {
  let scenario = CommandLine.arguments[1]
  let manager = UpdateManager.shared
  let first = URL(string: "https://local.invalid/first")!
  let slow = URL(string: "https://local.invalid/slow")!
  let sources = [AltSource(sourceURL: first), AltSource(sourceURL: slow)]
  let apps: [AppInfoPresentable] = [LocalApp(uuid: "first", source: first), LocalApp(uuid: "slow", source: slow)]
  var done = false
  switch scenario {
  case "bounded":
   let start = ContinuousClock.now
   // Legacy direct-await path intentionally used for the red-phase reproduction.
   let gesture = Task { @MainActor in
    REFRESH_CALL
    done = true
   }
   await until("first request") { requests.count(first) == 1 }
   requests.complete(first, .success(ASRepository(newer: true)))
   await until("slow request") { requests.count(slow) == 1 }
   await until("fast candidate before slow source") { manager.updates["first"] != nil }
   precondition(manager.isChecking && manager.updates["slow"] == nil)
   await until("bounded gesture") { done }
   precondition(ContinuousClock.now - start < .seconds(1))
   precondition(manager.isChecking && manager.lastCheckedDate == nil && !manager.lastCheckSucceeded)
   for _ in 0..<30 {
    _ = await manager.refreshForUpdates(sources: sources, localApps: apps, waitNanoseconds: 1_000_000)
   }
   precondition(requests.count(first) == 1 && requests.count(slow) == 1)
   precondition(manager.testWaiterCount == 0, "Timed-out gestures must not retain waiters")
   requests.complete(slow, .success(ASRepository(newer: true)))
   await until("flight cleanup") { !manager.isChecking }
   precondition(manager.updates.count == 2 && manager.lastCheckSucceeded)
   await gesture.value
   // A completed flight must not swallow the next genuine refresh.
   let next = Task { @MainActor in await manager.checkForUpdates(sources: sources, localApps: apps) }
   await until("new generation") { requests.count(first) == 2 }
   requests.complete(first, .success(ASRepository(newer: false)))
   await until("new generation slow") { requests.count(slow) == 2 }
   requests.complete(slow, .success(ASRepository(newer: false)))
   await next.value
   precondition(manager.updates.isEmpty && !manager.isChecking)
  case "join", "cancel-joiner":
   let owner = Task { @MainActor in await manager.checkForUpdates(sources: sources, localApps: apps) }
   await until("owner request") { requests.count(first) == 1 }
   let joiner = Task { @MainActor in
    await manager.checkForUpdates(sources: sources, localApps: apps, cancelOnExpiration: true)
    done = true
   }
   for _ in 0..<10 { await Task.yield() }
   precondition(!done, "Duplicate checks must join, not report completion early")
   if scenario == "cancel-joiner" {
    joiner.cancel()
    await until("cancelled joiner released") { done }
    precondition(manager.isChecking && requests.cancelled() == 0)
   }
   requests.complete(first, .success(ASRepository(newer: true)))
   await until("second source still present") { requests.count(slow) == 1 }
   requests.complete(slow, .success(ASRepository(newer: true)))
   await owner.value; await joiner.value
   precondition(manager.updates.count == 2 && !manager.isChecking && manager.lastCheckSucceeded)
  case "cancel-gesture":
   let gesture = Task { @MainActor in
    _ = await manager.refreshForUpdates(sources: sources, localApps: apps, waitNanoseconds: 5_000_000_000)
    done = true
   }
   await until("gesture started") { requests.count(first) == 1 }
   gesture.cancel()
   await until("gesture cancellation") { done }
   precondition(manager.isChecking && requests.cancelled() == 0 && manager.testWaiterCount == 0)
   requests.complete(first, .success(ASRepository(newer: true)))
   await until("remaining source") { requests.count(slow) == 1 }
   requests.complete(slow, .success(ASRepository(newer: true)))
   await until("manager completion") { !manager.isChecking }
   precondition(manager.updates.count == 2 && manager.lastCheckSucceeded)
  case "cancel-owner":
   let owner = Task { @MainActor in
    await manager.checkForUpdates(sources: sources, localApps: apps, cancelOnExpiration: true)
    done = true
   }
   await until("background requests") { requests.count(first) == 1 && requests.count(slow) == 1 }
   owner.cancel()
   await until("expired check cleanup") { done && !manager.isChecking }
   precondition(requests.cancelled() == 2 && !manager.lastCheckSucceeded && manager.testWaiterCount == 0)
   // A late callback must not resume a continuation twice or publish results.
   requests.complete(first, .success(ASRepository(newer: true)))
   for _ in 0..<10 { await Task.yield() }
   precondition(manager.updates.isEmpty && requests.count(slow) == 1)
  case "failure":
   func finish(_ failure: Bool) async {
    let previous = requests.count(first)
    let task = Task { @MainActor in await manager.checkForUpdates(sources: sources, localApps: apps) }
    await until("first request") { requests.count(first) == previous + 1 }
    requests.complete(first, .success(ASRepository(newer: true)))
    await until("slow request") { requests.count(slow) == previous + 1 }
    requests.complete(slow, failure ? .failure(URLError(.timedOut)) : .success(ASRepository(newer: true)))
    await task.value
   }
   await finish(false)
   precondition(manager.updates.count == 2)
   await finish(true)
   precondition(manager.failedSourceCount == 1 && !manager.lastCheckSucceeded)
   precondition(manager.updates.count == 2 && manager.updates["slow"]?.isStale == true)
   precondition(manager.updates["first"]?.isStale == false)
  case "delete-cancel", "delete-app-cancel":
   let keepURL = URL(string: "https://local.invalid/hidden-keep")!
   let keep = AltSource(sourceURL: keepURL, hidden: true)
   let removed = ManagedApp(entity: ManagedRows.model.entitiesByName["ManagedApp"]!, insertInto: ManagedRows.context)
   removed.uuid = "removed-app"; removed.source = first
   let rows: [AppInfoPresentable] = [LocalApp(uuid: "first", source: first), LocalApp(uuid: "dismissed", source: first), removed, LocalApp(uuid: "keep", source: keepURL)]
   try! ManagedRows.context.save()
   let owner = Task { @MainActor in await manager.checkForUpdates(sources: sources + [keep], localApps: rows, cancelOnExpiration: true) }
   await until("all requests started") { requests.count(first) == 1 && requests.count(slow) == 1 && requests.count(keepURL) == 1 }
   requests.complete(first, .success(ASRepository(newer: true)))
   requests.complete(keepURL, .success(ASRepository(newer: true)))
   await until("partial candidates published") { manager.updates.count == 4 }
   manager.testDismiss("dismissed")
   manager.testDismiss("keep")
   if scenario == "delete-app-cancel" { ManagedRows.context.delete(removed) }
   else { ManagedRows.context.delete(sources[0]) }
   try! ManagedRows.context.save()
   owner.cancel(); await owner.value
   await until("cancel cleanup") { !manager.isChecking }
   precondition(manager.testDismissed["keep"] != nil, "Hidden configured sources remain eligible, including dismissed entries")
   precondition(manager.updates["removed-app"] == nil)
   if scenario == "delete-cancel" {
    precondition(manager.updates.isEmpty && manager.testDismissed["dismissed"] == nil, "Expired check retained deleted-source candidates")
   } else {
    precondition(manager.updates["first"] != nil && manager.testDismissed["dismissed"] != nil, "Deleting one app must not erase other source candidates")
   }
   precondition(requests.cancelled() == 1 && !manager.lastCheckSucceeded && manager.testWaiterCount == 0)
   requests.complete(slow, .success(ASRepository(newer: true)))
   for _ in 0..<10 { await Task.yield() }
   precondition(manager.updates["removed-app"] == nil)
  case "window":
   let urls = (0..<12).map { URL(string: "https://local.invalid/window/\($0)")! }
   let windowSources = urls.map { AltSource(sourceURL: $0) } + [AltSource(sourceURL: urls[0]), AltSource(sourceURL: nil)]
   let windowApps: [AppInfoPresentable] = urls.enumerated().map { LocalApp(uuid: "app-\($0.offset)", source: $0.element) }
   let check = Task { @MainActor in await manager.checkForUpdates(sources: windowSources, localApps: windowApps) }
   await until("eight independent requests") { urls.prefix(8).allSatisfy { requests.count($0) == 1 } }
   precondition(urls.dropFirst(8).allSatisfy { requests.count($0) == 0 })
   // The eighth result opens slot nine without waiting for source zero.
   requests.complete(urls[7], .success(ASRepository(newer: true)))
   await until("replacement slot") { requests.count(urls[8]) == 1 }
   await until("out-of-order progressive result") { manager.updates["app-7"] != nil }
   precondition(manager.isChecking && manager.updates.count == 1)
   for index in 8..<12 {
    await until("queued request \(index)") { requests.count(urls[index]) == 1 }
    requests.complete(urls[index], .success(ASRepository(newer: true)))
   }
   for url in urls.prefix(7) { requests.complete(url, .success(ASRepository(newer: true))) }
   await check.value
   precondition(manager.updates.count == 12 && !manager.isChecking)
   precondition(urls.allSatisfy { requests.count($0) == 1 }, "Duplicate URL entries must not duplicate requests")
   precondition(manager.failedSourceCount == 1 && !manager.lastCheckSucceeded, "Invalid source entries cannot be silently dropped")
  case "empty":
   let completed = await manager.refreshForUpdates(sources: [], localApps: [], waitNanoseconds: 1_000_000_000)
   precondition(completed && !manager.isChecking && manager.lastCheckSucceeded)
   let cancelled = Task { @MainActor in
    _ = await manager.refreshForUpdates(sources: sources, localApps: apps)
   }
   cancelled.cancel(); await cancelled.value
   precondition(requests.count(first) == 0)
  default: fatalError("Unknown scenario")
  }
  print("PASS: \(scenario)")
 }
}
