import Foundation
import CoreData

struct ASRepository: Sendable {
 let apps: [App]
 struct App: Sendable {
  let id: String?
  let currentVersion: String?
  let currentName: String
  var currentDownloadUrl: URL? { URL(string: "https://local.invalid/\(currentName).ipa") }
  var currentAppVersion: AppVersion? { nil }
  var iconURL: URL? { nil }
 }
 struct AppVersion { let localizedDescription: String? }
}
struct SourceAppProvenance: Equatable {
 let sourceURL: URL
 let appName: String
 init?(sourceURL: URL, repository: ASRepository, app: ASRepository.App) {
  self.sourceURL = sourceURL; appName = app.currentName
 }
}
final class AltSource: NSManagedObject {
 @NSManaged var sourceURL: URL?
 @NSManaged var hidden: Bool
 convenience init(sourceURL: URL?) {
  self.init(entity: Self.entityDescription(), insertInto: nil)
  self.sourceURL = sourceURL
 }
 static func entityDescription() -> NSEntityDescription {
  let entity = NSEntityDescription(); entity.name = "AltSource"; entity.managedObjectClassName = NSStringFromClass(AltSource.self)
  let url = NSAttributeDescription(); url.name = "sourceURL"; url.attributeType = .URIAttributeType; url.isOptional = true
  let hidden = NSAttributeDescription(); hidden.name = "hidden"; hidden.attributeType = .booleanAttributeType; hidden.defaultValue = false
  entity.properties = [url, hidden]; return entity
 }
}
final class ManagedApp: NSManagedObject, AppInfoPresentable {
 @NSManaged var uuid: String?
 @NSManaged var source: URL?
 var identifier: String? { "bundle" }
 var version: String? { "1" }
 var isSigned: Bool { false }
 static func entityDescription() -> NSEntityDescription {
  let entity = NSEntityDescription(); entity.name = "ManagedApp"; entity.managedObjectClassName = NSStringFromClass(ManagedApp.self)
  let uuid = NSAttributeDescription(); uuid.name = "uuid"; uuid.attributeType = .stringAttributeType; uuid.isOptional = true
  let source = NSAttributeDescription(); source.name = "source"; source.attributeType = .URIAttributeType; source.isOptional = true
  entity.properties = [uuid, source]; return entity
 }
}
@MainActor enum ScanGate {
 static var onSecondRow: (() -> Void)?
}
struct GatedApp: AppInfoPresentable {
 var uuid: String? { MainActor.assumeIsolated { ScanGate.onSecondRow?() }; return "gate" }
 var source: URL? { nil }; var identifier: String? { nil }; var version: String? { nil }; var isSigned: Bool { false }
}
protocol AppInfoPresentable {
 var uuid: String? { get }; var source: URL? { get }; var identifier: String? { get }
 var version: String? { get }; var isSigned: Bool { get }
}
struct LocalApp: AppInfoPresentable {
 let uuid: String?; let source: URL?; let identifier: String?; let version: String?; let isSigned: Bool
}
struct AppSourceMetadata {
 let appUUID: String
 let sourceAppIdentifier: String?
 let sourceAppVersion: String?
 let sourceRepositoryURL: URL?
}
@MainActor final class Storage {
 static let shared = Storage()
 enum Kind { case signed, imported }
 var metadata: [AppSourceMetadata] = []
 var copies: [(String, String)] = []
 func getSourceMetadata() -> [AppSourceMetadata] { metadata }
 func copySourceMetadata(from: String, to: String, kind: Kind) { copies.append((from, to)) }
}
@MainActor enum BSDeviceApps {
 enum Mode { case unreadable }
 struct Identity { let version: String? }
 struct Device { let isInRegistry: Bool; let identity: Identity }
 static var versions: [String: String] = [:]
 static func read(_ identifier: String, using: Mode) -> Device {
  Device(isInRegistry: versions[identifier] != nil, identity: Identity(version: versions[identifier]))
 }
}

PRODUCTION_POLICY

@MainActor final class MatchingHarness {
 var updates: [String: AppUpdate] = [:]
 var _dismissedUpdates: [String: AppUpdate] = [:]
 func _applySkips(_ found: [String: AppUpdate]) -> [String: AppUpdate] { found }
PRODUCTION_PUBLICATION
PRODUCTION_METHODS
 func publish(_ repositories: [(AltSource, ASRepository)], _ sources: [AltSource], _ localApps: [AppInfoPresentable]) async {
  await _publishCandidates(repositories: repositories, sources: sources, localApps: localApps)
 }
 func find(_ repositories: [(AltSource, ASRepository)], _ localApps: [AppInfoPresentable]) async -> [String: AppUpdate] {
  await _findUpdates(repositories: repositories, localApps: localApps)
 }
}

