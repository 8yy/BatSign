import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
test('skin preference crosses the activity payload boundary',()=>{
 const model=read('Shared/DownloadActivityAttributes.swift');
 const engine=read('BatSign/Backend/LiveActivity/LiveActivityController.swift');
 assert.match(model,/var skin: String\? = nil/);
 assert.match(engine,/state.skin = UserDefaults.standard.string\(forKey: "islandSkin"\)/);
 assert.match(engine,/next.skin = UserDefaults.standard.string\(forKey: "islandSkin"\)/);
});
test('all offered skins have renderer consumers and reduced-motion behavior',()=>{
 const widget=read('BatSignLiveActivity/BatSignActivityBundle.swift');
 for(const skin of ['minimal','bat','block']) assert.ok(widget.includes(`case "${skin}":`));
 assert.match(widget,/switch state.skin \?\? "pixel"/);
 assert.match(widget,/paused: !isActive \|\| reduceMotion \|\| frames.count < 2/);
 assert.match(widget,/widgetURL\(URL\(string: "batsign:\/\/activity"\)\)/);
});
