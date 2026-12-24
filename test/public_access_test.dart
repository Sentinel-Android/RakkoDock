import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp_server_app/core/public_tunnel.dart';
import 'package:ftp_server_app/core/storage.dart';
import 'package:ftp_server_app/core/web_server.dart';
import 'package:ftp_server_app/main.dart';
import 'package:ftp_server_app/platform/device_bridge.dart';
import 'package:ftp_server_app/platform/tunnel_launcher.dart';
import 'package:ftp_server_app/server_state.dart';

class TestConnector extends TunnelChild {
  final output = StreamController<String>();
  final exited = Completer<int>();
  int stops = 0;
  @override
  Stream<String> get lines => output.stream;
  @override
  Future<int> get exitCode => exited.future;
  @override
  Future<void> terminate() async {
    stops++;
    if (!exited.isCompleted) exited.complete(0);
    unawaited(output.close());
  }
}

class TestLauncher extends DeviceTunnelLauncher {
  final connector = TestConnector();
  int launches = 0;
  @override
  Future<String> get configPath async => 'unused-test-config';
  @override
  Future<TunnelChild> launch(List<String> args, Map<String, String> env) async {
    launches++;
    connector.output.add('https://public-check-test.trycloudflare.com');
    connector.output.add(
      '{"connIndex":0,"message":"Registered tunnel connection"}',
    );
    return connector;
  }
}

Future<void> until(bool Function() predicate) async {
  final limit = DateTime.now().add(const Duration(seconds: 5));
  while (!predicate()) {
    if (DateTime.now().isAfter(limit))
      throw StateError('State never became ready');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('ftp-public-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceBridge.channel, (call) async {
          if (call.method == 'getAddresses') return ['192.168.1.10'];
          return null;
        });
  });
  tearDown(() async => folder.delete(recursive: true));

  Future<ServerState> server(
    TestLauncher launcher,
    PublicRouteChecker checker, {
    int attempts = 1,
  }) async {
    Future<int> port() async {
      while (true) {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = socket.port;
        await socket.close();
        if (port < 50000 || port > 50031) return port;
      }
    }

    final state =
        ServerState(
            tunnelLauncher: launcher,
            routeChecker: checker,
            routeRetryDelays: List.filled(attempts, Duration.zero),
          )
          ..loaded = true
          ..webAccess = 'quick';
    state.ftpPort = await port();
    do {
      state.webPort = await port();
    } while (state.webPort == state.ftpPort);
    state.shares.add(
      Share(
        id: 'one',
        name: 'Documents',
        location: folder.path,
        storage: DiskStorage(folder.path),
      ),
    );
    return state;
  }

  test(
    'A failed self-check keeps the real URL; rechecking reuses the connector',
    () async {
      final launcher = TestLauncher();
      var available = false;
      final state = await server(
        launcher,
        (_, _) async => available
            ? const PublicRouteCheck.verified()
            : const PublicRouteCheck.failed(
                'DNS lookup failed on this device.',
              ),
      );
      try {
        await state.start();
        await until(() => state.tunnelConnected && !state.routeChecking);
        expect(
          state.tunnelAddress!.host,
          'public-check-test.trycloudflare.com',
        );
        expect(state.publicAddress, isNull);
        expect(state.publicStatus, contains('not verified'));
        expect(state.activityText, contains('DNS lookup failed'));
        expect(state.running, isTrue);
        expect(state.web!.boundPort, state.webPort);
        available = true;
        await state.recheckPublicAccess();
        expect(state.publicAddress, state.tunnelAddress);
        expect(state.publicStatus, 'Public web access is online');
        expect(launcher.launches, 1);
        expect(launcher.connector.stops, 0);
        available = false;
        await state.recheckPublicAccess();
        expect(state.publicAddress, isNull);
        expect(state.tunnelAddress, isNotNull);
        expect(state.status, isNot(contains('online')));
        expect(launcher.launches, 1);
      } finally {
        await state.stop();
      }
    },
  );

  test(
    'Delayed route readiness retries without changing the tunnel URL',
    () async {
      final launcher = TestLauncher();
      var checks = 0;
      final urls = <Uri>[];
      final state = await server(launcher, (_, uri) async {
        urls.add(uri);
        return ++checks < 3
            ? const PublicRouteCheck.failed('HTTP 503. Route not ready.')
            : const PublicRouteCheck.verified();
      }, attempts: 3);
      try {
        await state.start();
        await until(() => state.publicAddress != null);
        expect(checks, 3);
        expect(urls.toSet().length, 1);
        expect(launcher.launches, 1);
      } finally {
        await state.stop();
      }
    },
  );

  test(
    'Stopping during a URL check cannot publish a stale online result',
    () async {
      final launcher = TestLauncher();
      final pending = Completer<PublicRouteCheck>();
      final state = await server(launcher, (_, _) => pending.future);
      try {
        await state.start();
        await until(() => state.routeChecking);
        await state.stop();
        pending.complete(const PublicRouteCheck.verified());
        await Future<void>.delayed(Duration.zero);
        expect(state.running, isFalse);
        expect(state.publicAddress, isNull);
        expect(state.tunnelAddress, isNull);
        expect(state.routeChecking, isFalse);
        expect(state.publicStatus, 'Not connected');
        expect(launcher.connector.stops, 1);
      } finally {
        await state.stop();
      }
    },
  );

  testWidgets('Copy activity exports the whole log and redacts credentials', (
    tester,
  ) async {
    final state = ServerState()
      ..loaded = true
      ..password = 'secret-password'
      ..peerHostToken = 'secret-tunnel-token';
    for (var i = 0; i < 35; i++) {
      state.log('entry $i: secret-password secret-tunnel-token');
    }
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(FtpApp(state: state));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Copy activity'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byTooltip('Copy activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy activity'));
    await tester.pumpAndSettle();
    expect(copied, contains('entry 0:'));
    expect(copied, contains('entry 34:'));
    expect(copied, contains('RakkoDock 0.2.5+9'));
    expect(copied!.length, greaterThan(600));
    expect(copied, isNot(contains('secret-password')));
    expect(copied, isNot(contains('secret-tunnel-token')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'An unverified tunnel URL is visible and copyable without claiming online',
    (tester) async {
      final state = ServerState()
        ..loaded = true
        ..running = true
        ..webAccess = 'quick'
        ..tunnelConnected = true
        ..tunnelAddress = Uri.parse(
          'https://public-check-test.trycloudflare.com',
        )
        ..publicStatus =
            'Tunnel connected · public access not verified on this device'
        ..routeDetail = 'DNS lookup failed on this device.';
      await tester.pumpWidget(FtpApp(state: state));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Public link · not verified'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(state.tunnelAddress.toString()), findsOneWidget);
      expect(find.byTooltip('Copy Public link · not verified'), findsOneWidget);
      expect(find.text('Public web access is online'), findsNothing);
      expect(find.text('Check public URL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
