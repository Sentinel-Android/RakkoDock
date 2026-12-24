# Third-party notices

This app uses Flutter and Dart, and the Dart `path` package, under their BSD-style
licenses. The Windows window/runner scaffolding derives from Flutter's Windows
template. See the accompanying Flutter and path license files. Windows preview
bundles retain the matching Flutter engine, artifacts and C++ wrapper notices.

The FTP protocol implementation and file manager in this project do not use the
similarly named `ftp_server` package. No LocalStack, AWS Outposts, controller,
emulator or speaker-sharing implementation is included.

Cloudflare cloudflared 2026.12.2 is bundled under Apache-2.0. The Android build
includes the documented resolver integration. Its Apache license and dependency
notices are retained in licenses/ and exposed through the app licence page.
See third_party/cloudflared/NOTICE.txt and ARCHIVES.json.

Microsoft WebView2 SDK 1.0.4402.50 supplies the Windows header and redistributable
loader. Its LICENSE and NOTICE are included in licenses/ and the source SDK
directory. EventToken.h comes from Microsoft's win32metadata Windows SDK headers.
The application uses the installed Windows WebView2 Runtime and Android System
WebView for its WebRTC host engine. The backend uses ws under the MIT licence;
its package metadata and lockfile are in backend/. XML parsing uses the Dart xml
package, whose licence is included by Flutter's package licence aggregation.
