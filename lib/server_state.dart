import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException, rootBundle;
import 'core/ftp_server.dart';
import 'core/storage.dart';
import 'core/web_server.dart';
import 'core/public_tunnel.dart';
import 'core/network_address.dart';
import 'core/router.dart';
import 'core/peer_host.dart';
import 'core/peer_files.dart';
import 'platform/device_bridge.dart';
import 'platform/tunnel_launcher.dart';

typedef PublicRouteChecker = Future<PublicRouteCheck> Function(WebHost, Uri);

class ServerState extends ChangeNotifier {
  ServerState({
    DeviceTunnelLauncher? tunnelLauncher,
    PublicRouteChecker? routeChecker,
    List<Duration> routeRetryDelays = const [
      Duration.zero,
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 12),
      Duration(seconds: 20),
      Duration(seconds: 30),
    ],
  }) : tunnelLauncher = tunnelLauncher ?? DeviceTunnelLauncher(),
       _routeChecker = routeChecker,
       _routeRetryDelays = List.unmodifiable(routeRetryDelays);

  final PublicRouteChecker? _routeChecker;
  final List<Duration> _routeRetryDelays;
  bool loaded = false, busy = false, running = false;
  String username = 'user', password = randomToken(12), domain = '';
  String ftpHostname = '', publicFtpAddress = '';
  int ftpPort = 2121, webPort = 8080;
  String theme = 'system', status = 'Server stopped', domainStatus = '';
  String webAccess = 'local', publicStatus = 'Not connected';
  Uri? publicAddress, tunnelAddress;
  String routeDetail = '';
  bool tunnelBusy = false, tunnelConnected = false, routeChecking = false;
  PublicTunnel? publicTunnel;
  final DeviceTunnelLauncher tunnelLauncher;
  int _internetGeneration = 0, _verificationGeneration = 0;
  List<String> addresses = [];
  List<NetworkAddress> networks = [];
  String preferredAddress = '';
  String? get selectedAddress => addresses.contains(preferredAddress)
      ? preferredAddress
      : addresses.firstOrNull;
  String networkLabel(String ip) =>
      networks.where((v) => v.address == ip).firstOrNull?.label ?? ip;
  String routerStrategy = 'upnp',
      routerDescription = '',
      routerStatus = 'Not configured';
  int externalWebPort = 8080, externalFtpPort = 2121, httpsPort = 8443;
  bool routerForwardFtp = false, routerTls = false, routerBusy = false;
  String tlsCertificate = '', tlsPrivateKey = '';
  RouterGateway? router;
  Uri? routerUrl;
  String peerBackend = '', peerHostToken = '', peerStun = '', peerTurn = '';
  String peerTurnUser = '',
      peerTurnPassword = '',
      peerIceJson = '',
      peerRoom = '';
  String peerJoinKey = randomToken(), peerStatus = 'Not connected';
  bool peerRelayOnly = false;
  Uri? peerUrl;
  PeerHost? peerHost;
  final Map<String, String> peerRoutes = {};
  int _modeGeneration = 0;

  final List<Share> shares = [];
  final Map<int, String> clients = {};
  final List<String> activity = [];
  final Map<String, Map<String, Object>> transfers = {};
  FtpHost? ftp;
  WebHost? web;
  Future<void> _saving = Future.value();

  Future<void> init({void Function()? onAppearanceReady}) async {
    bool informed = false;
    DeviceBridge.channel.setMethodCallHandler((call) async {
      if (call.method == 'peerEngineStopped') {
        peerStatus = 'WebRTC engine stopped. Restart the server to reconnect.';
        log(peerStatus);
        notifyListeners();
      }
      if (call.method == 'stopRequested' || call.method == 'serviceStopped')
        await stop();
    });
    try {
      final data = await DeviceBridge.loadSettings();
      if (data != null && data.isNotEmpty) {
        final json = jsonDecode(data) as Map;
        username = json['username'] as String? ?? username;
        password = json['password'] as String? ?? password;
        domain = json['webAccess'] == 'custom'
            ? ''
            : json['domain'] as String? ?? '';
        ftpHostname = json['ftpHostname'] as String? ?? '';
        publicFtpAddress = json['publicFtpAddress'] as String? ?? '';
        ftpPort = json['ftpPort'] as int? ?? 2121;
        webPort = json['webPort'] as int? ?? 8080;
        theme = json['theme'] as String? ?? 'system';
        webAccess =
            ['quick', 'local', 'router', 'webrtc'].contains(json['webAccess'])
            ? json['webAccess'] as String
            : 'local';
        preferredAddress = json['preferredAddress'] as String? ?? '';
        routerStrategy = json['routerStrategy'] == 'manual' ? 'manual' : 'upnp';
        routerDescription = json['routerDescription'] as String? ?? '';
        externalWebPort = json['externalWebPort'] as int? ?? 8080;
        externalFtpPort = json['externalFtpPort'] as int? ?? 2121;
        httpsPort = json['httpsPort'] as int? ?? 8443;
        routerForwardFtp = json['routerForwardFtp'] == true;
        routerTls = json['routerTls'] == true;
        tlsCertificate = json['tlsCertificate'] as String? ?? '';
        tlsPrivateKey = json['tlsPrivateKey'] as String? ?? '';
        peerBackend = json['peerBackend'] as String? ?? '';
        peerHostToken = json['peerHostToken'] as String? ?? '';
        peerStun = json['peerStun'] as String? ?? '';
        peerTurn = json['peerTurn'] as String? ?? '';
        peerTurnUser = json['peerTurnUser'] as String? ?? '';
        peerTurnPassword = json['peerTurnPassword'] as String? ?? '';
        peerIceJson = json['peerIceJson'] as String? ?? '';
        peerRoom = json['peerRoom'] as String? ?? '';
        peerJoinKey = json['peerJoinKey'] as String? ?? peerJoinKey;
        peerRelayOnly = json['peerRelayOnly'] == true;
        for (final item in json['shares'] as List? ?? []) {
          final m = item as Map;
          shares.add(
            Share(
              id: m['id'] as String,
              name: m['name'] as String,
              location: m['location'] as String,
              readOnly: m['readOnly'] == true,
              storage: DeviceBridge.storage(m['location'] as String),
              label: m['label'] as String?,
            ),
          );
        }
      }
      informed = true;
      onAppearanceReady?.call();
      await refreshAddresses();
    } catch (_) {
      status =
          'Some saved settings could not be restored. Check your locations.';
    }
    if (!informed) onAppearanceReady?.call();
    loaded = true;
    notifyListeners();
  }

  Future<void> save() {
    final json = jsonEncode({
      'username': username,
      'password': password,
      'domain': domain,
      'ftpPort': ftpPort,
      'webPort': webPort,
      'theme': theme,
      'ftpHostname': ftpHostname,
      'publicFtpAddress': publicFtpAddress,
      'webAccess': webAccess,
      'preferredAddress': preferredAddress,
      'routerStrategy': routerStrategy,
      'routerDescription': routerDescription,
      'externalWebPort': externalWebPort,
      'externalFtpPort': externalFtpPort,
      'httpsPort': httpsPort,
      'routerForwardFtp': routerForwardFtp,
      'routerTls': routerTls,
      'tlsCertificate': tlsCertificate,
      'tlsPrivateKey': tlsPrivateKey,
      'peerBackend': peerBackend,
      'peerHostToken': peerHostToken,
      'peerStun': peerStun,
      'peerTurn': peerTurn,
      'peerTurnUser': peerTurnUser,
      'peerTurnPassword': peerTurnPassword,
      'peerIceJson': peerIceJson,
      'peerRoom': peerRoom,
      'peerJoinKey': peerJoinKey,
      'peerRelayOnly': peerRelayOnly,
      'shares': shares.map((s) => s.toJson()).toList(),
    });
    _saving = _saving
        .catchError((_) {})
        .then((_) => DeviceBridge.saveSettings(json));
    return _saving;
  }

  Future<void> refreshAddresses() async {
    List<NetworkAddress> found = [];
    try {
      final raw = await DeviceBridge.channel.invokeListMethod<dynamic>(
        'getNetworkAddresses',
      );
      if (raw != null)
        found = raw.map((v) => NetworkAddress.fromMap(v as Map)).toList();
      if (found.isEmpty) {
        final legacy =
            await DeviceBridge.channel.invokeListMethod<String>(
              'getAddresses',
            ) ??
            [];
        found = legacy
            .map((v) => NetworkAddress(address: v, name: 'Network'))
            .toList();
      }
    } catch (_) {}
    if (found.isEmpty) {
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: false,
        );
        found = interfaces
            .expand(
              (n) => n.addresses.map(
                (v) => NetworkAddress(address: v.address, name: n.name),
              ),
            )
            .toList();
      } on SocketException {
        /* Offline. */
      }
    }
    networks = NetworkAddress.ordered(found);
    addresses = networks.map((v) => v.address).toList();
    web?.updateLocalHosts(addresses);
    notifyListeners();
  }

  Future<void> selectAddress(String ip) async {
    preferredAddress = ip;
    notifyListeners();
    await save();
  }

  void changed() => notifyListeners();
  String get activityText {
    var text = [
      'RakkoDock 0.2.5+9',
      'Platform: ${defaultTargetPlatform.name}',
      'Server: $status',
      'Mode: $webAccess',
      'Network: ${selectedAddress ?? 'offline'}',
      'Public access: $publicStatus',
      'Router: $routerStatus',
      'WebRTC: $peerStatus',
      'Peer routes: ${peerRoutes.values.join(', ')}',
      if (tunnelAddress != null) 'Tunnel URL: $tunnelAddress',
      if (routeDetail.isNotEmpty) 'Route check: $routeDetail',
      '',
      ...activity,
    ].join('\n');
    text = PublicTunnel.redact(text, '', maxLength: null);
    for (final secret in [
      peerHostToken,
      peerTurnPassword,
      peerJoinKey,
      peerIceJson,
      tlsPrivateKey,
    ]) {
      if (secret.isNotEmpty) text = text.replaceAll(secret, '[redacted]');
    }
    if (password.isNotEmpty) text = text.replaceAll(password, '[redacted]');
    return text;
  }

  void log(String text) {
    final now = DateTime.now();
    activity.insert(
      0,
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}  $text',
    );
    if (activity.length > 100) activity.removeLast();
  }

  void event(String kind, Map<String, Object> data) {
    switch (kind) {
      case 'connected':
        clients[data['client'] as int] = data['peer'] as String;
        log('FTP connection from ${data['peer']}');
      case 'disconnected':
        clients.remove(data['client']);
        log('FTP client disconnected');
      case 'login':
        log('FTP client signed in');
      case 'transfer':
        if (data['action'] == 'list') return;
        final key = '${data['client']}-${data['action']}-${data['path']}';
        transfers[key] = data;
        if (transfers.length > 20) transfers.remove(transfers.keys.first);
        if (data['state'] != 'active')
          log('${data['action']} ${data['path']} · ${data['state']}');
      case 'webLogin':
        log('Browser signed in from ${data['peer']}');
      case 'webTransfer':
        log(
          'Browser ${data['action']} · ${data['path']} · ${data['bytes']} bytes',
        );
      case 'peerLogin':
        log('WebRTC client signed in');
      case 'peerTransfer':
        log(
          'WebRTC ${data['action']} · ${data['path']} · ${data['bytes']} bytes',
        );
      case 'error':
        log(data['message'] as String);
      default:
        return;
    }
    notifyListeners();
  }

  Future<void> start() async {
    if (busy || running) return;
    busy = true;
    status = 'Starting…';
    notifyListeners();
    try {
      if (shares.isEmpty)
        throw const FormatException('Add at least one shared location');
      if (!RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(username))
        throw const FormatException(
          'Use a username with letters, numbers, dots, underscores or hyphens',
        );
      if (password.length < 8 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(password))
        throw const FormatException(
          'Use a password with at least 8 characters and no line breaks',
        );
      if (ftpPort < 1024 ||
          webPort < 1024 ||
          ftpPort > 65535 ||
          webPort > 65535 ||
          ftpPort == webPort ||
          (ftpPort >= 50000 && ftpPort <= 50031) ||
          (webPort >= 50000 && webPort <= 50031)) {
        throw const FormatException(
          'Use different ports from 1024–65535, outside the FTP data range 50000–50031',
        );
      }
      final publicUrl = webAccess == 'router'
          ? WebHost.parsePublicUrl(domain)
          : null;
      if (webAccess == 'webrtc') {
        PeerHost.backendUrl(peerBackend);
        if (peerHostToken.trim().length < 24)
          throw const FormatException(
            'Enter the host API key configured on your backend.',
          );
        if (peerJoinKey.length < 24)
          throw const FormatException(
            'The share access key must have at least 24 characters.',
          );
        if (peerRoom.isNotEmpty &&
            !RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(peerRoom))
          throw const FormatException(
            'Share ID must use 8–64 letters, numbers, underscores or hyphens.',
          );
        peerIceServers;
      }
      if (webAccess == 'router') {
        if (externalWebPort < 1 ||
            externalWebPort > 65535 ||
            externalFtpPort < 1 ||
            externalFtpPort > 65535)
          throw const FormatException('External ports must be 1–65535.');
        if (routerTls &&
            (httpsPort < 1024 ||
                httpsPort > 65535 ||
                [webPort, ftpPort].contains(httpsPort) ||
                (httpsPort >= 50000 && httpsPort <= 50031)))
          throw const FormatException(
            'Choose an unused HTTPS port from 1024–65535.',
          );
        if (routerTls && (tlsCertificate.isEmpty || tlsPrivateKey.isEmpty))
          throw const FormatException(
            'Add your certificate chain and private key for HTTPS.',
          );
        if (routerStrategy == 'upnp' &&
            publicUrl?.scheme == 'https' &&
            !routerTls)
          throw const FormatException(
            'Enable HTTPS on this device before mapping an HTTPS URL, or use manual routing with your own HTTPS proxy.',
          );
      }
      if (ftpHostname.isNotEmpty &&
          !RegExp(r'^[A-Za-z0-9.-]+$').hasMatch(ftpHostname))
        throw const FormatException(
          'Use an FTP hostname without a scheme, path or port',
        );
      if (publicFtpAddress.isNotEmpty &&
          InternetAddress.tryParse(publicFtpAddress)?.type !=
              InternetAddressType.IPv4)
        throw const FormatException(
          'FTP public address must be an IPv4 address',
        );
      final mapped = Shares(List.of(shares));
      for (final share in mapped.items) {
        final entry = await share.storage.stat('');
        if (entry == null || !entry.directory)
          throw FormatException(
            'Location unavailable: ${share.name}. Reconnect it or select it again.',
          );
      }
      await save();
      await DeviceBridge.keepRunning(true, ftpPort);
      ftp = FtpHost(
        shares: mapped,
        username: username,
        password: password,
        port: ftpPort,
        onEvent: event,
        publicAddress: publicFtpAddress.isEmpty ? null : publicFtpAddress,
      );
      web = WebHost(
        shares: mapped,
        username: username,
        password: password,
        port: webPort,
        publicUrl: publicUrl,
        onEvent: event,
        localHosts: addresses,
      );
      await ftp!.start();
      await web!.start();
      if (webAccess == 'router' && routerTls)
        await web!.startTls(
          port: httpsPort,
          certificate: tlsCertificate,
          privateKey: tlsPrivateKey,
        );
      running = true;
      status = 'Local FTP and browser access are running';
      domainStatus = domain.isEmpty
          ? ''
          : 'Domain configured · route not verified';
      log('Server started · ${shares.length} shared location(s)');
      await refreshAddresses();
    } catch (e) {
      await ftp?.stop();
      await web?.stop();
      ftp = null;
      web = null;
      await DeviceBridge.keepRunning(false, ftpPort);
      status = e is FormatException
          ? e.message
          : e is SocketException
          ? 'Port unavailable or network access blocked. Check the port settings.'
          : 'Could not start. Check folder access and the server settings.';
      log(status);
    } finally {
      busy = false;
      notifyListeners();
    }
    if (running && webAccess == 'quick') unawaited(startInternet());
    if (running && webAccess == 'router') unawaited(startRouter());
    if (running && webAccess == 'webrtc') unawaited(startPeer());
  }

  Future<void> startInternet() async {
    if (busy || !running || web == null || tunnelBusy || webAccess != 'quick')
      return;
    final serving = web!;
    final generation = ++_internetGeneration;
    _verificationGeneration++;
    tunnelBusy = true;
    publicAddress = null;
    tunnelAddress = null;
    tunnelConnected = false;
    routeChecking = false;
    routeDetail = '';
    publicStatus = 'Connecting to Cloudflare…';
    notifyListeners();
    await publicTunnel?.stop();
    if (generation != _internetGeneration || !running || web != serving) return;
    final manager = PublicTunnel(
      launch: tunnelLauncher.launch,
      onLog: (line) {
        if (generation != _internetGeneration) return;
        log('Tunnel: $line');
        notifyListeners();
      },
      onState: (state, url) {
        if (generation != _internetGeneration || web != serving || !running)
          return;
        if (state == 'connected' && url != null) {
          tunnelAddress = url;
          tunnelConnected = true;
          tunnelBusy = false;
          serving.setPublicUrl(url);
          final verification = ++_verificationGeneration;
          publicAddress = null;
          routeChecking = true;
          routeDetail = '';
          publicStatus = 'Tunnel connected · checking public access…';
          status = 'Local FTP and browser access are running';
          log('Tunnel connected: $url');
          notifyListeners();
          unawaited(_verifyPublicRoute(serving, url, generation, verification));
        } else if (state == 'reconnecting' || state == 'disconnected') {
          _verificationGeneration++;
          publicAddress = null;
          tunnelBusy = false;
          tunnelConnected = false;
          routeChecking = false;
          routeDetail = '';
          publicStatus = state == 'reconnecting'
              ? 'Tunnel reconnecting…'
              : 'Tunnel disconnected · local access is still running';
          status = 'Local access is running';
          notifyListeners();
        }
      },
    );
    publicTunnel = manager;
    try {
      final config = await tunnelLauncher.configPath;
      if (generation != _internetGeneration || !running) return;
      await manager.start(
        TunnelOptions(localPort: webPort, configPath: config),
      );
    } on TunnelCancelled {
      /* explicit stop */
    } catch (error) {
      if (generation != _internetGeneration || !running) return;
      final detail = error is PlatformException
          ? error.message ?? error.code
          : error.toString();
      log(PublicTunnel.redact('Tunnel start: $detail', ''));
      publicAddress = null;
      tunnelBusy = false;
      tunnelConnected = false;
      routeChecking = false;
      publicStatus =
          'Could not connect the tunnel. Check internet access and Activity, then retry.';
      log(publicStatus);
      notifyListeners();
    }
  }

  Future<void> recheckPublicAccess() async {
    final serving = web;
    final address = tunnelAddress;
    if (!running ||
        serving == null ||
        address == null ||
        !tunnelConnected ||
        routeChecking ||
        busy)
      return;
    publicAddress = null;
    routeChecking = true;
    routeDetail = '';
    publicStatus = 'Tunnel connected · checking public access…';
    status = 'Local FTP and browser access are running';
    notifyListeners();
    await _verifyPublicRoute(
      serving,
      address,
      _internetGeneration,
      ++_verificationGeneration,
    );
  }

  Future<void> _verifyPublicRoute(
    WebHost serving,
    Uri address,
    int generation,
    int verification,
  ) async {
    String? lastDetail;
    for (var attempt = 0; attempt < _routeRetryDelays.length; attempt++) {
      if (attempt > 0) await Future<void>.delayed(_routeRetryDelays[attempt]);
      if (!running ||
          web != serving ||
          generation != _internetGeneration ||
          verification != _verificationGeneration)
        return;
      publicStatus =
          'Checking public access (${attempt + 1}/${_routeRetryDelays.length})…';
      notifyListeners();
      PublicRouteCheck result;
      try {
        result =
            await (_routeChecker?.call(serving, address) ??
                serving.checkPublicRoute(address: address));
      } catch (error) {
        result = PublicRouteCheck.failed(
          'Public URL check failed (${error.runtimeType}).',
          retryable: false,
        );
      }
      if (!running ||
          web != serving ||
          generation != _internetGeneration ||
          verification != _verificationGeneration)
        return;
      routeDetail = result.detail;
      if (result.verified) {
        publicAddress = address;
        tunnelBusy = false;
        routeChecking = false;
        publicStatus = 'Public web access is online';
        status = 'FTP is running · public web access is online';
        log('Public web route verified: ${address.host}');
        notifyListeners();
        return;
      }
      if (result.detail != lastDetail ||
          attempt == _routeRetryDelays.length - 1)
        log('Public URL check ${attempt + 1}: ${result.detail}');
      lastDetail = result.detail;
      notifyListeners();
      if (!result.retryable) break;
    }
    if (!running ||
        web != serving ||
        generation != _internetGeneration ||
        verification != _verificationGeneration)
      return;
    tunnelBusy = false;
    routeChecking = false;
    publicAddress = null;
    publicStatus =
        'Tunnel connected · public access not verified on this device';
    status = 'Local FTP and browser access are running';
    notifyListeners();
  }

  Future<void> stop() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      _modeGeneration++;
      _internetGeneration++;
      _verificationGeneration++;
      publicAddress = null;
      tunnelAddress = null;
      tunnelBusy = false;
      tunnelConnected = false;
      routeChecking = false;
      routeDetail = '';
      publicStatus = 'Not connected';
      await publicTunnel?.stop();
      publicTunnel = null;
      try {
        await DeviceBridge.channel.invokeMethod('stopPeerHost');
      } catch (_) {}
      await peerHost?.close();
      peerHost = null;
      peerUrl = null;
      peerStatus = 'Not connected';
      peerRoutes.clear();
      await router?.close();
      router = null;
      routerUrl = null;
      routerBusy = false;
      routerStatus = 'Not configured';
      await ftp?.stop();
      await web?.stop();
      ftp = null;
      web = null;
      running = false;
      clients.clear();
      for (final value in transfers.values) {
        if (value['state'] == 'active') value['state'] = 'stopped';
      }
      await DeviceBridge.keepRunning(false, ftpPort);
      status = 'Server stopped';
      domainStatus = '';
      log(status);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  List<Map<String, dynamic>> get peerIceServers {
    final result = PeerHost.iceServers(peerIceJson);
    if (peerStun.trim().isNotEmpty) result.add({'urls': peerStun.trim()});
    if (peerTurn.trim().isNotEmpty)
      result.add({
        'urls': peerTurn.trim(),
        'username': peerTurnUser,
        'credential': peerTurnPassword,
      });
    return PeerHost.iceServers(jsonEncode(result));
  }

  Future<void> startPeer() async {
    if (!running || webAccess != 'webrtc' || peerHost != null) return;
    final generation = ++_modeGeneration;
    peerStatus = 'Starting WebRTC…';
    peerUrl = null;
    peerRoutes.clear();
    notifyListeners();
    try {
      final script = await rootBundle.loadString('assets/peer/host.js');
      if (generation != _modeGeneration || !running) return;
      final backend = PeerHost.backendUrl(peerBackend);
      final helper = PeerHost(
        files: PeerFiles(
          shares: Shares(List.of(shares)),
          username: username,
          password: password,
          onEvent: event,
        ),
        script: script,
        config: {
          'backend': backend.toString(),
          'hostToken': peerHostToken.trim(),
          'room': peerRoom.isEmpty ? randomToken(12) : peerRoom,
          'joinKey': peerJoinKey,
          'iceServers': peerIceServers,
          'relayOnly': peerRelayOnly,
        },
        onStatus: (data) {
          if (!running || generation != _modeGeneration) return;
          final kind = data['state'];
          if (kind == 'ready') {
            final url = Uri.tryParse(data['url'] as String? ?? '');
            if (url != null && url.origin == backend.origin) peerUrl = url;
            peerStatus = 'WebRTC is ready · waiting for a connection';
          } else if (kind == 'connected') {
            final id = data['peer'] as String? ?? '';
            final route = data['route'] == 'relay' ? 'TURN relay' : 'Direct';
            if (peerRoutes[id] != route) log('WebRTC connected · $route');
            peerRoutes[id] = route;
            peerStatus = '${data['count'] ?? 1} connection(s) · $route';
          } else if (kind == 'peers') {
            if (data['count'] == 0) {
              peerRoutes.clear();
              peerStatus = 'WebRTC is ready · waiting for a connection';
            }
          } else if (kind == 'error') {
            peerStatus = 'WebRTC: ${data['detail'] ?? 'Connection failed'}';
            log(peerStatus);
          } else if (kind == 'connecting') {
            peerUrl = null;
            peerStatus = 'Connecting to your signaling backend…';
          } else if (kind == 'reconnecting') {
            peerStatus = 'WebRTC is checking the connection…';
          }
          notifyListeners();
        },
      );
      peerHost = helper;
      final url = await helper.start();
      if (generation != _modeGeneration || !running) {
        await helper.close();
        return;
      }
      await DeviceBridge.channel.invokeMethod('startPeerHost', {
        'url': url.toString(),
      });
    } catch (error) {
      if (generation != _modeGeneration || !running) return;
      peerStatus = error is PlatformException
          ? error.message ?? 'WebRTC engine could not start'
          : 'WebRTC could not start. Check the backend and ICE settings.';
      log(peerStatus);
      await peerHost?.close();
      peerHost = null;
      notifyListeners();
    }
  }

  Future<void> startRouter() async {
    if (!running || webAccess != 'router' || routerBusy) return;
    final generation = ++_modeGeneration;
    routerBusy = true;
    routerUrl = null;
    routerStatus = routerStrategy == 'manual'
        ? 'Manual forwarding · external access is not verified'
        : 'Discovering your router…';
    notifyListeners();
    try {
      var wan = publicFtpAddress;
      final local = selectedAddress;
      if (local == null)
        throw const RouterFault('Connect to a local network first.');
      if (routerStrategy == 'upnp') {
        final gateway = await RouterGateway.discover(
          localAddress: local,
          owner: 'FTP Server ${randomToken(9)}',
          description: routerDescription.isEmpty
              ? null
              : Uri.tryParse(routerDescription),
        );
        if (generation != _modeGeneration || !running) {
          await gateway.close();
          return;
        }
        router = gateway;
        if (wan.isEmpty) wan = await gateway.externalAddress();
        final mappings = [
          PortMapping(externalWebPort, routerTls ? httpsPort : webPort),
        ];
        if (routerForwardFtp) {
          mappings.add(PortMapping(externalFtpPort, ftpPort));
          for (var p = 50000; p <= 50031; p++) {
            mappings.add(PortMapping(p, p));
          }
        }
        if (mappings.map((v) => v.external).toSet().length != mappings.length)
          throw const RouterFault(
            'External browser and FTP ports must be distinct and outside the passive FTP range.',
          );
        final url = WebHost.parsePublicUrl(domain);
        if (url != null && url.port != externalWebPort)
          throw const RouterFault(
            'The public URL port must match the external browser port.',
          );
        await gateway.map(
          mappings,
          onError: (message) {
            if (generation == _modeGeneration && running) {
              routerStatus = message;
              log('Router: $message');
              notifyListeners();
            }
          },
        );
        if (generation != _modeGeneration || !running) {
          await gateway.close();
          return;
        }
        routerStatus = RouterGateway.publicAddress(wan)
            ? 'Router mappings active · external access is not verified'
            : 'Mappings active, but the router reports upstream NAT. Public access may need another mapping or a different mode.';
        log('Router: ${mappings.length} TCP mapping(s) added for $local');
      }
      if (generation != _modeGeneration || !running) return;
      ftp?.publicAddress = wan.isEmpty ? null : wan;
      routerUrl = WebHost.parsePublicUrl(domain);
      if (routerUrl == null &&
          InternetAddress.tryParse(wan)?.type == InternetAddressType.IPv4) {
        routerUrl = Uri(
          scheme: routerTls ? 'https' : 'http',
          host: wan,
          port: externalWebPort,
        );
      }
      web?.setPublicUrl(routerUrl);
    } catch (error) {
      if (generation != _modeGeneration || !running) return;
      await router?.close();
      router = null;
      routerStatus = error is RouterFault
          ? '$error'
          : 'Router setup failed. Check the router and forwarding settings.';
      log('Router: $routerStatus');
    } finally {
      if (generation == _modeGeneration) {
        routerBusy = false;
        notifyListeners();
      }
    }
  }

  Future<void> verifyDomain() async {
    if (!running || web == null || domain.isEmpty) return;
    final verifying = web!;
    domainStatus = 'Checking the public route…';
    notifyListeners();
    try {
      final result = await verifying.checkPublicRoute();
      if (web != verifying || !running) return;
      domainStatus = result.verified
          ? 'Verified · this domain reaches this device'
          : 'Not verified · ${result.detail}';
    } catch (_) {
      if (web != verifying || !running) return;
      domainStatus =
          'Not reachable · check DNS, HTTPS and the tunnel or router';
    }
    notifyListeners();
  }

  Future<void> setTheme(String value) async {
    theme = value;
    notifyListeners();
    await save();
  }
}
