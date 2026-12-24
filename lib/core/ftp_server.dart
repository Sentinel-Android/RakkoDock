import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'storage.dart';

typedef FtpEvent = void Function(String kind, Map<String, Object> data);

class FtpHost {
  final Shares shares;
  final String username, password;
  final int port, passiveStart, passiveEnd;
  String? publicAddress;
  final FtpEvent? onEvent;
  ServerSocket? _listener;
  final Set<_Session> _sessions = {};
  int _sequence = 0;
  FtpHost({
    required this.shares,
    required this.username,
    required this.password,
    this.port = 2121,
    this.passiveStart = 50000,
    this.passiveEnd = 50031,
    this.onEvent,
    this.publicAddress,
  });
  int get boundPort => _listener?.port ?? 0;
  int get clients => _sessions.length;
  bool get running => _listener != null;

  Future<void> start({InternetAddress? bindAddress}) async {
    if (running) throw StateError('Server is already running');
    if (shares.items.isEmpty ||
        username.isEmpty ||
        password.isEmpty ||
        RegExp(r'[\r\n\x00]').hasMatch('$username$password')) {
      throw ArgumentError('Choose locations and login credentials first');
    }
    _listener = await ServerSocket.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
    );
    _listener!.listen(
      (socket) {
        if (_sessions.length >= 8) {
          socket.write('421 Too many connections. Try again later.\r\n');
          unawaited(socket.close());
          return;
        }
        final session = _Session(this, socket, ++_sequence);
        _sessions.add(session);
        session.begin();
      },
      onError: (Object e) {
        emit('error', {'message': 'Server socket error: $e'});
      },
    );
    emit('started', {'port': boundPort});
  }

  void emit(String kind, Map<String, Object> data) => onEvent?.call(kind, data);
  Future<void> stop() async {
    final listener = _listener;
    _listener = null;
    await listener?.close();
    for (final session in _sessions.toList()) {
      session.close();
    }
    emit('stopped', {});
  }
}

class _Failure implements Exception {
  final int code;
  final String message;
  _Failure(this.code, this.message);
}

class _Session {
  final FtpHost host;
  final Socket control;
  final int id;
  final String peer;
  String cwd = '/', user = '';
  bool authenticated = false, closed = false;
  int failures = 0, restart = 0, queued = 0;
  String? renameFrom;
  Future<void> _queue = Future.value();
  final List<int> _line = [];
  Timer? _idle;
  ServerSocket? _passive;
  Completer<Socket>? _pendingData;
  Socket? _data;
  int? _activePort;
  bool _epsvOnly = false;
  _Session(this.host, this.control, this.id)
    : peer = control.remoteAddress.address;
  void emit(String kind, [Map<String, Object> data = const {}]) =>
      host.emit(kind, {'client': id, 'peer': peer, ...data});
  void reply(int code, String message) {
    if (!closed)
      control.write('$code ${message.replaceAll(RegExp(r'[\r\n]'), ' ')}\r\n');
  }

