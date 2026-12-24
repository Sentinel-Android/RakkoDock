import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp_server_app/branding.dart';
import 'package:ftp_server_app/main.dart';
import 'package:ftp_server_app/server_state.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const links = MethodChannel('dev.aditusan/brand');
  const control = MethodChannel('dev.aditusan.ftp/platform');
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    for (final family in ['Roboto', 'Segoe UI', 'MaterialIcons']) {
      final asset = family == 'MaterialIcons'
          ? 'MaterialIcons-Regular.otf'
          : 'Roboto-Regular.ttf';
      final file = File('$root/bin/cache/artifacts/material_fonts/$asset');
      if (await file.exists()) {
        final data = await file.readAsBytes();
        await (FontLoader(
          family,
        )..addFont(Future.value(ByteData.view(data.buffer)))).load();
      }
    }
  });
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final mode in Brightness.values) {
      testWidgets(
        'Launch, Settings and app links on ${platform.name} ${mode.name}',
        (t) async {
          final mobile = platform == TargetPlatform.android;
          debugDefaultTargetPlatformOverride = platform;
          t.view.physicalSize = mobile
              ? const Size(412, 940)
              : const Size(1120, 920);
          t.view.devicePixelRatio = 1;
          addTearDown(() {
            t.view.resetPhysicalSize();
            t.view.resetDevicePixelRatio();
            debugDefaultTargetPlatformOverride = null;
            binding.defaultBinaryMessenger.setMockMethodCallHandler(
              links,
              null,
            );
            binding.defaultBinaryMessenger.setMockMethodCallHandler(
              control,
              null,
            );
          });
          final visits = <String>[];
          binding.defaultBinaryMessenger.setMockMethodCallHandler(links, (
            c,
          ) async {
            expect(c.method, 'open');
            visits.add(c.arguments as String);
            return true;
          });
          binding.defaultBinaryMessenger.setMockMethodCallHandler(control, (
            c,
          ) async {
            if (c.method == 'getThemeMode') return mode.name;
            if (c.method == 'getState')
              return {
                'status': 'idle',
                'deviceName': 'Computer',
                'session': 1,
                'audio': {'devices': []},
                'media': {'devices': []},
              };
            if (c.method == 'rfcommGetState')
              return {'status': 'idle', 'devices': []};
            return null;
          });
          final key = GlobalKey();
          final state = ServerState()
            ..loaded = true
            ..theme = mode.name;
          final app = FtpApp(state: state, showLaunch: true);
          await t.pumpWidget(RepaintBoundary(key: key, child: app));
          await t.pump();
          final theme = Theme.of(t.element(find.byType(BrandLaunch)));
          expect(theme.brightness, mode);
          expect(
            theme.scaffoldBackgroundColor,
            mode == Brightness.light
                ? const Color(0xFFF6F2FF)
                : const Color(0xFF151225),
          );
          expect(
            theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
            mode == Brightness.light
                ? const Color(0xFF7940D9)
                : const Color(0xFFBC9AFF),
          );
          expect(find.text(appName), findsOneWidget);
          Future<void> frame(String tag) async {
            await t.runAsync(() async {
              for (final image in t.widgetList<Image>(find.byType(Image))) {
                await precacheImage(image.image, key.currentContext!);
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
            });
            await t.pump();
            await t.pump(const Duration(milliseconds: 16));
            expect(t.takeException(), isNull);
            if (Platform.environment['BRAND_PREVIEWS'] == '1') {
              await t.runAsync(() async {
                final boundary =
                    key.currentContext!.findRenderObject()
                        as RenderRepaintBoundary;
                final img = await boundary.toImage(pixelRatio: 1.5);
                final bytes = await img.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final directory = Directory('build/branding')
                  ..createSync(recursive: true);
                File(
                  '${directory.path}/${platform.name}-${mode.name}-$tag.png',
                ).writeAsBytesSync(bytes!.buffer.asUint8List());
                img.dispose();
              });
            }
          }

          double opacity(Type child) => t
              .widget<Opacity>(
                find
                    .ancestor(
                      of: find.byType(child),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity;
          expect(opacity(BrandLogo), 1);
          await frame('logo');
          expect(
            t
                .widget<RawImage>(
                  find.descendant(
                    of: find.byType(BrandLogo),
                    matching: find.byType(RawImage),
                  ),
                )
                .image,
            isNotNull,
          );
          await t.pump(const Duration(milliseconds: 1480));
          expect(opacity(StudioMark), 1);
          expect(opacity(BrandLogo), 0);
          await frame('studio');
          expect(
            t
                .widget<RawImage>(
                  find.descendant(
                    of: find.byType(StudioMark),
                    matching: find.byType(RawImage),
                  ),
                )
                .image,
            isNotNull,
          );
          await t.pump(const Duration(milliseconds: 800));
          await t.pump();
          expect(find.byType(BrandLaunch), findsOneWidget);
          expect(find.byType(BrandTitle), findsOneWidget);
          expect(find.byType(StudioMark), findsNothing);
          await t.tap(find.byTooltip('Settings'));
          await t.pumpAndSettle();
          await frame('settings');
          expect(find.byType(BrandHeader), findsOneWidget);
          expect(find.text('Downloads'), findsOneWidget);
          final phone = find.text('Google Play'),
              pc = find.text('Microsoft Store');
          expect(t.getTopLeft(phone).dy < t.getTopLeft(pc).dy, mobile);
          final linksToTest = [
            find.text('rakkodock.aditusan.dev'),
            find.text('GitHub repository'),
            phone,
            pc,
            find.byType(BrandFooter),
          ];
          for (final target in linksToTest) {
            await t.ensureVisible(target);
            await t.pumpAndSettle();
            await t.tap(target);
            await t.pump();
          }
          expect(visits, [
            appSite,
            repository,
            playStore,
            windowsStore,
            studioSite,
          ]);
          expect(repository, 'https://github.com/Sentinel-Android/RakkoDock');
          expect(
            playStore,
            'https://play.google.com/store/apps/details?id=dev.aditusan.ftp',
          );
          expect(appSite, 'https://rakkodock.aditusan.dev/');
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
          await t.pump();
          state.dispose();
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }
  }
  testWidgets('Small screen, skip and warm rebuild', (t) async {
    t.view.physicalSize = const Size(320, 480);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    Widget app(Brightness b) => MaterialApp(
      theme: brandTheme(b),
      home: const BrandLaunch(child: Scaffold(body: ListViewHolder())),
    );
    await t.pumpWidget(app(Brightness.light));
    await t.tapAt(const Offset(20, 100));
    await t.pumpAndSettle();
    expect(find.byType(BrandHeader), findsOneWidget);
    await t.pumpWidget(app(Brightness.dark));
    await t.pumpAndSettle();
    expect(find.byType(BrandHeader), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

class ListViewHolder extends StatelessWidget {
  const ListViewHolder({super.key});
  @override
  Widget build(BuildContext context) => ListView(
    children: const [BrandHeader(), BrandDownloads(), BrandFooter()],
  );
}
