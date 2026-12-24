import 'dart:io';
import 'package:path/path.dart' as p;

class Entry {
  final String name;
  final bool directory;
  final int size;
  final DateTime modified;
  Entry(this.name, this.directory, this.size, this.modified);
  factory Entry.fromMap(Map<dynamic, dynamic> m) => Entry(
    m['name'] as String,
    m['directory'] as bool,
    (m['size'] as num?)?.toInt() ?? 0,
    DateTime.fromMillisecondsSinceEpoch((m['modified'] as num?)?.toInt() ?? 0),
  );
}

abstract class StorageWriter {
  Future<void> add(List<int> bytes);
  Future<void> close();
}

abstract class Storage {
  Future<Entry?> stat(String path);
  Future<List<Entry>> list(String path);
  Stream<List<int>> read(String path, int offset);
  Future<StorageWriter> write(
    String path, {
    int offset = 0,
    bool append = false,
  });
  Future<void> mkdir(String path);
  Future<void> delete(String path, {required bool directory});
  Future<void> rename(String from, String to);
}

/// Reject aliases and names that could alter FTP framing or native path meaning.
bool validName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !RegExp(r'[\x00-\x1f\x7f/\\:]').hasMatch(name);

class DiskStorage extends Storage {
  final String root;
  String? _canonicalRoot;
  DiskStorage(String root) : root = p.normalize(p.absolute(root));

  /// Resolve every existing ancestor, including junctions, before accessing a file.
  /// Nonexistent final names are permitted for creation; links out of the root are not.
  Future<String> resolve(String relative) async {
    final root = _canonicalRoot ??= await Directory(
      this.root,
    ).resolveSymbolicLinks();
    final parts = relative.split('/').where((v) => v.isNotEmpty).toList();
    var current = root;
    for (final part in parts) {
      if (!validName(part) ||
          (Platform.isWindows &&
              (part.endsWith('.') ||
                  part.endsWith(' ') ||
                  RegExp(
                    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
                    caseSensitive: false,
                  ).hasMatch(part)))) {
        throw const FileSystemException('Invalid file name');
      }
      current = p.join(current, part);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        current = await File(current).resolveSymbolicLinks();
      }
      if (!p.equals(root, current) && !p.isWithin(root, current)) {
        throw const FileSystemException('Path is outside the shared folder');
      }
    }
    return current;
  }

  @override
  Future<Entry?> stat(String path) async {
    final full = await resolve(path);
    final info = await FileStat.stat(full);
    if (info.type == FileSystemEntityType.notFound) return null;
    if (info.type != FileSystemEntityType.directory &&
        info.type != FileSystemEntityType.file)
      return null;
    return Entry(
      p.basename(full),
      info.type == FileSystemEntityType.directory,
      info.size,
      info.modified,
    );
  }

  @override
  Future<List<Entry>> list(String path) async {
    final full = await resolve(path);
    final entries = <Entry>[];
    await for (final child in Directory(full).list(followLinks: false)) {
      final name = p.basename(child.path);
      if (!validName(name)) continue;
      try {
        final entry = await stat(
          [path, name].where((v) => v.isNotEmpty).join('/'),
        );
        if (entry != null)
          entries.add(Entry(name, entry.directory, entry.size, entry.modified));
      } on FileSystemException {
        /* inaccessible children are not exported */
      }
    }
    return entries;
  }

  @override
  Stream<List<int>> read(String path, int offset) async* {
    yield* File(await resolve(path)).openRead(offset);
  }

  @override
  Future<StorageWriter> write(
    String path, {
    int offset = 0,
    bool append = false,
  }) async {
    final full = await resolve(path);
    final file = File(full);
    // writeOnlyAppend permits random positioning without implicitly truncating.
    final handle = await file.open(
      mode: append || offset > 0 ? FileMode.writeOnlyAppend : FileMode.write,
    );
    if (offset > 0 && !append) await handle.setPosition(offset);
    return _DiskWriter(handle);
  }

  @override
  Future<void> mkdir(String path) async {
    await Directory(await resolve(path)).create();
  }

  @override
  Future<void> delete(String path, {required bool directory}) async {
    if (path.isEmpty)
      throw const FileSystemException('Cannot delete a shared root');
    final full = await resolve(path);
    if (directory) {
      await Directory(full).delete();
    } else {
      await File(full).delete();
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    if (from.isEmpty || to.isEmpty)
      throw const FileSystemException('Cannot rename a shared root');
    final old = await resolve(from), next = await resolve(to);
    if (await FileSystemEntity.type(next) != FileSystemEntityType.notFound) {
      throw const FileSystemException('Destination already exists');
    }
    if (await FileSystemEntity.type(old) == FileSystemEntityType.directory) {
      await Directory(old).rename(next);
    } else {
      await File(old).rename(next);
    }
  }
}

class _DiskWriter extends StorageWriter {
  final RandomAccessFile file;
  bool closed = false;
  _DiskWriter(this.file);
  @override
  Future<void> add(List<int> bytes) async {
    await file.writeFrom(bytes);
  }

  @override
  Future<void> close() async {
    if (!closed) {
      closed = true;
      await file.close();
    }
  }
}

class Share {
  final String id, name, location;
  final String label;
  final bool readOnly;
  final Storage storage;
  Share({
    required this.id,
    required this.name,
    required this.location,
    required this.storage,
    this.readOnly = false,
    String? label,
  }) : label = label ?? location;
  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'location': location,
    'readOnly': readOnly,
    'label': label,
  };
}

class Target {
  final Share share;
  final String relative;
  Target(this.share, this.relative);
  void requireWrite() {
    if (share.readOnly)
      throw const FileSystemException('This location is read-only');
    if (relative.isEmpty)
      throw const FileSystemException('Shared roots cannot be modified');
  }
}

class Shares {
  final List<Share> items;
  Shares(this.items) {
    final names = <String>{};
    for (final s in items) {
      if (!validName(s.name) || !names.add(s.name.toLowerCase())) {
        throw ArgumentError('Shared names must be valid and unique');
      }
    }
  }
  static String normalize(String cwd, String input) {
    if (input.contains('\\') || RegExp(r'[\x00-\x1f\x7f:]').hasMatch(input)) {
      throw const FileSystemException('Invalid path');
    }
    final parts = <String>[];
    for (final part in '${input.startsWith('/') ? '' : cwd}/$input'.split(
      '/',
    )) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isEmpty)
          throw const FileSystemException('Path is outside the server');
        parts.removeLast();
      } else {
        if (!validName(part)) throw const FileSystemException('Invalid path');
        parts.add(part);
      }
    }
    return '/${parts.join('/')}';
  }

  Target target(String path) {
    final parts = path.split('/').where((v) => v.isNotEmpty).toList();
    if (parts.isEmpty)
      throw const FileSystemException('Choose a shared location');
    final share = items.where((s) => s.name == parts.first).firstOrNull;
    if (share == null)
      throw const FileSystemException('Shared location not found');
    return Target(share, parts.skip(1).join('/'));
  }

  Future<Entry?> stat(String path) async {
    if (path == '/') return Entry('', true, 0, DateTime.now());
    final t = target(path);
    final entry = await t.share.storage.stat(t.relative);
    if (entry == null) return null;
    return Entry(
      path.split('/').last,
      entry.directory,
      entry.size,
      entry.modified,
    );
  }

  Future<List<Entry>> list(String path) async {
    if (path == '/') {
      return items.map((s) => Entry(s.name, true, 0, DateTime.now())).toList();
    }
    final t = target(path);
    return t.share.storage.list(t.relative);
  }
}
