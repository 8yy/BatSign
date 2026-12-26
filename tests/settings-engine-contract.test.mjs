import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../BatSign/Utilities/Handlers/SigningHandler.swift',import.meta.url),'utf8');
test('supported-device removal observes the actual Settings preference',()=>{
 assert.match(source,/UserDefaults\.standard\.bool\(forKey: "BatSign.removeSupportedDevices"\)[\s\S]{0,100}infoDictionary\["UISupportedDevices"\]/);
});
test('watch-placeholder removal observes its default-on preference',()=>{
 assert.match(source,/func _removeWatchIfNeeded[\s\S]{0,240}UserDefaults\.standard\.object\(forKey: "BatSign.removeWatchPlaceholder"\) as\? Bool \?\? true/);
});
