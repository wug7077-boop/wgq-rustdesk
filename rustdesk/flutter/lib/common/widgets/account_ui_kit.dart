import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../common.dart' hide Dialog;
import '../shared_state.dart';

/// Shared light/dark design tokens ported 1:1 from `@wgq/workbench-ui` (`tokens.css` + `workbench.css`).
/// Compatible with Flutter Material 2 (`useMaterial3: false`) across Windows, Linux, and Android.
class AccountPalette {
  final bool isDark;
  final Color bg;
  final Color card;
  final Color surface2;
  final Color appBar;
  final Color text;
  final Color muted;
  final Color subtle;
  final Color border;
  final Color border2;
  final Color border3;
  final Color inputFill;
  final Color primary;
  final Color primaryHover;
  final Color primarySoft;
  final Color primaryText;
  final Color ok;
  final Color okSoft;
  final Color okText;
  final Color warn;
  final Color warnSoft;
  final Color warnText;
  final Color danger;
  final Color dangerSoft;
  final Color purple;
  final Color purpleSoft;
  final Color hover;
  final Color hoverDanger;

  // Constant high-contrast dark terminal surface (`--wb-term-*`)
  static const Color termBg = Color(0xFF0D1117);
  static const Color termBar = Color(0xFF161B22);
  static const Color termBorder = Color(0x3894A3B8);
  static const Color termFg = Color(0xFFDBE7F3);
  static const Color termMuted = Color(0xFF94A3B8);
  static const Color termDotR = Color(0xFFF87171);
  static const Color termDotY = Color(0xFFFBBF24);
  static const Color termDotG = Color(0xFF34D399);

  // Radii (`--wb-radius-*`)
  static const double radiusXs = 7;
  static const double radiusSm = 8;
  static const double radiusMd = 10;
  static const double radiusLg = 14;
  static const double radiusXl = 16;

  const AccountPalette({
    required this.isDark,
    required this.bg,
    required this.card,
    required this.surface2,
    required this.appBar,
    required this.text,
    required this.muted,
    required this.subtle,
    required this.border,
    required this.border2,
    required this.border3,
    required this.inputFill,
    required this.primary,
    required this.primaryHover,
    required this.primarySoft,
    required this.primaryText,
    required this.ok,
    required this.okSoft,
    required this.okText,
    required this.warn,
    required this.warnSoft,
    required this.warnText,
    required this.danger,
    required this.dangerSoft,
    required this.purple,
    required this.purpleSoft,
    required this.hover,
    required this.hoverDanger,
  });

