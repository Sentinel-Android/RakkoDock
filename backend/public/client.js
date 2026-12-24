'use strict';
const root = document.querySelector('.rd');
const one = name => root.querySelector('[data-rd-' + name + ']');
const node = (tag, text, cls) => {
  const el = document.createElement(tag);
  if (text !== undefined) el.textContent = text;
  if (cls) el.className = cls;
  return el;
};
const paths = {
  disconnect:'M4 4l16 16M5 10a5 5 0 0 0 7 7l1-1M19 14a5 5 0 0 0-7-7l-1 1M4 20l3-3M17 7l3-3',
  sun:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.4 1.4M17.6 17.6L19 19M5 19l1.4-1.4M17.6 6.4L19 5M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0Z',
  moon:'M21 13A9 9 0 1 1 11 3a7 7 0 0 0 10 10Z',
  logout:'M10 4H5a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h5m6-13 5 5-5 5M8 12h13',
  arrow:'M4 12h16m-7-7 7 7-7 7', user:'M4 21a8 7 0 0 1 16 0M16 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0Z',
  folder:'M2 6a2 2 0 0 1 2-2h5l3 3h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2ZM2 10h20',
  folderAdd:'M22 11V9a2 2 0 0 0-2-2h-8L9 4H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h7m7-7v9m-4.5-4.5h9',
  upload:'M12 16V3m-5 5 5-5 5 5M4 15v5h16v-5',
  download:'M12 3v13m-5-5 5 5 5-5M4 15v5h16v-5',
  eye:'M2 12Q12-4 22 12 12 28 2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z',
  edit:'M4 16 16 4a3 3 0 0 1 4 4L8 20l-5 1 1-5Zm10-10 4 4',
  remove:'M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7',
  search:'M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Zm-2 5 6 6',
  sort:'M7 4v16l-4-4m4 4 4-4M13 5h9m-9 5h6m-6 5h3',
  info:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Zm-9 4v-5m0-3v.15',
  reset:'M3 4v6h6M4 9a8.6 8.6 0 1 1 .2 7',
  close:'M6 6l12 12M6 18 18 6', next:'M9 5l7 7-7 7',
  file:'M6 3h8l5 5v13H5V3Zm7 0v6h6M9 13h6m-6 4h4'
};
function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox','0 0 24 24');
  svg.setAttribute('aria-hidden','true');
  const path = document.createElementNS(ns,'path');
  path.setAttribute('d',paths[name]);
  svg.append(path);
  return svg;
}
for (const placeholder of root.querySelectorAll('[data-rd-icon]')) placeholder.replaceWith(icon(placeholder.dataset.rdIcon));
function control(kind, name, run) {
  const button = node('button',undefined,'rd-icon');
  button.type = 'button';
  button.setAttribute('aria-label',name);
  button.title = name;
  button.append(icon(kind));
  button.addEventListener('click',run);
  return button;
}
function theme() {
  const target = root.dataset.theme === 'dark' ? 'light' : 'dark';
  one('theme').setAttribute('aria-label','Switch to ' + target + ' mode');
  one('theme').replaceChildren(icon(target === 'light' ? 'sun' : 'moon'));
  document.documentElement.dataset.theme = root.dataset.theme;
}
one('theme').addEventListener('click', () => {
  const next = root.dataset.theme === 'dark' ? 'light' : 'dark';
  root.dataset.theme = next;
  theme();
});
root.dataset.theme = window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
theme();

