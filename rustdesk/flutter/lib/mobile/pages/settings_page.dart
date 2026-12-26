import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/setting_widgets.dart';
import 'package:flutter_hbb/desktop/pages/cloud_firewall_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/server_admin_page.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/widgets/account_ui_kit.dart';
import '../../common/widgets/dialog.dart';
import '../../common/widgets/login.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../../models/shortcut_model.dart';
import 'home_page.dart';
import 'mobile_keyboard_shortcuts_page.dart';

class SettingsPage extends StatefulWidget implements PageShape {
  @override
  final title = translate("Settings");

  @override
  final icon = Icon(Icons.settings);

  @override
  final List<Widget> appBarActions = [];

  @override
  State<SettingsPage> createState() => _SettingsState();
}

enum KeepScreenOn {
  never,
  duringControlled,
  serviceOn,
}

String _keepScreenOnToOption(KeepScreenOn value) {
  switch (value) {
    case KeepScreenOn.never:
      return 'never';
    case KeepScreenOn.duringControlled:
      return 'during-controlled';
    case KeepScreenOn.serviceOn:
      return 'service-on';
  }
}

KeepScreenOn optionToKeepScreenOn(String value) {
  switch (value) {
    case 'never':
      return KeepScreenOn.never;
    case 'service-on':
      return KeepScreenOn.serviceOn;
    default:
      return KeepScreenOn.duringControlled;
  }
}

Widget _settingsSectionTitle(
  AccountPalette p,
  String title, {
  double top = 16,
}) {
  return Padding(
    padding: EdgeInsets.fromLTRB(4, top, 4, 6),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: p.muted,
      ),
    ),
  );
}

Widget _settingsGroupCard(AccountPalette p, List<Widget> rows) {
  if (rows.isEmpty) {
    return const SizedBox.shrink();
  }
  final children = <Widget>[];
  for (var i = 0; i < rows.length; i++) {
    if (i > 0) {
      children.add(Divider(height: 1, color: p.border));
    }
    children.add(rows[i]);
  }
  return AccountSurfaceCard(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

Widget _settingActionRow({
  required AccountPalette p,
  IconData? icon,
  Color? iconBg,
  Color? iconFg,
  required String title,
  String? subtitle,
  bool monospaceSubtitle = false,
  Widget? trailing,
  VoidCallback? onTap,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            AccountIconBadge(
              icon: icon,
              bgColor: iconBg ?? p.surface2,
              fgColor: iconFg ?? p.muted,
              size: 32,
              iconSize: 17,
              radius: 9,
            ),
            const SizedBox(width: 11),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.text,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.muted,
                      fontFamily: monospaceSubtitle ? 'monospace' : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
      ),
    ),
  );
}

Widget _settingSwitchRow({
  required AccountPalette p,
  IconData? icon,
  Color? iconBg,
  Color? iconFg,
  required String title,
  String? subtitle,
  required bool value,
  required ValueChanged<bool>? onChanged,
  Widget? extraAction,
}) {
  final disabled = onChanged == null;
  return InkWell(
    onTap: disabled ? null : () => onChanged(!value),
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (icon != null) ...[
            AccountIconBadge(
              icon: icon,
              bgColor: iconBg ?? p.surface2,
              fgColor: iconFg ?? p.muted,
              size: 32,
              iconSize: 17,
              radius: 9,
            ),
            const SizedBox(width: 11),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: disabled ? p.muted : p.text,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: p.muted),
                  ),
                ],
              ],
            ),
          ),
          if (extraAction != null) ...[
            const SizedBox(width: 4),
            extraAction,
          ],
          const SizedBox(width: 6),
          Switch(
            value: value,
            onChanged: onChanged,
            activeColor: p.primary,
            activeTrackColor: p.primary.withOpacity(0.35),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    ),
  );
}

class _SettingsState extends State<SettingsPage> with WidgetsBindingObserver {
  final _hasIgnoreBattery =
      false; //androidVersion >= 26; // remove because not work on every device
  var _ignoreBatteryOpt = false;
  var _enableStartOnBoot = false;
  var _checkUpdateOnStartup = false;
  var _showTerminalExtraKeys = false;
  var _floatingWindowDisabled = false;
  var _keepScreenOn = KeepScreenOn.duringControlled; // relay on floating window
  var _enableAbr = false;
  var _denyLANDiscovery = false;
  var _enableRecordSession = false;
  var _enableHardwareCodec = false;
  var _allowWebSocket = false;
  var _autoRecordIncomingSession = false;
  var _autoRecordOutgoingSession = false;
  var _allowAutoDisconnect = false;
  var _fingerprint = "";
  var _buildDate = "";
  var _myId = "";
  var _autoDisconnectTimeout = "";
  var _hideServer = false;
  var _hideProxy = false;
  var _hideNetwork = false;
  var _hideWebSocket = false;
  var _enableTcpPunch = false;
  var _enableUdpPunch = false;
  var _allowInsecureTlsFallback = false;
  var _disableUdp = false;
  var _enableIpv6Punch = false;
  var _enableWebrtc = false;
  var _enableBypassTun = true;
  var _bypassTunNote = "";
  var _isUsingPublicServer = false;
  var _allowAskForNoteAtEndOfConnection = false;
  var _preventSleepWhileConnected = true;

