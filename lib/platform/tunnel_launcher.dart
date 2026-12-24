import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../core/public_tunnel.dart';
import 'device_bridge.dart';

class DeviceTunnelLauncher {
  Map<String, dynamic>? _details;
  Future<Map<String, dynamic>> get details async =>
      _details ??= (await DeviceBridge.channel.invokeMapMethod<String, dynamic>(
        'getTunnelLaunch',
      ))!;
  Future<String> get configPath async => (await details)['config'] as String;
  Future<TunnelChild> launch(
    List<String> args,
    Map<String, String> environment,
  ) async {
    final info = await details;
    final env = {
      for (final entry in (info['environment'] as Map? ?? {}).entries)
        entry.key.toString(): entry.value.toString(),
      ...environment,
    };
    final process = await Process.start(
      info['executable'] as String,
      args,
      environment: env,
      workingDirectory: info['directory'] as String,
    );
    try {
      await DeviceBridge.channel.invokeMethod('registerTunnelProcess', {
        'pid': process.pid,
      });
    } catch (_) {
      process.kill();
      await process.exitCode;
      rethrow;
    }
    return ProcessTunnelChild(
      process,
      onStopped: () => DeviceBridge.channel.invokeMethod(
        'unregisterTunnelProcess',
        {'pid': process.pid},
      ),
    );
  }
}

class ProcessTunnelChild extends TunnelChild {
  final Process process;
  final Future<void> Function()? onStopped;
  final _lines = StreamController<String>();
  final List<StreamSubscription<String>> _subscriptions = [];
  bool _stopped = false;
  int _closedStreams = 0;
  ProcessTunnelChild(this.process, {this.onStopped}) {
    for (final stream in [process.stdout, process.stderr]) {
      _subscriptions.add(
        stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
              _lines.add,
              onError: _lines.addError,
              onDone: () {
                if (++_closedStreams == 2) unawaited(_lines.close());
              },
            ),
      );
    }
  }
  @override
  Stream<String> get lines => _lines.stream;
  @override
  Future<int> get exitCode => process.exitCode;
  @override
  Future<void> terminate() async {
    if (_stopped) return;
    _stopped = true;
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(seconds: 4));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    if (!_lines.isClosed) unawaited(_lines.close());
    await onStopped?.call();
  }
}
