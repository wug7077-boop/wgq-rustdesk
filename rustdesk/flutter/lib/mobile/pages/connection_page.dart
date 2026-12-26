import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/models/account_devices_model.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import 'home_page.dart';

/// Mobile connection page: pure account login & same-account device list.
class ConnectionPage extends StatefulWidget implements PageShape {
  ConnectionPage({Key? key, required this.appBarActions}) : super(key: key);

  @override
  final icon = const Icon(Icons.connected_tv);

  @override
  final title = translate("Connection");

  @override
  final List<Widget> appBarActions;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

class _ConnectionPageState extends State<ConnectionPage> {
  final TextEditingController _serverCtrl = TextEditingController();
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();

  bool _loggingIn = false;
  bool _obscurePass = true;
  String? _loginError;
  String _statusFilter = 'all';
  StreamSubscription? _uniLinksSubscription;

  @override
  void initState() {
    super.initState();
    if (!isWeb) _uniLinksSubscription = listenUniLinks();
    _prefillFromLocal();
  }

  Future<void> _prefillFromLocal() async {
    final prefillServer = gFFI.userModel.prefillServer.value.trim();
    final prefillUser = gFFI.userModel.prefillUsername.value.trim();
    if (prefillServer.isNotEmpty) {
      _serverCtrl.text = prefillServer;
    } else if (gFFI.userModel.serverAddress.value.trim().isNotEmpty) {
      _serverCtrl.text = gFFI.userModel.serverAddress.value.trim();
    } else {
      try {
        final api = (await bind.mainGetApiServer()).trim();
        final isPublic = await bind.mainIsUsingPublicServer();
        if (mounted &&
            _serverCtrl.text.isEmpty &&
            api.isNotEmpty &&
            !isPublic &&
            !api.toLowerCase().contains('rustdesk.com')) {
          _serverCtrl.text = api;
        }
      } catch (_) {}
    }
    if (prefillUser.isNotEmpty) {
      _userCtrl.text = prefillUser;
    }
  }