const get = id => document.getElementById(id);
const dialog = root.querySelector('.rd-dialog'), body = one('dialog-body');
const time = new Intl.DateTimeFormat(undefined,{year:'numeric',month:'short',day:'numeric',hour:'2-digit',minute:'2-digit'});
const count = n => n + (n === 1 ? ' item' : ' items');
const join = (base,name) => (base === '/' ? '' : base) + '/' + name;
let current = '/', listing = [], writable = false, ascending = true, busy = false;
function size(n) {
  if (n < 1024) return n + ' B';
  const index = Math.min(4, Math.floor(Math.log(n) / Math.log(1024)));
  return (n / 1024 ** index).toFixed(1) + ' ' + ['B','KB','MB','GB','TB'][index];
}
function message(text, error=false) {
  get('message').toggleAttribute('data-error', error);
  get('message').replaceChildren();
  if (text) get('message').append(icon('info'),text);
}
function signedIn(yes) {
  get('connect').hidden = true;
  get('login').hidden = yes;
  get('files').hidden = get('logout').hidden = !yes;
  if (!yes) {
    current = '/'; writable = false; listing = [];
    if (dialog.open) dialog.close();
    body.replaceChildren();
    for (const part of ['list','tiles','path','name','hint']) one(part).replaceChildren();
    get('password').value = one('search').value = get('upload').value = '';
  }
}
let session = 0;
function route(label, state) {
  get('route').textContent = label;
  get('route').dataset.state = state;
}
function resetConnection(reason) {
  session++;
  signedIn(false);
  get('username').value = get('key').value = '';
  get('login').hidden = get('disconnect').hidden = true;
  get('connect').hidden = false;
  for (const field of get('connect-form').elements) field.disabled = false;
  get('connect-label').textContent = 'Connect';
  route('Offline','offline');
  message(reason,!!reason);
}
function connecting() {
  route('Connecting','busy');
  for (const field of get('connect-form').elements) field.disabled = true;
  get('connect-label').textContent = 'Connecting…';
  get('disconnect').hidden = false;
  message('Contacting the host…');
}
function connected() {
  route('Connected','online');
  get('connect').hidden = true;
  signedIn(false);
  get('username').focus();
  message('');
}
function start(room,key) {
  if (!room || !key) return message('Enter a share ID and access key.', true);
  connect(room,key).catch(error => disconnect(error.message));
}
get('connect-form').addEventListener('submit',event => {
  event.preventDefault();
  start(get('room').value.trim(),get('key').value);
});
get('disconnect').addEventListener('click',() => {
  disconnect();
  get('room').focus();
});
window.addEventListener('pagehide',() => disconnect());

async function previewBytes(path, length, signal) {
  const epoch = session, file = await rpc('download',{path});
  try {
    if (file.size !== length) throw Error('File changed.');
    const contents = new Uint8Array(length);
    let at = 0;
    while (!signal.aborted && epoch === session && at < length) {
      const chunk = await rpc('read',{handle:file.handle});
      if (chunk.done) throw Error('Incomplete preview.');
      const data = decode(chunk.data);
      if (!data.length || at + data.length > length) throw Error('Invalid preview size.');
      contents.set(data,at);
      at += data.length;
    }
    if (signal.aborted || epoch !== session) throw Error('Preview closed.');
    return contents;
  } finally {
    if (epoch === session) await rpc('close',{handle:file.handle}).catch(() => {});
  }
}

