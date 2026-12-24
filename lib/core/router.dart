import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:xml/xml.dart';

class RouterFault implements Exception {
  final String message;
  final int? code;
  const RouterFault(this.message, [this.code]);
  @override
  String toString() => code == null ? message : '$message ($code)';
}

class PortMapping {
  final int external, internal;
  const PortMapping(this.external, this.internal);
}

class RouterGateway {
  final Uri control;
  final String service, localAddress;
  final bool allowLoopback;
  final String owner;
  final List<PortMapping> _owned = [];
  Timer? _renewal;
  bool _closed = false;
  bool _renewing = false;
  int _lease = 3600;
  RouterGateway({
    required this.control,
    required this.service,
    required this.localAddress,
    required this.owner,
    this.allowLoopback = false,
  });

  static bool privateAddress(String value, {bool loopback = false}) {
    final ip = InternetAddress.tryParse(value);
    if (ip == null || ip.type != InternetAddressType.IPv4) return false;
    final b = ip.rawAddress;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 169 && b[1] == 254) ||
        (loopback && b[0] == 127);
  }

  static bool publicAddress(String value) {
    final ip = InternetAddress.tryParse(value);
    if (ip == null || ip.type != InternetAddressType.IPv4) return false;
    final b = ip.rawAddress;
    return !privateAddress(value, loopback: true) &&
        b[0] > 0 &&
        b[0] < 224 &&
        !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
        !(b[0] == 198 && (b[1] == 18 || b[1] == 19));
  }

  static Future<RouterGateway> discover({
    required String localAddress,
    required String owner,
    Uri? description,
    bool allowLoopback = false,
  }) async {
    final candidates = <Uri>[];
    if (description != null) {
      candidates.add(description);
    } else {
      final socket = await RawDatagramSocket.bind(
        InternetAddress(localAddress),
        0,
      );
      final subscription = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket.receive()) != null) {
          if (!privateAddress(datagram!.address.address)) continue;
          final text = utf8.decode(datagram.data, allowMalformed: true);
          final match = RegExp(
            r'^location:\s*(.+)$',
            caseSensitive: false,
            multiLine: true,
          ).firstMatch(text);
          final uri = Uri.tryParse(match?.group(1)?.trim() ?? '');
          if (uri != null && !candidates.contains(uri)) candidates.add(uri);
        }
      });
      try {
        try {
          socket.setRawOption(
            RawSocketOption(
              0,
              Platform.isWindows ? 9 : 32,
              InternetAddress(localAddress).rawAddress,
            ),
          );
        } on SocketException {
          /* Fall back to the operating system route. */
        }
        for (final target in [
          'urn:schemas-upnp-org:device:InternetGatewayDevice:1',
          'urn:schemas-upnp-org:device:InternetGatewayDevice:2',
        ]) {
          socket.send(
            utf8.encode(
              'M-SEARCH * HTTP/1.1\r\n'
              'HOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\n'
              'MX: 2\r\nST: $target\r\n\r\n',
            ),
            InternetAddress('239.255.255.250'),
            1900,
          );
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      } finally {
        await subscription.cancel();
        socket.close();
      }
    }
    for (final uri in candidates.take(12)) {
      try {
        _validateRouter(uri, allowLoopback);
        final document = XmlDocument.parse(await _request(uri));
        for (final node in document.descendants.whereType<XmlElement>().where(
          (v) => v.name.local == 'service',
        )) {
          final type = _field(node, 'serviceType');
          if (!RegExp(
            r'^urn:schemas-upnp-org:service:WAN(IP|PPP)Connection:[12]$',
          ).hasMatch(type))
            continue;
          final endpoint = uri.resolve(_field(node, 'controlURL'));
          _validateRouter(endpoint, allowLoopback);
          if (endpoint.host != uri.host) continue;
          return RouterGateway(
            control: endpoint,
            service: type,
            localAddress: localAddress,
            owner: owner,
            allowLoopback: allowLoopback,
          );
        }
      } catch (_) {
        /* Try the next router response. */
      }
    }
    throw const RouterFault(
      'No compatible UPnP router found. Enable UPnP on your router or choose manual forwarding.',
    );
  }

  static void _validateRouter(Uri uri, bool loopback) {
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        !privateAddress(uri.host, loopback: loopback)) {
      throw const RouterFault('Router control must use a local IPv4 address.');
    }
  }

  static String _field(XmlNode node, String name) =>
      node.descendants
          .whereType<XmlElement>()
          .where((v) => v.name.local == name)
          .firstOrNull
          ?.innerText ??
      '';

  static Future<String> _request(
    Uri uri, {
    String? action,
    String? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client
          .openUrl(body == null ? 'GET' : 'POST', uri)
          .timeout(const Duration(seconds: 5));
      request.followRedirects = false;
      if (body != null) {
        request.headers.set('Content-Type', 'text/xml; charset="utf-8"');
        request.headers.set('SOAPAction', '"$action"');
        request.write(body);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      final bytes = <int>[];
      await for (final part in response.timeout(const Duration(seconds: 5))) {
        if (bytes.length + part.length > 262144)
          throw const RouterFault('Router response too large.');
        bytes.addAll(part);
      }
      final text = utf8.decode(bytes);
      if (response.statusCode != 200) {
        int? code;
        try {
          code = int.tryParse(_field(XmlDocument.parse(text), 'errorCode'));
        } catch (_) {}
        throw RouterFault('Router rejected the request', code);
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  Future<XmlDocument> _soap(String action, Map<String, String> fields) async {
    _validateRouter(control, allowLoopback);
    final values = fields.entries
        .map((v) => '<${v.key}>${XmlText(v.value).toXmlString()}</${v.key}>')
        .join();
    final body =
        '<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:$action xmlns:u="$service">$values</u:$action></s:Body></s:Envelope>';
    return XmlDocument.parse(
      await _request(control, action: '$service#$action', body: body),
    );
  }

  Map<String, String> _key(PortMapping mapping) => {
    'NewRemoteHost': '',
    'NewExternalPort': '${mapping.external}',
    'NewProtocol': 'TCP',
  };
  Future<String> externalAddress() async =>
      _field(await _soap('GetExternalIPAddress', {}), 'NewExternalIPAddress');

  Future<XmlDocument?> _existing(PortMapping mapping) async {
    try {
      return await _soap('GetSpecificPortMappingEntry', _key(mapping));
    } on RouterFault catch (error) {
      if (error.code == 714) return null;
      rethrow;
    }
  }

  bool _ours(XmlDocument value, PortMapping mapping) =>
      _field(value, 'NewInternalClient') == localAddress &&
      _field(value, 'NewInternalPort') == '${mapping.internal}' &&
      _field(value, 'NewPortMappingDescription') == owner;

  Future<void> _add(PortMapping mapping) async {
    final fields = {
      ..._key(mapping),
      'NewInternalPort': '${mapping.internal}',
      'NewInternalClient': localAddress,
      'NewEnabled': '1',
      'NewPortMappingDescription': owner,
      'NewLeaseDuration': '$_lease',
    };
    try {
      await _soap('AddPortMapping', fields);
    } on RouterFault catch (error) {
      if (error.code != 725) rethrow;
      _lease = 0;
      await _soap('AddPortMapping', {...fields, 'NewLeaseDuration': '0'});
    }
  }

  Future<void> map(
    List<PortMapping> mappings, {
    void Function(String)? onError,
  }) async {
    try {
      for (final mapping in mappings) {
        if (_closed) throw const RouterFault('Router setup cancelled.');
        if (await _existing(mapping) != null) {
          throw RouterFault(
            'TCP port ${mapping.external} already has a router rule. Choose another port.',
          );
        }
        await _add(mapping);
        _owned.add(mapping);
      }
      if (_closed) throw const RouterFault('Router setup cancelled.');
      _renewal = Timer.periodic(const Duration(minutes: 20), (_) async {
        if (_renewing || _closed) return;
        _renewing = true;
        try {
          for (final mapping in _owned.toList()) {
            final value = await _existing(mapping);
            if (_closed) return;
            if (value == null || !_ours(value, mapping))
              throw const RouterFault(
                'A router mapping changed. Restart router mode.',
              );
            await _add(mapping);
          }
        } catch (error) {
          onError?.call('$error');
        } finally {
          _renewing = false;
        }
      });
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> close() async {
    _closed = true;
    _renewal?.cancel();
    for (final mapping in _owned.reversed.toList()) {
      try {
        final value = await _existing(mapping);
        if (value != null && _ours(value, mapping))
          await _soap('DeletePortMapping', _key(mapping));
      } catch (_) {
        /* Router may be offline. Leases expire where supported. */
      }
    }
    _owned.clear();
  }
}