  Future<void> _doLogin() async {
    if (_loggingIn) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loggingIn = true;
      _loginError = null;
    });
    final err = await gFFI.userModel.loginWithServer(
      serverInput: _serverCtrl.text,
      username: _userCtrl.text,
      password: _passCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _loggingIn = false;
      _loginError = err;
      if (err == null) {
        _passCtrl.clear();
      }
    });
  }

  Future<void> _confirmUnbind(AccountDevice device) async {
    final p = AccountPalette.of(context);
    final ok = await showWbResponsiveModal<bool>(
      context: context,
      title: '解绑设备',
      subtitle: device.displayTitle,
      bodyBuilder: (ctx) => Text(
        '确定从当前账号解绑设备 "${device.displayTitle}" (${formatGroupedDeviceId(device.deviceId)}) 吗？',
        style: TextStyle(color: AccountPalette.of(ctx).muted, fontSize: 13),
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          style: accountOutlineBtnStyle(p, height: 38),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          style: accountDangerSoftBtnStyle(p, height: 38),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确定解绑'),
        ),
      ],
    );
    if (ok != true) return;
    final err = await gFFI.accountDevicesModel.unbindDevice(device.deviceId);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('解绑失败: $err'), backgroundColor: Colors.red),
      );
    }
  }

  Widget _buildLoginView(BuildContext context) {
    final p = AccountPalette.of(context);
    return Container(
      color: p.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  children: [
                    AccountIconBadge(
                      icon: Icons.hub_outlined,
                      bgColor: p.primarySoft,
                      fgColor: p.primary,
                      size: 56,
                      iconSize: 28,
                      radius: 16,
                      borderColor: p.primary.withOpacity(0.2),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '账号登录',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: p.text,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    AccountPill.blue(p, '同账号免密互联 · 零 Key', showDot: true),
                  ],
                ),
                const SizedBox(height: 20),
                AccountSurfaceCard(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AccountFieldLabel('服务端地址'),
                      TextField(
                        controller: _serverCtrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        style: TextStyle(color: p.text, fontSize: 13.5),
                        decoration: accountInputDecoration(
                          p,
                          hintText: 'IP 或 域名，默认端口 21114',
                          prefixIcon:
                              Icon(Icons.dns_outlined, size: 18, color: p.muted),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AccountFieldLabel('用户名'),
                      TextField(
                        controller: _userCtrl,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        style: TextStyle(color: p.text, fontSize: 13.5),
                        decoration: accountInputDecoration(
                          p,
                          hintText: '输入账号名',
                          prefixIcon: Icon(Icons.person_outline,
                              size: 18, color: p.muted),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AccountFieldLabel('密码'),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _doLogin(),
                        style: TextStyle(color: p.text, fontSize: 13.5),
                        decoration: accountInputDecoration(
                          p,
                          hintText: '输入密码',
                          prefixIcon: Icon(Icons.lock_outline,
                              size: 18, color: p.muted),
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: p.muted,
                            ),
                          ),
                        ),
                      ),
                      if (_loginError != null) ...[
                        const SizedBox(height: 12),
                        AccountBanner.danger(p, _loginError!),
                      ],
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        style: accountPrimaryBtnStyle(p, height: 44, radius: 11),
                        onPressed: _loggingIn ? null : _doLogin,
                        icon: _loggingIn
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.login, size: 18),
                        label: Text(_loggingIn ? '正在登录...' : '登录并同步设备'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                AccountBanner.neutral(
                  p,
                  '服务端密钥由账号会话自动下发，全程不向客户端暴露',
                  centerText: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceCard(
      BuildContext context, AccountPalette p, AccountDevice d) {
    final badgeBg = d.online ? p.okSoft : p.surface2;
    final badgeFg = d.online ? p.okText : p.muted;
    final metaLine = singleLineDeviceMeta(
      deviceId: d.deviceId,
      os: d.os,
      ip: d.lastIp,
    );

    return AccountSurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
      radius: AccountPalette.radiusMd,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AccountIconBadge(
                    icon: osIconFor(d.os),
                    bgColor: badgeBg,
                    fgColor: badgeFg,
                    size: 36,
                    iconSize: 19,
                    radius: AccountPalette.radiusSm,
                    borderColor: d.online ? null : p.border,
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      padding: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(
                        color: p.card,
                        shape: BoxShape.circle,
                      ),
                      child: WbStatusDot(
                        color: d.online ? p.ok : p.subtle,
                        size: 7,
                        pulse: d.online,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            d.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (d.isSelf)
                          AccountPill.blue(p, '本机')
                        else if (d.online)
                          AccountPill.green(p, '在线', showDot: true)
                        else
                          AccountPill.neutral(p, '离线'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          metaLine,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 30,
                height: 32,
                child: PopupMenuButton<String>(
                  tooltip: '更多操作',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert, size: 19, color: p.muted),
                  onSelected: (v) {
                    if (v == 'unbind') _confirmUnbind(d);
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      value: 'unbind',
                      child: Row(
                        children: [
                          Icon(Icons.link_off, size: 17, color: p.danger),
                          const SizedBox(width: 8),
                          Text('解绑设备', style: TextStyle(color: p.danger)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!d.isSelf) ...[
            const SizedBox(height: 11),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                children: [
                  Expanded(
                    flex: 14,
                    child: ElevatedButton.icon(
                      style: accountPrimaryBtnStyle(p, height: 36, radius: 9),
                      onPressed: () => connect(context, d.deviceId),
                      icon: const Icon(Icons.desktop_windows, size: 15),
                      label: const Text('连接桌面'),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    flex: 10,
                    child: OutlinedButton.icon(
                      style: accountOutlineBtnStyle(p,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 6)),
                      onPressed: () =>
                          connect(context, d.deviceId, isFileTransfer: true),
                      icon: const Icon(Icons.folder_outlined, size: 15),
                      label: const Text('文件'),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    flex: 10,
                    child: OutlinedButton.icon(
                      style: accountOutlineBtnStyle(p,
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 6)),
                      onPressed: () =>
                          connect(context, d.deviceId, isTerminal: true),
                      icon: const Icon(Icons.terminal, size: 15),
                      label: const Text('终端'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDevicesView(BuildContext context) {
    final p = AccountPalette.of(context);
    final devicesModel = gFFI.accountDevicesModel;
    final username = gFFI.userModel.userName.value;
    final isAdmin = gFFI.userModel.isAdmin.value;
    final serverAddr = gFFI.userModel.serverAddress.value;
    final allDevices = devicesModel.devices;
    final onlineCount = allDevices.where((d) => d.online).length;
    final offlineCount = allDevices.length - onlineCount;
    final loading = devicesModel.loading.value;
    final err = devicesModel.error.value;
    final bypassTunEnabled = mainGetLocalBoolOptionSync(kOptionEnableBypassTun);
    final devices = allDevices.where((d) {
      if (_statusFilter == 'online' && !d.online) return false;
      if (_statusFilter == 'offline' && d.online) return false;
      return true;
    }).toList();

    return Container(
      color: p.bg,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Workbench 2x2 Operational Overview Hero Strip
          WbHeroGrid(
            desktopColumns: 4,
            mobileColumns: 2,
            breakpoint: 640,
            children: [
              WbHeroCard(
                label: '在线设备',
                topTrailing: WbStatusDot(
                  color: onlineCount > 0 ? p.ok : p.subtle,
                  pulse: onlineCount > 0,
                ),
                value: Text(
                  '$onlineCount / ${allDevices.length}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    color: onlineCount > 0 ? p.okText : p.text,
                  ),
                ),
                sub: '同账号免密直连',
              ),
              WbHeroCard(
                label: '当前账号',
                topTrailing: isAdmin
                    ? AccountPill.amber(p, '管理员')
                    : AccountPill.blue(p, '用户'),
                value: Text(
                  username.isEmpty ? '-' : username,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                sub: serverAddr.isEmpty
                    ? '服务端同步中...'
                    : compactServerHost(serverAddr),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Filter pills + bypass TUN badge + refresh
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      WbFilterPill(
                        label: '全部 ${allDevices.length}',
                        active: _statusFilter == 'all',
                        onTap: () => setState(() => _statusFilter = 'all'),
                      ),
                      const SizedBox(width: 6),
                      WbFilterPill(
                        label: '在线 $onlineCount',
                        active: _statusFilter == 'online',
                        onTap: () => setState(() => _statusFilter = 'online'),
                      ),
                      const SizedBox(width: 6),
                      WbFilterPill(
                        label: '离线 $offlineCount',
                        active: _statusFilter == 'offline',
                        onTap: () => setState(() => _statusFilter = 'offline'),
                      ),
                      if (bypassTunEnabled) ...[
                        const SizedBox(width: 6),
                        AccountPill.blue(p, '绕过TUN'),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(AccountPalette.radiusSm),
                onTap: loading ? null : () => devicesModel.refresh(),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: p.card,
                    borderRadius:
                        BorderRadius.circular(AccountPalette.radiusSm),
                    border: Border.all(color: p.border2, width: 1),
                  ),
                  alignment: Alignment.center,
                  child: loading
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.primary,
                          ),
                        )
                      : Icon(Icons.refresh, size: 17, color: p.text),
                ),
              ),
            ],
          ),
          if (err.isNotEmpty) ...[
            const SizedBox(height: 8),
            AccountBanner.danger(p, err),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => devicesModel.refresh(),
              child: devices.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        const SizedBox(height: 70),
                        Center(
                          child: loading
                              ? const CircularProgressIndicator()
                              : Text(
                                  _statusFilter == 'all'
                                      ? '当前账号下暂无已绑定设备'
                                      : '当前筛选条件下暂无设备',
                                  style: TextStyle(color: p.muted),
                                ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: devices.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(height: 9),
                      itemBuilder: (ctx, idx) {
                        if (idx == devices.length) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              '同账号免密直连 · 跨账号与陌生 ID 已隔离',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11.5, color: p.subtle),
                            ),
                          );
                        }
                        return _buildDeviceCard(context, p, devices[idx]);
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!gFFI.userModel.isLogin) {
        return _buildLoginView(context);
      }
      return _buildDevicesView(context);
    });
  }

  @override
  void dispose() {
    _uniLinksSubscription?.cancel();
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }
}
