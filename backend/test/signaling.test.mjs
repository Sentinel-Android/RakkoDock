import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {WebSocket} from 'ws';
import {createBackend} from '../server.mjs';
const token='test-publisher-key-with-enough-characters',key='test-share-key-with-enough-characters';
async function fixture(t,extra={}){const app=createBackend({hostToken:token,...extra});app.server.listen(0,'127.0.0.1');await once(app.server,'listening');const base='http://127.0.0.1:'+app.server.address().port;t.after(()=>app.close());return {...app,base};}
async function room(app,extra={}){const response=await fetch(app.base+'/api/rooms',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({room:'testroom01',key,iceServers:[],...extra})});return {response,data:await response.json()};}
async function socket(app,auth){const ws=new WebSocket(app.base.replace('http:','ws:')+'/signal');await once(ws,'open');const reply=once(ws,'message');ws.send(JSON.stringify(auth));return {ws,reply};}
test('Publishing requires the configured API key; no public file proxy exists',async t=>{const app=await fixture(t);assert.equal((await fetch(app.base+'/api/rooms',{method:'POST',body:'{}'})).status,401);assert.equal((await fetch(app.base+'/api/list')).status,404);assert.equal((await fetch(app.base+'/health')).status,200);});
test('Room capability, role restrictions and signaling stay isolated',async t=>{
 const app=await fixture(t),{data,response}=await room(app);assert.equal(response.status,201);
 const host=await socket(app,{type:'host',room:data.room,ticket:data.ticket});assert.equal(JSON.parse((await host.reply)[0]).type,'registered');
 const bad=new WebSocket(app.base.replace('http:','ws:')+'/signal');await once(bad,'open');bad.send(JSON.stringify({type:'join',room:data.room,key:'wrong'}));assert.equal((await once(bad,'close'))[0],1008);
 const client=await socket(app,{type:'join',room:data.room,key});const ready=JSON.parse((await client.reply)[0]);assert.equal(ready.type,'ready');
 const offer=once(host.ws,'message');client.ws.send(JSON.stringify({type:'offer',sdp:'test SDP'}));const forwarded=JSON.parse((await offer)[0]);assert.equal(forwarded.peer,ready.peer);assert.equal(forwarded.sdp,'test SDP');
 const answer=once(client.ws,'message');host.ws.send(JSON.stringify({type:'answer',peer:ready.peer,sdp:'answer SDP'}));assert.equal(JSON.parse((await answer)[0]).sdp,'answer SDP');
 const ended=once(client.ws,'close');host.ws.close();await ended;assert.equal(app.rooms.size,0);
});
test('Relay-only needs TURN and never silently becomes direct',async t=>{const app=await fixture(t);const {response}=await room(app,{relayOnly:true});assert.equal(response.status,400);assert.equal(app.rooms.size,0);});
test('A configured origin rejects unrelated browser origins',async t=>{const app=await fixture(t,{publicOrigin:'https://configured.invalid'});const response=await fetch(app.base+'/api/rooms',{method:'POST',headers:{Origin:'https://unrelated.invalid',Authorization:'Bearer '+token},body:'{}'});assert.equal(response.status,403);});
test('Duplicate room IDs do not replace an active owner',async t=>{const app=await fixture(t);assert.equal((await room(app)).response.status,201);assert.equal((await room(app)).response.status,409);assert.equal(app.rooms.size,1);});
