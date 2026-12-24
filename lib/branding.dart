import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_version.dart';

const appName = 'RakkoDock';
const appSite = 'https://rakkodock.aditusan.dev/';
const studioSite = 'https://aditusan.dev/';
const repository = 'https://github.com/Sentinel-Android/$appName';
const playStore =
    'https://play.google.com/store/apps/details?id=dev.aditusan.ftp';
// Once a Store listing exists, set the product ID when building this app.
const windowsProductId = String.fromEnvironment('MICROSOFT_STORE_PRODUCT_ID');
const windowsStore = windowsProductId == ''
    ? 'https://apps.microsoft.com/search?query=$appName'
    : 'https://apps.microsoft.com/detail/$windowsProductId';

const _links = MethodChannel('dev.aditusan/brand');
Future<void> _copy(BuildContext context, String url) async {
  try {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Link copied')));
  } on PlatformException {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
  }
}

Future<void> _open(BuildContext context, String url) async {
  try {
    if (await _links.invokeMethod<bool>('open', url) == true) return;
  } on PlatformException {
    // Offer a copyable link on devices without a suitable handler.
  } on MissingPluginException {
    // A preview host can still show the address.
  }
  if (context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Couldn’t open this link'),
        content: SelectableText(url),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _copy(context, url);
            },
            child: const Text('Copy link'),
          ),
        ],
      ),
    );
  }
}

// These tokens are taken from the Aditusan theme colour sheet.
const _light = (
  bg: Color(0xFFF6F2FF),
  surface: Color(0xFFFFFFFF),
  text: Color(0xFF101C30),
  muted: Color(0xFF4F5D71),
  fill: Color(0xFF7940D9),
  label: Color(0xFFFFFFFF),
  edge: null,
  press: Color(0xFF6D3AC3),
  hover: Color(0xFF743DCF),
  alt: Color(0xFFE9DFFF),
  altLabel: Color(0xFF6431B4),
  altEdge: Color(0xFF7143BD),
  altHover: Color(0xFFE2D6FB),
  altPress: Color(0xFFDDCFF8),
  off: Color(0xFFE9EBEC),
  offLabel: Color(0xFF536072),
  focus: Color(0xFF6431B4),
);
const _dark = (
  bg: Color(0xFF151225),
  surface: Color(0xFF231D36),
  text: Color(0xFFF7F9FF),
  muted: Color(0xFFBEC7D6),
  fill: Color(0xFFBC9AFF),
  label: Color(0xFF0B172B),
  edge: null,
  press: Color(0xFFC3A4FF),
  hover: Color(0xFFBF9FFF),
  alt: Color(0xFF372752),
  altLabel: Color(0xFFD3BCFF),
  altEdge: Color(0xFFAA8BEA),
  altHover: Color(0xFF3F2E5B),
  altPress: Color(0xFF453462),
  off: Color(0xFF363148),
  offLabel: Color(0xFFB9C0D0),
  focus: Color(0xFFD3BCFF),
);
ThemeData brandTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? _dark : _light;
  final line = Color.lerp(p.surface, p.text, .16)!;
  final colors = ColorScheme.fromSeed(seedColor: p.fill, brightness: brightness)
      .copyWith(
        surface: p.surface,
        onSurface: p.text,
        onSurfaceVariant: p.muted,
        surfaceTint: Colors.transparent,
        surfaceContainerLowest: p.surface,
        surfaceContainerLow: p.surface,
        surfaceContainer: p.surface,
        surfaceContainerHigh: Color.lerp(p.surface, p.alt, .40),
        surfaceContainerHighest: Color.lerp(p.surface, p.alt, .75),
        outline: p.muted,
        outlineVariant: line,
        primary: p.focus,
        onPrimary: p.surface,
        secondary: p.focus,
        onSecondary: p.surface,
        primaryContainer: p.alt,
        onPrimaryContainer: p.altLabel,
        secondaryContainer: p.alt,
        onSecondaryContainer: p.altLabel,
        tertiary: p.focus,
        tertiaryContainer: p.alt,
        onTertiaryContainer: p.altLabel,
      );
  ButtonStyle action(bool primary) {
    final edge = primary ? p.edge : p.altEdge;
    return ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) return p.off;
        if (s.contains(WidgetState.pressed))
          return primary ? p.press : p.altPress;
        if (s.contains(WidgetState.hovered))
          return primary ? p.hover : p.altHover;
        return primary ? p.fill : p.alt;
      }),
      foregroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled)
            ? p.offLabel
            : (primary ? p.label : p.altLabel),
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      side: WidgetStateProperty.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) return BorderSide.none;
        if (s.contains(WidgetState.focused))
          return BorderSide(color: p.focus, width: 2);
        return edge == null ? BorderSide.none : BorderSide(color: edge);
      }),
    );
  }

  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.surface,
    dividerColor: line,
    focusColor: p.focus.withValues(alpha: .18),
    appBarTheme: AppBarTheme(
      backgroundColor: p.surface,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      indicatorColor: p.alt,
      surfaceTintColor: Colors.transparent,
    ),
    filledButtonTheme: FilledButtonThemeData(style: action(true)),
    elevatedButtonTheme: ElevatedButtonThemeData(style: action(true)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: action(false)),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.offLabel : null,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.fill,
      foregroundColor: p.label,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: line),
      ),
    ),
  );
}

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(size * .24),
    ),
    padding: EdgeInsets.all(size * .06),
    child: Image.asset(
      'assets/brand/logo.png',
      excludeFromSemantics: true,
      cacheWidth: (MediaQuery.devicePixelRatioOf(context) * size).ceil().clamp(
        96,
        1254,
      ),
      filterQuality: FilterQuality.medium,
    ),
  );
}

