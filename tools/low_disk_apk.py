"""Host-only workaround: prepare the six native merge inputs without copying
hundreds of MiB of debug symbols. The ordinary Gradle strip/package/sign tasks
still run. No SDK file is modified; all temporary hardlinks are removed.
Use the normal Flutter build on a host with sufficient free space.
"""
from pathlib import Path
import hashlib,json,os,shutil,subprocess,sys
project=Path(__file__).resolve().parents[1]
tools=Path(sys.argv[1]).resolve()
engine=(tools/'flutter-sdk/flutter/bin/internal/engine.version').read_text().strip()
merged=project/'build/app/intermediates/merged_native_libs/release/mergeReleaseNativeLibs/out/lib'
wrapper=project/'android/gradlew'
saved=wrapper.read_bytes()
def digest(file):
 h=hashlib.sha256()
 with file.open('rb')as stream:
  for part in iter(lambda:stream.read(1024*1024),b''):h.update(part)
 return h.hexdigest()
entries=[]
try:
 if merged.parent.parent.parent.exists():shutil.rmtree(merged.parent.parent.parent)
 for abi,package in [('arm64-v8a','arm64_v8a'),('armeabi-v7a','armeabi_v7a')]:
  candidates=list((tools/'gradle-home/caches').glob(f'*/transforms/*/transformed/{package}_release-1.0.0-{engine}/{abi}/libflutter.so'))
  if len(candidates)!=1:raise RuntimeError('Expected exactly one pinned Flutter native library for '+abi)
  sources={'libflutter.so':candidates[0],
   'libapp.so':project/f'build/app/intermediates/flutter/release/{abi}/app.so',
   'libcloudflared.so':project/f'android/app/src/main/jniLibs/{abi}/libcloudflared.so'}
  dest=merged/abi;dest.mkdir(parents=True)
  for name,source in sources.items():
   if not source.is_file():raise RuntimeError('Native compilation must finish before the low-disk retry: '+str(source))
   target=dest/name;os.link(source,target)
   entries.append({'source':str(source),'abi':abi,'file':name,'bytes':source.stat().st_size,'sha256':digest(source)})
 wrapper.write_bytes(saved.split(b'\n',1)[0]+b'\nset -- "$@" -x :app:mergeReleaseNativeLibs\n'+saved.split(b'\n',1)[1])
 result=subprocess.run([sys.executable,str(project/'tools/build_with_toolchain.py'),str(tools)],cwd=project)
 for entry in entries:
  if digest(Path(entry['source']))!=entry['sha256']:raise RuntimeError('A compiled native input changed during the retry; prepare fresh inputs and retry.')
 (project/'validation/low-disk-native-0.2.0.json').write_text(json.dumps({'entries':entries,'sdk_bytes_unchanged':True,'gradle_native_strip_package_sign':True,'build_exit_code':result.returncode},indent=2))
 if result.returncode:raise SystemExit(result.returncode)
finally:
 wrapper.write_bytes(saved)
 if merged.parent.parent.parent.exists():shutil.rmtree(merged.parent.parent.parent)