  static const AccountPalette light = AccountPalette(
    isDark: false,
    bg: Color(0xFFF6F7F9),
    card: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF1F6),
    appBar: Color(0xFFFFFFFF),
    text: Color(0xFF181D27),
    muted: Color(0xFF5C667A),
    subtle: Color(0xFF7B869C),
    border: Color(0x1C0F172A),
    border2: Color(0x330F172A),
    border3: Color(0x4D0F172A),
    inputFill: Color(0xFFFFFFFF),
    primary: Color(0xFF2563EB),
    primaryHover: Color(0xFF1D4ED8),
    primarySoft: Color(0x212563EB),
    primaryText: Color(0xFF2563EB),
    ok: Color(0xFF16A34A),
    okSoft: Color(0x2116A34A),
    okText: Color(0xFF16A34A),
    warn: Color(0xFFD97706),
    warnSoft: Color(0x24D97706),
    warnText: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
    dangerSoft: Color(0x1FDC2626),
    purple: Color(0xFF7C3AED),
    purpleSoft: Color(0x217C3AED),
    hover: Color(0x0C0F172A),
    hoverDanger: Color(0x1ADC2626),
  );

  static const AccountPalette dark = AccountPalette(
    isDark: true,
    bg: Color(0xFF0F1218),
    card: Color(0xFF171C27),
    surface2: Color(0xFF202635),
    appBar: Color(0xFF171C27),
    text: Color(0xFFE7ECF5),
    muted: Color(0xFF94A0B8),
    subtle: Color(0xFF79859E),
    border: Color(0x2B94A3B8),
    border2: Color(0x4D94A3B8),
    border3: Color(0x6B94A3B8),
    inputFill: Color(0xFF11151E),
    primary: Color(0xFF4F8CFF),
    primaryHover: Color(0xFF3B7BFF),
    primarySoft: Color(0x2B4F8CFF),
    primaryText: Color(0xFF4F8CFF),
    ok: Color(0xFF22C55E),
    okSoft: Color(0x2922C55E),
    okText: Color(0xFF22C55E),
    warn: Color(0xFFF59E0B),
    warnSoft: Color(0x29F59E0B),
    warnText: Color(0xFFF59E0B),
    danger: Color(0xFFF87171),
    dangerSoft: Color(0x29EF4444),
    purple: Color(0xFFA78BFA),
    purpleSoft: Color(0x2E8B5CF6),
    hover: Color(0x0EFFFFFF),
    hoverDanger: Color(0x24EF4444),
  );

  static AccountPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  List<BoxShadow> get shadowSm => [
        BoxShadow(
          color: isDark
              ? const Color(0x52000000)
              : const Color(0x120F172A),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ];

  List<BoxShadow> get softShadow => [
        BoxShadow(
          color: isDark
              ? const Color(0x52000000)
              : const Color(0x170F172A),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
      ];
}

// ---------------------------------------------------------------------------
// Formatting helpers
// ---------------------------------------------------------------------------

String cleanDisplayIp(String raw) {
  var s = raw.trim();
  if (s.toLowerCase().startsWith('::ffff:')) {
    s = s.substring(7);
  }
  return s;
}

String shortOsLabel(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  final lower = t.toLowerCase();
  if (lower.contains('android')) {
    final m = RegExp(r'android\s*(\d+(?:\.\d+)?)', caseSensitive: false)
        .firstMatch(t);
    return m != null ? 'Android ${m.group(1)}' : 'Android';
  }
  if (lower.contains('windows')) {
    final m = RegExp(r'windows\s*(\d+)', caseSensitive: false).firstMatch(t);
    return m != null ? 'Windows ${m.group(1)}' : 'Windows';
  }
  if (lower.contains('mac') || lower.contains('darwin')) {
    return 'macOS';
  }
  if (lower.contains('ios') || lower.contains('iphone') || lower.contains('ipad')) {
    return 'iOS';
  }
  if (lower.contains('ubuntu')) return 'Ubuntu';
  if (lower.contains('debian')) return 'Debian';
  if (lower.contains('linux')) return 'Linux';
  return t.split('/').first.trim();
}

IconData osIconFor(String raw) {
  final lower = raw.toLowerCase();
  if (lower.contains('android')) return Icons.android;
  if (lower.contains('ios') || lower.contains('iphone')) {
    return Icons.phone_iphone;
  }
  if (lower.contains('mac') || lower.contains('darwin')) {
    return Icons.laptop_mac;
  }
  if (lower.contains('windows')) return Icons.desktop_windows;
  if (lower.contains('linux') || lower.contains('ubuntu') || lower.contains('debian')) {
    return Icons.terminal;
  }
  return Icons.computer;
}

String formatGroupedDeviceId(String raw) {
  final cleaned = raw.replaceAll(' ', '').trim();
  if (cleaned.isEmpty) return '-';
  if (!RegExp(r'^\d+$').hasMatch(cleaned) || cleaned.length <= 6) {
    return cleaned;
  }
  final buf = StringBuffer();
  final rem = cleaned.length % 3;
  var idx = 0;
  if (rem > 0) {
    buf.write(cleaned.substring(0, rem));
    idx = rem;
  }
  while (idx < cleaned.length) {
    if (buf.isNotEmpty) buf.write(' ');
    buf.write(cleaned.substring(idx, idx + 3));
    idx += 3;
  }
  return buf.toString();
}

String formatUptimeCompact(int secs) {
  if (secs < 0) secs = 0;
  if (secs < 60) return '${secs}s';
  final d = secs ~/ 86400;
  final h = (secs % 86400) ~/ 3600;
  final m = (secs % 3600) ~/ 60;
  final s = secs % 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m}m';
  return '${m}m ${s}s';
}

String formatShortTimestamp(String iso) {
  final t = iso.trim();
  if (t.isEmpty) return '-';
  final match = RegExp(r'^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})').firstMatch(t);
  if (match != null) {
    return '${match.group(1)} ${match.group(2)}';
  }
  return t.length > 16 ? t.substring(0, 16) : t;
}

