import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp_server_app/main.dart';
import 'package:ftp_server_app/server_state.dart';
import 'package:ftp_server_app/core/storage.dart';
import 'package:ftp_server_app/platform/device_bridge.dart';

void main() {
  testWidgets('Render phone and desktop previews', (tester) async {
    await tester.runAsync(() async {
      final font = FontLoader('Roboto')
        ..addFont(
          File(
            '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
          ).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then((b) => ByteData.sublistView(b)),
        );
      await icons.load();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceBridge.channel, (call) async => null);
    final state = ServerState()
      ..loaded = true
      ..addresses = ['192.168.1.10'];
    state.shares.addAll([
      Share(
        id: 'one',
        name: 'Documents',
        label: 'Internal storage / Documents',
        location: '.',
        storage: DiskStorage('.'),
      ),
      Share(
        id: 'two',
        name: 'Camera',
        label: 'Internal storage / DCIM / Camera',
        location: '.',
        storage: DiskStorage('.'),
        readOnly: true,
      ),
    ]);
    for (final size in [const Size(390, 844), const Size(1180, 820)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      state.theme = 'light';
      state.webAccess = 'local';
      state.routerForwardFtp = false;
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: FtpApp(state: state),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> capture(String name) async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final rgba = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final offset =
              ((image.height - 1) * image.width + image.width ~/ 2) * 4;
          expect(
            rgba!.buffer.asUint8List().sublist(offset, offset + 4),
            state.theme == 'dark' ? [21, 18, 37, 255] : [246, 242, 255, 255],
            reason:
                'The navigation inset must be painted, even with transparent system bars',
          );
          await Directory('build/previews').create(recursive: true);
          await File(
            'build/previews/${size.width.toInt()}-$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        expect(tester.takeException(), isNull);
      }

      await capture('main');
      await tester.scrollUntilVisible(
        find.text('Router'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Router'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Router'));
      await tester.pumpAndSettle();
      await capture('modes');
      await tester.ensureVisible(find.text('Forward FTP as well'));
      await tester.pumpAndSettle();
      final toggle = find.descendant(
        of: find
            .ancestor(
              of: find.text('Forward FTP as well'),
              matching: find.byType(Row),
            )
            .first,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await capture('switch-light');
      state.theme = 'dark';
      state.notifyListeners();
      await tester.pumpAndSettle();
      await capture('switch-dark');
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await capture('themes');
      await tester.tap(find.text('System').last);
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
}
