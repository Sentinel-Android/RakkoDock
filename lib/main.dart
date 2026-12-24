import 'dart:async';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_version.dart';
import 'branding.dart';
import 'core/storage.dart';
import 'core/web_server.dart';
import 'platform/device_bridge.dart';
import 'server_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Cloudflare cloudflared',
    ], await rootBundle.loadString('licenses/cloudflared-APACHE-2.0.txt'));
    yield LicenseEntryWithLineBreaks(
      ['Cloudflared dependencies'],
      await rootBundle.loadString(
        'licenses/cloudflared-dependency-notices.txt',
      ),
    );
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Microsoft WebView2 SDK',
    ], await rootBundle.loadString('licenses/WebView2-LICENSE.txt'));
  });
  final state = ServerState();
  final appearance = Completer<void>();
  unawaited(state.init(onAppearanceReady: () => appearance.complete()));
  await appearance.future;
  runApp(FtpApp(state: state, showLaunch: true));
}

class FtpApp extends StatelessWidget {
  final ServerState state;
  const FtpApp({super.key, required this.state, this.showLaunch = false});
  final bool showLaunch;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      return MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: brandTheme(Brightness.light),
        darkTheme: brandTheme(Brightness.dark),
        themeMode: state.theme == 'light'
            ? ThemeMode.light
            : state.theme == 'dark'
            ? ThemeMode.dark
            : ThemeMode.system,
        builder: (context, child) {
          final theme = Theme.of(context);
          final background = theme.scaffoldBackgroundColor;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              systemNavigationBarColor: background,
              systemNavigationBarDividerColor: background,
              systemNavigationBarIconBrightness:
                  theme.brightness == Brightness.dark
                  ? Brightness.light
                  : Brightness.dark,
              systemNavigationBarContrastEnforced: false,
            ),
            // Paint the inset ourselves: Android 15/16 can ignore bar colors
            // in edge-to-edge mode. SafeArea prevents content covering it.
            child: ColoredBox(
              color: background,
              child: SafeArea(
                top: false,
                left: false,
                right: false,
                child: child!,
              ),
            ),
          );
        },
        home: showLaunch
            ? BrandLaunch(child: ServerHome(state: state))
            : ServerHome(state: state),
      );
    },
  );
}

class ServerHome extends StatefulWidget {
  final ServerState state;
  const ServerHome({super.key, required this.state});
  @override
  State<ServerHome> createState() => _ServerHomeState();
}

class _ServerHomeState extends State<ServerHome> {
  ServerState get s => widget.state;
  int page = 0;
  bool showPassword = false;
  void toast(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    toast('Copied');
  }

  Future<void> save() async {
    try {
      await s.save();
    } catch (_) {
      toast('Could not save settings on this device');
    }
  }

  Future<void> navigate(int index) async {
    await save();
    if (mounted) setState(() => page = index);
  }