@main struct MatchingTests {
 @MainActor static func main() async {
  let url = URL(string: "https://local.invalid/repo")!
  let model = NSManagedObjectModel()
  model.entities = [AltSource.entityDescription(), ManagedApp.entityDescription()]
  let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
  _ = try! coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
  let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
  context.persistentStoreCoordinator = coordinator
  func makeSource(_ url: URL) -> AltSource {
   let source = AltSource(entity: model.entitiesByName["AltSource"]!, insertInto: context); source.sourceURL = url; return source
  }
  let source = makeSource(url)
  let remote = ASRepository(apps: [
   .init(id: nil, currentVersion: "99", currentName: "nil-id"),
   .init(id: "bundle", currentVersion: "2", currentName: "first"),
   .init(id: "bundle", currentVersion: "99", currentName: "duplicate")
  ])
  var locals: [AppInfoPresentable] = (0..<500).map {
   LocalApp(uuid: "app-\($0)", source: url, identifier: "bundle", version: "1", isSigned: $0.isMultiple(of: 2))
  }
  locals.append(LocalApp(uuid: nil, source: url, identifier: "bundle", version: "1", isSigned: false))
  locals.append(LocalApp(uuid: "no-source", source: nil, identifier: "bundle", version: "1", isSigned: false))
  let harness = MatchingHarness()
  let found = await harness.find([(source, remote)], locals)
  precondition(found.count == 500, "Every local row must be checked without a cap")
  precondition(found.values.allSatisfy { $0.remoteVersion == "2" && $0.appName == "first" })
  precondition(found.values.allSatisfy { $0.sourceURL == url && $0.sourceProvenance.sourceURL == url && $0.sourceProvenance.appName == "first" })
  precondition(found["app-0"]?.isSignedLibraryApp == true && found["app-1"]?.isSignedLibraryApp == false)
  precondition(found["app-0"]?.downloadURL == URL(string: "https://local.invalid/first.ipa")!)
  // A duplicate whose FIRST entry has no usable version must not use the second.
  let invalidFirst = ASRepository(apps: [.init(id: "bundle", currentVersion: nil, currentName: "invalid"), remote.apps[2]])
  let none = await harness.find([(source, invalidFirst)], locals)
  precondition(none.isEmpty)
  BSDeviceApps.versions["bundle"] = "2"
  let installed = await harness.find([(source, remote)], locals)
  precondition(installed.isEmpty, "Installed version must remain the baseline")
  BSDeviceApps.versions.removeAll()
  let importApp = LocalApp(uuid: "import", source: nil, identifier: "bundle", version: "1", isSigned: false)
  let signedApp = LocalApp(uuid: "signed", source: nil, identifier: "bundle", version: "1", isSigned: true)
  Storage.shared.metadata = [.init(appUUID: "import", sourceAppIdentifier: "bundle", sourceAppVersion: "1", sourceRepositoryURL: url)]
  let metadata = await harness.find([(source, remote)], [importApp, signedApp])
  precondition(metadata.count == 2 && Storage.shared.copies.count == 1)
  precondition(Storage.shared.copies[0].0 == "import" && Storage.shared.copies[0].1 == "signed")
  let alternate = ASRepository(apps: [.init(id: "bundle", currentVersion: "3", currentName: "later-source")])
  let precedence = await harness.find([(source, remote), (source, alternate)], [importApp])
  precondition(precedence["import"]?.remoteVersion == "2")
  let cancelled = Task { @MainActor in await harness.find([(source, remote)], locals) }
  cancelled.cancel()
  let cancellationResult = await cancelled.value
  precondition(cancellationResult.isEmpty)
  // Another main-actor operation must run during a large production scan.
  var heartbeat = false
  let scan = Task { @MainActor in
   let result = await harness.find([(source, remote)], locals)
   precondition(heartbeat, "The main actor must service other work before the scan finishes")
   return result
  }
  let beat = Task { @MainActor in heartbeat = true }
  _ = await scan.value; await beat.value
  Storage.shared.metadata = []
  let managed = ManagedApp(entity: model.entitiesByName["ManagedApp"]!, insertInto: context)
  managed.uuid = "deleted-app"; managed.source = url
  try! context.save()
  // The gate's first uuid read is metadata setup; its second occurs only AFTER
  // the preceding row's candidate was built and the scan yielded again.
  for deleteApp in [false, true] {
   let doomedSource = makeSource(url)
   try! context.save()
   var reads = 0
   ScanGate.onSecondRow = {
    reads += 1
    if reads == 2 {
     if deleteApp { context.delete(managed) } else { context.delete(doomedSource) }
     try! context.save()
    }
   }
   let first: AppInfoPresentable = deleteApp ? managed : LocalApp(uuid: "deleted-source", source: url, identifier: "bundle", version: "1", isSigned: false)
   let publication = MatchingHarness()
   await publication.publish([(doomedSource, remote)], [doomedSource], [first, GatedApp()])
   ScanGate.onSecondRow = nil
   precondition(reads >= 2, "Deletion must happen after earlier candidate construction")
   precondition(publication.updates.isEmpty, "Post-yield publication revived a deleted source or library app")
  }
  print("PASS: actual candidate matching: 500 rows, duplicate/nil IDs, source precedence, provenance, metadata copy, installed baseline, cancellation and gated Core Data deletion")
 }
}
