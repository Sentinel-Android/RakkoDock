'use strict';
(async () => {
  const token=location.hash.slice(1);history.replaceState(null,'',location.pathname);
  const local=async(path,body)=>{
    const r=await fetch(path,{method:body===undefined?'GET':'POST',headers:{'X-Peer-Token':token,'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body)});
    if(!r.ok)throw Error('Host bridge unavailable');return r.json();
  };
  const report=data=>local('/status',data).catch(()=>{});
  let config,ws,stopping=false,retry=1000,timer;
  const peers=new Map();
  const closePeer=id=>{const p=peers.get(id);if(!p)return;peers.delete(id);clearInterval(p.stats);p.pc.close();local('/closed',{connection:id}).catch(()=>{});report({state:'peers',count:peers.size});};
  const send=data=>{if(ws?.readyState===WebSocket.OPEN)ws.send(JSON.stringify(data));};
  const route=async(id,p)=>{
    const stats=await p.pc.getStats();let pair;
    for(const s of stats.values()){if(s.type==='transport'&&s.selectedCandidatePairId)pair=stats.get(s.selectedCandidatePairId);}
    if(!pair)for(const s of stats.values()){if(s.type==='candidate-pair'&&s.state==='succeeded'&&s.nominated){pair=s;break;}}
    const a=pair&&stats.get(pair.localCandidateId),b=pair&&stats.get(pair.remoteCandidateId);
    if(a&&b)report({state:'connected',peer:id,route:a.candidateType==='relay'||b.candidateType==='relay'?'relay':'direct',count:peers.size});
  };
  const peer=(id,iceServers)=>{
    if(peers.has(id))return peers.get(id);
    if(peers.size>=4)throw Error('Too many peers');
    const pc=new RTCPeerConnection({iceServers,iceTransportPolicy:config.relayOnly?'relay':'all'});
    const p={pc,candidates:[],channel:null,inflight:0,stats:null};peers.set(id,p);
    pc.onicecandidate=e=>{if(e.candidate)send({type:'candidate',peer:id,candidate:e.candidate.toJSON()});};
    pc.onconnectionstatechange=()=>{
      if(pc.connectionState==='connected'){route(id,p).catch(()=>{});p.stats??=setInterval(()=>route(id,p).catch(()=>{}),10000);}
      if(['failed','closed'].includes(pc.connectionState)){send({type:'bye',peer:id});closePeer(id);}
      if(pc.connectionState==='disconnected')report({state:'reconnecting',peer:id});
    };
    pc.ondatachannel=e=>{
      const dc=e.channel;
      if(p.channel||dc.label!=='files-v1'||!dc.ordered){dc.close();return;}
      p.channel=dc;
      dc.onmessage=async e=>{
        if(typeof e.data!=='string'||e.data.length>65536||p.inflight>=8){dc.close();closePeer(id);return;}
        p.inflight++;
        try{const message=JSON.parse(e.data);if(typeof message.id!=='string'||message.id.length>100)throw Error('Invalid request');
          const response=await local('/rpc',{connection:id,message});
          if(dc.readyState==='open')dc.send(JSON.stringify(response));
        }catch(_){dc.close();closePeer(id);}finally{p.inflight--;}
      };
      dc.onclose=()=>{send({type:'bye',peer:id});closePeer(id);};
    };
    return p;
  };
  const connect=async()=>{
    try{
      report({state:'connecting'});
      const response=await fetch(config.backend+'/api/rooms',{method:'POST',headers:{'Authorization':'Bearer '+config.hostToken,'Content-Type':'application/json'},body:JSON.stringify({room:config.room,key:config.joinKey,iceServers:config.iceServers,relayOnly:config.relayOnly})});
      const data=await response.json();if(!response.ok)throw Error(data.error||'Backend refused registration');
      const endpoint=new URL('/signal',config.backend);endpoint.protocol=endpoint.protocol==='https:'?'wss:':'ws:';
      ws=new WebSocket(endpoint);
      ws.onopen=()=>{send({type:'host',room:data.room,ticket:data.ticket});retry=1000;};
      ws.onmessage=async event=>{
        try{
          const msg=JSON.parse(event.data);
          if(msg.type==='registered'){report({state:'ready',room:data.room,url:config.backend+'/#'+new URLSearchParams({room:data.room,key:config.joinKey})});return;}
          if(msg.type==='error'){report({state:'error',detail:msg.error});return;}
          if(msg.type==='bye'){closePeer(msg.peer);return;}
          if(msg.type==='offer'){
            const p=peer(msg.peer,msg.iceServers??data.iceServers);await p.pc.setRemoteDescription({type:'offer',sdp:msg.sdp});
            for(const candidate of p.candidates.splice(0))await p.pc.addIceCandidate(candidate);
            await p.pc.setLocalDescription(await p.pc.createAnswer());send({type:'answer',peer:msg.peer,sdp:p.pc.localDescription.sdp});
          }else if(msg.type==='candidate'){
            const p=peer(msg.peer,data.iceServers);
            if(p.pc.remoteDescription)await p.pc.addIceCandidate(msg.candidate);else p.candidates.push(msg.candidate);
          }
        }catch(_){report({state:'error',detail:'Peer negotiation failed. Check your ICE configuration.'});}
      };
      ws.onclose=()=>{for(const id of [...peers.keys()])closePeer(id);schedule();};
      ws.onerror=()=>report({state:'error',detail:'Signaling connection failed.'});
    }catch(error){report({state:'error',detail:String(error.message).slice(0,240)});schedule();}
  };
  function schedule(){if(stopping||timer)return;timer=setTimeout(()=>{timer=null;connect();},retry);retry=Math.min(retry*2,30000);}
  window.addEventListener('pagehide',()=>{stopping=true;clearTimeout(timer);send({type:'stop'});ws?.close();for(const id of [...peers.keys()])closePeer(id);});
  try{config=await local('/config');if(!window.RTCPeerConnection)throw Error('This system web engine does not support WebRTC.');await connect();}
  catch(error){report({state:'error',detail:error.message});}
})();
