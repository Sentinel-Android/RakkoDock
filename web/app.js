'use strict';
{
  const root = document.querySelector('.rd');
  const one = name => root.querySelector('[data-rd-' + name + ']');
  const node = (tag, text, cls) => {
    const el = document.createElement(tag);
    if (text !== undefined) el.textContent = text;
    if (cls) el.className = cls;
    return el;
  };
  const paths = {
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
  const endpoint = (action,path) => '/api/' + action + '?' + new URLSearchParams({path});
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
  async function api(url,options={}) {
    const response = await fetch(url, {...options,headers:{'X-FTP-Action':'1',...options.headers}});
    if (response.status === 401) signedIn(false);
    const data = await response.json();
    if (!response.ok) throw Error(data.error || 'Request failed.');
    return data;
  }
  async function run(task) {
    if (busy) return;
    busy = true;
    get('files').inert = true;
    get('logout').disabled = one('confirm').disabled = get('login-form').querySelector('button').disabled = true;
    message('');
    try { await task(); }
    catch (error) {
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
      badge.append(icon(item.writable ? 'edit' : 'eye'),accessLabel(item.writable));
      info.append(node('span','Shared folder'),badge);
      tile.append(art[i%2].cloneNode(true),line,info);
      tile.addEventListener('click',() => run(() => load(join('/',item.name))));
      cards.append(tile);
    });
    one('empty').hidden = listing.length > 0;
    one('empty').textContent = 'No folders have been shared yet.';
  }
  function download(item) {
    const link = node('a', undefined, 'rd-icon');
    link.href = endpoint('download',join(current,item.name));
    link.download = item.name;
    link.setAttribute('aria-label','Download ' + item.name);
    link.title = 'Download';
    link.append(icon('download'));
    return link;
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
      detail.append(node('strong',item.name), node('small',label + '  ·  ' + time.format(new Date(item.modified))));
      open.append(mark,detail);
      const enter = () => item.directory ? run(() => load(join(current,item.name))) : inspect(item);
      open.addEventListener('click',enter);
      const actions = node('div',undefined,'rd-row-actions');
      actions.append(item.directory ? control('next','Open ' + item.name,enter) : download(item));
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
    const data = await api(endpoint('list',path));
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
      await api('/api/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({username,password})});
      await load('/');
    });
  });
  get('logout').addEventListener('click',() => run(async() => {
    await api('/api/logout',{method:'POST'});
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
        const options = {method:'POST'};
        if (edit) options.body = JSON.stringify({to:join(current,name)});
        await api(endpoint(action,join(current,item?.name || name)),options);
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
    body.append(node('p',size(item.size) + '  ·  ' + time.format(new Date(item.modified))));
    form.onsubmit = event => {
      event.preventDefault();
      const link = download(item);
      body.append(link);
      link.click();
      link.remove();
      dialog.close();
    };
    dialog.showModal();
    const text = /\.(txt|md|csv|log|json)$/i.test(item.name) && item.size <= 256 * 1024;
    const image = /\.(jpe?g|png|webp)$/i.test(item.name) && item.size <= 8 * 1024 * 1024 && window.createImageBitmap;
    if (!text && !image) return;
    const request = new AbortController();
    dialog.addEventListener('close',() => request.abort(),{once:true});
    try {
      const response = await fetch(endpoint('download',join(current,item.name)),{signal:request.signal});
      if (response.status === 401) { signedIn(false); message('Please sign in again.'); return; }
      if (!response.ok || Number(response.headers.get('Content-Length')) !== item.size) {
        await response.body?.cancel();
        throw Error('File unavailable or changed.');
      }
      if (text) {
        const source = await response.text();
        if (!request.signal.aborted) body.replaceChildren(node('pre',source));
      } else {
        const bitmap = await createImageBitmap(await response.blob());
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

  // Preserve 0.2.4's sequential 8 MiB chunks and offset checks, including empty files.
  function uploadChunk(file, path, offset, blob) {
    return new Promise((resolve,reject) => {
      const xhr = new XMLHttpRequest();
      xhr.open('PUT',endpoint('upload',join(path,file.name)) + '&offset=' + offset + '&total=' + file.size);
      xhr.setRequestHeader('X-FTP-Action','1');
      xhr.setRequestHeader('Content-Type','application/octet-stream');
      xhr.upload.onprogress = event => message('Uploading ' + file.name + ' · ' + size(offset+event.loaded) + ' / ' + size(file.size));
      xhr.onload = () => {
        if (xhr.status === 401) signedIn(false);
        try {
          const data = JSON.parse(xhr.responseText);
          if (xhr.status >= 200 && xhr.status < 300 && data.nextOffset === offset+blob.size) resolve();
          else reject(Error(data.error || 'Upload chunk was incomplete.'));
        } catch { reject(Error('Upload failed.')); }
      };
      xhr.onerror = () => reject(Error('Connection lost during upload.'));
      xhr.onabort = () => reject(Error('Upload cancelled.'));
      xhr.send(blob);
    });
  }
  get('upload-label').addEventListener('click',() => { if (writable && !busy) get('upload').click(); });
  get('upload').addEventListener('change',() => {
    const input = get('upload');
    const files = Array.from(input.files);
    input.value = '';
    if (!files.length || !writable || busy) return;
    run(async() => {
      const chunk = 8 * 1024 * 1024;
      const names = new Set(listing.map(e => e.name.toLowerCase()));
      let total = 0;
      try {
        for (const file of files) {
          const name = file.name.toLowerCase();
          if (names.has(name) && !confirm('Replace “' + file.name + '” on the sharing device?')) continue;
          if (!file.size) await uploadChunk(file,current,0,file.slice(0,0));
          for (let offset = 0; offset < file.size; offset += chunk)
            await uploadChunk(file,current,offset,file.slice(offset,Math.min(offset+chunk,file.size)));
          names.add(name);
          total++;
        }
      } finally { if (!get('files').hidden) await load(); }
      message(total ? 'Uploaded ' + count(total) + '.' : 'No files uploaded.');
    });
  });
  run(async() => {
    try { await load('/'); }
    catch (error) {
      if (!get('login').hidden) { message(''); return; }
      signedIn(false);
      throw error;
    }
  });
}

