import 'dart:convert';
import 'dart:io';
import '../lib/core/storage.dart';
import '../lib/core/web_server.dart';

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp('file-tls-');
  WebHost? host;
  try {
    final cert = File('${temp.path}/cert.pem'),
        key = File('${temp.path}/key.pem');
    final generated = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
      '-keyout',
      key.path,
      '-out',
      cert.path,
    ]);
    if (generated.exitCode != 0)
      throw StateError('Test certificate generation failed');
    host = WebHost(
      shares: Shares([
        Share(
          id: 'one',
          name: 'Docs',
          location: temp.path,
          storage: DiskStorage(temp.path),
        ),
      ]),
      username: 'testuser',
      password: 'test-password',
      port: 0,
    );
    await host.start(bindAddress: InternetAddress.loopbackIPv4);
    final reserved = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = reserved.port;
    await reserved.close();
    await host.startTls(
      port: port,
      certificate: cert.readAsStringSync(),
      privateKey: key.readAsStringSync(),
    );
    final context = SecurityContext()
      ..setTrustedCertificatesBytes(cert.readAsBytesSync());
    final client = HttpClient(context: context);
    try {
      final uri = Uri.parse('https://127.0.0.1:$port/api/login');
      final request = await client.postUrl(uri);
      request.headers.set('X-FTP-Action', '1');
      request.headers.set('Origin', 'https://127.0.0.1:$port');
      request.write(
        jsonEncode({'username': 'testuser', 'password': 'test-password'}),
      );
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode != 200 || response.cookies.single.secure != true)
        throw StateError('HTTPS login or secure cookie failed');
      print(
        jsonEncode({
          'https_login': true,
          'certificate_verified': true,
          'secure_cookie': true,
        }),
      );
    } finally {
      client.close(force: true);
    }
  } finally {
    await host?.stop();
    await temp.delete(recursive: true);
  }
}
