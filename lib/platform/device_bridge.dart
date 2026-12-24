import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import '../core/storage.dart';

class DeviceBridge {
  static const channel = MethodChannel('dev.aditusan.ftp/platform');
  static Future<Map<String, dynamic>?> pickFolder() async {
    final result = await channel.invokeMapMethod<String, dynamic>('pickFolder');
    return result;
  }

  static Future<String?> loadSettings() async =>
      channel.invokeMethod<String>('loadSettings');
  static Future<void> saveSettings(String json) =>
      channel.invokeMethod('saveSettings', {'json': json});
  static Future<void> keepRunning(bool running, int port) async {
    if (Platform.isAndroid)
      await channel.invokeMethod('keepRunning', {
        'running': running,
        'port': port,
      });
  }

  static Storage storage(String location) =>
      Platform.isAndroid ? AndroidStorage(location) : DiskStorage(location);
}

class AndroidStorage extends Storage {
  final String tree;
  AndroidStorage(this.tree);
  Future<T?> call<T>(String method, [Map<String, Object> args = const {}]) =>
      DeviceBridge.channel.invokeMethod<T>(method, {'tree': tree, ...args});
  @override
  Future<Entry?> stat(String path) async {
    final m = await call<Map<dynamic, dynamic>>('stat', {'path': path});
    return m == null ? null : Entry.fromMap(m);
  }

  @override
  Future<List<Entry>> list(String path) async {
    final values = await call<List<dynamic>>('list', {'path': path}) ?? [];
    return values.map((m) => Entry.fromMap(m as Map)).toList();
  }

  @override
  Stream<List<int>> read(String path, int offset) async* {
    final id = (await call<int>('readOpen', {'path': path, 'offset': offset}))!;
    try {
      while (true) {
        final bytes = await call<Uint8List>('readChunk', {'id': id});
        if (bytes == null || bytes.isEmpty) break;
        yield bytes;
      }
    } finally {
      await call<void>('readClose', {'id': id});
    }
  }

  @override
  Future<StorageWriter> write(
    String path, {
    int offset = 0,
    bool append = false,
  }) async {
    final id = (await call<int>('writeOpen', {
      'path': path,
      'offset': offset,
      'append': append,
    }))!;
    return _AndroidWriter(this, id);
  }

  @override
  Future<void> mkdir(String path) async {
    await call<void>('mkdir', {'path': path});
  }

  @override
  Future<void> delete(String path, {required bool directory}) async {
    await call<void>('delete', {'path': path, 'directory': directory});
  }

  @override
  Future<void> rename(String from, String to) async {
    await call<void>('rename', {'from': from, 'to': to});
  }
}

class _AndroidWriter extends StorageWriter {
  final AndroidStorage storage;
  final int id;
  bool closed = false;
  _AndroidWriter(this.storage, this.id);
  @override
  Future<void> add(List<int> bytes) async {
    await storage.call<void>('writeChunk', {
      'id': id,
      'bytes': Uint8List.fromList(bytes),
    });
  }

  @override
  Future<void> close() async {
    if (!closed) {
      closed = true;
      await storage.call<void>('writeClose', {'id': id});
    }
  }
}
