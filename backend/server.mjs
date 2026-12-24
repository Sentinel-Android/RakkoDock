import http from 'node:http';
import {readFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import {randomBytes,createHash,createHmac,timingSafeEqual} from 'node:crypto';
import {WebSocketServer,WebSocket} from 'ws';

const hash=v=>createHash('sha256').update(v).digest();
const equal=(a,b)=>typeof a==='string'&&typeof b==='string'&&timingSafeEqual(hash(a),hash(b));
const loopbackOrigin=value=>{try{const u=new URL(value);return ['127.0.0.1','localhost','[::1]'].includes(u.hostname)&&['http:','https:'].includes(u.protocol);}catch{return false;}};
const validId=v=>typeof v==='string'&&/^[a-zA-Z0-9_-]{8,64}$/.test(v);
const validIce=value=>Array.isArray(value)&&value.length<=16&&value.every(v=>v&&typeof v==='object'&&
  (typeof v.urls==='string'?[v.urls]:v.urls)?.length>0&&(typeof v.urls==='string'?[v.urls]:v.urls).every(u=>typeof u==='string'&&/^(stun|stuns|turn|turns):[^\s/]+$/i.test(u)));
const turnPresent=ice=>ice.some(v=>(typeof v.urls==='string'?[v.urls]:v.urls).some(u=>/^turns?:/i.test(u)));
const json=(r,code,data)=>{r.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store'});r.end(JSON.stringify(data));};
const body=async req=>{let s='';for await(const p of req){s+=p;if(s.length>65536)throw Error('Request too large');}return JSON.parse(s);};

export function createBackend(options={}) {
  const hostToken=options.hostToken??process.env.HOST_API_TOKEN??'';
  if(hostToken.length<24)throw Error('Set HOST_API_TOKEN to a random value of at least 24 characters.');
  const publicOrigin=options.publicOrigin??process.env.PUBLIC_ORIGIN??'';
  if(publicOrigin&&new URL(publicOrigin).origin!==publicOrigin)throw Error('PUBLIC_ORIGIN must be an origin without a trailing slash.');
  const maxRooms=Number(process.env.MAX_ROOMS??100);
  const baseIce=options.iceServers??JSON.parse(process.env.ICE_SERVERS_JSON??'[]');
  if(!validIce(baseIce))throw Error('Invalid ICE_SERVERS_JSON.');
  const rooms=new Map(),rates=new Map();
  const ice=extra=>{
    const result=structuredClone(extra?.length?extra:baseIce);
    const urls=(process.env.TURN_URLS??'').split(',').map(v=>v.trim()).filter(Boolean);
    if(urls.length&&process.env.TURN_SHARED_SECRET){
      const username=Math.floor(Date.now()/1000+Math.max(300,Math.min(86400,Number(process.env.TURN_CREDENTIAL_TTL??7200))))+':'+randomBytes(8).toString('hex');
      result.push({urls,username,credential:createHmac('sha1',process.env.TURN_SHARED_SECRET).update(username).digest('base64')});
    }
    if(!validIce(result))throw Error('Invalid server ICE configuration.');
    return result;
  };
  function originAllowed(origin,request){
    if(!origin)return true; // Native tools authenticate independently.
    if(loopbackOrigin(origin))return true;
    const expected=publicOrigin||((request.headers['x-forwarded-proto']==='https'?'https':'http')+'://'+request.headers.host);
    return origin===expected;
  }
  function drop(room){
    if(rooms.get(room.id)!==room)return;
    rooms.delete(room.id);clearTimeout(room.expiry);
    for(const client of room.clients.values())client.close(1001,'Host stopped');
    room.clients.clear();room.host?.close(1000,'Host stopped');
  }
  const publicDir=fileURLToPath(new URL('./public/',import.meta.url));
  const server=http.createServer(async(req,res)=>{
    res.setHeader('X-Content-Type-Options','nosniff');res.setHeader('Referrer-Policy','no-referrer');res.setHeader('X-Frame-Options','DENY');
    const origin=req.headers.origin;
    if(origin&&!originAllowed(origin,req)){json(res,403,{error:'Origin is not allowed'});return;}
    if(origin){res.setHeader('Access-Control-Allow-Origin',origin);res.setHeader('Vary','Origin');}
    if(req.method==='OPTIONS'){res.writeHead(204,{'Access-Control-Allow-Methods':'GET,POST,OPTIONS','Access-Control-Allow-Headers':'Authorization,Content-Type','Access-Control-Max-Age':'600'});res.end();return;}
    try{
      if(req.url==='/health'&&req.method==='GET'){json(res,200,{ok:true});return;}
      if(req.url==='/api/rooms'&&req.method==='POST'){
        if(!equal(req.headers.authorization,'Bearer '+hostToken)){json(res,401,{error:'Invalid host API key'});return;}
        const input=await body(req),id=input.room;
        if(!validId(id)||typeof input.key!=='string'||input.key.length<24||input.key.length>200||!validIce(input.iceServers??[])){json(res,400,{error:'Invalid room or ICE settings'});return;}
        if(rooms.has(id)){json(res,409,{error:'Share ID is already online'});return;}
        if(rooms.size>=maxRooms){json(res,503,{error:'Server is at capacity'});return;}
        const servers=ice(input.iceServers);
        if(input.relayOnly&&!turnPresent(servers)){json(res,400,{error:'Relay-only mode requires a TURN server'});return;}
        const ticket=randomBytes(32).toString('base64url');
        const room={id,keyHash:hash(input.key),ticketHash:hash(ticket),ice:servers,requestedIce:input.iceServers??[],relayOnly:input.relayOnly===true,host:null,clients:new Map(),expiry:null};
        room.expiry=setTimeout(()=>drop(room),20000);rooms.set(id,room);
        json(res,201,{room:id,ticket,iceServers:servers});return;
      }
      const route=req.url?.split('?')[0];
      const names={'/':'index.html','/logo.png':'logo.png','/client.js':'client.js','/style.css':'style.css','/download-worker.js':'download-worker.js'};
      if(req.method==='GET'&&names[route]){
        const base=new URL(publicOrigin||((req.headers['x-forwarded-proto']==='https'?'https':'http')+'://'+req.headers.host));
        const websocketOrigin=(base.protocol==='https:'?'wss://':'ws://')+base.host;
        res.setHeader('Content-Security-Policy',`default-src 'self'; script-src 'self'; style-src 'self'; connect-src 'self' ${websocketOrigin}; worker-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'`);
        const file=names[route];res.setHeader('Content-Type',file.endsWith('.png')?'image/png':file.endsWith('.html')?'text/html; charset=utf-8':file.endsWith('.css')?'text/css':'text/javascript');
        res.setHeader('Cache-Control','no-store');res.end(await readFile(path.join(publicDir,file)));return;
      }
      json(res,404,{error:'Not found'});
    }catch{json(res,400,{error:'Invalid request or server configuration'});}
  });
  const wss=new WebSocketServer({noServer:true,maxPayload:70000,perMessageDeflate:false});
  server.on('upgrade',(req,socket,head)=>{
    if(req.url!=='/signal'||!originAllowed(req.headers.origin,req)){socket.write('HTTP/1.1 403 Forbidden\r\n\r\n');socket.destroy();return;}
    // Use the immediate peer for local/development, and Heroku's last forwarding hop.
    const ip=String(req.headers['x-forwarded-for']??req.socket.remoteAddress).split(',').at(-1).trim();
    const now=Date.now(),recent=(rates.get(ip)??[]).filter(t=>now-t<60000);
    if(recent.length>=40){socket.destroy();return;}
    if(rates.size>10000&&!rates.has(ip)){socket.destroy();return;}
    recent.push(now);rates.set(ip,recent);
    wss.handleUpgrade(req,socket,head,ws=>wss.emit('connection',ws,req));
  });
  const send=(ws,data)=>{if(ws?.readyState===WebSocket.OPEN&&ws.bufferedAmount<256*1024)ws.send(JSON.stringify(data));};
  wss.on('connection',ws=>{
    let room,role,id,authenticated=false,count=0,windowStart=Date.now();ws.alive=true;
    const timeout=setTimeout(()=>ws.close(1008,'Authentication required'),10000);
    ws.on('pong',()=>ws.alive=true);
    ws.on('error',()=>{});
    ws.on('message',raw=>{
      try{
        if(Date.now()-windowStart>10000){windowStart=Date.now();count=0;}
        if(++count>300){ws.close(1008,'Too many messages');return;}
        const msg=JSON.parse(raw);
        if(!authenticated){
          if(!validId(msg.room)){ws.close(1008,'Invalid room');return;}
          room=rooms.get(msg.room);
          if(!room){send(ws,{type:'error',error:'This share is offline'});ws.close(1008);return;}
          if(msg.type==='host'&&typeof msg.ticket==='string'&&timingSafeEqual(hash(msg.ticket),room.ticketHash)&&!room.host){
            role='host';room.host=ws;clearTimeout(room.expiry);send(ws,{type:'registered'});
          }else if(msg.type==='join'&&typeof msg.key==='string'&&timingSafeEqual(hash(msg.key),room.keyHash)&&room.host&&room.clients.size<4){
            role='client';id=randomBytes(12).toString('base64url');ws.negotiatedIce=ice(room.requestedIce);room.clients.set(id,ws);send(ws,{type:'ready',peer:id,iceServers:ws.negotiatedIce,relayOnly:room.relayOnly});
          }else{ws.close(1008,'Invalid credentials or host unavailable');return;}
          authenticated=true;clearTimeout(timeout);return;
        }
        if(msg.type==='stop'&&role==='host'){drop(room);return;}
        if(!['offer','answer','candidate','bye'].includes(msg.type)){ws.close(1008,'Invalid message');return;}
        if((msg.type==='offer'&&role!=='client')||(msg.type==='answer'&&role!=='host')){ws.close(1008);return;}
        const payload={type:msg.type};
        if(msg.type==='offer'||msg.type==='answer'){
          if(typeof msg.sdp!=='string'||msg.sdp.length>64000){ws.close(1008);return;}payload.sdp=msg.sdp;
        }
        if(msg.type==='candidate'){
          if(!msg.candidate||typeof msg.candidate.candidate!=='string'||JSON.stringify(msg.candidate).length>4096){ws.close(1008);return;}payload.candidate=msg.candidate;
        }
        if(role==='client'){payload.peer=id;if(msg.type==='offer')payload.iceServers=ws.negotiatedIce;send(room.host,payload);}
        else{const client=room.clients.get(msg.peer);if(client)send(client,payload);}
      }catch{ws.close(1008,'Invalid message');}
    });
    ws.on('close',()=>{clearTimeout(timeout);if(!authenticated)return;if(role==='host')drop(room);else{room.clients.delete(id);send(room.host,{type:'bye',peer:id});}});
  });
  const pulse=setInterval(()=>{
    for(const ws of wss.clients){if(!ws.alive){ws.terminate();continue;}ws.alive=false;ws.ping();}
    const now=Date.now();for(const [ip,list]of rates)if(!list.some(t=>now-t<60000))rates.delete(ip);
  },20000);pulse.unref();
  return {server,rooms,async close(){clearInterval(pulse);for(const room of [...rooms.values()])drop(room);for(const ws of wss.clients)ws.terminate();await new Promise(r=>wss.close(r));await new Promise(r=>server.close(r));}};
}
if(process.argv[1]===fileURLToPath(import.meta.url)){
  const app=createBackend();app.server.listen(Number(process.env.PORT??8080),'0.0.0.0',()=>console.log('Signaling backend started'));
  for(const signal of ['SIGINT','SIGTERM'])process.on(signal,async()=>{await app.close();process.exit(0);});
}
