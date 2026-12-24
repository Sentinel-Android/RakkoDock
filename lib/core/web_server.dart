import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'ftp_server.dart';
import 'storage.dart';
import 'web_assets.dart';

String randomToken([int bytes = 24]) => base64Url
    .encode(List.generate(bytes, (_) => Random.secure().nextInt(256)))
    .replaceAll('=', '');

class PublicRouteCheck {
  final bool verified;
  final String detail;
  final bool retryable;
  const PublicRouteCheck.verified()
    : verified = true,
      detail = 'This address reaches this server instance.',
      retryable = false;
  const PublicRouteCheck.failed(this.detail, {this.retryable = true})
    : verified = false;
}

class WebHost {
  final Shares shares;
  final String username, password;
  final int port;
  Uri? publicUrl;
  final FtpEvent? onEvent;
  final String instance = randomToken();
  HttpServer? _server, _secureServer;
  final Map<String, DateTime> _sessions = {};
  final Map<String, List<DateTime>> _attempts = {};
  final Set<HttpResponse> _responses = {};
  final Set<String> _localHosts = {'localhost', '127.0.0.1'};
  WebHost({
    required this.shares,
    required this.username,
    required this.password,
    this.port = 8080,
    this.publicUrl,
    this.onEvent,
    List<String> localHosts = const [],
  }) {
    _localHosts.addAll(localHosts);
  }
  int get boundPort => _server?.port ?? 0;
  void updateLocalHosts(List<String> addresses) {
    _localHosts
      ..clear()
      ..addAll(['localhost', '127.0.0.1', ...addresses]);
  }

  void setPublicUrl(Uri? value) {
    publicUrl = value;
  }

