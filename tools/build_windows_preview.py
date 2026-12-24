"""Build a Windows x64 preview using the matching Flutter debug engine and MinGW.
Use flutter build windows --release on Windows for an MSVC/AOT production build.
"""
from pathlib import Path
import os,re,shutil,subprocess,sys

def copy_file(source, target):
    if os.environ.get('FTP_BUILD_HARDLINKS') == '1':
        try:
            target = Path(target)
            if target.exists(): target.unlink()
            os.link(source, target)
            return str(target)
        except OSError:
            pass
    return shutil.copyfile(source, target)

project=Path(__file__).resolve().parents[1]
tools=Path(sys.argv[1]).resolve();output=Path(sys.argv[2]).resolve()
bundle=output/'bundle';bundle.mkdir(parents=True,exist_ok=True)
engine=tools/'flutter-sdk/flutter/bin/cache/artifacts/engine/windows-x64'
wrapper=engine/'cpp_client_wrapper';runner=project/'windows/runner'
compiler=tools/'host/usr/bin/x86_64-w64-mingw32-g++-posix'
windres=tools/'host/usr/bin/x86_64-w64-mingw32-windres'
version = re.search(r'^version: ([0-9]+)\.([0-9]+)\.([0-9]+)\+([0-9]+)$', (project/'pubspec.yaml').read_text(), re.M)
assert version, 'Expected a numeric application version'
major, minor, patch, build = version.groups()
definitions=['-DNOMINMAX','-DUNICODE','-D_UNICODE','-D_WIN32_WINNT=0x0A00','-DWINVER=0x0A00',
 f'-DFLUTTER_VERSION_MAJOR={major}',f'-DFLUTTER_VERSION_MINOR={minor}',f'-DFLUTTER_VERSION_PATCH={patch}',f'-DFLUTTER_VERSION_BUILD={build}',f'-DFLUTTER_VERSION="{major}.{minor}.{patch}+{build}"']
env=dict(os.environ);env['PATH']=str(tools/'host/usr/bin')+':'+env['PATH']
env['LD_LIBRARY_PATH']=str(tools/'host/usr/lib/x86_64-linux-gnu')+':'+env.get('LD_LIBRARY_PATH','')
subprocess.run([str(windres),'--preprocessor='+str(tools/'host/usr/bin/x86_64-w64-mingw32-gcc-posix'),
 '--preprocessor-arg=-E','--preprocessor-arg=-xc','--preprocessor-arg=-DRC_INVOKED',*definitions,
 '-I',str(runner),str(runner/'Runner.rc'),'-O','coff','-o',str(output/'runner.o')],check=True,env=env)
sources=[runner/name for name in ['main.cpp','flutter_window.cpp','ftp_bridge.cpp','peer_webview.cpp','utils.cpp','win32_window.cpp']]
sources += [wrapper/name for name in ['core_implementations.cc','standard_codec.cc','flutter_engine.cc','flutter_view_controller.cc']]
sources += [project/'windows/flutter/generated_plugin_registrant.cc']
subprocess.run([str(compiler),'-std=c++17','-O2','-mwindows','-municode','-static-libgcc','-static-libstdc++',
 *definitions,'-I'+str(project/'windows'),'-I'+str(engine),'-I'+str(wrapper/'include'),*map(str,sources),str(output/'runner.o'),
 str(engine/'flutter_windows.dll.lib'),'-ldwmapi','-lole32','-loleaut32','-lshell32','-ladvapi32','-luuid','-lcrypt32','-liphlpapi','-lws2_32',
 '-o',str(bundle/'RakkoDock.exe')],check=True,env=env)
copy_file(engine/'flutter_windows.dll',bundle/'flutter_windows.dll')
copy_file(project/'windows/third_party/webview2/WebView2Loader.dll',bundle/'WebView2Loader.dll')
copy_file(project/'windows/third_party/webview2/LICENSE.txt',bundle/'WebView2-LICENSE.txt')
copy_file(project/'third_party/cloudflared/windows/cloudflared.exe',bundle/'cloudflared.exe')
(bundle/'data').mkdir(exist_ok=True)
copy_file(engine/'icudtl.dat',bundle/'data/icudtl.dat')
shutil.copytree(Path(sys.argv[3]).resolve(),bundle/'data/flutter_assets',dirs_exist_ok=True,copy_function=copy_file)
for dll in (tools/'host/usr').rglob('libwinpthread-1.dll'):
 copy_file(dll,bundle/dll.name);break
(bundle/'licenses').mkdir(exist_ok=True)
for name in ['LICENSE.windows_flutter.md','LICENSE.artifacts.md','LICENSE.client_wrapper_archive.md']:
 copy_file(engine/name,bundle/'licenses'/name)
for name in ['README.md','QUICK-START.md','SETUP.md','THIRD_PARTY_NOTICES.md','LICENSE']:
 if (project/name).exists():copy_file(project/name,bundle/name)
for notice in (project/'licenses').glob('*'):
 copy_file(notice,bundle/'licenses'/notice.name)
print(bundle)
