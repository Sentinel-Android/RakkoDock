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
