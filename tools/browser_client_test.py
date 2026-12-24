"""Test browser rendering and service-worker streaming without an ICE network."""
import asyncio,base64,json,os,tempfile
from pathlib import Path
from playwright.async_api import async_playwright
PROJECT=Path(__file__).resolve().parents[1]
async def main():
 backend=await asyncio.create_subprocess_exec('node','tools/peer_backend_fixture.mjs',cwd=PROJECT,stdout=asyncio.subprocess.PIPE)
 try:
  base=json.loads(await backend.stdout.readline())['backend']
  async with async_playwright() as pw:
   browser=await pw.chromium.launch(executable_path=os.environ['FTP_TEST_CHROMIUM'],headless=True,args=['--no-sandbox','--disable-dev-shm-usage'])
   page=await browser.new_page(accept_downloads=True);errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
   await page.goto(base)
   data=bytes(range(256))*1024
   await page.evaluate('''encoded=>{window.fixture=Uint8Array.from(atob(encoded),c=>c.charCodeAt(0));window.offset=0;
    rpc=async(op,args={})=>{if(op==='list')return {path:'/Docs',writable:false,entries:[{name:'sample.bin',directory:false,size:fixture.length}],nextOffset:null};if(op==='download'){window.offset=0;return {handle:'test',size:fixture.length,name:'sample.bin'}};if(op==='read'){const part=fixture.slice(offset,offset+16384);offset+=part.length;return {data:btoa(String.fromCharCode(...part)),done:part.length===0}};return {ok:true}};
   }''',base64.b64encode(data).decode())
   await page.evaluate("()=>load('/Docs')")
   async with page.expect_download(timeout=20000) as result:
    await page.get_by_role('button',name='Download',exact=True).click()
   download=await result.value
   with tempfile.TemporaryDirectory() as tmp:
    target=Path(tmp)/'sample.bin'
    try:await download.save_as(target)
    except Exception:
     print('DOWNLOAD_STATE',await page.evaluate("()=>({offset:window.offset,controlled:!!navigator.serviceWorker.controller,message:document.getElementById('message').textContent})"),flush=True)
     raise
    assert target.read_bytes()==data
   assert not errors,errors
   for width,height in [(390,844),(1180,820)]:
    await page.set_viewport_size({'width':width,'height':height});assert await page.evaluate('document.documentElement.scrollWidth<=innerWidth')
   await browser.close()
   print(json.dumps({'streaming_download_byte_exact':True,'responsive_layouts':2,'browser_errors':errors,'transport':'RPC stub; ICE transport not claimed'},indent=2))
 finally:
  backend.terminate();await backend.wait()
asyncio.run(main())
