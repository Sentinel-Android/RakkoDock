'use strict';
const downloads=new Map();
self.addEventListener('install',event=>event.waitUntil(self.skipWaiting()));
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
self.addEventListener('message',event=>{
  const {id,name,size}=event.data??{},port=event.ports[0];
  if(!port||typeof id!=='string'||!Number.isSafeInteger(size)||size<0)return;
  const timer=setTimeout(()=>{downloads.delete(id);port.postMessage({cancel:true});},30000);
  downloads.set(id,{name:String(name),size,port,timer});port.postMessage({ready:true});
});
self.addEventListener('fetch',event=>{
  const url=new URL(event.request.url);if(url.origin!==self.location.origin||!url.pathname.startsWith('/__peer_download/'))return;
  const id=url.pathname.slice('/__peer_download/'.length),item=downloads.get(id);
  if(!item){event.respondWith(new Response('Download expired',{status:404}));return;}
  downloads.delete(id);clearTimeout(item.timer);
  let awaiting=null,timeout;
  const stream=new ReadableStream({
    start(controller){item.port.onmessage=message=>{
      clearTimeout(timeout);const data=message.data;
      if(data.error){controller.error(Error(data.error));awaiting?.();awaiting=null;return;}
      if(data.done){controller.close();item.port.close();}else if(data.data)controller.enqueue(new Uint8Array(data.data));
      awaiting?.();awaiting=null;
    };},
    pull(controller){return new Promise(resolve=>{awaiting=resolve;item.port.postMessage({read:true});timeout=setTimeout(()=>{controller.error(Error('Device timed out'));item.port.postMessage({cancel:true});resolve();},60000);});},
    cancel(){clearTimeout(timeout);item.port.postMessage({cancel:true});item.port.close();awaiting?.();}
  });
  const name=item.name.replace(/[\r\n]/g,'');
  event.respondWith(new Response(stream,{headers:{'Content-Type':'application/octet-stream','Content-Length':String(item.size),'Content-Disposition':"attachment; filename*=UTF-8''"+encodeURIComponent(name),'Cache-Control':'no-store'}}));
});