async function run(task) {
  if (busy) return;
  const epoch = session;
  busy = true;
  get('files').inert = true;
  get('logout').disabled = one('confirm').disabled = get('login-form').querySelector('button').disabled = true;
  message('');
  try { await task(); }
  catch (error) {
    if (epoch !== session) return;
    if (dialog.open) warn(error.message);
    else message(error.message, true);
  } finally {
    busy = false;
    get('files').inert = false;
    get('logout').disabled = one('confirm').disabled = get('login-form').querySelector('button').disabled = false;
  }
}
function accessLabel(allowed) { return allowed ? 'Read / write' : 'Read only'; }
function renderTiles() {
  const cards = one('tiles');
  cards.replaceChildren();
  const art = get('rd-folder-art').content.querySelectorAll('.rd-art');
  listing.forEach((item,i) => {
    const tile = node('button',undefined,'rd-card');
    tile.type = 'button';
    const line = node('span',undefined,'rd-card-line');
    line.append(node('strong',item.name),icon('arrow'));
    const info = node('span',undefined,'rd-meta');
    const badge = node('span',undefined,'rd-badge' + (item.writable ? ' rd-writable' : ''));
    // Older hosts report permissions only when a location is opened.
    if (typeof item.writable === 'boolean') badge.append(icon(item.writable ? 'edit' : 'eye'),accessLabel(item.writable));
    else badge.append(icon('folder'),'Open');
    info.append(node('span','Shared folder'),badge);
    tile.append(art[i%2].cloneNode(true),line,info);
    tile.addEventListener('click',() => run(() => load(join('/',item.name))));
    cards.append(tile);
  });
  one('empty').hidden = listing.length > 0;
  one('empty').textContent = 'No folders have been shared yet.';
}
function downloadControl(item) {
  const button = control('download','Download',() => run(() => download(join(current,item.name))));
  button.title = 'Download ' + item.name;
  return button;
}
function describe(item, label) {
  const date = new Date(item.modified);
  return Number.isFinite(date.getTime()) ? label + '  ·  ' + time.format(date) : label;
}
function renderRows() {
  const query = one('search').value.trim().toLowerCase();
  const result = listing.filter(item => item.name.toLowerCase().includes(query));
  result.sort((a,b) => Number(b.directory)-Number(a.directory) ||
    (ascending ? 1 : -1) * a.name.localeCompare(b.name,undefined,{numeric:true}));
  one('sorted').textContent = ascending ? 'Name A–Z' : 'Name Z–A';
  one('order').setAttribute('aria-label','Sort by name, currently ' + (ascending ? 'ascending' : 'descending'));
  one('empty').hidden = !!result.length;
  one('empty').textContent = query ? 'No files match your search.' : 'This folder is empty.';
  const rows = document.createDocumentFragment();
  for (const item of result) {
    const row = node('li');
    const open = node('button',undefined,'rd-open');
    open.type = 'button';
    const mark = node('span',undefined,'rd-file-icon');
    mark.append(icon(item.directory ? 'folder' : 'file'));
    const detail = node('span');
    const label = item.directory ? 'Folder' : size(item.size);
    detail.append(node('strong',item.name), node('small',describe(item,label)));
    open.append(mark,detail);
    const enter = () => item.directory ? run(() => load(join(current,item.name))) : inspect(item);
    open.addEventListener('click',enter);
    const actions = node('div',undefined,'rd-row-actions');
    actions.append(item.directory ? control('next','Open ' + item.name,enter) : downloadControl(item));
    if (writable) actions.append(control('edit','Rename ' + item.name,() => ask('rename',item)),
      control('remove','Delete ' + item.name,() => ask('delete',item)));
    row.append(open,actions);
    rows.append(row);
  }
  one('list').replaceChildren(rows);
}
function breadcrumbs() {
  const trail = one('path');
  trail.replaceChildren();
  const parts = current.split('/').filter(Boolean);
  let prefix = '/';
  ['Shared locations',...parts].forEach((label,index) => {
    if (index) { prefix = join(prefix,label); trail.append(icon('next')); }
    if (index === parts.length) { trail.append(node('span',label)); return; }
    const up = node('button',label);
    up.type = 'button';
    const path = prefix;
    up.addEventListener('click',() => run(() => load(path)));
    trail.append(up);
  });
}
async function load(path=current) {
  const data = await rpc('list',{path});
  let cursor = data.nextOffset, previous = 0;
  while (cursor != null) {
    if (!Number.isSafeInteger(cursor) || cursor <= previous) throw Error('Folder changed. Refresh to try again.');
    const next = await rpc('list',{path,offset:cursor});
    data.entries.push(...next.entries);
    previous = cursor;
    cursor = next.nextOffset;
  }
  current = data.path;
  listing = data.entries;
  writable = current !== '/' && data.writable === true;
  signedIn(true);
  one('search').value = '';
  one('tiles').hidden = current !== '/';
  one('contents').hidden = one('path').hidden = current === '/';
  get('upload-label').hidden = get('mkdir').hidden = !writable;
  one('name').textContent = current === '/' ? 'Shared locations' : current.split('/').at(-1);
  if (current === '/') {
    one('hint').textContent = 'Choose a folder to see what’s inside.';
    renderTiles();
  } else {
    const access = node('span',accessLabel(writable));
    access.id = 'access';
    one('hint').replaceChildren(icon(writable ? 'edit' : 'eye'),access,' · ' + count(listing.length));
    breadcrumbs();
    renderRows();
  }
  message('Only locations selected in RakkoDock are shared.');
}
get('login-form').addEventListener('submit',event => {
  event.preventDefault();
  run(async() => {
    const username = get('username').value, password = get('password').value;
    get('password').value = '';
    await rpc('login',{username,password});
    await load('/');
  });
});
get('logout').addEventListener('click',() => run(async() => {
  await rpc('logout');
  get('username').value = '';
  signedIn(false);
  message('Signed out.');
}));
get('refresh').addEventListener('click',() => run(() => load()));
one('search').addEventListener('input',renderRows);
one('order').addEventListener('click',() => { ascending = !ascending; renderRows(); });