  _SettingsState() {
    _enableAbr = option2bool(
        kOptionEnableAbr, bind.mainGetOptionSync(key: kOptionEnableAbr));
    _denyLANDiscovery = !option2bool(kOptionEnableLanDiscovery,
        bind.mainGetOptionSync(key: kOptionEnableLanDiscovery));
    _enableRecordSession = option2bool(kOptionEnableRecordSession,
        bind.mainGetOptionSync(key: kOptionEnableRecordSession));
    _enableHardwareCodec = option2bool(kOptionEnableHwcodec,
        bind.mainGetOptionSync(key: kOptionEnableHwcodec));
    _allowWebSocket = mainGetBoolOptionSync(kOptionAllowWebSocket);
    _allowInsecureTlsFallback =
        mainGetBoolOptionSync(kOptionAllowInsecureTLSFallback);
    _disableUdp = bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y';
    _autoRecordIncomingSession = option2bool(kOptionAllowAutoRecordIncoming,
        bind.mainGetOptionSync(key: kOptionAllowAutoRecordIncoming));
    _autoRecordOutgoingSession = option2bool(kOptionAllowAutoRecordOutgoing,
        bind.mainGetLocalOption(key: kOptionAllowAutoRecordOutgoing));
    _allowAutoDisconnect = option2bool(kOptionAllowAutoDisconnect,
        bind.mainGetOptionSync(key: kOptionAllowAutoDisconnect));
    _autoDisconnectTimeout =
        bind.mainGetOptionSync(key: kOptionAutoDisconnectTimeout);
    _hideServer =
        bind.mainGetBuildinOption(key: kOptionHideServerSetting) == 'Y';
    _hideProxy = bind.mainGetBuildinOption(key: kOptionHideProxySetting) == 'Y';
    _hideNetwork =
        bind.mainGetBuildinOption(key: kOptionHideNetworkSetting) == 'Y';
    _hideWebSocket =
        bind.mainGetBuildinOption(key: kOptionHideWebSocketSetting) == 'Y' ||
            isWeb;
    _enableTcpPunch = mainGetLocalBoolOptionSync(kOptionEnableTcpPunch);
    _enableUdpPunch = mainGetLocalBoolOptionSync(kOptionEnableUdpPunch);
    _enableIpv6Punch = mainGetLocalBoolOptionSync(kOptionEnableIpv6Punch);
    _enableWebrtc = mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
    _enableBypassTun = mainGetLocalBoolOptionSync(kOptionEnableBypassTun);
    _allowAskForNoteAtEndOfConnection =
        mainGetLocalBoolOptionSync(kOptionAllowAskForNoteAtEndOfConnection);
    _preventSleepWhileConnected =
        mainGetLocalBoolOptionSync(kOptionKeepAwakeDuringOutgoingSessions);
    _showTerminalExtraKeys =
        mainGetLocalBoolOptionSync(kOptionEnableShowTerminalExtraKeys);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var update = false;

      if (_hasIgnoreBattery) {
        if (await checkAndUpdateIgnoreBatteryStatus()) {
          update = true;
        }
      }

      if (await checkAndUpdateStartOnBoot()) {
        update = true;
      }

      // start on boot depends on ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS and SYSTEM_ALERT_WINDOW
      var enableStartOnBoot =
          await gFFI.invokeMethod(AndroidChannel.kGetStartOnBootOpt);
      if (enableStartOnBoot) {
        if (!await canStartOnBoot()) {
          enableStartOnBoot = false;
          gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, false);
        }
      }

      if (enableStartOnBoot != _enableStartOnBoot) {
        update = true;
        _enableStartOnBoot = enableStartOnBoot;
      }

      var checkUpdateOnStartup =
          mainGetLocalBoolOptionSync(kOptionEnableCheckUpdate);
      if (checkUpdateOnStartup != _checkUpdateOnStartup) {
        update = true;
        _checkUpdateOnStartup = checkUpdateOnStartup;
      }

      var floatingWindowDisabled =
          bind.mainGetLocalOption(key: kOptionDisableFloatingWindow) == "Y" ||
              !await AndroidPermissionManager.check(kSystemAlertWindow);
      if (floatingWindowDisabled != _floatingWindowDisabled) {
        update = true;
        _floatingWindowDisabled = floatingWindowDisabled;
      }

      final keepScreenOn = _floatingWindowDisabled
          ? KeepScreenOn.never
          : optionToKeepScreenOn(
              bind.mainGetLocalOption(key: kOptionKeepScreenOn));
      if (keepScreenOn != _keepScreenOn) {
        update = true;
        _keepScreenOn = keepScreenOn;
      }

      final fingerprint = await bind.mainGetFingerprint();
      if (_fingerprint != fingerprint) {
        update = true;
        _fingerprint = fingerprint;
      }

      final buildDate = await bind.mainGetBuildDate();
      if (_buildDate != buildDate) {
        update = true;
        _buildDate = buildDate;
      }

      final myId = await bind.mainGetMyId();
      if (_myId != myId) {
        update = true;
        _myId = myId;
      }

      final isUsingPublicServer = await bind.mainIsUsingPublicServer();
      if (_isUsingPublicServer != isUsingPublicServer) {
        update = true;
        _isUsingPublicServer = isUsingPublicServer;
      }

      try {
        final rawStatus = await bind.mainBypassTunStatus();
        final decoded = jsonDecode(rawStatus);
        if (decoded is Map<String, dynamic>) {
          final note = (decoded['note'] ?? '').toString();
          if (note != _bypassTunNote) {
            update = true;
            _bypassTunNote = note;
          }
        }
      } catch (_) {}

