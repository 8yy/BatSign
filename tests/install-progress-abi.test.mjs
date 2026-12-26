import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
test('installProgress passes a scalar BOOL using a typed IMP rather than object perform',()=>{
 const text=readFileSync(new URL('../NimbleKit/Sources/NimbleExtensions/UIApplication/UIApplication+open_private.swift',import.meta.url),'utf8');
 const body=text.slice(text.indexOf('nonisolated static public func installProgress('),text.indexOf('/// Whether this device already'));
 assert.doesNotMatch(body,/with: synchronous/);
 assert.match(body,/@convention\(c\).*NSString, Bool\).*Unmanaged<AnyObject>\?/);
 assert.match(body,/workspace.responds\(to: selector\)/);
});