  void touch() {
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 5), () {
      reply(421, 'Connection timed out');
      close();
    });
  }

  void begin() {
    emit('connected');
    control.setOption(SocketOption.tcpNoDelay, true);
    reply(220, 'FTP Server ready');
    touch();
    control.listen(
      (bytes) {
        for (final b in bytes) {
          if (closed) return;
          if (b == 10) {
            if (_line.isNotEmpty && _line.last == 13) _line.removeLast();
            final line = utf8.decode(_line, allowMalformed: true);
            _line.clear();
            if (++queued > 32) {
              reply(421, 'Too many queued commands');
              close();
              return;
            }
            _queue = _queue.then((_) async {
              try {
                if (!closed) await command(line);
              } catch (_) {
                if (!closed) reply(451, 'Operation failed');
              } finally {
                queued--;
              }
            });
          } else {
            _line.add(b);
            if (_line.length > 8192) {
              reply(500, 'Command too long');
              close();
              return;
            }
          }
        }
      },
      onDone: close,
      onError: (Object e) => close(),
    );
  }

  void close() {
    if (closed) return;
    closed = true;
    _idle?.cancel();
    _closeData();
    control.destroy();
    host._sessions.remove(this);
    emit('disconnected');
  }

  void _closeData() {
    _activePort = null;
    final listener = _passive;
    _passive = null;
    unawaited(listener?.close());
    _data?.destroy();
    _data = null;
    final pending = _pendingData;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(_Failure(425, 'Data connection closed'));
    }
    _pendingData = null;
  }

  Future<void> passive(bool extended) async {
    _closeData();
    for (var port = host.passiveStart; port <= host.passiveEnd; port++) {
      try {
        _passive = await ServerSocket.bind(control.address, port);
        break;
      } on SocketException {
        /* try the next passive port */
      }
    }
    if (_passive == null) throw _Failure(425, 'No data port is available');
    final pending = Completer<Socket>();
    _pendingData = pending;
    // A passive setup can be abandoned before any transfer command arrives.
    unawaited(pending.future.then<void>((_) {}, onError: (Object e) {}));
    final listener = _passive!;
    listener.listen(
      (socket) {
        if (closed ||
            pending.isCompleted ||
            socket.remoteAddress.address != peer) {
          socket.destroy();
          return;
        }
        _data = socket;
        pending.complete(socket);
        unawaited(listener.close());
        _passive = null;
      },
      onError: (Object e) {
        if (!pending.isCompleted) pending.completeError(e);
      },
    );
    if (extended) {
      reply(229, 'Entering Extended Passive Mode (|||${listener.port}|)');
    } else {
      final pieces = peer.split('.').map(int.tryParse).toList();
      final localClient =
          pieces.length == 4 &&
          (pieces[0] == 10 ||
              pieces[0] == 127 ||
              (pieces[0] == 192 && pieces[1] == 168) ||
              (pieces[0] == 172 &&
                  pieces[1] != null &&
                  pieces[1]! >= 16 &&
                  pieces[1]! <= 31));
      final ip =
          (localClient
                  ? control.address.address
                  : host.publicAddress ?? control.address.address)
              .replaceAll('.', ',');
      reply(
        227,
        'Entering Passive Mode ($ip,${listener.port >> 8},${listener.port & 255})',
      );
    }
  }

  Future<Socket> dataSocket() async {
    if (_activePort != null) {
      final port = _activePort!;
      _activePort = null;
      return _data = await Socket.connect(
        control.remoteAddress,
        port,
        timeout: const Duration(seconds: 20),
      );
    }
    if (_pendingData == null) throw _Failure(425, 'Use PASV or EPSV first');
    return _pendingData!.future.timeout(const Duration(seconds: 20));
  }

  String path(String argument) => Shares.normalize(cwd, argument);
  Future<Entry> entry(String argument) async {
    final e = await host.shares.stat(path(argument));
    if (e == null) throw _Failure(550, 'File or folder not found');
    return e;
  }

  Future<void> transfer(
    String label,
    String remotePath,
    Future<int> Function(Socket, void Function(int)) operation,
  ) async {
    if (_pendingData == null && _activePort == null)
      throw _Failure(425, 'Use PASV or EPSV first');
    reply(150, 'Opening data connection');
    var bytes = 0;
    var last = DateTime.now();
    emit('transfer', {
      'action': label,
      'path': remotePath,
      'bytes': 0,
      'state': 'active',
    });
    void progress(int amount) {
      bytes += amount;
      touch();
      final now = DateTime.now();
      if (now.difference(last).inMilliseconds >= 200) {
        last = now;
        emit('transfer', {
          'action': label,
          'path': remotePath,
          'bytes': bytes,
          'state': 'active',
        });
      }
    }

    try {
      final socket = await dataSocket();
      bytes = await operation(socket, progress);
      await socket.flush();
      await socket.close();
      reply(226, 'Transfer complete');
      emit('transfer', {
        'action': label,
        'path': remotePath,
        'bytes': bytes,
        'state': 'complete',
      });
    } catch (e) {
      reply(
        e is _Failure ? e.code : 426,
        e is _Failure
            ? e.message
            : 'Transfer interrupted or storage unavailable',
      );
      emit('transfer', {
        'action': label,
        'path': remotePath,
        'bytes': bytes,
        'state': 'failed',
      });
    } finally {
      _closeData();
    }
  }

  static String timestamp(DateTime date) {
    final d = date.toUtc();
    String n(int v, [int w = 2]) => v.toString().padLeft(w, '0');
    return '${n(d.year, 4)}${n(d.month)}${n(d.day)}${n(d.hour)}${n(d.minute)}${n(d.second)}';
  }

  String facts(Entry e) =>
      'type=${e.directory ? 'dir' : 'file'};size=${e.directory ? 0 : e.size};modify=${timestamp(e.modified)}; ${e.name}';
  String unix(Entry e) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final d = e.modified;
    return '${e.directory ? 'drwxr-xr-x' : '-rw-r--r--'} 1 ftp ftp ${e.directory ? 0 : e.size} ${months[d.month - 1]} ${d.day.toString().padLeft(2)} ${d.year} ${e.name}';
  }

  Future<void> command(String line) async {
    touch();
    final space = line.indexOf(' ');
    final cmd = (space < 0 ? line : line.substring(0, space)).toUpperCase();
    final arg = space < 0 ? '' : line.substring(space + 1);
    // Passwords and native storage paths never enter the activity log.
    if (!['PASS', 'USER', 'NOOP'].contains(cmd))
      emit('command', {'command': cmd});
    try {
      switch (cmd) {
        case 'QUIT':
          reply(221, 'Goodbye');
          await control.flush();
          close();
          return;
        case 'USER':
          authenticated = false;
          user = arg;
          renameFrom = null;
          restart = 0;
          reply(331, 'Password required');
          return;
        case 'PASS':
          if (user.isEmpty) {
            reply(503, 'Send USER first');
            return;
          }
          authenticated = user == host.username && arg == host.password;
          if (authenticated) {
            failures = 0;
            cwd = '/';
            reply(230, 'Logged in');
            emit('login');
          } else {
            reply(530, 'Login incorrect');
            if (++failures >= 5) {
              await control.flush();
              close();
            }
          }
          return;
        case 'FEAT':
          control.write(
            '211-Features\r\n UTF8\r\n EPSV\r\n EPRT\r\n SIZE\r\n MDTM\r\n MLST type*;size*;modify*;\r\n REST STREAM\r\n211 End\r\n',
          );
          return;
        case 'SYST':
          reply(215, 'UNIX Type: L8');
          return;
        case 'OPTS':
          reply(
            arg.toUpperCase().startsWith('UTF8') ||
                    arg.toUpperCase().startsWith('MLST')
                ? 200
                : 501,
            'Options processed',
          );
          return;
        case 'NOOP':
        case 'CLNT':
          reply(200, 'OK');
          return;
        case 'AUTH':
          reply(502, 'This server uses plain FTP');
          return;
        case 'HELP':
          reply(214, 'FTP with named shared locations. Use passive mode.');
          return;
      }
      if (!authenticated) throw _Failure(530, 'Log in with USER and PASS');
      if (cmd != 'RNTO' && cmd != 'RNFR') renameFrom = null;
      switch (cmd) {
        case 'PWD':
        case 'XPWD':
          reply(257, '"${cwd.replaceAll('"', '""')}" is the current directory');
        case 'CWD':
        case 'XCWD':
          final next = path(arg);
          if (!(await entry(arg)).directory)
            throw _Failure(550, 'Not a directory');
          cwd = next;
          reply(250, 'Directory changed');
        case 'CDUP':
        case 'XCUP':
          if (cwd != '/') cwd = path('..');
          reply(250, 'Directory changed');
        case 'TYPE':
          if (!['I', 'A', 'A N', 'L 8'].contains(arg.toUpperCase()))
            throw _Failure(504, 'Unsupported transfer type');
          reply(200, 'Type set');
        case 'MODE':
        case 'STRU':
          if (arg.toUpperCase() != (cmd == 'MODE' ? 'S' : 'F'))
            throw _Failure(504, 'Unsupported mode');
          reply(200, 'OK');
        case 'PASV':
          if (_epsvOnly) throw _Failure(501, 'EPSV ALL is enabled');
          await passive(false);
        case 'EPSV':
          if (arg.toUpperCase() == 'ALL') {
            _epsvOnly = true;
            _closeData();
            reply(200, 'EPSV ALL enabled');
          } else if (arg.isNotEmpty && arg != '1') {
            throw _Failure(522, 'Use IPv4');
          } else {
            await passive(true);
          }
        case 'PORT':
        case 'EPRT':
          if (_epsvOnly) throw _Failure(501, 'EPSV ALL is enabled');
          String ip;
          int? port;
          if (cmd == 'PORT') {
            final values = arg.split(',').map(int.tryParse).toList();
            if (values.length != 6 ||
                values.any((v) => v == null || v < 0 || v > 255))
              throw _Failure(501, 'Invalid PORT');
            ip = values.take(4).join('.');
            port = values[4]! * 256 + values[5]!;
          } else {
            if (arg.isEmpty) throw _Failure(501, 'Invalid EPRT');
            final values = arg.split(arg[0]);
            if (values.length != 5 || values[1] != '1')
              throw _Failure(522, 'Use IPv4');
            ip = values[2];
            port = int.tryParse(values[3]);
          }
          if (ip != peer || port == null || port < 1024 || port > 65535)
            throw _Failure(
              501,
              'Data connection must return to this client on an unprivileged port',
            );
          _closeData();
          _activePort = port;
          reply(200, 'Active data connection set');
        case 'LIST':
        case 'NLST':
        case 'MLSD':
          var argument = arg;
          if (cmd == 'LIST' && argument.startsWith('-')) {
            argument = argument.replaceFirst(RegExp(r'^-[^ ]+(?: +|$)'), '');
          }
          final remote = path(argument);
          final e = await entry(argument);
          final entries = e.directory ? await host.shares.list(remote) : [e];
          entries.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
          final text = entries
              .map(
                (v) => cmd == 'MLSD'
                    ? facts(v)
                    : cmd == 'NLST'
                    ? v.name
                    : unix(v),
              )
              .join('\r\n');
          final bytes = utf8.encode(text.isEmpty ? '' : '$text\r\n');
          await transfer('list', remote, (socket, progress) async {
            socket.add(bytes);
            await socket.flush();
            return bytes.length;
          });
        case 'MLST':
          final e = await entry(arg);
          control.write('250-Listing\r\n ${facts(e)}\r\n250 End\r\n');
        case 'SIZE':
        case 'MDTM':
          final e = await entry(arg);
          if (e.directory) throw _Failure(550, 'Not a file');
          reply(213, cmd == 'SIZE' ? '${e.size}' : timestamp(e.modified));
        case 'REST':
          final value = int.tryParse(arg);
          if (value == null || value < 0)
            throw _Failure(501, 'Invalid restart offset');
          restart = value;
          reply(350, 'Restart offset accepted');
        case 'RETR':
          final remote = path(arg), offset = restart;
          restart = 0;
          final e = await entry(arg);
          if (e.directory || offset > e.size)
            throw _Failure(550, 'Invalid file or restart offset');
          final t = host.shares.target(remote);
          await transfer('download', remote, (socket, progress) async {
            var total = 0;
            await socket.addStream(
              t.share.storage
                  .read(t.relative, offset)
                  .map((bytes) {
                    total += bytes.length;
                    progress(bytes.length);
                    return bytes;
                  })
                  .timeout(const Duration(seconds: 60)),
            );
            return total;
          });
        case 'STOR':
        case 'APPE':
          final remote = path(arg), offset = restart;
          restart = 0;
          final t = host.shares.target(remote);
          t.requireWrite();
          final e = await t.share.storage.stat(t.relative);
          if ((e?.directory ?? false) ||
              (offset > 0 && (e == null || offset > e.size)))
            throw _Failure(550, 'Invalid file or restart offset');
          await transfer('upload', remote, (socket, progress) async {
            final writer = await t.share.storage.write(
              t.relative,
              offset: offset,
              append: cmd == 'APPE',
            );
            var total = 0;
            try {
              await for (final bytes in socket.timeout(
                const Duration(seconds: 60),
              )) {
                await writer.add(bytes);
                total += bytes.length;
                progress(bytes.length);
              }
            } finally {
              await writer.close();
            }
            return total;
          });
        case 'MKD':
        case 'XMKD':
          final remote = path(arg), t = host.shares.target(path(arg));
          t.requireWrite();
          await t.share.storage.mkdir(t.relative);
          reply(257, '"${remote.replaceAll('"', '""')}" created');
        case 'DELE':
        case 'RMD':
        case 'XRMD':
          final t = host.shares.target(path(arg));
          t.requireWrite();
          await t.share.storage.delete(t.relative, directory: cmd != 'DELE');
          reply(250, 'Deleted');
        case 'RNFR':
          final remote = path(arg), t = host.shares.target(path(arg));
          t.requireWrite();
          await entry(arg);
          renameFrom = remote;
          reply(350, 'Send RNTO');
        case 'RNTO':
          final old = renameFrom;
          renameFrom = null;
          if (old == null) throw _Failure(503, 'Send RNFR first');
          final from = host.shares.target(old),
              to = host.shares.target(path(arg));
          from.requireWrite();
          to.requireWrite();
          if (from.share.id != to.share.id)
            throw _Failure(550, 'Cannot move files between shared locations');
          await from.share.storage.rename(from.relative, to.relative);
          reply(250, 'Renamed');
        case 'ABOR':
          _closeData();
          reply(226, 'Data connection closed');
        case 'STAT':
          reply(211, 'FTP Server: ${host.clients} connection(s)');
        case 'ALLO':
          reply(202, 'Allocation is automatic');
        case 'REIN':
          authenticated = false;
          user = '';
          cwd = '/';
          restart = 0;
          renameFrom = null;
          _epsvOnly = false;
          _closeData();
          reply(220, 'Session reset');
        default:
          reply(502, 'Command not implemented');
      }
    } on _Failure catch (e) {
      reply(e.code, e.message);
    } on FileSystemException catch (e) {
      reply(550, e.message);
    } catch (_) {
      reply(550, 'File or storage operation failed');
    }
  }
}