  Widget box(
    String title,
    IconData icon,
    List<Widget> children, {
    Widget? action,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 21,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 17,
                  ),
                ),
              ),
              if (action != null) action,
            ],
          ),
          const SizedBox(height: 20),
          ...children,
        ],
      ),
    ),
  );
  Widget muted(String text) => Text(
    text,
    style: TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      height: 1.5,
    ),
  );
  Widget address(String label, String value, {bool enabled = true}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 4),
              SelectableText(
                value,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Copy $label',
          onPressed: enabled ? () => copy(value) : null,
          icon: const Icon(Icons.copy_outlined, size: 19),
        ),
      ],
    ),
  );

  Future<void> addLocation() async {
    try {
      final folder = await DeviceBridge.pickFolder();
      if (folder == null || !mounted) return;
      final location = folder['location'] as String;
      if (s.shares.any((v) => v.location == location)) {
        toast('This folder is already shared');
        return;
      }
      await editLocation(
        location: location,
        label: folder['label'] as String? ?? folder['name'] as String,
        initialName: folder['name'] as String,
        canWrite: folder['writable'] != false,
      );
    } catch (_) {
      toast('Could not select that folder. Try another storage location.');
    }
  }

  Future<void> editLocation({
    Share? existing,
    String? location,
    String? label,
    String? initialName,
    bool canWrite = true,
  }) async {
    final draft = await showDialog<_ShareDraft>(
      context: context,
      builder: (context) => _ShareEditor(
        editing: existing != null,
        initialName: existing?.name ?? initialName ?? 'Shared',
        label: label ?? existing!.label,
        readOnly: existing?.readOnly ?? !canWrite,
        canWrite: canWrite,
        usedNames: s.shares
            .where((v) => v.id != existing?.id)
            .map((v) => v.name.toLowerCase())
            .toSet(),
      ),
    );
    if (draft != null) {
      final share = Share(
        id: existing?.id ?? randomToken(9),
        name: draft.name,
        location: location ?? existing!.location,
        label: label ?? existing!.label,
        readOnly: draft.readOnly,
        storage: DeviceBridge.storage(location ?? existing!.location),
      );
      if (existing != null)
        s.shares[s.shares.indexOf(existing)] = share;
      else
        s.shares.add(share);
      s.changed();
      await save();
    }
  }

  Widget statusCard() => box('Server', Icons.dns_outlined, [
    Row(
      children: [
        Expanded(
          child: Text(
            defaultTargetPlatform == TargetPlatform.windows
                ? 'Your PC'
                : 'Your phone',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Text(
            s.running ? 'Running' : 'Stopped',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    ),
    const SizedBox(height: 10),
    Text(s.status),
    const SizedBox(height: 18),
    SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: s.busy
            ? null
            : s.running
            ? s.stop
            : s.start,
        icon: Icon(s.running ? Icons.stop_rounded : Icons.play_arrow_rounded),
        label: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            s.busy
                ? 'Please wait…'
                : s.running
                ? 'Stop server'
                : 'Start server',
          ),
        ),
      ),
    ),
    const SizedBox(height: 10),
    muted(
      '${s.shares.length} shared locations · ${s.clients.length} FTP connections',
    ),
    if (s.busy)
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: LinearProgressIndicator(),
      ),
  ]);

  Widget loginCard() => box('Access credentials', Icons.lock_outline, [
    setting('Username', s.username, (v) => s.username = v),
    setting(
      'Password',
      s.password,
      (v) => s.password = v,
      secret: !showPassword,
    ),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        TextButton.icon(
          onPressed: () => setState(() => showPassword = !showPassword),
          icon: Icon(
            showPassword
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          label: Text(showPassword ? 'Hide password' : 'Show password'),
        ),
        TextButton.icon(
          onPressed: () => copy(s.password),
          icon: const Icon(Icons.copy_outlined),
          label: const Text('Copy password'),
        ),
        TextButton.icon(
          onPressed: s.running || s.busy
              ? null
              : () {
                  s.password = randomToken(12);
                  s.changed();
                  save();
                },
          icon: const Icon(Icons.refresh),
          label: const Text('Generate password'),
        ),
      ],
    ),
    muted(
      s.running
          ? 'Stop the server to change credentials.'
          : 'Used for FTP, browser and WebRTC file access.',
    ),
  ]);

  Widget networkPicker() => Row(
    children: [
      Expanded(
        child: DropdownButtonFormField<String>(
          key: ValueKey(
            'network:${s.selectedAddress}:${s.addresses.join(',')}',
          ),
          initialValue: s.selectedAddress,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Local network'),
          items: s.addresses
              .map(
                (ip) => DropdownMenuItem(
                  value: ip,
                  child: Text(
                    s.networkLabel(ip),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: s.running || s.busy
              ? null
              : (v) {
                  if (v != null) s.selectAddress(v);
                },
        ),
      ),
      IconButton(
        tooltip: 'Refresh addresses',
        onPressed: s.refreshAddresses,
        icon: const Icon(Icons.refresh),
      ),
    ],
  );

  Widget modeCard() {
    const modes = [
      ('local', 'Local', Icons.wifi),
      ('quick', 'Cloudflare', Icons.cloud_outlined),
      ('router', 'Router', Icons.router_outlined),
      ('webrtc', 'WebRTC', Icons.device_hub_outlined),
    ];
    return box('Connection mode', Icons.swap_horiz_rounded, [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: modes
            .map(
              (mode) => ChoiceChip(
                avatar: Icon(mode.$3, size: 17),
                showCheckmark: false,
                label: Text(mode.$2),
                selected: s.webAccess == mode.$1,
                onSelected: s.running || s.busy
                    ? null
                    : (_) {
                        s.webAccess = mode.$1;
                        s.changed();
                        save();
                      },
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 14),
      muted(switch (s.webAccess) {
        'quick' =>
          'Create a temporary public HTTPS link. File traffic passes through Cloudflare.',
        'router' =>
          'Expose this device through your router. Use automatic UPnP or your own manual forwarding rules.',
        'webrtc' =>
          'Use your own backend to connect a browser to this device. Direct when possible, TURN when needed.',
        _ =>
          'Share with devices on the same network. No internet connection is required.',
      }),
      const SizedBox(height: 18),
      networkPicker(),
      const SizedBox(height: 18),
      Row(
        children: [
          Expanded(
            child: setting(
              'Browser port',
              '${s.webPort}',
              (v) => s.webPort = int.tryParse(v) ?? 0,
              keyboard: TextInputType.number,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: setting(
              'FTP port',
              '${s.ftpPort}',
              (v) => s.ftpPort = int.tryParse(v) ?? 0,
              keyboard: TextInputType.number,
            ),
          ),
        ],
      ),
      if (s.webAccess == 'router') ...routerFields(),
      if (s.webAccess == 'webrtc') ...peerFields(),
      if (s.webAccess == 'local' || s.webAccess == 'quick')
        muted(
          'Windows must allow this application through the firewall on the network you use.',
        ),
    ]);
  }

  List<Widget> routerFields() => [
    const Divider(height: 28),
    DropdownButtonFormField<String>(
      initialValue: s.routerStrategy,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Router setup'),
      items: const [
        DropdownMenuItem(value: 'upnp', child: Text('Automatic · UPnP')),
        DropdownMenuItem(
          value: 'manual',
          child: Text('Manual port forwarding'),
        ),
      ],
      onChanged: s.running || s.busy
          ? null
          : (v) {
              if (v != null) {
                s.routerStrategy = v;
                s.changed();
                save();
              }
            },
    ),
    const SizedBox(height: 18),
    setting(
      'Public browser URL (optional)',
      s.domain,
      (v) => s.domain = v.trim(),
      helper:
          'Your own domain or public URL. Include its external port when needed. DNS must point to your public address.',
    ),
    setting(
      'External browser port',
      '${s.externalWebPort}',
      (v) => s.externalWebPort = int.tryParse(v) ?? 0,
      keyboard: TextInputType.number,
    ),
    setting(
      'Public IPv4 (optional)',
      s.publicFtpAddress,
      (v) => s.publicFtpAddress = v.trim(),
      helper:
          'Automatic mode can read this from the router. Manual mode needs this or a public browser URL.',
    ),
    _SettingsToggle(
      title: 'Serve HTTPS on this device',
      subtitle: 'Use your own certificate chain and private key.',
      value: s.routerTls,
      onChanged: s.running || s.busy
          ? null
          : (v) {
              s.routerTls = v;
              if (v && s.externalWebPort == 8080) s.externalWebPort = 443;
              s.changed();
              save();
            },
    ),
    if (s.routerTls) ...[
      const SizedBox(height: 12),
      setting(
        'Local HTTPS port',
        '${s.httpsPort}',
        (v) => s.httpsPort = int.tryParse(v) ?? 0,
        keyboard: TextInputType.number,
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('HTTPS certificate'),
        children: [
          setting(
            'Certificate chain · PEM',
            s.tlsCertificate,
            (v) => s.tlsCertificate = v,
            lines: 5,
          ),
          setting(
            'Private key · PEM',
            s.tlsPrivateKey,
            (v) => s.tlsPrivateKey = v,
            lines: 5,
            helper: 'Stored in the device’s encrypted settings.',
          ),
        ],
      ),
    ],
    _SettingsToggle(
      title: 'Forward FTP as well',
      subtitle: 'FTP control port and TCP 50000–50031 for passive data.',
      value: s.routerForwardFtp,
      onChanged: s.running || s.busy
          ? null
          : (v) {
              s.routerForwardFtp = v;
              s.changed();
              save();
            },
    ),
    if (s.routerForwardFtp) ...[
      setting(
        'External FTP port',
        '${s.externalFtpPort}',
        (v) => s.externalFtpPort = int.tryParse(v) ?? 0,
        keyboard: TextInputType.number,
      ),
      setting(
        'FTP hostname (optional)',
        s.ftpHostname,
        (v) => s.ftpHostname = v.trim(),
      ),
      muted(
        'Native FTP sends credentials and files without encryption. WebRTC and HTTPS browser access provide encrypted transport.',
      ),
    ],
    if (s.routerStrategy == 'upnp')
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Advanced router configuration'),
        children: [
          setting(
            'Router description URL (optional)',
            s.routerDescription,
            (v) => s.routerDescription = v.trim(),
            helper:
                'A local IPv4 UPnP description URL. Leave empty to discover the router.',
          ),
        ],
      ),
    if (s.routerStrategy == 'manual')
      muted(
        'Forward the external browser port to the local HTTPS port when HTTPS is enabled, or the browser port otherwise. You can also terminate HTTPS in your own reverse proxy.',
      ),
    const SizedBox(height: 12),
    muted(
      'Port forwarding needs a reachable public address. Mapping a router behind carrier NAT may not provide public access.',
    ),
  ];

  List<Widget> peerFields() => [
    const Divider(height: 28),
    setting(
      'Backend URL',
      s.peerBackend,
      (v) => s.peerBackend = v.trim(),
      helper:
          'The HTTPS origin of your signaling backend. Your own domain is supported.',
    ),
    setting(
      'Host API key',
      s.peerHostToken,
      (v) => s.peerHostToken = v.trim(),
      secret: true,
      helper: 'Use the publishing key configured on your backend.',
    ),
    setting(
      'Share ID (optional)',
      s.peerRoom,
      (v) => s.peerRoom = v.trim(),
      helper:
          '8–64 letters, numbers, underscores or hyphens. Leave empty for an automatic ID.',
    ),
    ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('STUN and TURN configuration'),
      subtitle: const Text(
        'Use your backend’s settings, or override them here.',
      ),
      children: [
        setting(
          'STUN URL (optional)',
          s.peerStun,
          (v) => s.peerStun = v.trim(),
        ),
        setting(
          'TURN URL (optional)',
          s.peerTurn,
          (v) => s.peerTurn = v.trim(),
        ),
        setting('TURN username', s.peerTurnUser, (v) => s.peerTurnUser = v),
        setting(
          'TURN credential',
          s.peerTurnPassword,
          (v) => s.peerTurnPassword = v,
          secret: true,
        ),
        setting(
          'ICE servers JSON (optional)',
          s.peerIceJson,
          (v) => s.peerIceJson = v,
          lines: 4,
          helper:
              'Additional RTCIceServer entries. No public STUN or TURN service is preset.',
        ),
      ],
    ),
    _SettingsToggle(
      title: 'Require TURN relay',
      subtitle:
          'Useful for testing your relay or avoiding direct peer addresses.',
      value: s.peerRelayOnly,
      onChanged: s.running || s.busy
          ? null
          : (v) {
              s.peerRelayOnly = v;
              s.changed();
              save();
            },
    ),
    ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Share access key'),
      children: [
        setting(
          'Access key',
          s.peerJoinKey,
          (v) => s.peerJoinKey = v,
          secret: true,
          helper:
              'Included in the share link. File access still requires your username and password.',
        ),
        TextButton.icon(
          onPressed: s.running || s.busy
              ? null
              : () {
                  s.peerJoinKey = randomToken();
                  s.changed();
                  save();
                },
          icon: const Icon(Icons.refresh),
          label: const Text('Generate access key'),
        ),
      ],
    ),
    const SizedBox(height: 10),
    muted(
      'File operations use a WebRTC data channel. Native FTP clients use the local or router address.',
    ),
  ];

  Widget
  locationsCard() => box('Shared locations', Icons.folder_open_outlined, [
    if (s.shares.isEmpty) ...[
      const SizedBox(height: 12),
      const Center(child: Icon(Icons.create_new_folder_outlined, size: 52)),
      const SizedBox(height: 16),
      muted(
        'Choose the folders you want other devices to access. Each appears as a separate location.',
      ),
      const SizedBox(height: 18),
    ],
    for (final share in s.shares)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              Icon(
                share.readOnly
                    ? Icons.folder_outlined
                    : Icons.folder_copy_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '/${share.name}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      share.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      share.readOnly ? 'Read only' : 'Read / write',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                enabled: !s.running && !s.busy,
                onSelected: (value) async {
                  if (value == 'edit') {
                    await editLocation(existing: share);
                  } else {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('Remove ${share.name}?'),
                        content: const Text(
                          'This stops sharing the location. Files on your device stay in place.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('Remove'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true) {
                      s.shares.remove(share);
                      s.changed();
                      await save();
                    }
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove location'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    OutlinedButton.icon(
      onPressed: s.running || s.busy ? null : addLocation,
      icon: const Icon(Icons.add),
      label: const Text('Add location'),
    ),
    const SizedBox(height: 12),
    muted(
      s.running
          ? 'Stop the server to change shared locations.'
          : 'Each location can have its own read/write permission.',
    ),
  ]);
  Widget connectionCard() {
    final ip = s.selectedAddress;
    return box('Connect from another device', Icons.devices_outlined, [
      if (s.webAccess == 'quick') ...[
        Text(
          s.publicStatus,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        if (s.tunnelAddress != null)
          address(
            s.publicAddress == null
                ? 'Public link · not verified'
                : 'Public web URL',
            s.tunnelAddress.toString(),
          ),
        if (s.routeDetail.isNotEmpty) muted(s.routeDetail),
        if (s.running && !s.tunnelBusy && !s.routeChecking && !s.busy)
          OutlinedButton.icon(
            onPressed: s.tunnelConnected
                ? s.recheckPublicAccess
                : s.startInternet,
            icon: const Icon(Icons.refresh),
            label: Text(
              s.tunnelConnected ? 'Check public URL' : 'Retry tunnel',
            ),
          ),
        if (s.tunnelBusy || s.routeChecking) const LinearProgressIndicator(),
        const Divider(height: 28),
      ],
      if (s.webAccess == 'router') ...[
        Text(s.routerStatus),
        if (s.routerBusy) const LinearProgressIndicator(),
        if (s.routerUrl != null) ...[
          const SizedBox(height: 10),
          address('Router browser URL', s.routerUrl.toString()),
          OutlinedButton.icon(
            onPressed: s.running ? s.verifyDomain : null,
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('Check configured route'),
          ),
          if (s.domainStatus.isNotEmpty) muted(s.domainStatus),
        ],
        if (s.routerStrategy == 'manual' && s.running)
          muted(
            'Browser target: ${s.selectedAddress}:${s.routerTls ? s.httpsPort : s.webPort}',
          ),
        if (s.routerForwardFtp && s.ftpHostname.isNotEmpty)
          address(
            'Router FTP address',
            'ftp://${s.ftpHostname}:${s.externalFtpPort}',
          ),
        const Divider(height: 28),
      ],
      if (s.webAccess == 'webrtc') ...[
        Text(
          s.peerStatus,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        if (s.peerUrl != null)
          address('WebRTC share link', s.peerUrl.toString()),
        if (s.peerRoutes.isNotEmpty)
          Wrap(
            spacing: 8,
            children: s.peerRoutes.values
                .map((v) => Chip(label: Text(v)))
                .toList(),
          ),
        const Divider(height: 28),
      ],
      if (ip == null)
        muted('Connect to Wi-Fi or Ethernet, or enable a hotspot.')
      else ...[
        muted(s.networkLabel(ip)),
        const SizedBox(height: 8),
        address('Local browser URL', 'http://$ip:${s.webPort}'),
        address('Local FTP address', 'ftp://$ip:${s.ftpPort}'),
      ],
    ]);
  }

  Widget activityCard() => box(
    'Activity',
    Icons.history,
    [
      if (s.clients.isNotEmpty) ...[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: s.clients.entries
              .map(
                (e) => Chip(
                  avatar: const Icon(Icons.computer, size: 17),
                  label: Text(e.value),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 12),
      ],
      for (final t in s.transfers.values.toList().reversed.take(4))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            t['action'] == 'upload'
                ? Icons.upload_outlined
                : Icons.download_outlined,
          ),
          title: Text(t['path'] as String, overflow: TextOverflow.ellipsis),
          subtitle: Text('${formatBytes(t['bytes'] as int)} · ${t['state']}'),
        ),
      if (s.activity.isEmpty)
        muted(
          'Connections and transfers appear here when the server is running.',
        ),
      for (final line in s.activity.take(12))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Text(line, style: const TextStyle(fontSize: 12)),
        ),
    ],
    action: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Copy activity',
          onPressed: () => copy(s.activityText),
          icon: const Icon(Icons.copy_outlined, size: 20),
        ),
        IconButton(
          tooltip: 'Clear activity',
          onPressed: () {
            s.activity.clear();
            s.changed();
          },
          icon: const Icon(Icons.clear_all, size: 20),
        ),
      ],
    ),
  );

  // Keep supporting copy outside InputDecorator. A label below the outline
  // should never activate its neighbour's text selection or dropdown.
  Widget _fieldHelp(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 5, 12, 0),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget setting(
    String label,
    String value,
    ValueChanged<String> update, {
    bool secret = false,
    TextInputType? keyboard,
    String? helper,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: ValueKey(Object.hash(label, value, s.webAccess)),
          initialValue: value,
          maxLines: lines,
          enabled: !s.running && !s.busy,
          obscureText: secret,
          keyboardType: keyboard,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label),
          onChanged: update,
          onEditingComplete: save,
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        ),
        if (helper != null) _fieldHelp(helper),
      ],
    ),
  );
  List<Widget> settingsSections() => [
    const BrandHeader(),
    const SizedBox(height: 12),
    box('Appearance', Icons.palette_outlined, [
      DropdownButtonFormField<String>(
        initialValue: s.theme,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Theme'),
        items: const [
          DropdownMenuItem(value: 'system', child: Text('System')),
          DropdownMenuItem(value: 'light', child: Text('Light')),
          DropdownMenuItem(value: 'dark', child: Text('Dark')),
        ],
        onChanged: (value) {
          if (value != null) s.setTheme(value);
        },
      ),
      _fieldHelp('System follows your device’s appearance.'),
    ]),
    const SizedBox(height: 12),
    const BrandDownloads(),
    const SizedBox(height: 12),
    box('Licences', Icons.description_outlined, [
      OutlinedButton.icon(
        onPressed: () => showLicensePage(
          context: context,
          applicationName: appName,
          applicationVersion: appVersion,
          applicationIcon: const BrandLogo(size: 48),
        ),
        icon: const Icon(Icons.article_outlined),
        label: const Text('Open source licences'),
      ),
    ]),
    const BrandFooter(),
  ];

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: page == 0,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && page != 0) unawaited(navigate(0));
    },
    child: Scaffold(
      appBar: AppBar(
        title: page == 0 ? const BrandTitle() : const Text('Settings'),
        leading: page == 0 ? null : BackButton(onPressed: () => navigate(0)),
        actions: page == 0
            ? [
                IconButton(
                  tooltip: 'Settings',
                  onPressed: () => navigate(1),
                  icon: const Icon(Icons.settings_outlined),
                ),
              ]
            : [],
      ),
      body: !s.loaded
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      List<Widget> spaced(List<Widget> cards) => cards
                          .expand((v) => [v, const SizedBox(height: 14)])
                          .toList();
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
                        children: page != 0
                            ? settingsSections()
                            : constraints.maxWidth >= 900
                            ? [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: Column(
                                        children: spaced([
                                          statusCard(),
                                          loginCard(),
                                          locationsCard(),
                                        ]),
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      flex: 5,
                                      child: Column(
                                        children: spaced([
                                          modeCard(),
                                          connectionCard(),
                                          activityCard(),
                                        ]),
                                      ),
                                    ),
                                  ],
                                ),
                              ]
                            : spaced([
                                statusCard(),
                                loginCard(),
                                locationsCard(),
                                modeCard(),
                                connectionCard(),
                                activityCard(),
                              ]),
                      );
                    },
                  ),
                ),
              ),
            ),
    ),
  );
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024)
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
}