String compactServerHost(String url) {
  var s = url.trim();
  if (s.toLowerCase().startsWith('https://')) {
    s = s.substring(8);
  } else if (s.toLowerCase().startsWith('http://')) {
    s = s.substring(7);
  }
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Formats device metadata onto a single compact line (e.g. `ID 1 512 721 019 · Android 14 · 192.168.3.5`).
String singleLineDeviceMeta({
  required String deviceId,
  required String os,
  String? ip,
  String? owner,
}) {
  final parts = <String>[];
  final idText = formatGroupedDeviceId(deviceId);
  parts.add('ID $idText');
  if (owner != null && owner.trim().isNotEmpty) {
    parts.add(owner.trim());
  }
  final osShort = shortOsLabel(os);
  if (osShort.isNotEmpty) {
    parts.add(osShort);
  }
  if (ip != null && ip.trim().isNotEmpty) {
    parts.add(cleanDisplayIp(ip));
  }
  return parts.join(' · ');
}

// ---------------------------------------------------------------------------
// Reusable UI components
// ---------------------------------------------------------------------------

class AccountSurfaceCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final bool elevated;

  const AccountSurfaceCard({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.all(15),
    this.margin,
    this.color,
    this.borderColor,
    this.radius = AccountPalette.radiusLg,
    this.elevated = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? p.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? p.border, width: 1),
        boxShadow: elevated ? p.shadowSm : null,
      ),
      child: child,
    );
  }
}

/// Animated status dot matching `.wb-dot` / `.wb-dot.is-pulse`.
class WbStatusDot extends StatefulWidget {
  final Color color;
  final double size;
  final bool pulse;

  const WbStatusDot({
    Key? key,
    required this.color,
    this.size = 8,
    this.pulse = false,
  }) : super(key: key);

  @override
  State<WbStatusDot> createState() => _WbStatusDotState();
}

class _WbStatusDotState extends State<WbStatusDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    if (widget.pulse) _startPulse();
  }

  void _startPulse() {
    _ctrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant WbStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulse && _ctrl == null) {
      _startPulse();
    } else if (!widget.pulse && _ctrl != null) {
      _ctrl?.dispose();
      _ctrl = null;
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.pulse || _ctrl == null) {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }
    return AnimatedBuilder(
      animation: _ctrl!,
      builder: (_, __) {
        final t = _ctrl!.value;
        final spread = t < 0.6 ? (t / 0.6) * 4.5 : 0.0;
        final opacity = t < 0.6 ? (1.0 - t / 0.6) * 0.45 : 0.0;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: opacity > 0
                ? [
                    BoxShadow(
                      color: widget.color.withOpacity(opacity),
                      spreadRadius: spread,
                      blurRadius: 0,
                    ),
                  ]
                : null,
          ),
        );
      },
    );
  }
}

/// 4-card operational overview strip matching `.wb-hero-grid` > `.wb-hero-card`.
class WbHeroCard extends StatelessWidget {
  final String label;
  final Widget value;
  final String? sub;
  final Widget? topTrailing;
  final bool highlight;
  final VoidCallback? onTap;

  const WbHeroCard({
    Key? key,
    required this.label,
    required this.value,
    this.sub,
    this.topTrailing,
    this.highlight = false,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    final inner = Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: highlight ? p.okSoft : p.card,
        borderRadius: BorderRadius.circular(AccountPalette.radiusMd),
        border: Border.all(
          color: highlight ? p.ok.withOpacity(0.35) : p.border,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: p.muted,
                  ),
                ),
              ),
              if (topTrailing != null) ...[
                const SizedBox(width: 6),
                topTrailing!,
              ],
            ],
          ),
          const SizedBox(height: 5),
          value,
          if (sub != null && sub!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              sub!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.subtle),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return inner;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AccountPalette.radiusMd),
        hoverColor: p.hover,
        onTap: onTap,
        child: inner,
      ),
    );
  }
}

class WbHeroGrid extends StatelessWidget {
  final List<Widget> children;
  final int desktopColumns;
  final int mobileColumns;
  final double breakpoint;

  const WbHeroGrid({
    Key? key,
    required this.children,
    this.desktopColumns = 4,
    this.mobileColumns = 2,
    this.breakpoint = 740,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final isWide = c.maxWidth >= breakpoint;
        final cols = isWide ? desktopColumns : mobileColumns;
        final gap = isWide ? 10.0 : 8.0;
        final itemW = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: children
              .map((w) => SizedBox(width: itemW > 0 ? itemW : null, child: w))
              .toList(),
        );
      },
    );
  }
}

