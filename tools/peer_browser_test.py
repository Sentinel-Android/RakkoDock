"""Exercise the real data channel, local file permissions and browser transfers."""
import asyncio,hashlib,json,os,tempfile
from pathlib import Path
from playwright.async_api import async_playwright
from peer_backend_fixture import start_backend, stop_backend
PROJECT=Path(__file__).resolve().parents[1]
DART=os.environ.get('DART','dart')
async def line(process):
    text=await asyncio.wait_for(process.stdout.readline(),30)
    if not text: raise RuntimeError('Fixture exited early')
    return json.loads(text)
async def run():
    checks=[]
    turn=None
    with tempfile.TemporaryDirectory(prefix='peer-e2e-') as tmp:
        folder=Path(tmp);payload=bytes(range(256))*1024
        (folder/'source.bin').write_bytes(payload)
        if os.environ.get('PEER_E2E_TURN_BINARY'):
            turn=await asyncio.create_subprocess_exec(os.environ['PEER_E2E_TURN_BINARY'],
                '--no-tls','--no-dtls','--listening-ip=127.0.0.1','--relay-ip=127.0.0.1',
                '--listening-port=34782','--min-port=55140','--max-port=55170',
                '--realm=file-server-test','--lt-cred-mech','--user=peer-test:peer-test-credential',
                '--allow-loopback-peers','--no-cli','--log-file=stdout',
                '--pidfile='+str(folder/'turn.pid'),stdout=asyncio.subprocess.DEVNULL,stderr=asyncio.subprocess.DEVNULL)
            await asyncio.sleep(0.4)
        host = backend = None
        try:
            backend, base = await start_backend()
            config=os.environ.get('PEER_E2E_CONFIG','{}')
            host=await asyncio.create_subprocess_exec(DART,'run','tools/peer_fixture.dart',base,str(folder),config,cwd=PROJECT,stdout=asyncio.subprocess.PIPE)
            host_url=(await line(host))['url']
            async with async_playwright() as pw:
                browser=await pw.chromium.launch(executable_path=os.environ.get('FTP_TEST_CHROMIUM','/usr/bin/chromium'),headless=True,args=['--no-sandbox','--disable-dev-shm-usage']+json.loads(os.environ.get('PEER_E2E_BROWSER_ARGS','[]')))
                host_page=await browser.new_page();errors=[]
                host_page.on('pageerror',lambda e:errors.append(str(e)))
                host_page.on('console',lambda m: print('HOST_CONSOLE',m.type,m.text,flush=True) if m.type=='error' else None)
                await host_page.goto(host_url)
                while True:
                    status=(await line(host)).get('status',{})
                    if status.get('state')=='error': raise AssertionError(status)
                    if status.get('state')=='ready':share=status['url'];break
                client=await browser.new_page(accept_downloads=True)
                client.on('pageerror',lambda e:errors.append(str(e)))
                client.on('console',lambda m: print('CLIENT_CONSOLE',m.type,m.text,flush=True) if m.type=='error' else None)
                await client.goto(share)
                try:
                    await client.locator('#login').wait_for(state='visible',timeout=30000)
                except Exception:
                    print('CLIENT_STATE',await client.evaluate("()=>({message:document.getElementById('message').textContent,rtc:typeof pc==='undefined'?null:[pc?.connectionState,pc?.iceConnectionState,pc?.signalingState],ws:ws?.readyState})"), 'ERRORS',errors,flush=True)
                    while True:
                        try: print('HOST_STATUS',await asyncio.wait_for(host.stdout.readline(),1),flush=True)
                        except asyncio.TimeoutError: break
                    raise
                checks.append('WebRTC data channel opened between independent browser pages')
                await client.locator('#username').fill('testuser');await client.locator('#password').fill('wrong')
                await client.locator('#login-form button').click();await client.get_by_text('Incorrect username or password',exact=True).wait_for()
                checks.append('Device rejected incorrect file credentials')
                await client.locator('#password').fill('test-password');await client.locator('#login-form button').click()
                await client.locator('.rd-card').filter(has_text='Documents').click()
                await client.locator('button.rd-open').filter(has_text='source.bin').wait_for()
                await client.locator('#upload').set_input_files({'name':'uploaded.bin','mimeType':'application/octet-stream','buffer':payload})
                await client.get_by_text('Upload complete.',exact=True).wait_for(timeout=30000)
                assert (folder/'uploaded.bin').read_bytes()==payload
                checks.append('Chunked upload arrived byte-for-byte over the data channel')
                row=client.locator('li').filter(has=client.locator('button.rd-open').filter(has_text='source.bin'))
                async with client.expect_download(timeout=30000) as pending:
                    await row.get_by_role('button',name='Download',exact=True).click()
                download=await pending.value;target=folder/'downloaded.bin';await download.save_as(target)
                assert target.read_bytes()==payload
                checks.append('Streaming browser download matched the source bytes')
                error=await client.evaluate("async()=>{try{await rpc('mkdir',{path:'/ReadOnly/blocked'});return ''}catch(e){return e.message}}")
                assert error and not (folder/'readonly/blocked').exists()
                checks.append('Read-only location rejected a forged write request')
                error=await client.evaluate("async()=>{try{await rpc('list',{path:'/../../outside'});return ''}catch(e){return e.message}}")
                assert error
                checks.append('Unshared traversal path was rejected')
                route=await client.locator('#route').inner_text()
                expected='TURN relay' if json.loads(config).get('relayOnly') else 'Direct connection'
                assert route==expected,(route,expected)
                checks.append('Actual ICE candidate route reported: '+route)
                assert not errors,errors
                await host_page.close();await client.get_by_text('The share is offline or the connection ended. Reconnect when the host is available.',exact=True).wait_for(timeout=10000)
                checks.append('Host shutdown ended the remote session')
                await browser.close()
        finally:
            if backend is not None:
                await stop_backend(backend)
            for process in [host,turn]:
                if process and process.returncode is None:
                    process.terminate()
                    try:await asyncio.wait_for(process.wait(),5)
                    except asyncio.TimeoutError:process.kill();await process.wait()
    print(json.dumps({'checks':checks,'passed':len(checks)},indent=2))
asyncio.run(run())
