import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read = path => readFileSync(new URL('../'+path,import.meta.url),'utf8');

test('fresh devices can start a loopback-only payload server without a TLS identity',()=>{
 const tls=read('BatSign/Backend/Server/ServerInstaller+TLS.swift');
 assert.match(tls,/func setupCompatibilityApp\(port: Int\)/);
 assert.match(tls,/installHost = "127\.0\.0\.1"/);
 assert.match(tls,/installScheme = "http"/);
 assert.match(tls,/\.hostname\("127\.0\.0\.1", port: port\)/);
 assert.doesNotMatch(tls,/\.hostname\("0\.0\.0\.0"/);
 const server=read('BatSign/Backend/Server/ServerInstaller.swift');
 assert.match(server,/startCompatibilityServer\(\)/);
 assert.match(server,/comps.scheme = installScheme/);
});

test('compatibility uses validated public HTTPS manifest, retains local package and can recover from TLS health failure',()=>{
 const compute=read('BatSign/Backend/Server/ServerInstaller+Compute.swift');
 assert.match(compute,/WorkerManifest.installURL/);
 assert.match(compute,/payload: payloadEndpoint/);
 assert.match(compute,/startCompatibilityServer\(\)/);
 assert.match(compute,/components.scheme = installScheme/);
 assert.match(read('BatSign/Backend/Server/InstallTLSConfiguration.swift'),/https:\/\/install\.0xx\.si\/genPlist/);
});