/// Segmented pill tab bar matching `.wb-seg-tabs` > `.wb-seg-tab`.
class WbSegTabItem {
  final String label;
  final IconData? icon;
  final String? badge;

  const WbSegTabItem({
    required this.label,
    this.icon,
    this.badge,
  });
}

class WbSegmentedTabs extends StatelessWidget {
  final List<WbSegTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const WbSegmentedTabs({
    Key? key,
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(AccountPalette.radiusMd),
          border: Border.all(color: p.border, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(items.length, (i) {
            final item = items[i];
            final active = i == selectedIndex;
            return Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 3),
              child: InkWell(
                borderRadius: BorderRadius.circular(AccountPalette.radiusXs),
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active ? p.card : Colors.transparent,
                    borderRadius:
                        BorderRadius.circular(AccountPalette.radiusXs),
                    border: active
                        ? Border.all(color: p.border, width: 1)
                        : Border.all(color: Colors.transparent, width: 1),
                    boxShadow: active ? p.shadowSm : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.icon != null) ...[
                        Icon(
                          item.icon,
                          size: 14,
                          color: active ? p.primaryText : p.muted,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w500,
                          color: active ? p.text : p.muted,
                        ),
                      ),
                      if (item.badge != null && item.badge!.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: active ? p.primarySoft : p.card,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.badge!,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'monospace',
                              color: active ? p.primaryText : p.muted,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// Filter pill matching `.wb-filter-pill`.
class WbFilterPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const WbFilterPill({
    Key? key,
    required this.label,
    required this.active,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? p.primarySoft : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? p.primary : p.border,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? p.primaryText : p.muted,
          ),
        ),
      ),
    );
  }
}

/// High-contrast dark terminal surface matching `.wb-term` across light/dark modes.
class WbTerminalBox extends StatelessWidget {
  final String title;
  final String text;
  final String? emptyText;
  final double? maxHeight;
  final bool expand;
  final Widget? trailing;

  const WbTerminalBox({
    Key? key,
    required this.title,
    required this.text,
    this.emptyText,
    this.maxHeight,
    this.expand = false,
    this.trailing,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bodyChild = text.trim().isEmpty && emptyText != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                emptyText!,
                style: const TextStyle(
                  color: AccountPalette.termMuted,
                  fontSize: 12,
                ),
              ),
            ),
          )
        : SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            child: SelectableText(
              text,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.55,
                color: AccountPalette.termFg,
              ),
            ),
          );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AccountPalette.termBg,
        borderRadius: BorderRadius.circular(AccountPalette.radiusMd),
        border: Border.all(color: AccountPalette.termBorder, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: const BoxDecoration(
              color: AccountPalette.termBar,
              border: Border(
                bottom:
                    BorderSide(color: AccountPalette.termBorder, width: 1),
              ),
            ),
            child: Row(
              children: [
                const _TermDot(AccountPalette.termDotR),
                const SizedBox(width: 5),
                const _TermDot(AccountPalette.termDotY),
                const SizedBox(width: 5),
                const _TermDot(AccountPalette.termDotG),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: AccountPalette.termMuted,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ),
          if (expand)
            Expanded(child: bodyChild)
          else if (maxHeight != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight!),
              child: bodyChild,
            )
          else
            bodyChild,
        ],
      ),
    );
  }
}

