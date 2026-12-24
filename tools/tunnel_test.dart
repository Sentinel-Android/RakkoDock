import 'dart:async';
import 'dart:convert';
import '../lib/core/public_tunnel.dart';

class FakeChild extends TunnelChild {
  final output = StreamController<String>();
  final exit = Completer<int>();
  int stops = 0;
  @override
  Stream<String> get lines => output.stream;
  @override
  Future<int> get exitCode => exit.future;
  void line(String value) {
    if (!output.isClosed) output.add(value);
  }

  void end(int code) {
    if (!exit.isCompleted) exit.complete(code);
  }

  @override
  Future<void> terminate() async {
    stops++;
    end(0);
    unawaited(output.close());
  }
}

int checks = 0;
void check(bool value, String message) {
  if (!value) throw StateError(message);
  checks++;
}

Future<void> tick() => Future<void>.delayed(Duration.zero);
Future<void> expectError(
  Future<Object?> future,
  bool Function(Object) accepts,
) async {
  try {
    await future;
    throw StateError('Expected an error');
  } catch (e) {
    check(accepts(e), 'Wrong error: $e');
  }
}

Future<void> main() async {
  const options = TunnelOptions(localPort: 8080);
  final child = FakeChild(), states = <String>[];
  final addresses = <Uri?>[];
  final tunnel = PublicTunnel(
    launch: (args, env) async => child,
    onState: (state, url) {
      states.add(state);
      addresses.add(url);
    },
  );
  var completed = false;
  final opening = tunnel.start(options).then((value) {
    completed = true;
    return value;
  });
  await tick();
  child.line('{"message":"https://blue-file-test.trycloudflare.com"}');
  await tick();
  check(!completed, 'A generated hostname alone must not count as connected');
  child.line('{"connIndex":0,"message":"Registered tunnel connection"}');
  final address = await opening;
  check(
    address.host == 'blue-file-test.trycloudflare.com',
    'Actual public address returned',
  );
  child.line('{"connIndex":1,"message":"Registered tunnel connection"}');
  await tick();
  final onlineCount = states.where((s) => s == 'connected').length;
  child.line('{"connIndex":0,"message":"Connection terminated"}');
  await tick();
  check(
    states.last == 'connected',
    'Losing one connector must not mark a live tunnel disconnected',
  );
  check(
    states.where((s) => s == 'connected').length == onlineCount,
    'Extra connectors do not duplicate connection callbacks',
  );
  child.line('{"connIndex":1,"message":"Connection terminated"}');
  await tick();
  check(states.last == 'reconnecting', 'Losing all connectors is reported');
  child.line('request error: https://different-link.trycloudflare.com');
  child.line('{"connIndex":0,"message":"Registered tunnel connection"}');
  await tick();
  check(states.last == 'connected', 'Reconnection is reported');
  check(
    addresses.last?.host == 'blue-file-test.trycloudflare.com',
    'Later request log URLs cannot replace the assigned public hostname',
  );
  await tunnel.stop();
  check(child.stops == 1, 'Stop terminates the helper');
  final stoppedStates = states.length;
  child.end(1);
  await tick();
  check(
    states.length == stoppedStates,
    'A stale exit cannot change stopped state',
  );

  final earlyChild = FakeChild();
  final early = PublicTunnel(launch: (a, e) async => earlyChild);
  final earlyFuture = early.start(options);
  final earlyError = expectError(earlyFuture, (e) => e is StateError);
  await tick();
  earlyChild.line('https://early-test.trycloudflare.com');
  earlyChild.end(2);
  await earlyError;
  check(earlyChild.stops == 1, 'Early failure cleans up the helper');

  final delayed = Completer<TunnelChild>();
  final delayedChild = FakeChild();
  final cancelled = PublicTunnel(launch: (a, e) => delayed.future);
  final delayedFuture = cancelled.start(options);
  final cancelledError = expectError(
    delayedFuture,
    (e) => e is TunnelCancelled,
  );
  await tick();
  await cancelled.stop();
  delayed.complete(delayedChild);
  await cancelledError;
  check(
    delayedChild.stops == 1,
    'Stopping during launch terminates the late child',
  );

  var launches = 0;
  final immediate = PublicTunnel(
    launch: (a, e) async {
      launches++;
      return FakeChild();
    },
  );
  final immediateFuture = immediate.start(options);
  final immediateError = expectError(
    immediateFuture,
    (e) => e is TunnelCancelled,
  );
  await immediate.stop();
  await immediateError;
  check(launches == 0, 'An immediate stop prevents a helper launch');

  final silentChild = FakeChild();
  final silent = PublicTunnel(
    launch: (a, e) async => silentChild,
    timeout: const Duration(milliseconds: 25),
  );
  await expectError(silent.start(options), (e) => e is TimeoutException);
  check(silentChild.stops == 1, 'Timeout terminates the helper');

  final badChild = FakeChild();
  final bad = PublicTunnel(
    launch: (a, e) async => badChild,
    timeout: const Duration(milliseconds: 30),
  );
  final badFuture = bad.start(options);
  final badError = expectError(badFuture, (e) => e is TimeoutException);
  await tick();
  badChild.line('https://looks-safe.trycloudflare.com.attacker.example');
  badChild.line('{"connIndex":0,"message":"Registered tunnel connection"}');
  await badError;
  check(badChild.stops == 1, 'Lookalike URLs are not accepted');

  const secret = 'eyJ0b2tlbiI6InRlc3QtY3JlZGVudGlhbC1zZWNyZXQifQ==';
  final logs = <String>[];
  final namedChild = FakeChild();
  List<String>? arguments;
  Map<String, String>? environment;
  final named = PublicTunnel(
    launch: (a, e) async {
      arguments = a;
      environment = e;
      return namedChild;
    },
    onLog: logs.add,
  );
  final namedFuture = named.start(
    TunnelOptions(
      localPort: 8080,
      domain: Uri.parse('https://files.example.com'),
      token: secret,
    ),
  );
  await tick();
  namedChild.line('{"level":"error","message":"failed token $secret"}');
  namedChild.line('{"connIndex":0,"message":"Registered tunnel connection"}');
  check(
    (await namedFuture).host == 'files.example.com',
    'Named tunnel retains the configured domain',
  );
  check(
    !arguments!.join(' ').contains(secret),
    'Token is not passed in command-line arguments',
  );
  check(
    environment!['TUNNEL_TOKEN'] == secret,
    'Token is passed through the child environment',
  );
  check(
    logs.every((line) => !line.contains(secret)),
    'Token is redacted from activity',
  );
  check(
    arguments!.contains('http2'),
    'Connector uses the supported TCP transport',
  );
  check(
    !arguments!.contains('--no-tls-verify'),
    'TLS verification is retained',
  );
  await named.stop();
  print(
    jsonEncode({
      'checks': checks,
      'result': 'passed',
      'covers': [
        'ready state',
        'parallel connectors',
        'reconnect',
        'stop/launch races',
        'timeout',
        'early failure',
        'URL validation',
        'token handling',
      ],
    }),
  );
}
