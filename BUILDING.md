# Build RakkoDock 0.2.5+9

Use Flutter 3.47.1 and JDK 17 for Android. Run `flutter pub get` once before using offline commands. For Android builds, see [SIGNING.md](SIGNING.md). This repository includes a blank configuration template. Keep all keystores and local credentials private. The Linux cross-build commands below assume a separately restored private toolchain. On a Windows workstation with the Flutter desktop toolchain, use `flutter build windows --release`.

Use these commands from the project directory after activating the toolchain. For Windows preview builds, add the toolchain’s cmake and ninja directory to PATH.

The embedded web client lives in web/. Run these commands to bundle and validate it before building the apps.

```sh
python3 tools/embed_web.py
python3 tools/embed_web.py --check
node --check web/app.js
flutter pub get --offline
flutter analyze --no-pub
flutter test --no-pub
python3 tools/protocol_test.py
flutter build apk --release --no-pub --no-tree-shake-icons --target-platform android-arm,android-arm64
flutter assemble --output=build/windows_assets -dTargetPlatform=windows-x64 -dBuildMode=debug debug_bundle_windows-x64_assets
python3 tools/build_windows_preview.py ../toolchain ../windows-output build/windows_assets/flutter_assets
python3 tools/package_msi.py ../windows-output/bundle ../deliverables
```

For the first dependency restore, omit the offline flag if the package cache has not been populated. Android release builds require your private signing configuration. The Windows x64 installer uses an unsigned preview runner and the matching Flutter debug engine. For a native Windows release, use MSVC with Flutter on Windows. Microsoft Edge WebView2 Runtime supports the separate WebRTC host.

## WebRTC browser tests

These tests start a temporary local copy of [RakkoDock-Backend](https://github.com/Sentinel-Android/RakkoDock-Backend) on a random loopback port. Use Java 21, Python 3.10 or newer with Playwright, and Chromium. The peer test also needs Dart and the app dependencies from Flutter. No hosted service or production credentials are required.

Build the backend JAR in a sibling `RakkoDock-Backend` checkout using the [build instructions](https://github.com/Sentinel-Android/RakkoDock-Backend#get-the-source-and-build-the-jar). If the JAR is elsewhere, set `RAKKODOCK_BACKEND_JAR` to its absolute path. Set `FTP_TEST_CHROMIUM` to the Chromium or Chrome executable. Run both scripts from the RakkoDock app root.

```sh
python3 tools/browser_client_test.py
python3 tools/peer_browser_test.py
```

The first script checks the hosted browser layout and streaming download using simulated file operations. The second checks a real local WebRTC data channel, transfers and permissions.
