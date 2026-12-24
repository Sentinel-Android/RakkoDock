import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {randomBytes} from 'node:crypto';
import {createBackend} from '../server.mjs';

test('RakkoDock hosts its browser, logo and streaming worker on the same origin', async t => {
  const app = createBackend({hostToken: randomBytes(32).toString('hex')});
  app.server.listen(0,'127.0.0.1');
  await once(app.server,'listening');
  t.after(() => app.close());
  const base = 'http://127.0.0.1:' + app.server.address().port;
  for (const [path,mime] of Object.entries({
    '/':'text/html', '/style.css':'text/css', '/logo.png':'image/png',
    '/client.js':'text/javascript','/download-worker.js':'text/javascript'
  })) {
    const response = await fetch(base + path);
    assert.equal(response.status,200);
    assert.equal(response.headers.get('content-type').split(';')[0],mime);
    assert.equal(response.headers.get('cache-control'),'no-store');
    assert.match(response.headers.get('content-security-policy'),/script-src 'self'/);
    const body = Buffer.from(await response.arrayBuffer());
    if (path === '/logo.png') assert.equal(body.subarray(0,8).toString('hex'),'89504e470d0a1a0a');
    if (path === '/') {
      const html = body.toString();
      assert.match(html,/<title>RakkoDock · WebRTC<\/title>/);
      for (const id of ['room','key','login-form','connect-form','route','logout','disconnect','files','rows','upload']) {
        assert.equal(html.split('id="' + id + '"').length,2,id);
      }
      assert.match(html,/data-rd-theme/);
      assert.match(html,/data-rd-search/);
      assert.match(html,/data-rd-order/);
    }
  }
  for (const path of ['/.env','/server.mjs','/package.json']) assert.equal((await fetch(base+path)).status,404);
});