class BrandTitle extends StatelessWidget {
  const BrandTitle({super.key});
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandLogo(size: 34),
        SizedBox(width: 10),
        Text(appName, style: TextStyle(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

class StudioMark extends StatelessWidget {
  const StudioMark({super.key, required this.width});
  final double width;
  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/brand/studio-${Theme.of(context).brightness.name}.png',
    semanticLabel: 'aditusan.dev, The Independent Studio',
    fit: BoxFit.contain,
    width: width,
    height: width * .34,
    filterQuality: FilterQuality.medium,
  );
}

/// Only used on cold starts. Rebuilding the theme or returning from Settings
/// keeps this state, including the completed animation.
class BrandLaunch extends StatefulWidget {
  const BrandLaunch({super.key, required this.child});
  final Widget child;
  @override
  State<BrandLaunch> createState() => _BrandLaunchState();
}

class _BrandLaunchState extends State<BrandLaunch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2100),
    animationBehavior: AnimationBehavior.preserve,
  );
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _progress.forward();
    });
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _progress,
      child: widget.child,
      builder: (context, child) {
        if (_progress.isCompleted) return child!;
        final t = _progress.value;
        final fade = reduced
            ? (t < .55 ? 0.0 : 1.0)
            : const Interval(.48, .62, curve: Curves.easeInOut).transform(t);
        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _progress.value = 1,
            child: Semantics(
              hint: 'Tap to skip',
              child: SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Opacity(
                            opacity: 1 - fade,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const BrandLogo(size: 136),
                                const SizedBox(height: 18),
                                Text(
                                  appName,
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -.7,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          Opacity(
                            opacity: fade,
                            child: const StudioMark(width: 232),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(
    this.icon,
    this.label,
    this.details,
    this.url, {
    this.current = false,
  });
  final IconData icon;
  final String label, details, url;
  final bool current;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Icon(icon, color: c.primary),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        details,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant),
      ),
      trailing: Icon(Icons.open_in_new_rounded, size: 18, color: c.primary),
      tileColor: current ? c.secondaryContainer : null,
      onTap: () => _open(context, url),
      onLongPress: () => _copy(context, url),
    );
  }
}

class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () => _open(context, appSite),
            onLongPress: () => _copy(context, appSite),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const BrandLogo(size: 58),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          appName,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Version $appVersion',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'rakkodock.aditusan.dev',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.open_in_new_rounded,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          const _Link(
            Icons.code_rounded,
            'GitHub repository',
            'Sentinel-Android/$appName',
            repository,
          ),
        ],
      ),
    );
  }
}

class BrandDownloads extends StatelessWidget {
  const BrandDownloads({super.key});
  @override
  Widget build(BuildContext context) {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final phone = _Link(
      Icons.android_rounded,
      'Google Play',
      windows ? 'Android phone' : 'Android phone · This device',
      playStore,
      current: !windows,
    );
    final pc = _Link(
      Icons.window_rounded,
      'Microsoft Store',
      windows ? 'Windows PC · This device' : 'Windows PC',
      windowsStore,
      current: windows,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Text(
              'Downloads',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
          ),
          if (windows) ...[pc, phone] else ...[phone, pc],
        ],
      ),
    );
  }
}

class BrandFooter extends StatelessWidget {
  const BrandFooter({super.key});
  @override
  Widget build(BuildContext context) => Center(
    child: InkWell(
      onTap: () => _open(context, studioSite),
      onLongPress: () => _copy(context, studioSite),
      borderRadius: BorderRadius.circular(12),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 18, vertical: 20),
        child: StudioMark(width: 126),
      ),
    ),
  );
}
