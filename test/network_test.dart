import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp_server_app/core/network_address.dart';
import 'package:ftp_server_app/core/peer_host.dart';
import 'package:ftp_server_app/core/router.dart';
import 'package:ftp_server_app/platform/device_bridge.dart';
import 'package:ftp_server_app/server_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Physical Wi-Fi is selected before VMware and virtual VPN adapters', () {
    final sorted = NetworkAddress.ordered([
      const NetworkAddress(
        address: '192.168.253.1',
        name: 'VMware VMnet1',
        kind: 'ethernet',
        virtual: true,
      ),
      const NetworkAddress(
        address: '10.8.0.2',
        name: 'VPN',
        hasGateway: true,
        virtual: true,
      ),
      const NetworkAddress(
        address: '192.168.1.41',
        name: 'Wi-Fi',
        kind: 'wifi',
        hasGateway: true,
      ),
    ]);
    expect(sorted.first.address, '192.168.1.41');
    expect(sorted.last.virtual, isTrue);
  });
  test(
    'Native adapter metadata is used and manual overrides remain available',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeviceBridge.channel, (call) async {
            if (call.method == 'getNetworkAddresses')
              return [
                {'address': '192.168.253.1', 'name': 'VMware', 'virtual': true},
                {
                  'address': '192.168.1.41',
                  'name': 'Wi-Fi',
                  'kind': 'wifi',
                  'gateway': true,
                },
              ];
            return null;
          });
      final state = ServerState();
      await state.refreshAddresses();
      expect(state.selectedAddress, '192.168.1.41');
      await state.selectAddress('192.168.253.1');
      expect(state.selectedAddress, '192.168.253.1');
      expect(state.networkLabel('192.168.253.1'), contains('virtual'));
    },
  );
  test(
    'Removed Cloudflare domain mode and token are not restored or saved',
    () async {
      String? saved;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeviceBridge.channel, (call) async {
            if (call.method == 'loadSettings')
              return jsonEncode({
                'webAccess': 'custom',
                'domain': 'old.invalid',
                'cloudflareToken': 'old-secret',
              });
            if (call.method == 'saveSettings')
              saved = call.arguments['json'] as String;
            return null;
          });
      final state = ServerState();
      await state.init();
      await state.save();
      expect(state.webAccess, 'local');
      expect(state.domain, isEmpty);
      expect(saved, isNot(contains('cloudflareToken')));
      expect(state.peerBackend, isEmpty);
      expect(state.peerStun, isEmpty);
      expect(state.peerTurn, isEmpty);
    },
  );
  test('Backend URLs require HTTPS except loopback development', () {
    expect(
      PeerHost.backendUrl('https://configured.invalid').host,
      'configured.invalid',
    );
    expect(
      () => PeerHost.backendUrl('http://configured.invalid'),
      throwsFormatException,
    );
    expect(
      () => PeerHost.backendUrl('https://user:pass@configured.invalid'),
      throwsFormatException,
    );
    expect(
      () => PeerHost.backendUrl('https://configured.invalid/path'),
      throwsFormatException,
    );
    expect(PeerHost.backendUrl('http://127.0.0.1:7777').port, 7777);
  });
  test('Carrier NAT and private WAN addresses are not labelled public', () {
    expect(RouterGateway.publicAddress('100.64.2.3'), false);
    expect(RouterGateway.publicAddress('192.168.1.1'), false);
    expect(RouterGateway.publicAddress('127.0.0.1'), false);
    expect(RouterGateway.publicAddress('8.8.8.8'), true);
  });
}
