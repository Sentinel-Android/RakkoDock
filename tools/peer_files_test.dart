import 'dart:convert';
import 'dart:io';
import '../lib/core/peer_files.dart';
import '../lib/core/storage.dart';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('peer-files-');
  final rw = Directory('${root.path}/rw')..createSync(),
      ro = Directory('${root.path}/ro')..createSync();
  final files = PeerFiles(
    shares: Shares([
      Share(
        id: 'rw',
        name: 'Docs',
        location: rw.path,
        storage: DiskStorage(rw.path),
      ),
      Share(
        id: 'ro',
        name: 'ReadOnly',
        location: ro.path,
        storage: DiskStorage(ro.path),
        readOnly: true,
      ),
    ]),
    username: 'testuser',
    password: 'test-password',
  );
  int id = 0, checks = 0;
  Future<Map<String, Object?>> call(
    String op, [
    Map args = const {},
    String peer = 'one',
  ]) => files.handle(peer, {'id': '${id++}', 'op': op, 'args': args});
  void check(bool ok, String name) {
    if (!ok) throw StateError(name);
    checks++;
  }

  try {
    check(
      (await call('list')).containsKey('error'),
      'unauthenticated listing blocked',
    );
    check(
      (await call('login', {
        'username': 'testuser',
        'password': 'wrong',
      })).containsKey('error'),
      'wrong password rejected',
    );
    check(
      (await call('login', {
        'username': 'testuser',
        'password': 'test-password',
      })).containsKey('result'),
      'correct login accepted',
    );
    final listing = (await call('list'))['result'] as Map;
    check(
      (listing['entries'] as List).length == 2,
      'only selected locations exposed',
    );
    final opened =
        (await call('upload', {
              'path': '/Docs/file.bin',
              'size': 20000,
            }))['result']
            as Map;
    final handle = opened['handle'];
    final data = List.generate(20000, (i) => i % 256);
    check(
      (await call('write', {
        'handle': handle,
        'offset': 1,
        'data': base64Encode([1]),
      })).containsKey('error'),
      'out-of-order upload blocked',
    );
    for (var offset = 0; offset < data.length; offset += 16384) {
      final end = (offset + 16384).clamp(0, data.length);
      check(
        (await call('write', {
          'handle': handle,
          'offset': offset,
          'data': base64Encode(data.sublist(offset, end)),
        })).containsKey('result'),
        'upload chunk accepted',
      );
    }
    await call('close', {'handle': handle});
    check(
      base64Encode(File('${rw.path}/file.bin').readAsBytesSync()) ==
          base64Encode(data),
      'upload byte exact',
    );
    final download =
        (await call('download', {'path': '/Docs/file.bin'}))['result'] as Map;
    final result = <int>[];
    while (true) {
      final chunk =
          (await call('read', {'handle': download['handle']}))['result'] as Map;
      if (chunk['done'] == true) break;
      result.addAll(base64Decode(chunk['data'] as String));
    }
    check(base64Encode(result) == base64Encode(data), 'download byte exact');
    await call('close', {'handle': download['handle']});
    check(
      (await call('mkdir', {'path': '/ReadOnly/no'})).containsKey('error'),
      'read-only write denied',
    );
    check(
      (await call('list', {}, 'another')).containsKey('error'),
      'sessions isolated per peer',
    );
    check(
      (await call('list', {
        'path': '/Docs/../../outside',
      })).containsKey('error'),
      'traversal blocked',
    );
    await call('rename', {'path': '/Docs/file.bin', 'to': '/Docs/renamed.bin'});
    check(File('${rw.path}/renamed.bin').existsSync(), 'rename applied');
    await call('delete', {'path': '/Docs/renamed.bin'});
    check(!File('${rw.path}/renamed.bin').existsSync(), 'delete applied');
    await files.disconnect('one');
    check(
      (await call('list')).containsKey('error'),
      'disconnect revoked login',
    );
    print(jsonEncode({'peer_file_checks': checks, 'passed': true}));
  } finally {
    await files.close();
    await root.delete(recursive: true);
  }
}