class _TermDot extends StatelessWidget {
  final Color color;
  const _TermDot(this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: color.withOpacity(0.8),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Responsive Workbench modal: centered dialog on desktop/tablet, Bottom Sheet on mobile (<= 640px).
Future<T?> showWbResponsiveModal<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required Widget Function(BuildContext ctx) bodyBuilder,
  List<Widget> Function(BuildContext ctx)? actionsBuilder,
  double desktopMaxWidth = 460,
}) {
  final width = MediaQuery.of(context).size.width;
  final isCompact = width <= 640;

  Widget buildModalContent(BuildContext ctx, bool bottomSheet) {
    final p = AccountPalette.of(ctx);
    final actions = actionsBuilder?.call(ctx) ?? const <Widget>[];
    return Container(
      constraints: BoxConstraints(
        maxWidth: bottomSheet ? double.infinity : desktopMaxWidth,
        maxHeight: MediaQuery.of(ctx).size.height * (bottomSheet ? 0.90 : 0.86),
      ),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: bottomSheet
            ? const BorderRadius.vertical(
                top: Radius.circular(AccountPalette.radiusXl))
            : BorderRadius.circular(AccountPalette.radiusXl),
        border: Border.all(color: p.border2, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(
              bottomSheet ? 15 : 18,
              bottomSheet ? 13 : 15,
              bottomSheet ? 10 : 12,
              bottomSheet ? 12 : 14,
            ),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border, width: 1)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: p.text,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 12, color: p.muted),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 30),
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: Icon(Icons.close, size: 18, color: p.muted),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                bottomSheet ? 15 : 18,
                14,
                bottomSheet ? 15 : 18,
                bottomSheet ? 14 : 16,
              ),
              child: bodyBuilder(ctx),
            ),
          ),
          if (actions.isNotEmpty)
            Container(
              padding: EdgeInsets.fromLTRB(
                bottomSheet ? 15 : 18,
                12,
                bottomSheet ? 15 : 18,
                bottomSheet ? 14 : 15,
              ),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.border, width: 1)),
              ),
              child: bottomSheet
                  ? SafeArea(
                      top: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = actions.length - 1; i >= 0; i--) ...[
                            if (i < actions.length - 1)
                              const SizedBox(height: 8),
                            actions[i],
                          ],
                        ],
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          actions[i],
                        ],
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  if (isCompact) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x850F172A),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: buildModalContent(ctx, true),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    barrierColor: const Color(0x850F172A),
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      child: buildModalContent(ctx, false),
    ),
  );
}

/// Compact Light/Dark theme switch button inspired by `workbench-ui-kit/lib/theme.js`.
class WbThemeToggleButton extends StatelessWidget {
  final bool compact;

  const WbThemeToggleButton({Key? key, this.compact = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    final isDark = p.isDark;
    final nextMode = isDark ? ThemeMode.light : ThemeMode.dark;
    final label = isDark ? '浅色' : '深色';
    final icon = isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined;

    if (compact) {
      return Tooltip(
        message: '切换为$label主题',
        child: InkWell(
          borderRadius: BorderRadius.circular(AccountPalette.radiusSm),
          onTap: () => MyTheme.changeDarkMode(nextMode),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(AccountPalette.radiusSm),
              border: Border.all(color: p.border, width: 1),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 15, color: p.text),
          ),
        ),
      );
    }

