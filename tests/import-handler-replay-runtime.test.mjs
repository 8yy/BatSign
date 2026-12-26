import test, {after} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, writeFileSync, mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';
const temp = mkdtempSync(join(tmpdir(), 'batsign-import-handler-'));
after(() => rmSync(temp, {recursive:true, force:true}));
const source = readFileSync(new URL('../BatSign/Utilities/Handlers/AppFileHandler.swift', import.meta.url), 'utf8');
function method(signature) {
  const start = source.indexOf(signature), brace = source.indexOf('{', start);
  let depth = 1, end = brace + 1;
  while (depth && end < source.length) { if (source[end] === '{') depth++; if (source[end] === '}') depth--; end++; }
  return source.slice(start, end).replace('private ', '');
}
const fixture = `
import Foundation
extension FileManager {
  func createDirectoryIfNeeded(at url: URL) throws { try createDirectory(at:url, withIntermediateDirectories:true) }
}
enum ImportedFileHandlerError: Error { case payloadNotFound, replayOwnershipMismatch }
struct Provenance { var sourceRepositoryURL: URL? }
extension Bundle { var name:String? { nil }; var version:String? { nil }; var iconFileName:String? { nil } }
final class Storage {
  static let shared = Storage()
  var durable = true, committed = false, writes = 0
  func requireDurableStore() throws { if !durable { throw CocoaError(.fileWriteUnknown) } }
  func committedImportedAppExists(uuid: String) throws -> Bool { try requireDurableStore(); return committed }
  func addImported(uuid:String, source:URL?, appName:String?, appIdentifier:String?, appVersion:String?, appIcon:String?, completion:(Error?)->Void) {
    writes += 1; completion(nil)
  }
}
final class Handler {
 let _fileManager = FileManager.default
 let _uuid = UUID().uuidString
 let _importID: UUID? = UUID()
 let _sourceProvenance: Provenance? = nil
 let _ipa: URL
 var _sourceIPA: URL { _ipa }
 let destination:URL
 var uniqueWorkDirPayload:URL?
 init(_ root:URL) { _ipa = root.appendingPathComponent("package.ipa"); destination = root.appendingPathComponent("destination"); uniqueWorkDirPayload = root.appendingPathComponent("Payload") }
 func _directory() async throws -> URL { destination }
 ${method('func move()')}
 ${method('private func _awaitImport(')}
}
@main struct Tests {
 static func main() async throws {
   let root = URL(fileURLWithPath:CommandLine.arguments[2]), fm = FileManager.default
   try fm.createDirectory(at:root,withIntermediateDirectories:true)
   let handler = Handler(root)
   try Data("owned archive".utf8).write(to:handler._ipa)
   if CommandLine.arguments[1] == "memory" {
      Storage.shared.durable = false
      var failed = false
      do { try await handler._awaitImport(bundle:nil) } catch { failed = true }
      precondition(failed && Storage.shared.writes == 0, "Non-durable handler performed a Library insert")
   } else if CommandLine.arguments[1] == "committed" {
      Storage.shared.committed = true
      try await handler._awaitImport(bundle:nil)
      precondition(Storage.shared.writes == 0, "Replay inserted another already-committed UUID")
   } else {
      try fm.createDirectory(at:handler.uniqueWorkDirPayload!,withIntermediateDirectories:true)
      try Data("payload".utf8).write(to:handler.uniqueWorkDirPayload!.appendingPathComponent("app"))
      try await handler.move()
      try fm.createDirectory(at:handler.uniqueWorkDirPayload!,withIntermediateDirectories:true)
      try Data("payload".utf8).write(to:handler.uniqueWorkDirPayload!.appendingPathComponent("app"))
      try await handler.move() // Same UUID and exact staged source must be replayable.
      precondition(fm.fileExists(atPath:handler.destination.appendingPathComponent("app").path))
   }
   print("PASS")
 }
}
`;
const swift = join(temp,'runtime.swift'), binary = join(temp,'runtime');
writeFileSync(swift,fixture);
const build = spawnSync('swiftc',['-swift-version','5','-parse-as-library',swift,'-o',binary],{encoding:'utf8',timeout:60000});
assert.equal(build.status,0,build.stderr);
for (const scenario of ['memory','committed','directory-replay']) {
 test(`handler durable replay: ${scenario}`,()=>{
   const root = mkdtempSync(join(temp,scenario));
   const run = spawnSync(binary,[scenario,root],{encoding:'utf8',timeout:10000});
   assert.equal(run.status,0,(run.stdout+run.stderr).slice(0,2000));
 });
}