      if (update) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      () async {
        final ibs = await checkAndUpdateIgnoreBatteryStatus();
        final sob = await checkAndUpdateStartOnBoot();
        if (ibs || sob) {
          setState(() {});
        }
      }();
    }
  }

  Future<bool> checkAndUpdateIgnoreBatteryStatus() async {
    final res = await AndroidPermissionManager.check(
        kRequestIgnoreBatteryOptimizations);
    if (_ignoreBatteryOpt != res) {
      _ignoreBatteryOpt = res;
      return true;
    } else {
      return false;
    }
  }

  Future<bool> checkAndUpdateStartOnBoot() async {
    if (!await canStartOnBoot() && _enableStartOnBoot) {
      _enableStartOnBoot = false;
      debugPrint(
          "checkAndUpdateStartOnBoot and set _enableStartOnBoot -> false");
      gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, false);
      return true;
    } else {
      return false;
    }
  }

  Future<void> _onFloatingWindowChanged(bool toValue) async {
    if (toValue) {
      if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
        if (!await AndroidPermissionManager.request(kSystemAlertWindow)) {
          return;
        }
      }
    }
    final disable = !toValue;
    bind.mainSetLocalOption(
        key: kOptionDisableFloatingWindow,
        value: disable ? 'Y' : defaultOptionNo);
    setState(() => _floatingWindowDisabled = disable);
    gFFI.serverModel.androidUpdatekeepScreenOn();
  }

  @override
  Widget build(BuildContext context) {
    Provider.of<FfiModel>(context);
    final outgoingOnly = bind.isOutgoingOnly();
    final incomingOnly = bind.isIncomingOnly();
    final disabledSettings = bind.isDisableSettings();
    final hideSecuritySettings =
        bind.mainGetBuildinOption(key: kOptionHideSecuritySetting) == 'Y';

    return Obx(() {
      final p = AccountPalette.of(context);
      final isLoggedIn = gFFI.userModel.userName.value.isNotEmpty;
      final isAdmin = gFFI.userModel.isAdmin.value;
      final serverAddr = gFFI.userModel.serverAddress.value;
      final accountLabel = gFFI.userModel.accountLabelWithHandle;
      final avatarChar = accountLabel.trim().isEmpty
          ? '?'
          : accountLabel.trim()[0].toUpperCase();
      final isLight = Theme.of(context).brightness == Brightness.light;

      final opsRows = <Widget>[
        if (isLoggedIn && isAdmin)
          _settingActionRow(
            p: p,
            icon: Icons.admin_panel_settings_outlined,
            iconBg: p.warnSoft,
            iconFg: p.warnText,
            title: '服务端管理控制台',
            subtitle: '服务状态、端口、用户与日志',
            trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ServerAdminPage(),
                ),
              );
            },
          ),
        _settingActionRow(
          p: p,
          icon: Icons.security_outlined,
          iconBg: p.primarySoft,
          iconFg: p.primaryText,
          title: '云安全组配置',
          subtitle: '阿里云 ECS 入站规则同步（解耦）',
          trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CloudFirewallPage(),
              ),
            );
          },
        ),
      ];

      final connectionSecurityRows = <Widget>[
        if (!disabledSettings && !_hideNetwork && !_hideServer)
          _settingActionRow(
            p: p,
            icon: Icons.dns_outlined,
            iconBg: p.surface2,
            iconFg: p.muted,
            title: '服务端地址（账号托管）',
            subtitle: serverAddr.isEmpty ? '登录后自动同步' : serverAddr,
            monospaceSubtitle: serverAddr.isNotEmpty,
            trailing: AccountPill.neutral(p, '只读'),
          ),
        _settingActionRow(
          p: p,
          icon: Icons.verified_user_outlined,
          iconBg: p.okSoft,
          iconFg: p.okText,
          title: '账号安全模式',
          subtitle: '同账号免密隔离，无设备密码与服务端 Key',
        ),
      ];

      final generalRows = <Widget>[
        _settingActionRow(
          p: p,
          icon: Icons.translate,
          iconBg: p.primarySoft,
          iconFg: p.primaryText,
          title: translate('Language'),
          trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
          onTap: () => showLanguageSettings(gFFI.dialogManager),
        ),
        _settingActionRow(
          p: p,
          icon: isLight
              ? Icons.dark_mode_outlined
              : Icons.light_mode_outlined,
          iconBg: p.warnSoft,
          iconFg: p.warnText,
          title: translate(isLight ? 'Light Theme' : 'Dark Theme'),
          trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
          onTap: () => showThemeSettings(gFFI.dialogManager),
        ),
        if (!bind.isIncomingOnly())
          _settingActionRow(
            p: p,
            icon: Icons.desktop_windows_outlined,
            iconBg: p.primarySoft,
            iconFg: p.primaryText,
            title: translate('Display Settings'),
            trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const _DisplayPage()),
              );
            },
          ),
        if (!disabledSettings)
          _settingActionRow(
            p: p,
            icon: Icons.keyboard_outlined,
            iconBg: p.surface2,
            iconFg: p.muted,
            title: translate('Keyboard shortcuts'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AccountPill.neutral(
                  p,
                  ShortcutModel.isEnabled()
                      ? translate('On')
                      : translate('Off'),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 19, color: p.muted),
              ],
            ),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const MobileKeyboardShortcutsPage(),
                ),
              ).then((_) {
                if (mounted) setState(() {});
              });
            },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            title: translate('keep-awake-during-outgoing-sessions-label'),
            value: _preventSleepWhileConnected,
            onChanged: (v) async {
              await mainSetLocalBoolOption(
                  kOptionKeepAwakeDuringOutgoingSessions, v);
              setState(() {
                _preventSleepWhileConnected = v;
              });
            },
          ),
        if (!bind.isDisableAccount())
          _settingSwitchRow(
            p: p,
            title: translate('note-at-conn-end-tip'),
            value: _allowAskForNoteAtEndOfConnection,
            onChanged: (v) async {
              if (v && !gFFI.userModel.isLogin) {
                final res = await loginDialog();
                if (res != true) return;
              }
              await mainSetLocalBoolOption(
                  kOptionAllowAskForNoteAtEndOfConnection, v);
              final newValue = mainGetLocalBoolOptionSync(
                  kOptionAllowAskForNoteAtEndOfConnection);
              setState(() {
                _allowAskForNoteAtEndOfConnection = newValue;
              });
            },
          ),
      ];

      final networkRows = <Widget>[
        if (!_hideNetwork && !_hideProxy)
          _settingActionRow(
            p: p,
            icon: Icons.hub_outlined,
            iconBg: p.surface2,
            iconFg: p.muted,
            title: translate('Socks5/Http(s) Proxy'),
            trailing: Icon(Icons.chevron_right, size: 19, color: p.muted),
            onTap: () => changeSocks5Proxy(),
          ),
        if (!disabledSettings && !_hideNetwork && !_hideWebSocket)
          _settingSwitchRow(
            p: p,
            title: translate('Use WebSocket'),
            value: _allowWebSocket,
            onChanged: isOptionFixed(kOptionAllowWebSocket)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionAllowWebSocket, v);
                    final newValue =
                        await mainGetBoolOption(kOptionAllowWebSocket);
                    setState(() {
                      _allowWebSocket = newValue;
                    });
                  },
          ),
        if (!_isUsingPublicServer)
          _settingSwitchRow(
            p: p,
            title: translate('Allow insecure TLS fallback'),
            value: _allowInsecureTlsFallback,
            onChanged: isOptionFixed(kOptionAllowInsecureTLSFallback)
                ? null
                : (v) async {
                    await mainSetBoolOption(
                        kOptionAllowInsecureTLSFallback, v);
                    final newValue = mainGetBoolOptionSync(
                        kOptionAllowInsecureTLSFallback);
                    setState(() {
                      _allowInsecureTlsFallback = newValue;
                    });
                  },
          ),
        if (isAndroid && !outgoingOnly && !_isUsingPublicServer)
          _settingSwitchRow(
            p: p,
            title: translate('Disable UDP'),
            value: _disableUdp,
            onChanged: isOptionFixed(kOptionDisableUdp)
                ? null
                : (v) async {
                    await bind.mainSetOption(
                        key: kOptionDisableUdp, value: v ? 'Y' : 'N');
                    final newValue =
                        bind.mainGetOptionSync(key: kOptionDisableUdp) == 'Y';
                    setState(() {
                      _disableUdp = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            icon: Icons.alt_route,
            iconBg: p.primarySoft,
            iconFg: p.primaryText,
            title: '绕过 VPN/TUN 代理直连',
            subtitle: _bypassTunNote.isEmpty
                ? '启用后直连与 P2P 打洞优先走物理网卡'
                : _bypassTunNote,
            value: _enableBypassTun,
            onChanged: isOptionFixed(kOptionEnableBypassTun)
                ? null
                : (v) async {
                    final raw = v ? 'Y' : 'N';
                    await bind.mainSetLocalOption(
                        key: kOptionEnableBypassTun, value: raw);
                    await bind.mainSetOption(
                        key: kOptionEnableBypassTun, value: raw);
                    String note = _bypassTunNote;
                    try {
                      final rawStatus = await bind.mainBypassTunStatus();
                      final decoded = jsonDecode(rawStatus);
                      if (decoded is Map<String, dynamic>) {
                        note = (decoded['note'] ?? '').toString();
                      }
                    } catch (_) {}
                    if (!mounted) return;
                    setState(() {
                      _enableBypassTun = v;
                      _bypassTunNote = note;
                    });
                  },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            title: translate('Enable TCP hole punching'),
            value: _enableTcpPunch,
            onChanged: isOptionFixed(kOptionEnableTcpPunch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableTcpPunch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableTcpPunch);
                    setState(() {
                      _enableTcpPunch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            title: translate('Enable UDP hole punching'),
            value: _enableUdpPunch,
            onChanged: isOptionFixed(kOptionEnableUdpPunch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableUdpPunch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableUdpPunch);
                    setState(() {
                      _enableUdpPunch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            title: translate('Enable IPv6 P2P connection'),
            value: _enableIpv6Punch,
            onChanged: isOptionFixed(kOptionEnableIpv6Punch)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableIpv6Punch, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableIpv6Punch);
                    setState(() {
                      _enableIpv6Punch = newValue;
                    });
                  },
          ),
        if (!incomingOnly)
          _settingSwitchRow(
            p: p,
            title: translate('Enable WebRTC P2P connection'),
            value: _enableWebrtc,
            onChanged: isOptionFixed(kOptionEnableWebrtc)
                ? null
                : (v) async {
                    await mainSetLocalBoolOption(kOptionEnableWebrtc, v);
                    final newValue =
                        mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
                    setState(() {
                      _enableWebrtc = newValue;
                    });
                  },
          ),
      ];

      final videoRecordRows = <Widget>[
        if (isAndroid) ...[
          _settingSwitchRow(
            p: p,
            title: translate('Enable hardware codec'),
            value: _enableHardwareCodec,
            onChanged: isOptionFixed(kOptionEnableHwcodec)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionEnableHwcodec, v);
                    final newValue =
                        await mainGetBoolOption(kOptionEnableHwcodec);
                    setState(() {
                      _enableHardwareCodec = newValue;
                    });
                  },
          ),
          if (!outgoingOnly)
            _settingSwitchRow(
              p: p,
              title: translate('Automatically record incoming sessions'),
              value: _autoRecordIncomingSession,
              onChanged: isOptionFixed(kOptionAllowAutoRecordIncoming)
                  ? null
                  : (v) async {
                      await bind.mainSetOption(
                          key: kOptionAllowAutoRecordIncoming,
                          value: bool2option(
                              kOptionAllowAutoRecordIncoming, v));
                      final newValue = option2bool(
                          kOptionAllowAutoRecordIncoming,
                          await bind.mainGetOption(
                              key: kOptionAllowAutoRecordIncoming));
                      setState(() {
                        _autoRecordIncomingSession = newValue;
                      });
                    },
            ),
          if (!incomingOnly)
            _settingSwitchRow(
              p: p,
              title: translate('Automatically record outgoing sessions'),
              value: _autoRecordOutgoingSession,
              onChanged: isOptionFixed(kOptionAllowAutoRecordOutgoing)
                  ? null
                  : (v) async {
                      await bind.mainSetLocalOption(
                          key: kOptionAllowAutoRecordOutgoing,
                          value: bool2option(
                              kOptionAllowAutoRecordOutgoing, v));
                      final newValue = option2bool(
                          kOptionAllowAutoRecordOutgoing,
                          bind.mainGetLocalOption(
                              key: kOptionAllowAutoRecordOutgoing));
                      setState(() {
                        _autoRecordOutgoingSession = newValue;
                      });
                    },
            ),
          _settingActionRow(
            p: p,
            icon: Icons.folder_outlined,
            iconBg: p.surface2,
            iconFg: p.muted,
            title: translate('Directory'),
            subtitle: bind.mainVideoSaveDirectory(root: false),
            monospaceSubtitle: true,
          ),
        ],
      ];

      final shareScreenRows = <Widget>[
        if (isAndroid &&
            !disabledSettings &&
            !outgoingOnly &&
            !hideSecuritySettings) ...[
          _settingSwitchRow(
            p: p,
            title: translate('Deny LAN discovery'),
            value: _denyLANDiscovery,
            onChanged: isOptionFixed(kOptionEnableLanDiscovery)
                ? null
                : (v) async {
                    await bind.mainSetOption(
                        key: kOptionEnableLanDiscovery,
                        value: bool2option(kOptionEnableLanDiscovery, !v));
                    final newValue = !option2bool(
                        kOptionEnableLanDiscovery,
                        await bind.mainGetOption(
                            key: kOptionEnableLanDiscovery));
                    setState(() {
                      _denyLANDiscovery = newValue;
                    });
                  },
          ),
          _settingSwitchRow(
            p: p,
            title: translate('Adaptive bitrate'),
            value: _enableAbr,
            onChanged: isOptionFixed(kOptionEnableAbr)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionEnableAbr, v);
                    final newValue = await mainGetBoolOption(kOptionEnableAbr);
                    setState(() {
                      _enableAbr = newValue;
                    });
                  },
          ),
          _settingSwitchRow(
            p: p,
            title: translate('Enable recording session'),
            value: _enableRecordSession,
            onChanged: isOptionFixed(kOptionEnableRecordSession)
                ? null
                : (v) async {
                    await mainSetBoolOption(kOptionEnableRecordSession, v);
                    final newValue =
                        await mainGetBoolOption(kOptionEnableRecordSession);
                    setState(() {
                      _enableRecordSession = newValue;
                    });
                  },
          ),
          _settingSwitchRow(
            p: p,
            title: translate('auto_disconnect_option_tip'),
            subtitle: _allowAutoDisconnect
                ? '${_autoDisconnectTimeout.isEmpty ? '10' : _autoDisconnectTimeout} min'
                : null,
            value: _allowAutoDisconnect,
            extraAction: _allowAutoDisconnect
                ? IconButton(
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 32, minHeight: 32),
                    padding: EdgeInsets.zero,
                    icon: Icon(Icons.edit_outlined, size: 18, color: p.muted),
                    onPressed: isOptionFixed(kOptionAutoDisconnectTimeout)
                        ? null
                        : () async {
                            final timeout = await changeAutoDisconnectTimeout(
                                _autoDisconnectTimeout);
                            setState(() {
                              _autoDisconnectTimeout = timeout;
                            });
                          },
                  )
                : null,
            onChanged: isOptionFixed(kOptionAllowAutoDisconnect)
                ? null
                : (_) async {
                    _allowAutoDisconnect = !_allowAutoDisconnect;
                    final value = bool2option(
                        kOptionAllowAutoDisconnect, _allowAutoDisconnect);
                    await bind.mainSetOption(
                        key: kOptionAllowAutoDisconnect, value: value);
                    setState(() {});
                  },
          ),
        ],
      ];

      final enhancementRows = <Widget>[
        if (isAndroid &&
            !disabledSettings &&
            !outgoingOnly &&
            !hideSecuritySettings) ...[
          if (_hasIgnoreBattery)
            _settingSwitchRow(
              p: p,
              title: translate('Keep RustDesk background service'),
              subtitle: '* ${translate('Ignore Battery Optimizations')}',
              value: _ignoreBatteryOpt,
              onChanged: (v) async {
                if (v) {
                  await AndroidPermissionManager.request(
                      kRequestIgnoreBatteryOptimizations);
                } else {
                  final res = await gFFI.dialogManager.show<bool>(
                      (setState, close, context) => CustomAlertDialog(
                            title: Text(translate("Open System Setting")),
                            content: Text(translate(
                                "android_open_battery_optimizations_tip")),
                            actions: [
                              dialogButton("Cancel",
                                  onPressed: () => close(), isOutline: true),
                              dialogButton(
                                "Open System Setting",
                                onPressed: () => close(true),
                              ),
                            ],
                          ));
                  if (res == true) {
                    AndroidPermissionManager.startAction(
                        kActionApplicationDetailsSettings);
                  }
                }
              },
            ),
          _settingSwitchRow(
            p: p,
            title: translate('Start on boot'),
            subtitle:
                '* ${translate('Start the screen sharing service on boot, requires special permissions')}',
            value: _enableStartOnBoot,
            onChanged: (toValue) async {
              if (toValue) {
                if (!await AndroidPermissionManager.check(
                    kRequestIgnoreBatteryOptimizations)) {
                  if (!await AndroidPermissionManager.request(
                      kRequestIgnoreBatteryOptimizations)) {
                    return;
                  }
                }
                if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
                  if (!await AndroidPermissionManager.request(
                      kSystemAlertWindow)) {
                    return;
                  }
                }
              }
              setState(() => _enableStartOnBoot = toValue);
              gFFI.invokeMethod(AndroidChannel.kSetStartOnBootOpt, toValue);
            },
          ),
          if (!bind.isCustomClient())
            _settingSwitchRow(
              p: p,
              title: translate('Check for software update on startup'),
              value: _checkUpdateOnStartup,
              onChanged: (bool toValue) async {
                await mainSetLocalBoolOption(kOptionEnableCheckUpdate, toValue);
                setState(() => _checkUpdateOnStartup = toValue);
              },
            ),
          _settingSwitchRow(
            p: p,
            title: translate('Show terminal extra keys'),
            value: _showTerminalExtraKeys,
            onChanged: (bool v) async {
              await mainSetLocalBoolOption(
                  kOptionEnableShowTerminalExtraKeys, v);
              final newValue = mainGetLocalBoolOptionSync(
                  kOptionEnableShowTerminalExtraKeys);
              setState(() {
                _showTerminalExtraKeys = newValue;
              });
            },
          ),
          _settingSwitchRow(
            p: p,
            title: translate('Floating window'),
            subtitle: '* ${translate('floating_window_tip')}',
            value: !_floatingWindowDisabled,
            onChanged: bind.mainIsOptionFixed(key: kOptionDisableFloatingWindow)
                ? null
                : _onFloatingWindowChanged,
          ),
          _buildPopupDialogRadioRow(
            context: context,
            p: p,
            title: 'Keep screen on',
            list: [
              _RadioEntry('Never', _keepScreenOnToOption(KeepScreenOn.never)),
              _RadioEntry('During controlled',
                  _keepScreenOnToOption(KeepScreenOn.duringControlled)),
              _RadioEntry('During service is on',
                  _keepScreenOnToOption(KeepScreenOn.serviceOn)),
            ],
            getter: () => _keepScreenOnToOption(_floatingWindowDisabled
                ? KeepScreenOn.never
                : optionToKeepScreenOn(
                    bind.mainGetLocalOption(key: kOptionKeepScreenOn))),
            asyncSetter:
                isOptionFixed(kOptionKeepScreenOn) || _floatingWindowDisabled
                    ? null
                    : (value) async {
                        await bind.mainSetLocalOption(
                            key: kOptionKeepScreenOn, value: value);
                        setState(
                            () => _keepScreenOn = optionToKeepScreenOn(value));
                        gFFI.serverModel.androidUpdatekeepScreenOn();
                      },
          ),
        ],
      ];

      final aboutRows = <Widget>[
        _settingActionRow(
          p: p,
          icon: Icons.info_outline,
          iconBg: p.primarySoft,
          iconFg: p.primaryText,
          title: translate('Version'),
          subtitle: version,
          monospaceSubtitle: true,
        ),
        _settingActionRow(
          p: p,
          icon: Icons.schedule_outlined,
          iconBg: p.surface2,
          iconFg: p.muted,
          title: translate('Build Date'),
          subtitle: _buildDate.isEmpty ? '-' : _buildDate,
          monospaceSubtitle: true,
        ),
        if (isAndroid)
          _settingActionRow(
            p: p,
            icon: Icons.fingerprint,
            iconBg: p.surface2,
            iconFg: p.muted,
            title: translate('Fingerprint'),
            subtitle: _fingerprint.isEmpty ? '-' : _fingerprint,
            monospaceSubtitle: true,
            trailing: Icon(Icons.copy_outlined, size: 17, color: p.muted),
            onTap: _fingerprint.isEmpty
                ? null
                : () => onCopyFingerprint(_fingerprint),
          ),
        _settingActionRow(
          p: p,
          icon: Icons.badge_outlined,
          iconBg: p.surface2,
          iconFg: p.muted,
          title: translate('ID'),
          subtitle: formatGroupedDeviceId(_myId),
          monospaceSubtitle: true,
          trailing: Icon(Icons.copy_outlined, size: 17, color: p.muted),
          onTap: _myId.isEmpty ? null : () => onCopyId(_myId),
        ),
      ];

      return Container(
        color: p.bg,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
          children: [
            if (bind.isCustomClient()) ...[
              Column(
                children: [
                  Align(
                    alignment: Alignment.center,
                    child: loadPowered(context),
                  ),
                  Align(
                    alignment: Alignment.center,
                    child: loadLogo(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            // Account Hero Card
            AccountSurfaceCard(
              child: !isLoggedIn
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            AccountIconBadge(
                              icon: Icons.person_outline,
                              bgColor: p.primarySoft,
                              fgColor: p.primaryText,
                              size: 40,
                              iconSize: 21,
                              radius: 12,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '未登录账号',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: p.text,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '登录后自动同步同账号设备与服务端配置',
                                    style: TextStyle(
                                        fontSize: 11.5, color: p.muted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          style: accountPrimaryBtnStyle(p, height: 38),
                          onPressed: () =>
                              HomePage.homeKey.currentState?.selectTab(0),
                          icon: const Icon(Icons.login, size: 17),
                          label: const Text('去「连接」页登录账号'),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 21,
                              backgroundColor:
                                  isAdmin ? p.warnSoft : p.primarySoft,
                              child: Text(
                                avatarChar,
                                style: TextStyle(
                                  color: isAdmin ? p.warnText : p.primaryText,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 17,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        accountLabel,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: p.text,
                                        ),
                                      ),
                                      isAdmin
                                          ? AccountPill.amber(p, '管理员')
                                          : AccountPill.neutral(p, '普通账号'),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    serverAddr.isEmpty
                                        ? '同账号免密互联已启用'
                                        : compactServerHost(serverAddr),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: p.muted,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: accountOutlineBtnStyle(p, height: 34),
                                onPressed: () =>
                                    _showChangePasswordDialog(context),
                                child: const Text('修改密码'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextButton(
                                style:
                                    accountDangerSoftBtnStyle(p, height: 34),
                                onPressed: () => logOutConfirmDialog(),
                                child: Text(translate('Logout')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
            _settingsSectionTitle(p, '运维与云配置'),
            _settingsGroupCard(p, opsRows),
            _settingsSectionTitle(p, '连接与安全'),
            _settingsGroupCard(p, connectionSecurityRows),
            _settingsSectionTitle(p, '通用与外观'),
            _settingsGroupCard(p, generalRows),
            if (networkRows.isNotEmpty) ...[
              _settingsSectionTitle(p, '网络传输'),
              _settingsGroupCard(p, networkRows),
            ],
            if (videoRecordRows.isNotEmpty) ...[
              _settingsSectionTitle(p, '视频与录制'),
              _settingsGroupCard(p, videoRecordRows),
            ],
            if (shareScreenRows.isNotEmpty) ...[
              _settingsSectionTitle(p, '共享屏幕'),
              _settingsGroupCard(p, shareScreenRows),
            ],
            if (enhancementRows.isNotEmpty) ...[
              _settingsSectionTitle(p, '增强功能'),
              _settingsGroupCard(p, enhancementRows),
            ],
            _settingsSectionTitle(p, '关于本机'),
            _settingsGroupCard(p, aboutRows),
          ],
        ),
      );
    });
  }

  Future<void> _showChangePasswordDialog(BuildContext context) async {
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var obscureOld = true;
    var obscureNew = true;
    var obscureConfirm = true;
    String? dlgErr;
    bool saving = false;

    await showWbResponsiveModal<void>(
      context: context,
      title: '修改当前账号密码',
      subtitle: '修改后其他设备会话将要求重新认证',
      bodyBuilder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final p = AccountPalette.of(ctx);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AccountFieldLabel('原密码'),
              TextField(
                controller: oldCtrl,
                obscureText: obscureOld,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(
                  p,
                  hintText: '请输入原密码',
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscureOld
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.muted,
                    ),
                    onPressed: () =>
                        setDlgState(() => obscureOld = !obscureOld),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const AccountFieldLabel('新密码（至少 6 位）'),
              TextField(
                controller: newCtrl,
                obscureText: obscureNew,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(
                  p,
                  hintText: '请输入新密码',
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscureNew
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.muted,
                    ),
                    onPressed: () =>
                        setDlgState(() => obscureNew = !obscureNew),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const AccountFieldLabel('确认新密码'),
              TextField(
                controller: confirmCtrl,
                obscureText: obscureConfirm,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(
                  p,
                  hintText: '请再次输入新密码',
                  suffixIcon: IconButton(
                    icon: Icon(
                      obscureConfirm
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.muted,
                    ),
                    onPressed: () =>
                        setDlgState(() => obscureConfirm = !obscureConfirm),
                  ),
                ),
              ),
              if (dlgErr != null) ...[
                const SizedBox(height: 10),
                AccountBanner.danger(p, dlgErr!),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: accountOutlineBtnStyle(p, height: 38),
                      onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: accountPrimaryBtnStyle(p, height: 38),
                      onPressed: saving
                          ? null
                          : () async {
                              if (newCtrl.text.length < 6) {
                                setDlgState(() => dlgErr = '新密码至少需要 6 位');
                                return;
                              }
                              if (newCtrl.text != confirmCtrl.text) {
                                setDlgState(() => dlgErr = '两次输入的新密码不一致');
                                return;
                              }
                              setDlgState(() {
                                saving = true;
                                dlgErr = null;
                              });
                              final err = await gFFI.userModel.changeMyPassword(
                                oldPassword: oldCtrl.text,
                                newPassword: newCtrl.text,
                              );
                              if (!ctx.mounted) return;
                              if (err != null) {
                                setDlgState(() {
                                  saving = false;
                                  dlgErr = err;
                                });
                              } else {
                                Navigator.of(ctx).pop();
                                showToast('密码已更新');
                              }
                            },
                      child: Text(saving ? '保存中...' : '保存'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    oldCtrl.dispose();
    newCtrl.dispose();
    confirmCtrl.dispose();
  }

  Future<bool> canStartOnBoot() async {
    // start on boot depends on ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS and SYSTEM_ALERT_WINDOW
    if (_hasIgnoreBattery && !_ignoreBatteryOpt) {
      return false;
    }
    if (!await AndroidPermissionManager.check(kSystemAlertWindow)) {
      return false;
    }
    return true;
  }
}

void showLanguageSettings(OverlayDialogManager dialogManager) async {
  try {
    final langs = json.decode(await bind.mainGetLangs()) as List<dynamic>;
    var lang = bind.mainGetLocalOption(key: kCommConfKeyLang);
    dialogManager.show((setState, close, context) {
      setLang(v) async {
        if (lang != v) {
          setState(() {
            lang = v;
          });
          await bind.mainSetLocalOption(key: kCommConfKeyLang, value: v);
          HomePage.homeKey.currentState?.refreshPages();
          Future.delayed(Duration(milliseconds: 200), close);
        }
      }

      final isOptFixed = isOptionFixed(kCommConfKeyLang);
      final p = AccountPalette.of(context);
      return CustomAlertDialog(
        content: Column(
          children: [
                getRadio(Text(translate('Default')), defaultOptionLang, lang,
                    isOptFixed ? null : setLang),
                Divider(color: p.border),
              ] +
              langs.map((e) {
                final key = e[0] as String;
                final name = e[1] as String;
                return getRadio(Text(translate(name)), key, lang,
                    isOptFixed ? null : setLang);
              }).toList(),
        ),
      );
    }, backDismiss: true, clickMaskDismiss: true);
  } catch (e) {
    //
  }
}

void showThemeSettings(OverlayDialogManager dialogManager) async {
  var themeMode = MyTheme.getThemeModePreference();

  dialogManager.show((setState, close, context) {
    setTheme(v) {
      if (themeMode != v) {
        setState(() {
          themeMode = v;
        });
        MyTheme.changeDarkMode(themeMode);
        Future.delayed(Duration(milliseconds: 200), close);
      }
    }

    final isOptFixed = isOptionFixed(kCommConfKeyTheme);
    return CustomAlertDialog(
      content: Column(children: [
        getRadio(Text(translate('Light')), ThemeMode.light, themeMode,
            isOptFixed ? null : setTheme),
        getRadio(Text(translate('Dark')), ThemeMode.dark, themeMode,
            isOptFixed ? null : setTheme),
        getRadio(Text(translate('Follow System')), ThemeMode.system, themeMode,
            isOptFixed ? null : setTheme)
      ]),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}

class _DisplayPage extends StatefulWidget {
  const _DisplayPage();

  @override
  State<_DisplayPage> createState() => __DisplayPageState();
}

class __DisplayPageState extends State<_DisplayPage> {
  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    final Map codecsJson = jsonDecode(bind.mainSupportedHwdecodings());
    final h264 = codecsJson['h264'] ?? false;
    final h265 = codecsJson['h265'] ?? false;
    final codecList = [
      _RadioEntry('Auto', 'auto'),
      _RadioEntry('VP8', 'vp8'),
      _RadioEntry('VP9', 'vp9'),
      _RadioEntry('AV1', 'av1'),
      if (h264) _RadioEntry('H264', 'h264'),
      if (h265) _RadioEntry('H265', 'h265'),
    ];
    final showCustomImageQuality = false.obs;

    final displayRows = <Widget>[
      _buildPopupDialogRadioRow(
        context: context,
        p: p,
        title: 'Default View Style',
        list: [
          _RadioEntry('Scale original', kRemoteViewStyleOriginal),
          _RadioEntry('Scale adaptive', kRemoteViewStyleAdaptive),
        ],
        getter: () => bind.mainGetUserDefaultOption(key: kOptionViewStyle),
        asyncSetter: isOptionFixed(kOptionViewStyle)
            ? null
            : (value) async {
                await bind.mainSetUserDefaultOption(
                    key: kOptionViewStyle, value: value);
              },
      ),
      _buildPopupDialogRadioRow(
        context: context,
        p: p,
        title: 'Default Image Quality',
        list: [
          _RadioEntry('Good image quality', kRemoteImageQualityBest),
          _RadioEntry('Balanced', kRemoteImageQualityBalanced),
          _RadioEntry('Optimize reaction time', kRemoteImageQualityLow),
          _RadioEntry('Custom', kRemoteImageQualityCustom),
        ],
        getter: () {
          final v = bind.mainGetUserDefaultOption(key: kOptionImageQuality);
          showCustomImageQuality.value = v == kRemoteImageQualityCustom;
          return v;
        },
        asyncSetter: isOptionFixed(kOptionImageQuality)
            ? null
            : (value) async {
                await bind.mainSetUserDefaultOption(
                    key: kOptionImageQuality, value: value);
                showCustomImageQuality.value =
                    value == kRemoteImageQualityCustom;
              },
        tail: customImageQualitySetting(),
        showTail: showCustomImageQuality,
        notCloseValue: kRemoteImageQualityCustom,
      ),
      _buildPopupDialogRadioRow(
        context: context,
        p: p,
        title: 'Default Codec',
        list: codecList,
        getter: () =>
            bind.mainGetUserDefaultOption(key: kOptionCodecPreference),
        asyncSetter: isOptionFixed(kOptionCodecPreference)
            ? null
            : (value) async {
                await bind.mainSetUserDefaultOption(
                    key: kOptionCodecPreference, value: value);
              },
      ),
    ];

    final otherRows = otherDefaultSettings()
        .map((e) => _otherRow(p, e.$1, e.$2))
        .toList();

    return Scaffold(
      backgroundColor: p.bg,
      appBar: accountFlatAppBar(
        context,
        title: Text(translate('Display Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        children: [
          _settingsSectionTitle(p, translate('Display Settings'), top: 4),
          _settingsGroupCard(p, displayRows),
          if (otherRows.isNotEmpty) ...[
            _settingsSectionTitle(p, translate('Other Default Options')),
            _settingsGroupCard(p, otherRows),
          ],
        ],
      ),
    );
  }

  Widget _otherRow(AccountPalette p, String label, String key) {
    final value = getOtherDefaultSettingOption(key) == 'Y';
    final isOptFixed = isOtherDefaultSettingReadOnly(key);
    return _settingSwitchRow(
      p: p,
      title: translate(label),
      value: value,
      onChanged: isOptFixed
          ? null
          : (b) async {
              await setOtherDefaultSettingOption(
                key,
                b ? 'Y' : defaultOptionNo,
              );
              setState(() {});
            },
    );
  }
}

class _RadioEntry {
  final String label;
  final String value;
  _RadioEntry(this.label, this.value);
}

typedef _RadioEntryGetter = String Function();
typedef _RadioEntrySetter = Future<void> Function(String);

Widget _buildPopupDialogRadioRow({
  required BuildContext context,
  required AccountPalette p,
  IconData? icon,
  Color? iconBg,
  Color? iconFg,
  required String title,
  required List<_RadioEntry> list,
  required _RadioEntryGetter getter,
  required _RadioEntrySetter? asyncSetter,
  Widget? tail,
  RxBool? showTail,
  String? notCloseValue,
}) {
  final groupValue = ''.obs;
  final valueText = ''.obs;

  void init() {
    groupValue.value = getter();
    final e = list.firstWhereOrNull((e) => e.value == groupValue.value);
    if (e != null) {
      valueText.value = e.label;
    }
  }

  init();

  void openDialog() {
    gFFI.dialogManager.show((setState, close, context) {
      final onChanged = asyncSetter == null
          ? null
          : (String? value) async {
              if (value == null) return;
              await asyncSetter(value);
              init();
              if (value != notCloseValue) {
                close();
              }
            };

      return CustomAlertDialog(
        content: Obx(
          () => Column(
            children: [
              ...list
                  .map((e) => getRadio(Text(translate(e.label)), e.value,
                      groupValue.value, onChanged))
                  .toList(),
              Offstage(
                offstage: !(tail != null &&
                    showTail != null &&
                    showTail.value == true),
                child: tail,
              ),
            ],
          ),
        ),
      );
    }, backDismiss: true, clickMaskDismiss: true);
  }

  return _settingActionRow(
    p: p,
    icon: icon,
    iconBg: iconBg,
    iconFg: iconFg,
    title: translate(title),
    onTap: asyncSetter == null ? null : openDialog,
    trailing: Obx(
      () => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(
              translate(valueText.value),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: p.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, size: 19, color: p.muted),
        ],
      ),
    ),
  );
}