    return Tooltip(
      message: '切换为$label主题',
      child: InkWell(
        borderRadius: BorderRadius.circular(AccountPalette.radiusSm),
        onTap: () => MyTheme.changeDarkMode(nextMode),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(AccountPalette.radiusSm),
            border: Border.all(color: p.border2, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: p.muted),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: p.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AccountPill extends StatelessWidget {
  final String label;
  final Color bgColor;
  final Color fgColor;
  final Color? borderColor;
  final bool showDot;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  const AccountPill({
    Key? key,
    required this.label,
    required this.bgColor,
    required this.fgColor,
    this.borderColor,
    this.showDot = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    this.fontSize = 11,
  }) : super(key: key);

  factory AccountPill.blue(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.primarySoft,
        fgColor: p.primaryText,
        showDot: showDot,
      );

  factory AccountPill.green(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.okSoft,
        fgColor: p.okText,
        showDot: showDot,
      );

  factory AccountPill.amber(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.warnSoft,
        fgColor: p.warnText,
        showDot: showDot,
      );

  factory AccountPill.danger(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.dangerSoft,
        fgColor: p.danger,
        showDot: showDot,
      );

  factory AccountPill.purple(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.purpleSoft,
        fgColor: p.purple,
        showDot: showDot,
      );

  factory AccountPill.neutral(AccountPalette p, String label,
          {bool showDot = false}) =>
      AccountPill(
        label: label,
        bgColor: p.surface2,
        fgColor: p.muted,
        showDot: showDot,
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
        border:
            borderColor != null ? Border.all(color: borderColor!, width: 1) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: fgColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: fgColor,
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class AccountIconBadge extends StatelessWidget {
  final IconData icon;
  final Color bgColor;
  final Color fgColor;
  final double size;
  final double iconSize;
  final double radius;
  final Color? borderColor;

  const AccountIconBadge({
    Key? key,
    required this.icon,
    required this.bgColor,
    required this.fgColor,
    this.size = 36,
    this.iconSize = 19,
    this.radius = 10,
    this.borderColor,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(radius),
        border:
            borderColor != null ? Border.all(color: borderColor!, width: 1) : null,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: fgColor),
    );
  }
}

class AccountBanner extends StatelessWidget {
  final String text;
  final IconData? icon;
  final Color bgColor;
  final Color fgColor;
  final Color borderColor;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final bool centerText;

  const AccountBanner({
    Key? key,
    required this.text,
    this.icon,
    required this.bgColor,
    required this.fgColor,
    required this.borderColor,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    this.centerText = false,
  }) : super(key: key);

  factory AccountBanner.ok(AccountPalette p, String text,
          {IconData? icon = Icons.verified_user_outlined, Widget? trailing}) =>
      AccountBanner(
        text: text,
        icon: icon,
        bgColor: p.okSoft,
        fgColor: p.okText,
        borderColor: p.ok.withOpacity(0.28),
        trailing: trailing,
      );

  factory AccountBanner.warn(AccountPalette p, String text,
          {IconData? icon = Icons.warning_amber_rounded, Widget? trailing}) =>
      AccountBanner(
        text: text,
        icon: icon,
        bgColor: p.warnSoft,
        fgColor: p.warnText,
        borderColor: p.warn.withOpacity(0.32),
        trailing: trailing,
      );

  factory AccountBanner.danger(AccountPalette p, String text,
          {IconData? icon = Icons.error_outline, Widget? trailing}) =>
      AccountBanner(
        text: text,
        icon: icon,
        bgColor: p.dangerSoft,
        fgColor: p.danger,
        borderColor: p.danger.withOpacity(0.30),
        trailing: trailing,
      );

  factory AccountBanner.neutral(AccountPalette p, String text,
          {IconData? icon, Widget? trailing, bool centerText = false}) =>
      AccountBanner(
        text: text,
        icon: icon,
        bgColor: p.surface2,
        fgColor: p.muted,
        borderColor: p.border,
        trailing: trailing,
        centerText: centerText,
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisAlignment:
            centerText ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: fgColor),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              text,
              textAlign: centerText ? TextAlign.center : TextAlign.start,
              style: TextStyle(
                color: fgColor,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                height: 1.35,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class AccountFieldLabel extends StatelessWidget {
  final String text;
  const AccountFieldLabel(this.text, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.text,
        ),
      ),
    );
  }
}

InputDecoration accountInputDecoration(
  AccountPalette p, {
  String? hintText,
  String? labelText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  EdgeInsetsGeometry contentPadding =
      const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
}) {
  final radius = BorderRadius.circular(AccountPalette.radiusSm);
  return InputDecoration(
    hintText: hintText,
    labelText: labelText,
    hintStyle: TextStyle(color: p.subtle, fontSize: 13),
    labelStyle: TextStyle(color: p.muted, fontSize: 13),
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: p.inputFill,
    isDense: true,
    contentPadding: contentPadding,
    border: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: p.border2, width: 1),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: p.border2, width: 1),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: p.primary, width: 1.5),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: p.danger, width: 1),
    ),
  );
}

ButtonStyle accountPrimaryBtnStyle(
  AccountPalette p, {
  double height = 36,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 13, vertical: 0),
  double radius = AccountPalette.radiusSm,
}) {
  return ElevatedButton.styleFrom(
    backgroundColor: p.primary,
    foregroundColor: Colors.white,
    disabledBackgroundColor: p.primary.withOpacity(0.45),
    disabledForegroundColor: Colors.white70,
    elevation: 0,
    shadowColor: Colors.transparent,
    minimumSize: Size(0, height),
    padding: padding,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
  );
}

ButtonStyle accountTonalBtnStyle(
  AccountPalette p, {
  double height = 34,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 11, vertical: 0),
  double radius = AccountPalette.radiusSm,
}) {
  return TextButton.styleFrom(
    backgroundColor: p.primarySoft,
    foregroundColor: p.primaryText,
    disabledForegroundColor: p.muted.withOpacity(0.5),
    minimumSize: Size(0, height),
    padding: padding,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
  );
}

