import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'ftp_server.dart';
import 'storage.dart';
import 'web_server.dart' show randomToken;

class _Download {
  final StreamIterator<List<int>> source;
  List<int> buffer = [];
  int position = 0;
  _Download(Stream<List<int>> stream) : source = StreamIterator(stream);
  Future<List<int>> read() async {
    if (position == buffer.length) {
      if (!await source.moveNext()) return [];
      buffer = source.current;
      position = 0;
    }
    final end = (position + 16384).clamp(0, buffer.length);
    final result = buffer.sublist(position, end);
    position = end;
    return result;
  }
}

class _Upload {
  final StorageWriter writer;
  final String path;
  final int total;
  int written = 0;
  _Upload(this.writer, this.path, this.total);
}

class _Peer {
  bool authenticated = false;
  DateTime? expires;
  final attempts = <DateTime>[];
  final reads = <String, _Download>{};
  final writes = <String, _Upload>{};
  Future<void> queue = Future.value();
  int pending = 0;
}

/// Filesystem permissions and login are enforced on the device, independently
/// of the signaling server. Each data-channel connection has its own session.
class PeerFiles {
  final Shares shares;
  final String username, password;
  final FtpEvent? onEvent;
  final _peers = <String, _Peer>{};
  PeerFiles({
    required this.shares,
    required this.username,
    required this.password,
    this.onEvent,
  });

