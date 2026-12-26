import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = p => readFileSync(new URL('../'+p, import.meta.url),'utf8');
test('catalog search is uncapped and keeps source-specific offering keys',()=>{
 const s=read('BatSign/Views/Common/BSAppList.swift');
 assert.match(s,/limit: Int = \.max/);
 assert.match(s,/return \[sourceKey, appKey, foldedName\]/);
 assert.doesNotMatch(s,/app\.currentUniqueId/);
 assert.match(s,/app\.id \?\? ""/);
 assert.match(s,/source\.name \?\? ""/);
});
test('search publication checks index generation and index rebuild cancels old searches',()=>{
 const s=read('BatSign/Views/Apps/BSAppsView.swift');
 assert.match(s,/private func _buildIndex\(progressive: Bool = false\) async \{\s*if _indexedKey == _indexKey/);
 assert.match(s,/_searchTask\?\.cancel\(\)\s*_indexGeneration &\+= 1/);
 assert.match(s,/let snapshot = BSSearchSnapshot\(generation: _indexGeneration, query: trimmed\)/);
 assert.match(s,/snapshot\.accepts\(generation: _indexGeneration, query: _effectiveQuery\) else \{ return \}\s*_results = offsets\.map/);
});
