"""Exercise real FTP/HTTP sockets using Python's independent standard clients."""
import concurrent.futures
import ftplib
import http.cookiejar
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import urllib.request
import urllib.error
import time

checks = 0
def check(value, message):
    global checks
    assert value, message
    checks += 1
def denied(action, message):
    try: action()
    except ftplib.error_perm: check(True, message)
    else: raise AssertionError(message)

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    rw, ro, outside = [root / p for p in ['documents', 'photos', 'private']]
    for p in [rw, ro, outside]: p.mkdir()
    (rw / 'hello.txt').write_bytes(b'Hello from FTP\r\n')
    (ro / 'photo.txt').write_bytes(b'photo')
    (outside / 'secret.txt').write_bytes(b'not shared')
    (rw / 'escape').symlink_to(outside, target_is_directory=True)
    (rw / 'secret-link.txt').symlink_to(outside / 'secret.txt')
    config = root / 'config.json'
    config.write_text(json.dumps({'shares': [
        {'name':'Documents','path':str(rw)},
        {'name':'Photos','path':str(ro),'readOnly':True}]}))
    process = subprocess.Popen(['dart','run','tools/serve.dart',str(config)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    try:
        line = process.stdout.readline()
        if not line: raise RuntimeError(process.stderr.read())
        ports = json.loads(line)
        def connect():
            ftp = ftplib.FTP(); ftp.connect('127.0.0.1',ports['ftp'],timeout=10);ftp.login('testuser','test-password');return ftp
        ftp = ftplib.FTP();ftp.connect('127.0.0.1',ports['ftp'],timeout=10)
        denied(lambda:ftp.nlst(),'unauthenticated listings blocked')
        denied(lambda:ftp.login('testuser','wrong'),'invalid login blocked')
        ftp.login('testuser','test-password')
        check(set(ftp.nlst())=={'Documents','Photos'},'only selected roots visible')
        check(ftp.pwd()=='/','virtual root is current directory')
        check('UTF8' in ftp.sendcmd('FEAT'),'features advertised')
        denied(lambda:ftp.cwd('../private'),'cannot traverse above virtual root')
        denied(lambda:ftp.retrbinary('RETR /Documents/escape/secret.txt',lambda x:None),'directory symlink escape blocked')
        denied(lambda:ftp.retrbinary('RETR /Documents/secret-link.txt',lambda x:None),'file symlink escape blocked')
        denied(lambda:ftp.storbinary('STOR /Documents/escape/created.txt',io.BytesIO(b'x')),'symlink write escape blocked')
        check(not (outside/'created.txt').exists(),'outside folder unmodified')
        ftp.cwd('/Documents')
        check(ftp.pwd()=='/Documents','working folder exposed as virtual path')
        check('escape' not in ftp.nlst(),'escaped links not listed')
        data = os.urandom(3*1024*1024+137)
        ftp.storbinary('STOR large.bin',io.BytesIO(data))
        check((rw/'large.bin').read_bytes()==data,'large upload is byte exact')
        received=io.BytesIO();ftp.retrbinary('RETR large.bin',received.write)
        check(received.getvalue()==data,'large download is byte exact')
        check(ftp.size('large.bin')==len(data),'SIZE is correct')
        ftp.storbinary('STOR 日本語 résumé.txt',io.BytesIO(b'unicode file'))
        check('日本語 résumé.txt' in ftp.nlst(),'UTF-8 names retained')
        check(any(name=='large.bin' and facts['type']=='file' for name,facts in ftp.mlsd()),'machine listings work')
        ftp.rename('日本語 résumé.txt','renamed.txt');check((rw/'renamed.txt').exists(),'rename works')
        ftp.storbinary('APPE renamed.txt',io.BytesIO(b' appended'))
        check((rw/'renamed.txt').read_bytes()==b'unicode file appended','append works')
        received=io.BytesIO();ftp.retrbinary('RETR large.bin',received.write,rest=1001)
        check(received.getvalue()==data[1001:],'download resumes at exact offset')
        ftp.storbinary('STOR resumed.txt',io.BytesIO(b'abcdefghij'))
        ftp.storbinary('STOR resumed.txt',io.BytesIO(b'XY'),rest=4)
        check((rw/'resumed.txt').read_bytes()==b'abcdXYghij','upload resumes without append or truncation')
        ftp.mkd('folder');ftp.rename('resumed.txt','folder/moved.txt')
        denied(lambda:ftp.rmd('folder'),'nonempty folder is not recursively deleted')
        ftp.delete('folder/moved.txt');ftp.rmd('folder');check(not (rw/'folder').exists(),'empty directory delete works')
        for action in [lambda:ftp.storbinary('STOR /Photos/x',io.BytesIO(b'x')),lambda:ftp.delete('/Photos/photo.txt'),
                       lambda:ftp.mkd('/Photos/new'),lambda:ftp.rename('/Photos/photo.txt','/Photos/changed.txt'),
                       lambda:ftp.rename('/Documents/renamed.txt','/Photos/renamed.txt')]: denied(action,'read-only operation blocked')
        denied(lambda:ftp.rmd('/Documents'),'shared root cannot be deleted')
        denied(lambda:ftp.storbinary('STOR /file.txt',io.BytesIO(b'x')),'virtual root cannot accept files')
        denied(lambda:ftp.sendcmd('PORT 127,0,0,2,200,1'),'third-party active target blocked')
        denied(lambda:ftp.sendcmd('PORT 127,0,0,1,0,22'),'privileged active port blocked')
        ftp.set_pasv(False);received=io.BytesIO();ftp.retrbinary('RETR hello.txt',received.write)
        check(received.getvalue()==b'Hello from FTP\r\n','active FTP works with same peer')
        ftp.set_pasv(True)
        ftp.sendcmd('EPSV ALL');check(ftp.sendcmd('EPSV').startswith('229'),'EPSV supported')
        denied(lambda:ftp.sendcmd('PASV'),'EPSV ALL enforced')
        ftp.quit()
        def parallel(index):
            f=connect();f.cwd('/Documents');f.storbinary(f'STOR parallel-{index}.bin',io.BytesIO(data[:65537]));f.quit();return True
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            check(all(pool.map(parallel,range(4))),'simultaneous transfers have isolated sessions')

        base=f'http://127.0.0.1:{ports["web"]}'
        jar=http.cookiejar.CookieJar();browser=urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
        def request(path,method='GET',body=None,headers=None,opener=browser):
            raw=json.dumps(body).encode() if isinstance(body,dict) else body
            req=urllib.request.Request(base+path,data=raw,method=method,headers=headers or {})
            try:
                response=opener.open(req,timeout=10);return response.status,response.headers,response.read()
            except urllib.error.HTTPError as e:return e.code,e.headers,e.read()
        check(request('/')[0]==200,'browser app loads')
        check(b'RakkoDock' in request('/')[2],'web HTML is delivered')
        check(request('/logo.png')[2].startswith(b'\x89PNG'),'browser icon delivered')
        for asset in ['app.js','style.css','index.html','logo.png']:
            served=request('/' if asset=='index.html' else '/'+asset)[2]
            check(served==(Path('web')/asset).read_bytes(), asset+' matches source')
        check(request('/app.js')[0]==200,'web JavaScript delivered')
        check(request('/style.css')[0]==200,'web stylesheet delivered')
        check(request('/api/list')[0]==401,'browser files require login')
        check(request('/api/login','POST',{'username':'testuser','password':'test-password'})[0]==403,'login needs anti-CSRF header')
        action={'X-FTP-Action':'1','Content-Type':'application/json'}
        check(request('/api/login','POST',{'username':'testuser','password':'wrong'},action)[0]==401,'browser bad password rejected')
        check(request('/api/login','POST',{'username':'testuser','password':'test-password'},action)[0]==200,'browser authentication succeeds')
        cookie=next(iter(jar));check(cookie.has_nonstandard_attr('HttpOnly'),'browser session is HTTP-only')
        code,headers,body=request('/api/list');check(code==200 and len(json.loads(body)['entries'])==2,'browser lists selected roots')
        check({item['name']:item['writable'] for item in json.loads(body)['entries']}=={'Documents':True,'Photos':False},'root permission badges match shared areas')
        check(json.loads(request('/api/list?path=/Photos')[2])['writable']==False,'browser reflects read-only mode')
        code,headers,body=request('/api/download?path=/Documents/hello.txt')
        check(body==b'Hello from FTP\r\n','browser download byte exact')
        check(headers.get('Content-Disposition','').startswith('attachment;'),'downloads cannot execute as same-origin HTML')
        check(headers.get('X-Content-Type-Options')=='nosniff','content sniffing disabled')
        check(request('/api/upload?path=/Documents/web.bin','PUT',data,action)[0]==200,'browser upload works')
        check((rw/'web.bin').read_bytes()==data,'browser upload byte exact')
        pieces=[data[:1000000],data[1000000:2000000],data[2000000:]]
        offset=0
        for index,piece in enumerate(pieces):
            result=request(f'/api/upload?path=/Documents/chunked.bin&offset={offset}&total={len(data)}','PUT',piece,action)
            check(result[0]==200,'chunk upload succeeds')
            progress=json.loads(result[2]);offset+=len(piece)
            check(progress['nextOffset']==offset,'chunk offset is byte exact')
            check(progress['complete']==(index==len(pieces)-1),'completion is reported only on final chunk')
        check((rw/'chunked.bin').read_bytes()==data,'chunked upload is byte exact')
        check(request(f'/api/upload?path=/Documents/chunked.bin&offset=10&total={len(data)}','PUT',b'x',action)[0]==409,'stale upload offset is rejected')
        check(request('/api/upload?path=/Photos/chunk.bin&offset=0&total=1','PUT',b'x',action)[0]==403,'chunked writes respect read-only access')
        check(request('/api/upload?path=/Documents/zero.bin&offset=0&total=0','PUT',b'',action)[0]==200,'empty file uploads through chunk endpoint')
        check((rw/'zero.bin').stat().st_size==0,'empty upload creates an empty file')

        check(request('/api/upload?path=/Photos/x','PUT',b'x',action)[0]==403,'browser cannot write read-only location')
        check(request('/api/download?path=/Documents/escape/secret.txt')[0]==403,'browser link escape blocked')
        check(request('/api/upload?path=/Documents/secret-link.txt','PUT',b'x',action)[0]==403,'browser symlink overwrite blocked')
        check(request('/api/mkdir?path=/Documents/web-folder','POST',b'',action)[0]==200,'browser mkdir works')
        check(request('/api/rename?path=/Documents/web.bin','POST',{'to':'/Documents/web-folder/renamed.bin'},action)[0]==200,'browser rename works')
        check(request('/api/delete?path=/Documents/web-folder','POST',b'',action)[0]!=200,'browser cannot recursively delete nonempty folder')
        check(request('/api/delete?path=/Documents/web-folder/renamed.bin','POST',b'',action)[0]==200,'browser delete file works')
        check(request('/api/delete?path=/Documents/web-folder','POST',b'',action)[0]==200,'browser delete empty folder works')
        evil={**action,'Origin':'https://other.example'}
        check(request('/api/mkdir?path=/Documents/evil','POST',b'',evil)[0]==403,'cross-origin write rejected')
        check(request('/api/list',headers={'Host':'attacker.example'})[0]==421,'unconfigured hostname blocked')
        check(request('/.well-known/ftp-server-instance',headers={'Host':'files.example.test'})[0]==200,'configured custom domain accepted')
        check(json.loads(request('/.well-known/ftp-server-instance')[2])['instance']==ports['instance'],'domain proof identifies this exact server')
        check(request('/api/logout','POST',b'',action)[0]==200,'browser logout succeeds')
        check(request('/api/list')[0]==401,'logout invalidates browser session')
        check((outside/'secret.txt').read_bytes()==b'not shared','private file remained unchanged')
        open_ftp=connect();open_ftp.sendcmd('PASV')
        process.stdin.write('stop\n');process.stdin.flush();process.wait(timeout=15)
        check(process.returncode==0,'server stops with idle passive data connection: '+process.stderr.read() if process.returncode else 'server stops with idle passive data connection')
        check(open_ftp.sock.recv(1)==b'','stop closes active FTP clients')
        stderr=process.stderr.read()
        check('Unhandled exception' not in stderr,'no unhandled asynchronous exceptions')
        print(json.dumps({'checks':checks,'result':'passed','ftp_client':'Python ftplib','http_client':'urllib','payload_bytes':len(data)},indent=2))
    finally:
        if process.poll() is None:process.kill();process.wait()
