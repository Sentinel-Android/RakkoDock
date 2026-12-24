import 'dart:convert';
import 'dart:io';
import '../lib/core/storage.dart';
import '../lib/core/ftp_server.dart';
import '../lib/core/web_server.dart';

/// Black-box protocol fixture. No Flutter UI or platform channel is involved.
Future<void> main(List<String> args) async {
  final config = jsonDecode(await File(args.single).readAsString()) as Map;
  final shares = Shares(
    (config['shares'] as List)
        .map(
          (e) => Share(
            id: e['name'],
            name: e['name'],
            location: e['path'],
            readOnly: e['readOnly'] == true,
            storage: DiskStorage(e['path']),
          ),
        )
        .toList(),
  );
  final ftp = FtpHost(
    shares: shares,
    username: 'testuser',
    password: 'test-password',
    port: 0,
  );
  final web = WebHost(
    shares: shares,
    username: 'testuser',
    password: 'test-password',
    port: 0,
    publicUrl: Uri.parse('https://files.example.test'),
  );
  await ftp.start(bindAddress: InternetAddress.loopbackIPv4);
  await web.start(bindAddress: InternetAddress.loopbackIPv4);
  stdout.writeln(
    jsonEncode({
      'ftp': ftp.boundPort,
      'web': web.boundPort,
      'instance': web.instance,
    }),
  );
  final command = await stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first;
  if (command == 'stop') {
    await ftp.stop();
    await web.stop();
  }
}
