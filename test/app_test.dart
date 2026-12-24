import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp_server_app/main.dart';
import 'package:ftp_server_app/server_state.dart';
import 'package:ftp_server_app/core/storage.dart';
import 'package:ftp_server_app/platform/device_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('ftp-ui-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceBridge.channel, (call) async {
          if (call.method == 'pickFolder')
            return {
              'location': folder.path,
              'label': folder.path,
              'name': 'Documents',
              'writable': true,
            };
          if (call.method == 'getAddresses') return ['192.168.1.10'];
          return null;
        });
  });
  tearDown(() async {
    await folder.delete(recursive: true);
  });
  ServerState ready() => ServerState()
    ..loaded = true
    ..addresses = ['192.168.1.10'];

  test(
    'A browser port collision rolls back FTP, then a fresh start succeeds',
    () async {
      final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      var reserved = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final ftpPort = reserved.port;
      await reserved.close();
      final state = ready()
        ..ftpPort = ftpPort
        ..webPort = occupied.port;
      state.shares.add(
        Share(
          id: 'test',
          name: 'Documents',
          location: folder.path,
          storage: DiskStorage(folder.path),
        ),
      );
      try {
        await state.start();
        expect(state.running, isFalse);
        expect(state.ftp, isNull);
        expect(state.web, isNull);
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, ftpPort),
          throwsA(isA<SocketException>()),
        );
        await occupied.close();
        await state.start();
        expect(state.running, isTrue);
        expect(state.ftp!.running, isTrue);
        await state.stop();
        expect(state.running, isFalse);
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, ftpPort),
          throwsA(isA<SocketException>()),
        );
        await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, state.webPort),
          throwsA(isA<SocketException>()),
        );
      } finally {
        await state.stop();
        await occupied.close();
      }
    },
  );

  test('Cancelling an Android read releases the native file handle', () async {
    var closes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceBridge.channel, (call) async {
          if (call.method == 'readOpen') return 42;
          if (call.method == 'readChunk') return Uint8List.fromList([1, 2, 3]);
          if (call.method == 'readClose') {
            closes++;
            return null;
          }
          return null;
        });
    final values = await AndroidStorage(
      'content://selected/tree',
    ).read('file.txt', 0).take(1).toList();
    expect(values.single, [1, 2, 3]);
    expect(closes, 1);
  });
  for (final size in [
    const Size(390, 844),
    const Size(740, 390),
    const Size(1180, 820),
  ]) {
    testWidgets('Server page fits $size and exposes both connection methods', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = ready();
      state.shares.add(
        Share(
          id: 'one',
          name: 'Documents',
          location: folder.path,
          storage: DiskStorage(folder.path),
        ),
      );
      await tester.pumpWidget(FtpApp(state: state));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('/Documents'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('/Documents'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Local browser URL'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('http://192.168.1.10:8080'), findsOneWidget);
      expect(find.text('ftp://192.168.1.10:2121'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('System folder selection creates a named read-only share', (
    tester,
  ) async {
    final state = ready();
    await tester.pumpWidget(FtpApp(state: state));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Add location'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add location'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Archive',
    );
    await tester.tap(find.text('Read only'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.shares.single.name, 'Archive');
    expect(state.shares.single.readOnly, isTrue);
    expect(state.shares.single.location, folder.path);
    expect(find.text('/Archive'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Empty sharing selection cannot start a server', (tester) async {
    final state = ready();
    await tester.pumpWidget(FtpApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start server'));
    await tester.pumpAndSettle();
    expect(state.running, isFalse);
    expect(state.status, contains('at least one shared location'));
  });
  testWidgets(
    'Settings contains branding, store links, appearance and licences. Modes stay on Server',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async => null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      tester.view.padding = const FakeViewPadding(bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      void expectNavigationStyle(Brightness brightness) {
        // Flutter caches identical requests across frames and tests. Read the
        // actual composed platform style, including already-dispatched styles.
        final style = SystemChrome.latestStyle;
        expect(style, isNotNull);
        final dark = brightness == Brightness.dark;
        expect(
          style!.systemNavigationBarIconBrightness,
          dark ? Brightness.light : Brightness.dark,
        );
        expect(
          style.systemNavigationBarColor,
          dark ? const Color(0xFF151225) : const Color(0xFFF6F2FF),
        );
        expect(style.systemNavigationBarContrastEnforced, false);
      }

      final state = ready();
      await tester.pumpWidget(FtpApp(state: state));
      await tester.pumpAndSettle();
      expectNavigationStyle(Brightness.light);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Theme'), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.text('System follows your device’s appearance.')),
        alignment: .65,
      );
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getCenter(find.text('System follows your device’s appearance.')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dark').hitTestable(), findsNothing);
      expect(find.text('Light').hitTestable(), findsNothing);
      expect(find.text('System'), findsOneWidget);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.dark,
      );
      expectNavigationStyle(Brightness.dark);
      for (final choice in ['Light', 'Dark', 'System']) {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice).last);
        await tester.pumpAndSettle();
        expect(state.theme, choice.toLowerCase());
        expect(
          Theme.of(tester.element(find.byType(Scaffold))).brightness,
          choice == 'Light' ? Brightness.light : Brightness.dark,
        );
        expectNavigationStyle(
          choice == 'Light' ? Brightness.light : Brightness.dark,
        );
      }
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.light,
      );
      expectNavigationStyle(Brightness.light);
      await tester.scrollUntilVisible(
        find.text('Open source licences'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Open source licences'), findsOneWidget);
      await tester.tap(find.text('Open source licences'));
      await tester.pumpAndSettle();
      expectNavigationStyle(Brightness.light);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectNavigationStyle(Brightness.light);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Access credentials'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.widgetWithText(TextFormField, 'Username'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Connection mode'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Router'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Router'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Public browser URL (optional)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Public browser URL (optional)'), findsOneWidget);
      final help = find.textContaining('Your own domain or public URL.');
      await Scrollable.ensureVisible(tester.element(help), alignment: .64);
      await tester.pumpAndSettle();
      final url = find.widgetWithText(
        TextFormField,
        'Public browser URL (optional)',
      );
      final editable = find.descendant(
        of: url,
        matching: find.byType(EditableText),
      );
      bool focused() =>
          tester.widget<EditableText>(editable).focusNode.hasFocus;
      expect(
        tester.getTopLeft(help).dy,
        greaterThan(tester.getBottomLeft(url).dy),
      );
      await tester.tapAt(tester.getCenter(help));
      await tester.pump();
      expect(focused(), isFalse);
      await tester.tap(url);
      await tester.pumpAndSettle();
      expect(focused(), isTrue);
      await tester.tapAt(tester.getCenter(help));
      await tester.pump();
      expect(focused(), isFalse);
      await tester.tap(url);
      await tester.pumpAndSettle();
      expect(focused(), isTrue);
      await tester.tapAt(Offset(4, tester.getCenter(url).dy));
      await tester.pump();
      expect(focused(), isFalse);
      expect(find.textContaining('aditusan.dev'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'System Back returns through licences and settings before exiting',
    (tester) async {
      var exits = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.pop') exits++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final state = ready()..webAccess = 'router';
      await tester.pumpWidget(FtpApp(state: state));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Open source licences'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Open source licences'), findsOneWidget);
      await tester.tap(find.text('Open source licences'));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsNothing);
      expect(find.text('Appearance'), findsOneWidget);
      expect(exits, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.text('Appearance'), findsNothing);
      expect(state.webAccess, 'router');
      expect(exits, 0);
      // Settings must remain interceptable after reopening as well.
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(exits, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Large text stays within the phone layout', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(FtpApp(state: ready()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
