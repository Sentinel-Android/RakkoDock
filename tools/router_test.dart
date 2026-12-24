import 'dart:convert';
import 'dart:io';
import 'package:xml/xml.dart';
import '../lib/core/router.dart';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final mappings = <int, Map<String, String>>{};
  var checks = 0, permanent = false;
  String field(XmlDocument doc, String key) =>
      doc.descendants
          .whereType<XmlElement>()
          .where((v) => v.name.local == key)
          .firstOrNull
          ?.innerText ??
      '';
  server.listen((request) async {
    final response = request.response;
    try {
      if (request.method == 'GET') {
        response.write(
          '<root><device><serviceList><service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>/control</controlURL></service></serviceList></device></root>',
        );
        return;
      }
      final doc = XmlDocument.parse(await utf8.decoder.bind(request).join());
      final action = request.headers
          .value('SOAPAction')!
          .split('#')
          .last
          .replaceAll('"', '');
      final port = int.tryParse(field(doc, 'NewExternalPort')) ?? 0;
      var values = <String, String>{};
      int? error;
      if (action == 'GetExternalIPAddress') {
        values = {'NewExternalIPAddress': '8.8.4.4'};
      } else if (action == 'GetSpecificPortMappingEntry') {
        if (mappings.containsKey(port)) {
          values = mappings[port]!;
        } else {
          error = 714;
        }
      } else if (action == 'AddPortMapping') {
        if (permanent && field(doc, 'NewLeaseDuration') != '0') {
          error = 725;
        } else
          mappings[port] = {
            for (final key in [
              'NewInternalPort',
              'NewInternalClient',
              'NewPortMappingDescription',
              'NewLeaseDuration',
            ])
              key: field(doc, key),
          };
      } else if (action == 'DeletePortMapping') {
        mappings.remove(port);
      }
      if (error != null) {
        response.statusCode = 500;
        response.write('<Envelope><errorCode>$error</errorCode></Envelope>');
      } else {
        response.write(
          '<Envelope>${values.entries.map((v) => '<${v.key}>${XmlText(v.value).toXmlString()}</${v.key}>').join()}</Envelope>',
        );
      }
    } finally {
      await response.close();
    }
  });
  Future<RouterGateway> gateway() => RouterGateway.discover(
    localAddress: '127.0.0.1',
    owner: 'test <owner> & 123',
    description: Uri.parse('http://127.0.0.1:${server.port}/description'),
    allowLoopback: true,
  );
  void check(bool result, String name) {
    if (!result) throw StateError(name);
    checks++;
  }

  try {
    var router = await gateway();
    check(await router.externalAddress() == '8.8.4.4', 'external address read');
    await router.map([
      const PortMapping(8080, 8080),
      const PortMapping(2121, 2121),
    ]);
    check(mappings.length == 2, 'both mappings created');
    check(
      mappings[8080]!['NewPortMappingDescription'] == 'test <owner> & 123',
      'SOAP values escaped',
    );
    await router.close();
    check(mappings.isEmpty, 'owned mappings removed on stop');
    mappings[2121] = {
      'NewInternalPort': '2121',
      'NewInternalClient': '127.0.0.2',
      'NewPortMappingDescription': 'someone else',
    };
    router = await gateway();
    bool rejected = false;
    try {
      await router.map([
        const PortMapping(8080, 8080),
        const PortMapping(2121, 2121),
      ]);
    } on RouterFault {
      rejected = true;
    }
    check(rejected, 'existing mapping rejected');
    check(!mappings.containsKey(8080), 'partial setup rolled back');
    check(
      mappings[2121]!['NewPortMappingDescription'] == 'someone else',
      'unrelated rule preserved',
    );
    mappings.clear();
    permanent = true;
    router = await gateway();
    await router.map([const PortMapping(8080, 8080)]);
    check(
      mappings[8080]!['NewLeaseDuration'] == '0',
      'permanent-lease router supported',
    );
    mappings[8080]!['NewPortMappingDescription'] = 'another owner';
    await router.close();
    check(mappings.containsKey(8080), 'changed rule is not deleted');
    print(jsonEncode({'router_checks': checks, 'passed': true}));
  } finally {
    await server.close(force: true);
  }
}