class _ShareDraft {
  final String name;
  final bool readOnly;
  _ShareDraft(this.name, this.readOnly);
}

class _ShareEditor extends StatefulWidget {
  final String initialName, label;
  final bool readOnly, canWrite, editing;
  final Set<String> usedNames;
  const _ShareEditor({
    required this.initialName,
    required this.label,
    required this.readOnly,
    required this.canWrite,
    required this.editing,
    required this.usedNames,
  });
  @override
  State<_ShareEditor> createState() => _ShareEditorState();
}

class _ShareEditorState extends State<_ShareEditor> {
  late final name = TextEditingController(text: widget.initialName);
  late bool readOnly = widget.readOnly;
  String? error;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.editing ? 'Edit shared location' : 'Add shared location',
    ),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: InputDecoration(
                labelText: 'Name shown to connected devices',
                errorText: error,
              ),
              maxLength: 64,
            ),
            _SettingsToggle(
              title: 'Read only',
              subtitle: 'Allow browsing and downloads',
              value: readOnly,
              onChanged: widget.canWrite
                  ? (v) => setState(() => readOnly = v)
                  : null,
            ),
            const SizedBox(height: 8),
            Text(widget.label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final value = name.text.trim();
          if (value.length > 64 ||
              !validName(value) ||
              widget.usedNames.contains(value.toLowerCase())) {
            setState(
              () => error =
                  'Choose a unique folder name without slashes or control characters',
            );
            return;
          }
          Navigator.pop(context, _ShareDraft(value, readOnly));
        },
        child: const Text('Save'),
      ),
    ],
  );
}

/// Keeps pointer interaction on the switch while exposing one accessible control.
class _SettingsToggle extends StatelessWidget {
  final String title, subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _SettingsToggle({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disabled = onChanged == null;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: disabled
                          ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: disabled
                          ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}
