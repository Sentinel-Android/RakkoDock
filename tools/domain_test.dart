import 'dart:io';
import 'dart:convert';
import '../lib/core/storage.dart';
import '../lib/core/web_server.dart';

Future<void> main() async {
  final reserved = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = reserved.port;
  await reserved.close();
  final shares = Shares([]);
  final first = WebHost(
    shares: shares,
    username: 'test',
    password: 'password',
    port: port,
    publicUrl: Uri.parse('http://127.0.0.1:$port'),
  );
  final other = WebHost(
    shares: shares,
    username: 'test',
    password: 'password',
    port: 0,
    publicUrl: Uri.parse('http://127.0.0.1:$port'),
  );
  final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var status = 200, reply = 'html', targetRequests = 0;
  proxy.listen((request) async {
    if (request.uri.path != '/.well-known/ftp-server-instance')
      targetRequests++;
    final response = request.response;
    response.statusCode = status;
    if (status == 302) response.headers.set('Location', '/sign-in');
    if (reply == 'html') response.write('<html>Provider sign-in page</html>');
    if (reply == 'wrong')
      response.write(jsonEncode({'instance': other.instance}));
    if (reply == 'right')
      response.write(jsonEncode({'instance': first.instance}));
    if (reply == 'large') response.write('x' * 9000);
    if (reply == 'shape') response.write('{"ok":true}');
    await response.close();
  });
  var checks = 0;
  void check(bool success, String message) {
    if (!success) throw StateError(message);
    checks++;
  }

  try {
    await first.start(bindAddress: InternetAddress.loopbackIPv4);
    await other.start(bindAddress: InternetAddress.loopbackIPv4);
    check(await first.verifyDomain(), 'Own domain route must verify');
    check(!await other.verifyDomain(), 'A different server must never verify');
    for (final value in [
      'https://user:pass@example.com',
      'file:///tmp',
      'https://example.com/path',
      'example.com?key=1',
    ]) {
      try {
        WebHost.parsePublicUrl(value);
        throw StateError('Invalid URL accepted');
      } on FormatException {
        checks++;
      }
    }
    check(
      WebHost.parsePublicUrl('files.aditusan.dev').toString() ==
          'https://files.aditusan.dev',
      'Default HTTPS normalization failed',
    );
    final address = Uri.parse('http://127.0.0.1:${proxy.port}');
    var result = await first.checkPublicRoute(address: address);
    check(
      !result.verified && !result.retryable && result.detail.contains('page'),
      'A provider HTML page is diagnosed, never marked online',
    );
    reply = 'wrong';
    result = await first.checkPublicRoute(address: address);
    check(
      !result.verified && result.detail.contains('different server'),
      'The route must belong to this specific server',
    );
    reply = 'right';
    result = await first.checkPublicRoute(address: address);
    check(
      result.verified,
      'An independently forwarded matching route verifies',
    );
    status = 302;
    result = await first.checkPublicRoute(address: address);
    check(
      !result.verified && !result.retryable && result.detail.contains('302'),
      'Authentication redirects are diagnosed',
    );
    check(targetRequests == 0, 'Redirects are not followed');
    for (final code in [403, 421, 502, 503, 530]) {
      status = code;
      result = await first.checkPublicRoute(address: address);
      check(
        !result.verified && result.detail.contains('HTTP $code'),
        'Actual HTTP error code is retained',
      );
      check(
        result.retryable == (code >= 500),
        'Only transient HTTP errors retry',
      );
    }
    status = 200;
    reply = 'large';
    result = await first.checkPublicRoute(address: address);
    check(
      !result.verified &&
          !result.retryable &&
          result.detail.contains('too large'),
      'Oversized responses stay bounded and are diagnosed',
    );
    reply = 'shape';
    result = await first.checkPublicRoute(address: address);
    check(
      !result.verified && !result.retryable,
      'Unrelated JSON does not verify',
    );
    final unused = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final missing = Uri.parse('http://127.0.0.1:${unused.port}');
    await unused.close();
    result = await first.checkPublicRoute(address: missing);
    check(
      !result.verified &&
          result.retryable &&
          result.detail.contains('Network connection'),
      'Connection failures are returned as useful diagnostics',
    );
    print(
      '$checks domain checks passed: instance proof, URL validation, forwarded response, HTTP errors, response bounds and connection diagnostics.',
    );
  } finally {
    await proxy.close(force: true);
    await first.stop();
    await other.stop();
  }
}