const form = one('form');
function warn(text) { one('error').hidden = false; one('error').textContent = text; }
function prepare(title, action) {
  get('rd-dialog-title').textContent = title;
  one('cancel').textContent = 'Cancel';
  one('confirm').textContent = action;
  one('error').hidden = true;
  body.replaceChildren();
}
for (const id of ['close','cancel']) one(id).addEventListener('click',() => { if (!busy) dialog.close(); });
dialog.addEventListener('click',event => { if (event.target === dialog && !busy) dialog.close(); });
dialog.addEventListener('cancel',event => { if (busy) event.preventDefault(); });
get('mkdir').addEventListener('click',() => ask('mkdir'));
function ask(action,item) {
  if (!writable || busy) return;
  const edit = action === 'rename', remove = action === 'delete';
  prepare(edit ? 'Rename item' : remove ? 'Delete item?' : 'New folder', edit ? 'Rename' : remove ? 'Delete' : 'Create folder');
  let field;
  if (remove) {
    body.append(node('p','Permanently delete “' + item.name + '” from the sharing device?' +
      (item.directory ? ' The folder must be empty.' : '')));
  } else {
    const label = node('label',edit ? 'New name' : 'Folder name');
    field = node('input');
    field.autocomplete = 'off';
    field.required = true;
    field.value = edit ? item.name : '';
    label.append(field);
    body.append(label);
  }
  form.onsubmit = event => {
    event.preventDefault();
    if (!writable || busy) return;
    const name = field?.value.trim();
    if (!remove) {
      if (!name || name === '.' || name === '..' || /[\\/:*?"<>|\x00-\x1f\x7f]/.test(name)) return warn('Choose a valid name.');
      if (edit && name === item.name) { dialog.close(); return; }
      if (listing.some(e => e !== item && e.name.toLowerCase() === name.toLowerCase())) return warn('That name is already in use.');
    }
    run(async() => {
      const args = {path:join(current,item?.name || name)};
      if (edit) args.to = join(current,name);
      await rpc(action,args);
      dialog.close();
      await load();
      message(edit ? 'Renamed.' : remove ? 'Deleted.' : 'Folder created.');
    });
  };
  dialog.showModal();
  if (field) { field.focus(); field.select(); }
  else one('cancel').focus();
}

// Only render small text and raster files. Never frame served files or parse markup.
async function inspect(item) {
  if (busy) return;
  prepare(item.name,'Download');
  one('cancel').textContent = 'Close';
  body.append(node('p',describe(item,size(item.size))));
  form.onsubmit = event => {
    event.preventDefault();
    run(() => download(join(current,item.name)));
    dialog.close();
  };
  dialog.showModal();
  const text = /\.(txt|md|csv|log|json)$/i.test(item.name) && item.size <= 256 * 1024;
  const image = /\.(jpe?g|png|webp)$/i.test(item.name) && item.size <= 8 * 1024 * 1024 && window.createImageBitmap;
  if (!text && !image) return;
  const request = new AbortController();
  dialog.addEventListener('close',() => request.abort(),{once:true});
  try {
    const contents = await previewBytes(join(current,item.name),item.size,request.signal);
    if (text) {
      const source = new TextDecoder().decode(contents);
      if (!request.signal.aborted) body.replaceChildren(node('pre',source));
    } else {
      const bitmap = await createImageBitmap(new Blob([contents]));
      try {
        if (request.signal.aborted) return;
        const canvas = node('canvas');
        const scale = Math.min(1, 1300 / Math.max(bitmap.width,bitmap.height));
        canvas.width = Math.max(1,Math.round(bitmap.width*scale));
        canvas.height = Math.max(1,Math.round(bitmap.height*scale));
        canvas.setAttribute('role','img');
        canvas.setAttribute('aria-label',item.name);
        canvas.getContext('2d').drawImage(bitmap,0,0,canvas.width,canvas.height);
        body.replaceChildren(canvas);
      } finally { bitmap.close(); }
    }
  } catch {
    if (!request.signal.aborted) warn('Unable to preview this file. You can still try downloading it.');
  }
}


get('upload-label').addEventListener('click',() => { if (writable && !busy) get('upload').click(); });
get('upload').addEventListener('change',() => {
  const input = get('upload');
  const files = Array.from(input.files);
  input.value = '';
  if (!files.length || !writable || busy) return;
  run(async() => {
    const epoch = session;
    const names = new Set(listing.map(e => e.name.toLowerCase()));
    let total = 0;
    try {
      for (const file of files) {
        const name = file.name.toLowerCase();
        if (names.has(name) && !confirm('Replace “' + file.name + '” on the sharing device?')) continue;
        if (epoch !== session) return;
        await upload(file,current);
        names.add(name);
        total++;
      }
    } finally { if (epoch === session && !get('files').hidden) await load(); }
    if (epoch !== session) return;
    message(total ? 'Upload complete.' : 'No files uploaded.');
  });
});

// The device serves files over the ordered files-v1 data channel.
// The WebSocket carries connection setup only.
let pc, dc, ws, sequence = 0, handshake;
const pending = new Map(), downloads = new Map();
function rpc(op, args = {}) {
  return new Promise((resolve, reject) => {
    if (dc?.readyState !== 'open') return reject(Error('Device is disconnected.'));
    const id = String(++sequence);
    const timeout = setTimeout(() => {
      pending.delete(id);
      reject(Error('Device request timed out.'));
    }, 45000);
    pending.set(id, {resolve, reject, timeout});
    try { dc.send(JSON.stringify({id, op, args})); }
    catch (err) { clearTimeout(timeout); pending.delete(id); reject(err); }
  });
}
function disconnect(reason = '') {
  clearTimeout(handshake);
  const old = [dc,pc,ws];
  dc = pc = ws = null;
  for (const connection of old) connection?.close();
  for (const request of pending.values()) {
    clearTimeout(request.timeout);
    request.reject(Error('Disconnected.'));
  }
  pending.clear();
  for (const transfer of downloads.values()) transfer.port.postMessage({error:'Connection lost'});
  downloads.clear();
  resetConnection(reason);
}
async function connectionRoute(peer) {
  const stats = await peer.getStats();
  if (pc !== peer || dc?.readyState !== 'open') return;
  let pair;
  for (const stat of stats.values()) {
    if (stat.type === 'transport' && stat.selectedCandidatePairId) pair = stats.get(stat.selectedCandidatePairId);
  }
  if (!pair) pair = [...stats.values()].find(s => s.type === 'candidate-pair' && s.nominated && s.state === 'succeeded');
  if (!pair) return;
  const relay = [pair.localCandidateId,pair.remoteCandidateId].some(id => stats.get(id)?.candidateType === 'relay');
  route(relay ? 'TURN relay' : 'Direct connection','online');
}
async function connect(room, key) {
  disconnect();
  connecting();
  const endpoint = new URL('/signal',location.href);
  endpoint.protocol = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const socket = ws = new WebSocket(endpoint);
  const candidates = [];
  const noRoute = 'No working route. Check the host’s STUN/TURN settings and reconnect.';
  handshake = setTimeout(() => { if (ws === socket) disconnect(noRoute); },45000);
  const send = data => {
    if (ws === socket && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(data));
  };
  socket.onopen = () => { send({type:'join',room,key}); key = ''; };
  socket.onclose = () => {
    if (ws === socket) disconnect('The share is offline or the connection ended. Reconnect when the host is available.');
  };
  socket.onerror = () => { if (ws === socket) disconnect('Could not reach the signaling server.'); };
  socket.onmessage = async event => {
    if (ws !== socket) return;
    try {
      const msg = JSON.parse(event.data);
      if (msg.type === 'error') throw Error(msg.error);
      if (msg.type === 'bye') return disconnect('Host disconnected.');
      if (msg.type === 'ready') {
        const peer = pc = new RTCPeerConnection({
          iceServers:msg.iceServers, iceTransportPolicy:msg.relayOnly ? 'relay' : 'all'
        });
        peer.onicecandidate = e => { if (e.candidate) send({type:'candidate',candidate:e.candidate.toJSON()}); };
        peer.onconnectionstatechange = () => {
          if (peer !== pc) return;
          if (peer.connectionState === 'connected') connectionRoute(peer).catch(() => {});
          if (peer.connectionState === 'failed') disconnect(noRoute);
        };
        const channel = dc = peer.createDataChannel('files-v1',{ordered:true});
        channel.onopen = () => {
          if (channel !== dc) return;
          clearTimeout(handshake);
          connected();
          connectionRoute(peer).catch(() => {});
        };
        channel.onclose = () => { if (channel === dc) disconnect('Connection ended.'); };
        channel.onmessage = e => {
          if (channel !== dc) return;
          try {
            const reply = JSON.parse(e.data), request = pending.get(reply.id);
            if (!request) return;
            clearTimeout(request.timeout);
            pending.delete(reply.id);
            if (reply.error) {
              if (reply.error === 'Please sign in') signedIn(false);
              request.reject(Error(reply.error));
            } else request.resolve(reply.result);
          } catch { disconnect('Unexpected response from the device.'); }
        };
        const offer = await peer.createOffer();
        if (ws !== socket) return;
        message('Checking available connection routes…');
        await peer.setLocalDescription(offer);
        if (ws !== socket) return;
        message('Waiting for the host…');
        send({type:'offer',sdp:peer.localDescription.sdp});
      } else if (msg.type === 'answer') {
        const peer = pc;
        await peer.setRemoteDescription({type:'answer',sdp:msg.sdp});
        for (const candidate of candidates.splice(0)) await peer.addIceCandidate(candidate);
      } else if (msg.type === 'candidate') {
        if (pc?.remoteDescription) await pc.addIceCandidate(msg.candidate);
        else candidates.push(msg.candidate);
      }
    } catch (error) { if (ws === socket) disconnect(error.message); }
  };
}


const decode = text => Uint8Array.from(atob(text),c => c.charCodeAt(0));
const encode = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes)));

