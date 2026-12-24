"""Build this project with a recovered, pinned toolchain supplied as an argument."""
from pathlib import Path
from urllib.parse import urlparse
import os,shlex,subprocess,sys
project=Path(__file__).resolve().parents[1]
tools=Path(sys.argv[1]).resolve()
env=dict(os.environ,CI='true',BOT='true',FLUTTER_SUPPRESS_ANALYTICS='true',DART_SUPPRESS_ANALYTICS='true',FLUTTER_SKIP_UPDATE_CHECK='true')
env.update(FLUTTER_ROOT=str(tools/'flutter-sdk/flutter'),PUB_CACHE=str(tools/'pub-cache'),
 JAVA_HOME=str(tools/'jdk/jdk-17.0.20+8'),ANDROID_HOME=str(tools/'android-sdk'),
 ANDROID_SDK_ROOT=str(tools/'android-sdk'),GRADLE_USER_HOME=str(tools/'gradle-home'))
env['PATH']=env['JAVA_HOME']+'/bin:'+env['FLUTTER_ROOT']+'/bin:'+env['PATH']
trust=tools/'validation/build-cacerts'
options=['-Djavax.net.ssl.trustStore='+str(trust if trust.exists() else Path('/etc/ssl/certs/java/cacerts'))]
proxy=urlparse(env.get('HTTPS_PROXY') or env.get('https_proxy') or '')
if proxy.hostname:
 for protocol in ['http','https']:
  options += [f'-D{protocol}.proxyHost={proxy.hostname}',f'-D{protocol}.proxyPort={proxy.port or 80}']
  if proxy.username:options += [f'-D{protocol}.proxyUser={proxy.username}']
  if proxy.password:options += [f'-D{protocol}.proxyPassword={proxy.password}']
env['GRADLE_OPTS']=shlex.join(options)
args=sys.argv[2:] or ['build','apk','--release','--no-pub','--target-platform','android-arm,android-arm64']
subprocess.run([str(tools/'flutter-sdk/flutter/bin/flutter'),'--no-version-check',*args],cwd=project,env=env,check=True)
