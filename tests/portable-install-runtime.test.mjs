import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawnSync} from 'node:child_process';

test('production OTA preparation handles TLS fallback, offline failure and stop during suspended validation',()=>{
 const temp=mkdtempSync(join(tmpdir(),'batsign-portable-runtime-'));
 try {
 const source=readFileSync(new URL('../BatSign/Backend/Server/ServerInstaller+Compute.swift',import.meta.url),'utf8');
 const fixture=`
import Foundation
@MainActor final class ServerInstaller {
 let id=UUID(); let port=4321
 var installScheme="https", host="install.0xx.si"
 var lifecycleGeneration=0, isAvailable=true
 var packageUrl: URL?=URL(fileURLWithPath:"/tmp/fixture.ipa")
 var localManifest: Data?, startupError: Error?
 var failTLS=false, stopDuringHealth=false, fallbackStarts=0
 func sni()->String {host}
 func selfCheck() async -> Error? {
  await Task.yield()
  if stopDuringHealth {stop()}
  return failTLS && installScheme == "https" ? URLError(.serverCertificateUntrusted) : nil
 }
 func startCompatibilityServer() throws {fallbackStarts += 1; installScheme="http"; host="127.0.0.1"; isAvailable=true}
 func stop(){lifecycleGeneration += 1; isAvailable=false; packageUrl=nil}
}
enum InstallTLSConfiguration {static let manifestEndpoint=URL(string:"https://fixture.test/genPlist")!}
@MainActor enum WorkerManifest {
 static var offline=false
 static var duringRequest: (() -> Void)?
 static func installURL(endpoint: URL?,bundleID: String,name: String,version: String,payload: URL) async throws -> URL {
  await Task.yield()
  duringRequest?()
  if offline {throw URLError(.notConnectedToInternet)}
  precondition(payload.scheme == "http" && payload.host == "127.0.0.1")
  return URL(string:"itms-services://?action=download-manifest&url=https://fixture.test/genPlist")!
 }
}
@main struct Tests {
 @MainActor static func main() async throws {
  let bundle=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at:bundle,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:bundle)}
  let data=try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":"app.fixture","CFBundleShortVersionString":"1.0","CFBundleName":"Fixture"],format:.xml,options:0)
  try data.write(to:bundle.appendingPathComponent("Info.plist"))
  let tls=ServerInstaller()
  let tlsURL=try await tls.validatedOTAInstallURL(stagedBundle:bundle)
  precondition(tlsURL.scheme == "itms-services" && tls.fallbackStarts == 0 && tls.localManifest != nil)
  let fallback=ServerInstaller(); fallback.failTLS=true
  _=try await fallback.validatedOTAInstallURL(stagedBundle:bundle)
  precondition(fallback.fallbackStarts == 1 && fallback.payloadEndpoint.host == "127.0.0.1")
  let stoppedHealth=ServerInstaller(); stoppedHealth.failTLS=true; stoppedHealth.stopDuringHealth=true
  do {_=try await stoppedHealth.validatedOTAInstallURL(stagedBundle:bundle); fatalError("Stopped health check returned URL")} catch {}
  precondition(stoppedHealth.fallbackStarts == 0 && !stoppedHealth.isAvailable)
  let stoppedWorker=ServerInstaller(); stoppedWorker.failTLS=true
  WorkerManifest.duringRequest={stoppedWorker.stop()}
  do {_=try await stoppedWorker.validatedOTAInstallURL(stagedBundle:bundle); fatalError("Stopped Worker check returned URL")} catch {}
  WorkerManifest.duringRequest=nil
  let offline=ServerInstaller(); offline.failTLS=true; WorkerManifest.offline=true
  do {_=try await offline.validatedOTAInstallURL(stagedBundle:bundle); fatalError("Offline manifest returned URL")} catch {}
  print("PASS: local TLS, automatic fallback, loopback payload, stopped health, stopped manifest and offline failure")
 }
}
`;
 const file=join(temp,'runtime.swift'),binary=join(temp,'runtime');
 writeFileSync(file,fixture+'\n'+source);
 const build=spawnSync('swiftc',['-parse-as-library',file,'-o',binary],{encoding:'utf8',timeout:60000});
 assert.equal(build.status,0,build.stderr);
 const run=spawnSync(binary,[],{encoding:'utf8',timeout:15000});
 assert.equal(run.status,0,run.stdout+run.stderr); console.log(run.stdout.trim());
 } finally {rmSync(temp,{recursive:true,force:true});}
});
