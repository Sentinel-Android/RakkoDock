import 'dart:async';
import 'dart:convert';

abstract class TunnelChild {
  Stream<String> get lines;
  Future<int> get exitCode;
  Future<void> terminate();
}

typedef TunnelLauncher =
    Future<TunnelChild> Function(
      List<String> arguments,
      Map<String, String> environment,
    );

class TunnelCancelled implements Exception {}

class TunnelOptions {
  final int localPort;
  final Uri? domain;
  final String token;
  final String? configPath;
  const TunnelOptions({
    required this.localPort,
    this.domain,
    this.token = '',
    this.configPath,
  });
  bool get named => domain != null;
  List<String> arguments() => [
    'tunnel',
    '--no-autoupdate',
    '--protocol',
    'http2',
    '--metrics',
    '127.0.0.1:0',
    '--loglevel',
    'info',
    '--output',
    'json',
    '--grace-period',
    '0s',
    if (configPath != null) ...['--config', configPath!],
    if (!named) ...[
      '--url',
      'http://127.0.0.1:$localPort',
      '--http-host-header',
      '127.0.0.1:$localPort',
    ],
    if (named) 'run',
  ];
  Map<String, String> environment() => {'TUNNEL_TOKEN': named ? token : ''};
}

class PublicTunnel {
  final TunnelLauncher launch;
  final void Function(String state, Uri? url)? onState;
  final void Function(String line)? onLog;
  final Duration timeout;
  TunnelChild? _child;
  StreamSubscription<String>? _lines;
  Completer<Uri>? _pending;
  int _generation = 0;
  PublicTunnel({
    required this.launch,
    this.onState,
    this.onLog,
    this.timeout = const Duration(seconds: 75),
  });

  Future<Uri> start(TunnelOptions options) async {
    final generation = ++_generation;
    await _disposeCurrent();
    if (generation != _generation) throw TunnelCancelled();
    final ready = Completer<Uri>();
    _pending = ready;
    unawaited(ready.future.then<void>((_) {}, onError: (Object e) {}));
    onState?.call('connecting', null);
    Uri? candidate = options.domain;
    final connections = <String>{};
    var announced = false;
    try {
      final child = await launch(options.arguments(), options.environment());
      if (generation != _generation) {
        await child.terminate();
        throw TunnelCancelled();
      }
      _child = child;
      _lines = child.lines.listen(
        (raw) {
          if (generation != _generation) return;
          final line = redact(raw, options.token);
          final lower = line.toLowerCase();
          if (line.contains('ERR') ||
              line.contains('WRN') ||
              line.contains('Registered tunnel connection') ||
              lower.contains('"level":"error"') ||
              lower.contains('"level":"warn"') ||
              lower.contains('failed') ||
              lower.contains('cannot'))
            onLog?.call(line);
          if (!options.named && candidate == null) {
            final match = RegExp(
              r'https://[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.trycloudflare\.com(?=[\s"\\]|$)',
            ).firstMatch(raw);
            if (match != null) candidate = Uri.parse(match.group(0)!);
          }
          String? connectionIndex;
          try {
            final record = jsonDecode(raw);
            if (record is Map && record['connIndex'] != null)
              connectionIndex = record['connIndex'].toString();
          } catch (_) {}
          connectionIndex ??= RegExp(
            r'connIndex=(\d+)',
          ).firstMatch(raw)?.group(1);
          if (raw.contains('Registered tunnel connection'))
            connections.add(connectionIndex ?? 'default');
          if (raw.contains('Retrying connection') ||
              raw.contains('Connection terminated')) {
            if (connectionIndex != null) connections.remove(connectionIndex);
            if (connections.isEmpty && announced) {
              announced = false;
              onState?.call('reconnecting', candidate);
            }
          }
          if (connections.isNotEmpty && candidate != null) {
            if (!announced) {
              announced = true;
              onState?.call('connected', candidate);
            }
            if (!ready.isCompleted) ready.complete(candidate!);
          }
        },
        onError: (Object error) {
          if (generation == _generation && !ready.isCompleted)
            ready.completeError(StateError('Tunnel output failed'));
        },
      );
      unawaited(
        child.exitCode.then((code) {
          if (generation != _generation) return;
          onState?.call('disconnected', null);
          if (!ready.isCompleted)
            ready.completeError(
              StateError('Tunnel exited before connecting (code $code)'),
            );
        }),
      );
      return await ready.future.timeout(timeout);
    } catch (_) {
      if (generation == _generation) await stop();
      rethrow;
    } finally {
      if (identical(_pending, ready)) _pending = null;
    }
  }

  Future<void> stop() async {
    _generation++;
    await _disposeCurrent();
  }

  Future<void> _disposeCurrent() async {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted)
      pending.completeError(TunnelCancelled());
    final child = _child;
    _child = null;
    final lines = _lines;
    _lines = null;
    await lines?.cancel();
    await child?.terminate();
  }

  static String redact(String value, String token, {int? maxLength = 600}) {
    var line = value;
    if (token.isNotEmpty) line = line.replaceAll(token, '[redacted]');
    line = line.replaceAll(RegExp(r'(eyJ[A-Za-z0-9_+/=-]{30,})'), '[redacted]');
    if (maxLength != null && line.length > maxLength)
      line = line.substring(0, maxLength);
    return line;
  }
}