ButtonStyle accountOutlineBtnStyle(
  AccountPalette p, {
  double height = 34,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
  double radius = AccountPalette.radiusSm,
}) {
  return OutlinedButton.styleFrom(
    foregroundColor: p.text,
    disabledForegroundColor: p.muted.withOpacity(0.45),
    side: BorderSide(color: p.border2, width: 1),
    backgroundColor: p.card,
    minimumSize: Size(0, height),
    padding: padding,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
  );
}

ButtonStyle accountDangerSoftBtnStyle(
  AccountPalette p, {
  double height = 34,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
  double radius = AccountPalette.radiusSm,
}) {
  return TextButton.styleFrom(
    backgroundColor: Colors.transparent,
    foregroundColor: p.danger,
    disabledForegroundColor: p.danger.withOpacity(0.35),
    minimumSize: Size(0, height),
    padding: padding,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: p.danger.withOpacity(0.65), width: 1),
    ),
    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
  );
}

PreferredSizeWidget accountFlatAppBar(
  BuildContext context, {
  required Widget title,
  bool centerTitle = false,
  bool automaticallyImplyLeading = true,
  List<Widget>? actions,
  PreferredSizeWidget? bottom,
}) {
  final p = AccountPalette.of(context);
  return AppBar(
    backgroundColor: p.appBar,
    foregroundColor: p.text,
    elevation: 0,
    scrolledUnderElevation: 0,
    centerTitle: centerTitle,
    automaticallyImplyLeading: automaticallyImplyLeading,
    titleTextStyle: TextStyle(
      color: p.text,
      fontSize: 17,
      fontWeight: FontWeight.w700,
    ),
    iconTheme: IconThemeData(color: p.text),
    title: title,
    actions: actions,
    bottom: bottom ??
        PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: p.border),
        ),
  );
}

class ConnectionModeBadge extends StatelessWidget {
  final bool direct;
  final String streamType;
  final bool bypassTun;
  final bool compact;
  final bool floating;

  const ConnectionModeBadge({
    Key? key,
    required this.direct,
    required this.streamType,
    this.bypassTun = false,
    this.compact = false,
    this.floating = false,
  }) : super(key: key);

  static Color dotColorFor(bool direct, String streamType) {
    final st = streamType.trim();
    if (st == 'EasyTier') return const Color(0xFF0EA5E9);
    if (!direct) return const Color(0xFFF59E0B);
    if (st == 'LAN') return const Color(0xFF10B981);
    return const Color(0xFF22C55E);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final st = streamType.trim();
    final modeLabel = getConnectionModeLabel(direct, st);
    final dotColor = dotColorFor(direct, st);

    final Color modeBg;
    final Color modeBorder;
    final Color modeText;
    final Color tunBg;
    final Color tunBorder;
    final Color tunText;

    if (floating) {
      modeBg = const Color(0xDE0D1117);
      modeBorder = dotColor.withOpacity(0.62);
      modeText = const Color(0xFFDBE7F3);
      tunBg = const Color(0xDE0D1117);
      tunBorder = const Color(0xB84F8CFF);
      tunText = const Color(0xFFBAE6FD);
    } else if (st == 'EasyTier') {
      modeBg = isDark ? const Color(0x290EA5E9) : const Color(0x210284C7);
      modeBorder = isDark ? const Color(0x660EA5E9) : const Color(0x4D0284C7);
      modeText = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0369A1);
      tunBg = isDark ? const Color(0x2B4F8CFF) : const Color(0x212563EB);
      tunBorder = isDark ? const Color(0x664F8CFF) : const Color(0x4D2563EB);
      tunText = isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    } else if (!direct) {
      modeBg = isDark ? const Color(0x29F59E0B) : const Color(0x24D97706);
      modeBorder = isDark ? const Color(0x66F59E0B) : const Color(0x52D97706);
      modeText = isDark ? const Color(0xFFF59E0B) : const Color(0xFFB45309);
      tunBg = isDark ? const Color(0x2B4F8CFF) : const Color(0x212563EB);
      tunBorder = isDark ? const Color(0x664F8CFF) : const Color(0x4D2563EB);
      tunText = isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    } else if (st == 'LAN') {
      modeBg = isDark ? const Color(0x2922C55E) : const Color(0x2116A34A);
      modeBorder = isDark ? const Color(0x6622C55E) : const Color(0x4D16A34A);
      modeText = isDark ? const Color(0xFF22C55E) : const Color(0xFF16A34A);
      tunBg = isDark ? const Color(0x2B4F8CFF) : const Color(0x212563EB);
      tunBorder = isDark ? const Color(0x664F8CFF) : const Color(0x4D2563EB);
      tunText = isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    } else {
      modeBg = isDark ? const Color(0x2922C55E) : const Color(0x2116A34A);
      modeBorder = isDark ? const Color(0x6622C55E) : const Color(0x4D16A34A);
      modeText = isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
      tunBg = isDark ? const Color(0x2B4F8CFF) : const Color(0x212563EB);
      tunBorder = isDark ? const Color(0x664F8CFF) : const Color(0x4D2563EB);
      tunText = isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
    }

