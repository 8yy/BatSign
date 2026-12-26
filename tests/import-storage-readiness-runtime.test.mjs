import test, {after} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, writeFileSync, mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
const temp = mkdtempSync(join(tmpdir(), 'batsign-import-storage-'));
after(() => rmSync(temp, {recursive:true, force:true}));
const source = readFileSync(new URL('../BatSign/Backend/Storage/Storage.swift', import.meta.url), 'utf8');
const readers = source.slice(source.indexOf('\t/// Inspect attached stores'), source.indexOf('\t/// Execute work on the context'));
assert.ok(readers.includes('committedImportedAppExists'));
const fixture = `
import Foundation
import CoreData
final class Storage {
 let container: NSPersistentContainer
 init(_ url: URL) {
   let model = NSManagedObjectModel(), entity = NSEntityDescription(), uuid = NSAttributeDescription()
   entity.name = "Imported"; entity.managedObjectClassName = "NSManagedObject"
   uuid.name = "uuid"; uuid.attributeType = .stringAttributeType; uuid.isOptional = false
   entity.properties = [uuid]; model.entities = [entity]
   container = NSPersistentContainer(name:"ImportFixture", managedObjectModel:model)
 }
 ${readers}
}
@main struct ReadinessTests {
 static func main() throws {
   let url = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("library.sqlite")
   let storage = Storage(url), coordinator = storage.container.persistentStoreCoordinator
   // A SQLite description is not evidence of a loaded store.
   storage.container.persistentStoreDescriptions = [NSPersistentStoreDescription(url:url)]
   precondition(!storage.isPersistentStoreAvailable && !storage.isPersistentStoreDurable)
   var refused = false
   do { _ = try storage.committedImportedAppExists(uuid:"test") } catch { refused = true }
   precondition(refused, "Unloaded persistent coordinator was queried")
   let memory = try coordinator.addPersistentStore(ofType:NSInMemoryStoreType, configurationName:nil, at:nil)
   precondition(storage.isPersistentStoreAvailable && !storage.isPersistentStoreDurable)
   refused = false
   do { try storage.requireDurableStore() } catch { refused = true }
   precondition(refused, "Memory fallback was called durable")
   try coordinator.remove(memory)
   _ = try coordinator.addPersistentStore(ofType:NSSQLiteStoreType, configurationName:nil, at:url)
   precondition(storage.isPersistentStoreAvailable && storage.isPersistentStoreDurable)
   let context = storage.container.viewContext
   let pending = NSEntityDescription.insertNewObject(forEntityName:"Imported", into:context)
   pending.setValue("stable-id", forKey:"uuid")
   precondition(try !storage.committedImportedAppExists(uuid:"stable-id"), "Unsaved row mistaken for durable commit")
   try context.save()
   precondition(try storage.committedImportedAppExists(uuid:"stable-id"), "Committed UUID not reconciled")
   precondition(try !storage.committedImportedAppExists(uuid:"different-id"), "Lookup deduplicated unrelated UUID")
   print("PASS actual Core Data store readiness and committed UUID reader")
 }
}
`;
const swift = join(temp,'runtime.swift'), binary = join(temp,'runtime');
writeFileSync(swift,fixture.replaceAll('precondition(try ', 'preconditionResult(try ')
 + '\nfunc preconditionResult(_ result: Bool, _ message: String) { precondition(result, message) }\n');
const build = spawnSync('swiftc',['-swift-version','5','-parse-as-library',swift,'-o',binary],{encoding:'utf8',timeout:60000});
assert.equal(build.status,0,build.stderr);
test('actual Core Data readiness and committed-row isolation',()=>{
 const run = spawnSync(binary,[temp],{encoding:'utf8',timeout:20000});
 assert.equal(run.status,0,run.stdout+run.stderr);
});
