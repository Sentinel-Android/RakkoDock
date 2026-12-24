import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'peer_files.dart';
import 'web_server.dart' show randomToken;

class PeerHost {
  final PeerFiles files;
  final Map<String, Object?> config;
  final String script;
  final void Function(Map<String, dynamic>) onStatus;
  final String _token = randomToken();
  HttpServer? _server;
  PeerHost({
    required this.files,
    required this.config,
    required this.script,
    required this.onStatus,
  });

  static Uri backendUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                ['127.0.0.1', 'localhost', '::1'].contains(uri.host)))) {
      throw const FormatException(
        'Enter the HTTPS origin of your backend. Localhost HTTP is supported for development.',
      );
    }
    return uri.replace(path: '');
  }

  static List<Map<String, dynamic>> iceServers(String text) {
    if (text.trim().isEmpty) return [];
    final value = jsonDecode(text);
    if (value is! List || value.length > 16)
      throw const FormatException('ICE servers must be a JSON array.');
    return value.map((item) {
      if (item is! Map) throw const FormatException('Invalid ICE server.');
      final urls = item['urls'] is String ? [item['urls']] : item['urls'];
      if (urls is! List ||
          urls.isEmpty ||
          urls.any(
            (v) =>
                v is! String ||
                !RegExp(
                  r'^(stun|stuns|turn|turns):[^\s/]+',
                  caseSensitive: false,
                ).hasMatch(v),
          )) {
        throw const FormatException('Each ICE server needs STUN or TURN URLs.');
      }
      return Map<String, dynamic>.from(item);
    }).toList();
  }

  Future<Uri> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) async {
      final out = request.response;
      try {
        out.headers.set('Cache-Control', 'no-store');
        out.headers.set('X-Content-Type-Options', 'nosniff');
        out.headers.set('Referrer-Policy', 'no-referrer');
        final backend = backendUrl(config['backend'] as String);
        final ws = backend.replace(
          scheme: backend.scheme == 'https' ? 'wss' : 'ws',
        );
        out.headers.set(
          'Content-Security-Policy',
          "default-src 'none'; script-src 'self'; connect-src 'self' ${backend.origin} ${ws.scheme}://${ws.authority}; frame-ancestors 'none'; base-uri 'none'",
        );
        if (request.requestedUri.host != '127.0.0.1' ||
            request.connectionInfo?.remoteAddress.isLoopback != true) {
          out.statusCode = 403;
          return;
        }
        if (request.method == 'GET' && request.uri.path == '/') {
          out.headers.contentType = ContentType.html;
          out.write(
            '<!doctype html><meta charset="utf-8"><title>WebRTC host</title><script defer src="/host.js"></script><p>WebRTC host engine</p>',
          );
          return;
        }
        if (request.method == 'GET' && request.uri.path == '/host.js') {
          out.headers.contentType = ContentType('text', 'javascript');
          out.write(script);
          return;
        }
        if (request.headers.value('X-Peer-Token') != _token) {
          out.statusCode = 403;
          return;
        }
        out.headers.contentType = ContentType.json;
        if (request.method == 'GET' && request.uri.path == '/config') {
          out.write(jsonEncode(config));
          return;
        }
        if (request.method != 'POST') {
          out.statusCode = 405;
          return;
        }
        final bytes = <int>[];
        await for (final part in request.timeout(const Duration(seconds: 15))) {
          if (bytes.length + part.length > 70000)
            throw const FormatException('Request too large');
          bytes.addAll(part);
        }
        final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        if (request.uri.path == '/rpc') {
          out.write(
            jsonEncode(
              await files.handle(
                data['connection'] as String,
                data['message'] as Map,
              ),
            ),
          );
        } else if (request.uri.path == '/closed') {
          await files.disconnect(data['connection'] as String);
          out.write('{}');
        } else if (request.uri.path == '/status') {
          onStatus(data);
          out.write('{}');
        } else {
          out.statusCode = 404;
        }
      } catch (_) {
        out.statusCode = 400;
        out.write('{"error":"Invalid host request"}');
      } finally {
        try {
          await out.close();
        } catch (_) {}
      }
    });
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server!.port,
      fragment: _token,
    );
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    await files.close();
  }
}