    final fontSize = compact ? 10.0 : (floating ? 11.5 : 11.0);
    final hPad = compact ? 5.5 : (floating ? 9.0 : 7.5);
    final vPad = compact ? 2.0 : (floating ? 4.5 : 3.0);
    final dotSize = compact ? 5.5 : 7.0;
    final shadow = floating
        ? const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ]
        : null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
          decoration: BoxDecoration(
            color: modeBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: modeBorder, width: floating ? 1.0 : 0.8),
            boxShadow: shadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              WbStatusDot(
                color: dotColor,
                size: dotSize,
                pulse: floating && direct,
              ),
              SizedBox(width: compact ? 4 : 6),
              Text(
                modeLabel,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: modeText,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
        if (bypassTun) ...[
          SizedBox(width: compact ? 4 : 6),
          Container(
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
            decoration: BoxDecoration(
              color: tunBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: tunBorder, width: floating ? 1.0 : 0.8),
              boxShadow: shadow,
            ),
            child: Text(
              '已绕过TUN',
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                color: tunText,
                height: 1.1,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class FloatingConnectionModeBadge extends StatefulWidget {
  final String peerId;

  const FloatingConnectionModeBadge({
    Key? key,
    required this.peerId,
  }) : super(key: key);

  @override
  State<FloatingConnectionModeBadge> createState() =>
      _FloatingConnectionModeBadgeState();
}

class _FloatingConnectionModeBadgeState
    extends State<FloatingConnectionModeBadge> {
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    // Ensure ConnectionTypeState is registered before first Obx build so
    // connection_ready events are never missed regardless of init ordering.
    ConnectionTypeState.init(widget.peerId);
  }

  @override
  void didUpdateWidget(covariant FloatingConnectionModeBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peerId != widget.peerId) {
      ConnectionTypeState.init(widget.peerId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tag = ConnectionTypeState.tag(widget.peerId);
    if (!Get.isRegistered<ConnectionType>(tag: tag)) {
      ConnectionTypeState.init(widget.peerId);
    }
    return Obx(() {
      if (!Get.isRegistered<ConnectionType>(tag: tag)) {
        return const SizedBox.shrink();
      }
      final ct = ConnectionTypeState.find(widget.peerId);
      if (!ct.isValid()) {
        return const SizedBox.shrink();
      }
      final secure = ct.secure.value == ConnectionType.strSecure;
      final direct = ct.direct.value == ConnectionType.strDirect;
      final streamType = ct.stream_type.value;
      final bypassTun = ct.bypassTun.value;
      String tooltip;
      try {
        tooltip = getConnectionText(secure, direct, streamType,
            bypassTun: bypassTun);
      } catch (_) {
        final modeLabel = getConnectionModeLabel(direct, streamType);
        tooltip = bypassTun ? '$modeLabel · 已绕过TUN' : modeLabel;
      }
      final dotColor = ConnectionModeBadge.dotColorFor(direct, streamType);
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) {},
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _collapsed = !_collapsed),
            child: Tooltip(
              message: '$tooltip\n点击可${_collapsed ? '展开' : '收起'}',
              child: _collapsed
                  ? Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xDE0D1117),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: dotColor.withOpacity(0.72),
                          width: 1,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: WbStatusDot(
                        color: dotColor,
                        size: 8,
                        pulse: direct,
                      ),
                    )
                  : ConnectionModeBadge(
                      direct: direct,
                      streamType: streamType,
                      bypassTun: bypassTun,
                      floating: true,
                    ),
            ),
          ),
        ),
      );
    });
  }
}