  Future<Map<String, Object?>> handle(String connection, Map message) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(connection)) {
      return {'id': message['id'], 'error': 'Invalid connection'};
    }
    if (!_peers.containsKey(connection) && _peers.length >= 8) {
      return {'id': message['id'], 'error': 'Too many connections'};
    }
    final peer = _peers.putIfAbsent(connection, _Peer.new);
    if (peer.pending >= 8)
      return {'id': message['id'], 'error': 'Too many pending requests'};
    peer.pending++;
    final result = Completer<Map<String, Object?>>();
    peer.queue = peer.queue.catchError((_) {}).then((_) async {
      try {
        result.complete({
          'id': message['id'],
          'result': await _operation(connection, peer, message),
        });
      } on FileSystemException catch (error) {
        result.complete({'id': message['id'], 'error': error.message});
      } catch (_) {
        result.complete({
          'id': message['id'],
          'error': 'Invalid request or storage unavailable',
        });
      } finally {
        peer.pending--;
      }
    });
    return result.future;
  }

  Future<Object?> _operation(String connection, _Peer peer, Map message) async {
    final op = message['op'];
    final args = message['args'] as Map? ?? {};
    final now = DateTime.now();
    if (op == 'login') {
      peer.attempts.removeWhere((v) => now.difference(v).inSeconds > 60);
      if (peer.attempts.length >= 5)
        throw const FileSystemException('Too many attempts. Wait one minute.');
      if (args['username'] != username || args['password'] != password) {
        peer.attempts.add(now);
        throw const FileSystemException('Incorrect username or password');
      }
      peer.authenticated = true;
      peer.expires = now.add(const Duration(hours: 8));
      peer.attempts.clear();
      onEvent?.call('peerLogin', {'peer': connection});
      return {'ok': true};
    }
    if (!peer.authenticated || peer.expires!.isBefore(now)) {
      peer.authenticated = false;
      throw const FileSystemException('Please sign in');
    }
    if (op == 'logout') {
      peer.authenticated = false;
      await _closeHandles(peer);
      return {'ok': true};
    }
    if (op == 'read') {
      final reader = peer.reads[args['handle']];
      if (reader == null) throw const FileSystemException('Download is closed');
      final bytes = await reader.read();
      return {'data': base64Encode(bytes), 'done': bytes.isEmpty};
    }
    if (op == 'write') {
      final upload = peer.writes[args['handle']];
      if (upload == null) throw const FileSystemException('Upload is closed');
      final bytes = base64Decode(args['data'] as String);
      if (bytes.length > 16384 ||
          args['offset'] != upload.written ||
          upload.written + bytes.length > upload.total)
        throw const FileSystemException('Invalid upload chunk');
      await upload.writer.add(bytes);
      upload.written += bytes.length;
      return {'nextOffset': upload.written};
    }
    if (op == 'close') {
      final handle = args['handle'];
      await peer.reads.remove(handle)?.source.cancel();
      final upload = peer.writes.remove(handle);
      if (upload != null) {
        await upload.writer.close();
        if (upload.written != upload.total)
          throw const FileSystemException(
            'Upload incomplete. The partial file remains on the device.',
          );
        onEvent?.call('peerTransfer', {
          'action': 'upload',
          'path': upload.path,
          'bytes': upload.written,
        });
      }
      return {'ok': true};
    }
    final path = Shares.normalize('/', args['path'] as String? ?? '/');
    if (op == 'list') {
      final entries = await shares.list(path);
      entries.sort(
        (a, b) => a.directory != b.directory
            ? (a.directory ? -1 : 1)
            : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      final offset = args['offset'] as int? ?? 0;
      if (offset < 0 || offset > entries.length)
        throw const FileSystemException('Invalid listing cursor');
      final rows = <Map<String, Object>>[];
      var end = offset, size = 0;
      while (end < entries.length && rows.length < 100) {
        final e = entries[end];
        final row = <String, Object>{
          'name': e.name,
          'directory': e.directory,
          'size': e.size,
          'modified': e.modified.toIso8601String(),
        };
        final bytes = utf8.encode(jsonEncode(row)).length;
        if (rows.isNotEmpty && size + bytes > 24000) break;
        rows.add(row);
        size += bytes;
        end++;
      }
      return {
        'path': path,
        'writable': path != '/' && !shares.target(path).share.readOnly,
        'entries': rows,
        'nextOffset': end < entries.length ? end : null,
      };
    }
    final target = shares.target(path);
    if (op == 'download') {
      if (peer.reads.length + peer.writes.length >= 4)
        throw const FileSystemException('Close another transfer first');
      final entry = await shares.stat(path);
      if (entry == null || entry.directory)
        throw const FileSystemException('File not found');
      final handle = randomToken(12);
      peer.reads[handle] = _Download(
        target.share.storage.read(target.relative, 0),
      );
      return {'handle': handle, 'size': entry.size, 'name': entry.name};
    }
    target.requireWrite();
    if (op == 'upload') {
      if (peer.reads.length + peer.writes.length >= 4)
        throw const FileSystemException('Close another transfer first');
      final total = args['size'];
      if (total is! int || total < 0 || total > 9007199254740991)
        throw const FileSystemException('Invalid file size');
      final handle = randomToken(12);
      peer.writes[handle] = _Upload(
        await target.share.storage.write(target.relative),
        path,
        total,
      );
      return {'handle': handle};
    }
    if (op == 'mkdir') {
      await target.share.storage.mkdir(target.relative);
    } else if (op == 'delete') {
      final entry = await shares.stat(path);
      if (entry == null) throw const FileSystemException('File not found');
      await target.share.storage.delete(
        target.relative,
        directory: entry.directory,
      );
    } else if (op == 'rename') {
      final to = shares.target(Shares.normalize('/', args['to'] as String));
      to.requireWrite();
      if (target.share.id != to.share.id)
        throw const FileSystemException('Cannot move between shared locations');
      await target.share.storage.rename(target.relative, to.relative);
    } else {
      throw const FileSystemException('Unknown operation');
    }
    return {'ok': true};
  }

  Future<void> _closeHandles(_Peer peer) async {
    for (final reader in peer.reads.values) {
      await reader.source.cancel();
    }
    for (final upload in peer.writes.values) {
      await upload.writer.close();
    }
    peer.reads.clear();
    peer.writes.clear();
  }

  Future<void> disconnect(String id) async {
    final peer = _peers.remove(id);
    if (peer != null) {
      await peer.queue;
      await _closeHandles(peer);
    }
  }

  Future<void> close() async {
    for (final id in _peers.keys.toList()) {
      await disconnect(id);
    }
  }
}