  Future<void> start({InternetAddress? bindAddress}) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: true,
      );
      _localHosts.addAll(
        interfaces.expand((v) => v.addresses).map((v) => v.address),
      );
    } on SocketException {
      /* platform-supplied addresses remain available */
    }
    if (bindAddress != null) _localHosts.add(bindAddress.address);
    _server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
    );
    _server!.idleTimeout = const Duration(seconds: 60);
    _serve(_server!);
    onEvent?.call('webStarted', {'port': boundPort});
  }

  Future<void> startTls({
    required int port,
    required String certificate,
    required String privateKey,
  }) async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(certificate))
      ..usePrivateKeyBytes(utf8.encode(privateKey));
    _secureServer = await HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      port,
      context,
    );
    _serve(_secureServer!);
  }

  void _serve(HttpServer server) {
    server.listen(
      (request) async {
        _responses.add(request.response);
        try {
          await _handle(request);
        } catch (_) {
          try {
            request.response.statusCode = 500;
            request.response.write(
              'Storage operation failed or location unavailable.',
            );
          } catch (_) {}
        } finally {
          _responses.remove(request.response);
          try {
            await request.response.close();
          } catch (_) {}
        }
      },
      onError: (Object e) => onEvent?.call('error', {
        'message': 'Browser server connection error',
      }),
    );
  }

  Future<void> stop() async {
    await _secureServer?.close(force: true);
    _secureServer = null;
    await _server?.close(force: true);
    _server = null;
    _sessions.clear();
    _attempts.clear();
    for (final response in _responses.toList()) {
      try {
        await response.close();
      } catch (_) {}
    }
    _responses.clear();
  }

  static Uri? parsePublicUrl(String input) {
    if (input.trim().isEmpty) return null;
    final value = input.trim();
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(uri.host)) {
      throw const FormatException(
        'Use a domain or a full HTTP/HTTPS address without a path',
      );
    }
    return uri.replace(path: '');
  }

  Future<bool> verifyDomain({Uri? address}) async =>
      (await checkPublicRoute(address: address)).verified;

  Future<PublicRouteCheck> checkPublicRoute({Uri? address}) async {
    final target = address ?? publicUrl;
    if (target == null || _server == null)
      return const PublicRouteCheck.failed(
        'Start the browser server and configure an address first.',
        retryable: false,
      );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(target.replace(path: '/.well-known/ftp-server-instance'))
          .timeout(const Duration(seconds: 12));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final code = response.statusCode;
      if (code != 200) {
        final hint = switch (code) {
          >= 300 && < 400 => 'The route redirects, possibly to a sign-in page.',
          401 || 403 => 'The route requires access or is blocked by a policy.',
          421 => 'The origin rejected the forwarded hostname.',
          502 => 'The proxy could not reach the local browser service.',
          503 || 530 => 'The public tunnel route may not be ready yet.',
          _ => 'The public route did not return the server check.',
        };
        return PublicRouteCheck.failed(
          'HTTP $code. $hint',
          retryable: code >= 500 || code == 429,
        );
      }
      final body = await _smallBody(
        response,
      ).timeout(const Duration(seconds: 12));
      Object? result;
      try {
        result = jsonDecode(body);
      } on FormatException {
        return const PublicRouteCheck.failed(
          'HTTP 200, but the address returned a page instead of the server check.',
          retryable: false,
        );
      }
      if (result is! Map || result['instance'] is! String)
        return const PublicRouteCheck.failed(
          'HTTP 200, but the response is not this application\'s server check.',
          retryable: false,
        );
      if (result['instance'] != instance)
        return const PublicRouteCheck.failed(
          'The address reaches a different server instance. Check the forwarding target.',
          retryable: false,
        );
      return const PublicRouteCheck.verified();
    } on SocketException catch (error) {
      final lookup = error.message.toLowerCase().contains('lookup');
      final code = error.osError?.errorCode;
      return PublicRouteCheck.failed(
        '${lookup ? 'DNS lookup failed' : 'Network connection failed'} on this device'
        '${code == null ? '' : ' (OS error $code)'}. '
        '${lookup ? 'The new hostname may still be becoming available.' : 'Check this device\'s internet connection, VPN or proxy.'}',
      );
    } on TlsException {
      return const PublicRouteCheck.failed(
        'HTTPS certificate validation failed on this device. Check its clock and trusted certificates.',
        retryable: false,
      );
    } on TimeoutException {
      return const PublicRouteCheck.failed(
        'The public URL check timed out on this device.',
      );
    } on HttpException {
      return const PublicRouteCheck.failed(
        'The public connection closed before a valid HTTP response arrived.',
      );
    } on FormatException {
      return const PublicRouteCheck.failed(
        'The public response was too large or was not a valid server check.',
        retryable: false,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _smallBody(Stream<List<int>> stream) async {
    final bytes = <int>[];
    await for (final chunk in stream.timeout(const Duration(seconds: 15))) {
      bytes.addAll(chunk);
      if (bytes.length > 8192) throw const FormatException('Request too large');
    }
    return utf8.decode(bytes);
  }

  void _json(HttpResponse response, Object value, [int code = 200]) {
    response.statusCode = code;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(value));
  }

  bool _originValid(HttpRequest r) {
    if (r.headers.value('X-FTP-Action') != '1') return false;
    final origin = r.headers.value('Origin');
    if (origin == null)
      return true; // command-line clients with the action header
    final uri = Uri.tryParse(origin);
    if (uri == null) return false;
    if (publicUrl != null && uri.origin == publicUrl!.origin) return true;
    return uri.authority == r.headers.value(HttpHeaders.hostHeader) &&
        uri.scheme == r.requestedUri.scheme;
  }

  Future<void> _handle(HttpRequest r) async {
    final out = r.response;
    out.headers.set('X-Content-Type-Options', 'nosniff');
    out.headers.set('X-Frame-Options', 'DENY');
    out.headers.set('Referrer-Policy', 'no-referrer');
    out.headers.set('Cache-Control', 'no-store');
    out.headers.set(
      'Content-Security-Policy',
      "default-src 'self'; script-src 'self'; style-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
    );
    final incomingHost = r.requestedUri.host;
    if (!_localHosts.contains(incomingHost) &&
        incomingHost != publicUrl?.host) {
      _json(out, {
        'error': 'This hostname is not configured on the server',
      }, 421);
      return;
    }
    if (r.method == 'GET' && r.uri.path == '/.well-known/ftp-server-instance') {
      _json(out, {'instance': instance});
      return;
    }
    if (r.method == 'GET' && r.uri.path == '/logo.png') {
      out.headers.contentType = ContentType('image', 'png');
      out.add(base64Decode(webLogo));
      return;
    }
    if (r.method == 'GET' &&
        ['/', '/app.js', '/style.css'].contains(r.uri.path)) {
      final content = r.uri.path == '/'
          ? webHtml
          : r.uri.path == '/app.js'
          ? webJs
          : webCss;
      out.headers.contentType = ContentType(
        'text',
        r.uri.path == '/'
            ? 'html'
            : r.uri.path == '/app.js'
            ? 'javascript'
            : 'css',
        charset: 'utf-8',
      );
      out.write(content);
      return;
    }
    final now = DateTime.now();
    _sessions.removeWhere((_, expiry) => expiry.isBefore(now));
    _attempts.removeWhere(
      (_, times) => times.isEmpty || now.difference(times.last).inMinutes > 10,
    );
    final peer = r.connectionInfo?.remoteAddress.address ?? 'unknown';
    if (r.method == 'POST' && r.uri.path == '/api/login') {
      if (!_originValid(r)) {
        _json(out, {'error': 'Invalid request origin'}, 403);
        return;
      }
      if (_attempts.length >= 128 && !_attempts.containsKey(peer)) {
        _json(out, {'error': 'Try again later'}, 429);
        return;
      }
      final attempts = _attempts.putIfAbsent(peer, () => []);
      attempts.removeWhere((v) => now.difference(v).inSeconds > 60);
      if (attempts.length >= 5) {
        _json(out, {'error': 'Too many attempts. Wait one minute.'}, 429);
        return;
      }
      final input = jsonDecode(await _smallBody(r));
      if (input is! Map ||
          input['username'] != username ||
          input['password'] != password) {
        attempts.add(now);
        _json(out, {'error': 'Incorrect username or password'}, 401);
        return;
      }
      attempts.clear();
      if (_sessions.length >= 32) _sessions.remove(_sessions.keys.first);
      final token = randomToken();
      _sessions[token] = now.add(const Duration(hours: 8));
      final cookie = Cookie('ftp_session', token)
        ..httpOnly = true
        ..path = '/'
        ..maxAge = 28800
        ..sameSite = SameSite.strict;
      // A trusted loopback proxy/tunnel may terminate public HTTPS.
      cookie.secure =
          (publicUrl?.scheme == 'https' && incomingHost == publicUrl?.host) ||
          r.requestedUri.scheme == 'https' ||
          (r.connectionInfo?.remoteAddress.isLoopback == true &&
              r.headers.value('X-Forwarded-Proto') == 'https');
      out.cookies.add(cookie);
      onEvent?.call('webLogin', {'peer': peer, 'sessions': _sessions.length});
      _json(out, {'ok': true});
      return;
    }
    final token = r.cookies
        .where((c) => c.name == 'ftp_session')
        .firstOrNull
        ?.value;
    if (token == null || !_sessions.containsKey(token)) {
      _json(out, {'error': 'Please sign in'}, 401);
      return;
    }
    if (r.method != 'GET' && !_originValid(r)) {
      _json(out, {'error': 'Invalid request origin'}, 403);
      return;
    }
    if (r.method == 'POST' && r.uri.path == '/api/logout') {
      _sessions.remove(token);
      out.cookies.add(
        Cookie('ftp_session', '')
          ..path = '/'
          ..maxAge = 0
          ..httpOnly = true
          ..sameSite = SameSite.strict,
      );
      _json(out, {'ok': true});
      return;
    }
    final path = Shares.normalize('/', r.uri.queryParameters['path'] ?? '/');
    try {
      if (r.method == 'GET' && r.uri.path == '/api/list') {
        final entries = await shares.list(path);
        entries.sort(
          (a, b) => a.directory != b.directory
              ? (a.directory ? -1 : 1)
              : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        _json(out, {
          'path': path,
          'writable': path != '/' && !shares.target(path).share.readOnly,
          'entries': entries
              .map(
                (e) => {
                  'name': e.name,
                  if (path == '/')
                    'writable': !shares.target('/${e.name}').share.readOnly,
                  'directory': e.directory,
                  'size': e.size,
                  'modified': e.modified.toIso8601String(),
                },
              )
              .toList(),
        });
      } else if (r.method == 'GET' && r.uri.path == '/api/download') {
        final t = shares.target(path), e = await shares.stat(path);
        if (e == null || e.directory) {
          _json(out, {'error': 'File not found'}, 404);
          return;
        }
        out.headers.contentType = ContentType.binary;
        out.headers.set(
          'Content-Disposition',
          "attachment; filename*=UTF-8''${Uri.encodeComponent(e.name)}",
        );
        out.contentLength = e.size;
        await out.addStream(t.share.storage.read(t.relative, 0));
        onEvent?.call('webTransfer', {
          'action': 'download',
          'path': path,
          'bytes': e.size,
          'peer': peer,
        });
      } else if (r.method == 'PUT' && r.uri.path == '/api/upload') {
        final t = shares.target(path);
        t.requireWrite();
        final chunked = r.uri.queryParameters.containsKey('offset');
        final offset = chunked
            ? int.tryParse(r.uri.queryParameters['offset'] ?? '')
            : 0;
        final expected = chunked
            ? int.tryParse(r.uri.queryParameters['total'] ?? '')
            : null;
        if (offset == null ||
            offset < 0 ||
            (chunked &&
                (expected == null || expected < 0 || offset > expected))) {
          _json(out, {'error': 'Invalid upload offset or size'}, 400);
          return;
        }
        if (offset > 0) {
          final existing = await t.share.storage.stat(t.relative);
          if (existing == null ||
              existing.directory ||
              existing.size != offset) {
            _json(out, {
              'error': 'The file changed during upload. Restart the upload.',
            }, 409);
            return;
          }
        }
        final writer = await t.share.storage.write(
          t.relative,
          append: offset > 0,
        );
        var total = 0;
        try {
          await for (final chunk in r.timeout(const Duration(seconds: 60))) {
            if (chunked &&
                (total + chunk.length > 8 * 1024 * 1024 ||
                    offset + total + chunk.length > expected!)) {
              throw const FileSystemException(
                'Upload chunk exceeds the declared size',
              );
            }
            await writer.add(chunk);
            total += chunk.length;
          }
        } finally {
          await writer.close();
        }
        final complete = !chunked || offset + total == expected;
        if (complete)
          onEvent?.call('webTransfer', {
            'action': 'upload',
            'path': path,
            'bytes': offset + total,
            'peer': peer,
          });
        _json(out, {
          'ok': true,
          'bytes': total,
          'nextOffset': offset + total,
          'complete': complete,
        });
      } else if (r.method == 'POST' && r.uri.path == '/api/mkdir') {
        final t = shares.target(path);
        t.requireWrite();
        await t.share.storage.mkdir(t.relative);
        _json(out, {'ok': true});
      } else if (r.method == 'POST' && r.uri.path == '/api/delete') {
        final t = shares.target(path);
        t.requireWrite();
        final e = await t.share.storage.stat(t.relative);
        if (e == null) {
          _json(out, {'error': 'File not found'}, 404);
          return;
        }
        await t.share.storage.delete(t.relative, directory: e.directory);
        _json(out, {'ok': true});
      } else if (r.method == 'POST' && r.uri.path == '/api/rename') {
        final body = jsonDecode(await _smallBody(r));
        final toPath = Shares.normalize('/', body['to'] as String);
        final from = shares.target(path), to = shares.target(toPath);
        from.requireWrite();
        to.requireWrite();
        if (from.share.id != to.share.id)
          throw const FileSystemException(
            'Cannot move between shared locations',
          );
        await from.share.storage.rename(from.relative, to.relative);
        _json(out, {'ok': true});
      } else {
        _json(out, {'error': 'Route not found'}, 404);
      }
    } on FileSystemException catch (e) {
      _json(out, {'error': e.message}, 403);
    } catch (_) {
      _json(out, {
        'error': 'Storage unavailable or operation is not supported',
      }, 400);
    }
  }
}