async function download(path) {
  const epoch = session;
  const file = await rpc('download',{path});
  let closed = false, received = 0;
  const close = async () => {
    if (closed || epoch !== session) return;
    closed = true;
    await rpc('close',{handle:file.handle}).catch(() => {});
  };
  const read = async () => {
    if (epoch !== session) throw Error('Connection ended.');
    const chunk = await rpc('read',{handle:file.handle});
    if (chunk.done) {
      if (received !== file.size) throw Error('Download was incomplete.');
      return null;
    }
    const data = decode(chunk.data);
    if (!data.length || received + data.length > file.size) throw Error('Unexpected download size.');
    received += data.length;
    message('Downloading ' + file.name + ' · ' + size(received) + ' / ' + size(file.size));
    return data;
  };
  try {
    let worker;
    if ('serviceWorker' in navigator && window.isSecureContext) {
      try {
        await navigator.serviceWorker.register('/download-worker.js');
        worker = await navigator.serviceWorker.ready;
        if (!navigator.serviceWorker.controller) await new Promise((resolve,reject) => {
          const changed = () => {
            clearTimeout(timer);
            navigator.serviceWorker.removeEventListener('controllerchange',changed);
            resolve();
          };
          const timer = setTimeout(() => {
            navigator.serviceWorker.removeEventListener('controllerchange',changed);
            reject(Error('Download worker did not take control.'));
          },5000);
          navigator.serviceWorker.addEventListener('controllerchange',changed);
          if (navigator.serviceWorker.controller) changed();
        });
      } catch { worker = null; }
    }
    if (epoch !== session) return;
    if (worker?.active && file.size > 0) {
      const channel = new MessageChannel(), id = crypto.randomUUID(), port = channel.port1;
      let frame;
      downloads.set(id,{port});
      const finish = () => {
        downloads.delete(id);
        setTimeout(() => frame?.remove(),1000);
        port.close();
        return close();
      };
      port.onmessage = async event => {
        try {
          if (epoch !== session) return finish();
          if (event.data.ready) {
            frame = document.createElement('iframe');
            frame.hidden = true;
            frame.src = '/__peer_download/' + id;
            document.body.append(frame);
          } else if (event.data.cancel) {
            await finish();
          } else if (event.data.read) {
            const data = await read();
            if (data) port.postMessage({data:data.buffer},[data.buffer]);
            else {
              port.postMessage({done:true});
              await finish();
              if (epoch === session) message('Downloaded ' + file.name + '.');
            }
          }
        } catch (error) {
          port.postMessage({error:error.message});
          await finish();
          if (epoch === session) message(error.message,true);
        }
      };
      worker.active.postMessage({id,name:file.name,size:file.size},[channel.port2]);
      return;
    }
    if (file.size > 128 * 1024 * 1024) throw Error('This browser needs service-worker support for downloads larger than 128 MiB.');
    const chunks = [];
    for (let part; (part = await read());) chunks.push(part);
    const url = URL.createObjectURL(new Blob(chunks)), link = node('a');
    link.href = url;
    link.download = file.name;
    link.click();
    setTimeout(() => URL.revokeObjectURL(url),60000);
    await close();
    if (epoch === session) message('Downloaded ' + file.name + '.');
  } catch (error) { await close(); throw error; }
}

async function upload(file,folder) {
  const epoch = session;
  const {handle} = await rpc('upload',{path:join(folder,file.name),size:file.size});
  let offset = 0;
  try {
    while (offset < file.size) {
      const buffer = await file.slice(offset,offset + 16384).arrayBuffer();
      if (epoch !== session) throw Error('Transfer ended.');
      const response = await rpc('write',{handle,offset,data:encode(buffer)});
      if (response.nextOffset !== offset + buffer.byteLength) throw Error('Upload chunk was incomplete.');
      offset = response.nextOffset;
      message('Uploading ' + file.name + ' · ' + size(offset) + ' / ' + size(file.size));
    }
    if (epoch === session) await rpc('close',{handle});
  } catch (error) {
    if (epoch === session) await rpc('close',{handle}).catch(() => {});
    throw error;
  }
}

// A full share link bypasses the connection form. Remove the fragment before signaling.
{
  const params = new URLSearchParams(location.hash.slice(1));
  const room = params.get('room'), key = params.get('key');
  if (room && key) {
    history.replaceState(null,'',location.pathname);
    get('room').value = room;
    start(room,key);
  }
}
