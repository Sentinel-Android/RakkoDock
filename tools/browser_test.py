"""End-to-end checks in Chromium against the actual file-manager HTTP server."""
import json,subprocess,tempfile,os
from pathlib import Path
from playwright.sync_api import sync_playwright,expect

checks=0
def check(value,message):
    global checks
    assert value,message
    checks+=1

with tempfile.TemporaryDirectory() as temporary:
    root=Path(temporary);rw=root/'Documents';ro=root/'Photos';rw.mkdir();ro.mkdir()
    (rw/'hello.txt').write_text('Browser download works.\n')
    unsafe='<img src=x onerror=alert(1)>.txt';(rw/unsafe).write_text('A name, not markup.')
    (ro/'photo.txt').write_text('Read only')
    config=root/'config.json';config.write_text(json.dumps({'shares':[{'name':'Documents','path':str(rw)},
      {'name':'Photos','path':str(ro),'readOnly':True}]}))
    process=subprocess.Popen(['dart','run','tools/serve.dart',str(config)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    try:
        ports=json.loads(process.stdout.readline());base=f'http://127.0.0.1:{ports["web"]}'
        with sync_playwright() as p:
            browser=p.chromium.launch(executable_path=os.environ.get('FTP_TEST_CHROMIUM'),headless=True,args=['--no-sandbox'])
            context=browser.new_context(viewport={'width':1200,'height':860},accept_downloads=True)
            page=context.new_page();errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
            page.goto(base);expect(page.locator('#login')).to_be_visible();check(True,'login is shown before files')
            page.locator('#username').fill('testuser');page.locator('#password').fill('test-password')
            page.get_by_role('button',name='Sign in',exact=True).click();expect(page.locator('#files')).to_be_visible()
            check(True,'browser sign-in succeeds');check(page.locator('#password').input_value()=='','password cleared after login')
            expect(page.get_by_role('button',name='Documents',exact=False)).to_be_visible()
            check(page.locator('#upload-label').is_hidden(),'no uploads at virtual root')
            page.get_by_role('button',name='Documents',exact=False).click();expect(page.locator('#access')).to_have_text('Read / write')
            check(page.locator('#upload-label').is_visible(),'writable folder exposes upload')
            expect(page.get_by_text(unsafe,exact=False)).to_be_visible();check(page.locator('[data-rd-list] img').count()==0,'file name is rendered as text')
            with page.expect_download() as download_info:
                page.get_by_role('listitem').filter(has_text='hello.txt').get_by_role('link',name='Download').click()
            download=download_info.value;download.save_as(root/'download.txt')
            check((root/'download.txt').read_bytes()==(rw/'hello.txt').read_bytes(),'browser download is byte exact')
            page.locator('#upload').set_input_files({'name':'browser-test.txt','mimeType':'text/plain','buffer':b'Browser upload works.'})
            expect(page.get_by_text('browser-test.txt',exact=False)).to_be_visible()
            check((rw/'browser-test.txt').read_bytes()==b'Browser upload works.','browser upload is byte exact')
            page.get_by_role('listitem').filter(has_text='browser-test.txt').get_by_role('button',name='Rename').click()
            page.locator('dialog input').fill('renamed-browser.txt')
            page.get_by_role('dialog').get_by_role('button',name='Rename',exact=True).click()
            expect(page.get_by_text('renamed-browser.txt',exact=False)).to_be_visible()
            check((rw/'renamed-browser.txt').exists(),'rename through browser works')
            page.get_by_role('button',name='New folder',exact=True).click()
            page.locator('dialog input').fill('Browser folder')
            page.get_by_role('dialog').get_by_role('button',name='Create folder',exact=True).click()
            expect(page.get_by_text('Browser folder',exact=False)).to_be_visible()
            check((rw/'Browser folder').is_dir(),'new folder through browser works')
            page.get_by_role('listitem').filter(has_text='renamed-browser.txt').get_by_role('button',name='Delete').click()
            page.get_by_role('dialog').get_by_role('button',name='Delete',exact=True).click()
            expect(page.get_by_text('renamed-browser.txt',exact=False)).to_have_count(0)
            check(not (rw/'renamed-browser.txt').exists(),'delete through browser works')
            out=Path('build/previews');out.mkdir(parents=True,exist_ok=True)
            page.screenshot(path=str(out/'web-desktop.png'),full_page=True)
            page.set_viewport_size({'width':390,'height':844});page.screenshot(path=str(out/'web-phone.png'),full_page=True)
            check(page.evaluate('document.documentElement.scrollWidth <= innerWidth'),'mobile page has no horizontal overflow')
            page.get_by_role('button',name='Shared locations',exact=True).click()
            page.get_by_role('button',name='Photos',exact=False).click();expect(page.locator('#access')).to_have_text('Read only')
            check(page.locator('#upload-label').is_hidden() and page.locator('#mkdir').is_hidden(),'read-only browser controls hidden')
            page.get_by_role('button',name='Sign out',exact=True).click();expect(page.locator('#login')).to_be_visible()
            check(True,'browser logout succeeds');check(not errors,'no JavaScript errors: '+str(errors))
            browser.close()
        process.stdin.write('stop\n');process.stdin.flush();process.wait(timeout=15)
        check(process.returncode==0,'web server shuts down after browser use')
        print(json.dumps({'checks':checks,'result':'passed','browser':'Chromium'},indent=2))
    finally:
        if process.poll() is None:process.kill();process.wait()
