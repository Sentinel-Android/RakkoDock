import 'dart:convert';
import 'dart:io';
import '../lib/core/peer_host.dart';
import '../lib/core/peer_files.dart';
import '../lib/core/storage.dart';

Future<void> main(List<String> args) async {
  final root = Directory(args[1]);
  final readonly = Directory('${root.path}/readonly')..createSync();
  final files = PeerFiles(
    shares: Shares([
      Share(
        id: 'one',
        name: 'Documents',
        location: root.path,
        storage: DiskStorage(root.path),
      ),
      Share(
        id: 'two',
        name: 'ReadOnly',
        location: readonly.path,
        storage: DiskStorage(readonly.path),
        readOnly: true,
      ),
    ]),
    username: 'testuser',
    password: 'test-password',
  );
  final config = <String, Object?>{
    'backend': args[0],
    'hostToken': 'test-publisher-key-with-enough-characters',
    'room': 'e2eroom01',
    'joinKey': 'test-share-key-with-enough-characters',
    'iceServers': [],
    'relayOnly': false,
  };
  if (args.length > 2)
    config.addAll(jsonDecode(args[2]) as Map<String, dynamic>);
  final host = PeerHost(
    files: files,
    config: config,
    script: File('assets/peer/host.js').readAsStringSync(),
    onStatus: (value) => stdout.writeln(jsonEncode({'status': value})),
  );
  final url = await host.start();
  stdout.writeln(jsonEncode({'url': url.toString()}));
  ProcessSignal.sigterm.watch().listen((_) async {
    await host.close();
    exit(0);
  });
}
