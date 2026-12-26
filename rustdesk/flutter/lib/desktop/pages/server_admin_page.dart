import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/desktop/pages/cloud_firewall_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/server_admin_model.dart';
import 'package:get/get.dart';

class ServerAdminPage extends StatefulWidget {
  const ServerAdminPage({Key? key}) : super(key: key);

  @override
  State<ServerAdminPage> createState() => _ServerAdminPageState();
}

class _ServerAdminPageState extends State<ServerAdminPage> {
  final _model = gFFI.serverAdminModel;
  bool _syncedInitialForms = false;

  // Ports form controllers
  final _apiPortCtrl = TextEditingController(text: '21114');
  final _rdvPortCtrl = TextEditingController(text: '21116');
  final _natPortCtrl = TextEditingController(text: '21115');
  final _wsPortCtrl = TextEditingController(text: '21118');
  final _relayPortCtrl = TextEditingController(text: '21117');
  final _relayWsPortCtrl = TextEditingController(text: '21119');
  final List<int> _extraApiPorts = [];
  final List<int> _extraRdvPorts = [];
  final List<int> _extraRelayPorts = [];
  final _newExtraApiCtrl = TextEditingController();
  final _newExtraRdvCtrl = TextEditingController();
  final _newExtraRelayCtrl = TextEditingController();

  // Relay policy form controllers
  bool _alwaysUseRelay = false;
  final _singleBwCtrl = TextEditingController(text: '128.0');
  final _totalBwCtrl = TextEditingController(text: '1024.0');
  final _limitSpeedCtrl = TextEditingController(text: '32.0');
  final _downgradeThresholdCtrl = TextEditingController(text: '0.66');
  final _downgradeSecsCtrl = TextEditingController(text: '1800');

  // Logs filter
  String _logService = 'hbbs';
  int _logLinesCount = 200;
  final _logQueryCtrl = TextEditingController();

  bool _submitting = false;
  int _selectedTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _apiPortCtrl.dispose();
    _rdvPortCtrl.dispose();
    _natPortCtrl.dispose();
    _wsPortCtrl.dispose();
    _relayPortCtrl.dispose();
    _relayWsPortCtrl.dispose();
    _newExtraApiCtrl.dispose();
    _newExtraRdvCtrl.dispose();
    _newExtraRelayCtrl.dispose();
    _singleBwCtrl.dispose();
    _totalBwCtrl.dispose();
    _limitSpeedCtrl.dispose();
    _downgradeThresholdCtrl.dispose();
    _downgradeSecsCtrl.dispose();
    _logQueryCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool forceSyncForms = true}) async {
    await Future.wait([
      _model.fetchOverview(),
      _model.fetchUsers(),
      _model.fetchDevices(),
      _model.fetchLogs(
        service: _logService,
        lines: _logLinesCount,
        q: _logQueryCtrl.text,
      ),
    ]);
    if (forceSyncForms || !_syncedInitialForms) {
      _syncFormsFromOverview();
    }
  }

  void _syncFormsFromOverview() {
    final ov = _model.overview.value;
    if (ov == null) return;
    final p = ov.ports;
    _apiPortCtrl.text = '${p['api_port'] ?? 21114}';
    _rdvPortCtrl.text = '${p['rendezvous_port'] ?? 21116}';
    _natPortCtrl.text = '${p['nat_port'] ?? 21115}';
    _wsPortCtrl.text = '${p['ws_port'] ?? 21118}';
    _relayPortCtrl.text = '${p['relay_port'] ?? 21117}';
    _relayWsPortCtrl.text = '${p['relay_ws_port'] ?? 21119}';
    _extraApiPorts
      ..clear()
      ..addAll(((p['extra_api_ports'] as List?) ?? [])
          .whereType<num>()
          .map((e) => e.toInt()));
    _extraRdvPorts
      ..clear()
      ..addAll(((p['extra_rendezvous_ports'] as List?) ?? [])
          .whereType<num>()
          .map((e) => e.toInt()));
    _extraRelayPorts
      ..clear()
      ..addAll(((p['extra_relay_ports'] as List?) ?? [])
          .whereType<num>()
          .map((e) => e.toInt()));

    final r = ov.relayPolicy;
    _alwaysUseRelay = r['always_use_relay'] == true;
    _singleBwCtrl.text = '${r['single_bandwidth_mbps'] ?? 128.0}';
    _totalBwCtrl.text = '${r['total_bandwidth_mbps'] ?? 1024.0}';
    _limitSpeedCtrl.text = '${r['limit_speed_mbps'] ?? 32.0}';
    _downgradeThresholdCtrl.text = '${r['downgrade_threshold'] ?? 0.66}';
    _downgradeSecsCtrl.text = '${r['downgrade_start_check_secs'] ?? 1800}';

    _syncedInitialForms = true;
    if (mounted) setState(() {});
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red : Colors.green,
      ),
    );
  }

  Future<bool> _confirmDialog(String title, String content) async {
    final p = AccountPalette.of(context);
    final res = await showWbResponsiveModal<bool>(
      context: context,
      title: title,
      bodyBuilder: (ctx) => Text(
        content,
        style: TextStyle(color: AccountPalette.of(ctx).muted, fontSize: 13),
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          style: accountOutlineBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        ElevatedButton(
          style: accountPrimaryBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确认'),
        ),
      ],
    );
    return res == true;
  }

  Future<void> _restartTarget(String target) async {
    final ok = await _confirmDialog(
      '重启服务',
      '确定要重启服务端组件 ($target) 吗？重启期间客户端连接可能会短暂重连。',
    );
    if (!ok) return;
    setState(() => _submitting = true);
    final err = await _model.restartService(target);
    if (mounted) setState(() => _submitting = false);
    if (err != null) {
      _showMsg('重启失败: $err', isError: true);
    } else {
      _showMsg('重启请求 ($target) 已执行');
    }
  }

  Future<void> _savePorts() async {
    int? parsePort(TextEditingController ctrl, String name) {
      final v = int.tryParse(ctrl.text.trim());
      if (v == null || v <= 0 || v > 65535) {
        _showMsg('$name 必须是 1-65535 的整数', isError: true);
        return null;
      }
      return v;
    }

    final apiPort = parsePort(_apiPortCtrl, 'API 端口');
    final rdvPort = parsePort(_rdvPortCtrl, '信号端口');
    final natPort = parsePort(_natPortCtrl, 'NAT 端口');
    final wsPort = parsePort(_wsPortCtrl, '信号 WS 端口');
    final relayPort = parsePort(_relayPortCtrl, '中继端口');
    final relayWsPort = parsePort(_relayWsPortCtrl, '中继 WS 端口');
    if (apiPort == null ||
        rdvPort == null ||
        natPort == null ||
        wsPort == null ||
        relayPort == null ||
        relayWsPort == null) {
      return;
    }

    final ok = await _confirmDialog(
      '保存端口并重启服务',
      '保存新的监听端口后，服务端会写入 server.toml 并自动重启 hbbs 与 hbbr，当前客户端也会自动切换到新的主端口。确认继续？',
    );
    if (!ok) return;

    setState(() => _submitting = true);
    final err = await _model.updatePorts({
      'api_port': apiPort,
      'extra_api_ports': _extraApiPorts,
      'rendezvous_port': rdvPort,
      'nat_port': natPort,
      'ws_port': wsPort,
      'extra_rendezvous_ports': _extraRdvPorts,
      'relay_port': relayPort,
      'relay_ws_port': relayWsPort,
      'extra_relay_ports': _extraRelayPorts,
      'apply_restart': true,
    });
    await gFFI.userModel.refreshServerAddressFromLocal();
    _syncFormsFromOverview();
    if (mounted) setState(() => _submitting = false);
    if (err != null) {
      _showMsg('端口更新失败: $err', isError: true);
    } else {
      _showMsg('端口配置已更新，服务已重启并同步客户端连接配置');
    }
  }

  Future<void> _saveRelayPolicy() async {
    final singleBw = double.tryParse(_singleBwCtrl.text.trim());
    final totalBw = double.tryParse(_totalBwCtrl.text.trim());
    final limitSpeed = double.tryParse(_limitSpeedCtrl.text.trim());
    final threshold = double.tryParse(_downgradeThresholdCtrl.text.trim());
    final secs = int.tryParse(_downgradeSecsCtrl.text.trim());
    if (singleBw == null ||
        totalBw == null ||
        limitSpeed == null ||
        threshold == null ||
        secs == null) {
      _showMsg('请输入有效的中继带宽和降级参数数值', isError: true);
      return;
    }
    setState(() => _submitting = true);
    final err = await _model.updateRelayPolicy({
      'always_use_relay': _alwaysUseRelay,
      'single_bandwidth_mbps': singleBw,
      'total_bandwidth_mbps': totalBw,
      'limit_speed_mbps': limitSpeed,
      'downgrade_threshold': threshold,
      'downgrade_start_check_secs': secs,
    });
    _syncFormsFromOverview();
    if (mounted) setState(() => _submitting = false);
    if (err != null) {
      _showMsg('更新中继策略失败: $err', isError: true);
    } else {
      _showMsg('中继与带宽策略已热更新生效');
    }
  }

  Future<void> _showCreateUserDialog() async {
    final nameCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String role = 'user';
    final p = AccountPalette.of(context);
    final created = await showWbResponsiveModal<bool>(
      context: context,
      title: '新建用户账号',
      subtitle: '账号可直接登录客户端并同步设备',
      desktopMaxWidth: 420,
      bodyBuilder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final cp = AccountPalette.of(ctx);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AccountFieldLabel('用户名'),
              TextField(
                controller: nameCtrl,
                style: TextStyle(color: cp.text, fontSize: 13.5),
                decoration: accountInputDecoration(cp, hintText: '请输入用户名'),
              ),
              const SizedBox(height: 12),
              const AccountFieldLabel('初始密码（至少 6 位）'),
              TextField(
                controller: passCtrl,
                obscureText: true,
                style: TextStyle(color: cp.text, fontSize: 13.5),
                decoration: accountInputDecoration(cp, hintText: '请输入初始密码'),
              ),
              const SizedBox(height: 12),
              const AccountFieldLabel('角色'),
              DropdownButtonFormField<String>(
                value: role,
                isExpanded: true,
                dropdownColor: cp.card,
                style: TextStyle(color: cp.text, fontSize: 13.5),
                decoration: accountInputDecoration(cp),
                items: const [
                  DropdownMenuItem(value: 'user', child: Text('普通用户 (user)')),
                  DropdownMenuItem(value: 'admin', child: Text('管理员 (admin)')),
                ],
                onChanged: (v) => setDlgState(() => role = v ?? 'user'),
              ),
            ],
          );
        },
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          style: accountOutlineBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        ElevatedButton(
          style: accountPrimaryBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('创建'),
        ),
      ],
    );
    final username = nameCtrl.text.trim();
    final password = passCtrl.text;
    nameCtrl.dispose();
    passCtrl.dispose();
    if (created != true) return;
    final err = await _model.createUser(username, password, role);
    if (err != null) {
      _showMsg('创建用户失败: $err', isError: true);
    } else {
      _showMsg('已创建用户 $username');
    }
  }

  Future<void> _showResetPasswordDialog(AdminUserItem user) async {
    final passCtrl = TextEditingController();
    final p = AccountPalette.of(context);
    final ok = await showWbResponsiveModal<bool>(
      context: context,
      title: '重置密码',
      subtitle: '账号: ${user.username}（重置后现有会话将自动失效）',
      desktopMaxWidth: 400,
      bodyBuilder: (ctx) {
        final cp = AccountPalette.of(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AccountFieldLabel('新密码（至少 6 位）'),
            TextField(
              controller: passCtrl,
              obscureText: true,
              style: TextStyle(color: cp.text, fontSize: 13.5),
              decoration: accountInputDecoration(cp, hintText: '请输入新密码'),
            ),
          ],
        );
      },
      actionsBuilder: (ctx) => [
        OutlinedButton(
          style: accountOutlineBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        ElevatedButton(
          style: accountPrimaryBtnStyle(p),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('保存'),
        ),
      ],
    );
    final newPass = passCtrl.text;
    passCtrl.dispose();
    if (ok != true) return;
    final err = await _model.resetUserPassword(user.id, newPass);
    if (err != null) {
      _showMsg('重置密码失败: $err', isError: true);
    } else {
      _showMsg('已重置 ${user.username} 的密码（已使现有会话失效）');
    }
  }

  Widget _buildOverviewTab() {
    final p = AccountPalette.of(context);
    return Obx(() {
      final ov = _model.overview.value;
      if (_model.loading.value && ov == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (ov == null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _model.error.value.isEmpty ? '暂无概览数据' : _model.error.value,
                style: TextStyle(color: p.muted),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                style: accountPrimaryBtnStyle(p),
                onPressed: () => _loadAll(forceSyncForms: true),
                child: const Text('重试加载'),
              ),
            ],
          ),
        );
      }
      Widget statusPill(String raw) {
        final s = raw.trim().toLowerCase();
        if (s == 'active' || s == 'running') {
          return AccountPill.green(p, '运行中', showDot: true);
        }
        if (s == 'inactive' || s == 'stopped' || s == 'unknown') {
          return AccountPill.amber(p, '非托管', showDot: true);
        }
        return AccountPill.danger(p, raw, showDot: true);
      }

      bool isRunning(String raw) {
        final s = raw.trim().toLowerCase();
        return s == 'active' || s == 'running';
      }

      final statItems = <Widget>[
        WbHeroCard(
          label: '服务端版本',
          topTrailing: WbStatusDot(color: p.primary),
          value: Text(
            ov.version.isEmpty ? '-' : ov.version,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.text,
              fontFamily: 'monospace',
            ),
          ),
          sub: ov.managed ? '客户端托管部署' : '非托管实例',
        ),
        WbHeroCard(
          label: '运行时长',
          value: Text(
            formatUptimeCompact(ov.uptimeSecs),
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.text,
              fontFamily: 'monospace',
            ),
          ),
          sub: '连续在线运行',
        ),
        WbHeroCard(
          label: 'hbbs 信号服务',
          topTrailing: WbStatusDot(
            color: isRunning(ov.hbbsStatus) ? p.ok : p.warn,
            pulse: isRunning(ov.hbbsStatus),
          ),
          value: statusPill(ov.hbbsStatus),
          sub: '注册与打洞信令',
        ),
        WbHeroCard(
          label: 'hbbr 中继服务',
          topTrailing: WbStatusDot(
            color: isRunning(ov.hbbrStatus) ? p.ok : p.warn,
            pulse: isRunning(ov.hbbrStatus),
          ),
          value: statusPill(ov.hbbrStatus),
          sub: '中继流量转发',
        ),
        WbHeroCard(
          label: '账号总数',
          value: Text(
            '${ov.userCount}',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.text,
              fontFamily: 'monospace',
            ),
          ),
          sub: '已注册用户账号',
        ),
        WbHeroCard(
          label: '已绑定设备',
          value: Text(
            '${ov.deviceCount}',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: p.text,
              fontFamily: 'monospace',
            ),
          ),
          sub: '全服绑定终端数',
        ),
        WbHeroCard(
          label: '当前在线设备',
          highlight: ov.onlineDeviceCount > 0,
          topTrailing: WbStatusDot(
            color: ov.onlineDeviceCount > 0 ? p.ok : p.subtle,
            pulse: ov.onlineDeviceCount > 0,
          ),
          value: Text(
            '${ov.onlineDeviceCount}',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: ov.onlineDeviceCount > 0 ? p.okText : p.text,
              fontFamily: 'monospace',
            ),
          ),
          sub: '当前实时在线终端',
        ),
        WbHeroCard(
          label: '托管模式',
          value: Text(
            ov.managed ? '已托管' : '外部运行',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: p.text,
            ),
          ),
          sub: 'systemd 运维控制',
        ),
      ];

      return SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1020),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WbHeroGrid(
                  desktopColumns: 4,
                  mobileColumns: 2,
                  breakpoint: 680,
                  children: statItems,
                ),
                const SizedBox(height: 14),
                AccountSurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '服务运维操作',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                          Text(
                            '安装时间: ${ov.installedAt == null || ov.installedAt!.isEmpty ? '未知' : formatShortTimestamp(ov.installedAt!)}',
                            style: TextStyle(fontSize: 11.5, color: p.muted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (ctx, c) {
                          if (c.maxWidth < 520) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextButton.icon(
                                        style: accountTonalBtnStyle(p,
                                            height: 36),
                                        onPressed: _submitting
                                            ? null
                                            : () => _restartTarget('hbbs'),
                                        icon: const Icon(Icons.refresh,
                                            size: 16),
                                        label: const Text('重启 hbbs'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextButton.icon(
                                        style: accountTonalBtnStyle(p,
                                            height: 36),
                                        onPressed: _submitting
                                            ? null
                                            : () => _restartTarget('hbbr'),
                                        icon: const Icon(Icons.refresh,
                                            size: 16),
                                        label: const Text('重启 hbbr'),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ElevatedButton.icon(
                                  style:
                                      accountPrimaryBtnStyle(p, height: 38),
                                  onPressed: _submitting
                                      ? null
                                      : () => _restartTarget('all'),
                                  icon:
                                      const Icon(Icons.restart_alt, size: 17),
                                  label: const Text('重启全部服务'),
                                ),
                              ],
                            );
                          }
                          return Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              TextButton.icon(
                                style: accountTonalBtnStyle(p, height: 36),
                                onPressed: _submitting
                                    ? null
                                    : () => _restartTarget('hbbs'),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('重启 hbbs'),
                              ),
                              TextButton.icon(
                                style: accountTonalBtnStyle(p, height: 36),
                                onPressed: _submitting
                                    ? null
                                    : () => _restartTarget('hbbr'),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('重启 hbbr'),
                              ),
                              ElevatedButton.icon(
                                style: accountPrimaryBtnStyle(p, height: 36),
                                onPressed: _submitting
                                    ? null
                                    : () => _restartTarget('all'),
                                icon: const Icon(Icons.restart_alt, size: 17),
                                label: const Text('重启全部服务'),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _buildExtraPortEditor({
    required String title,
    required List<int> ports,
    required TextEditingController inputCtrl,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ...ports.map(
              (p) => InputChip(
                label: Text('$p'),
                onDeleted: () => setState(() => ports.remove(p)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            SizedBox(
              width: 160,
              child: TextField(
                controller: inputCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  hintText: '新增端口号',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () {
                final v = int.tryParse(inputCtrl.text.trim());
                if (v == null || v <= 0 || v > 65535) {
                  _showMsg('请输入 1-65535 之间的端口', isError: true);
                  return;
                }
                if (!ports.contains(v)) {
                  setState(() {
                    ports.add(v);
                    inputCtrl.clear();
                  });
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('新增端口'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPortsTab() {
    final p = AccountPalette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: AccountSurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '主端口配置',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (ctx, c) {
                    final cols = c.maxWidth >= 600 ? 3 : 2;
                    const gap = 10.0;
                    final itemW = (c.maxWidth - gap * (cols - 1)) / cols;
                    final fields = [
                      _numField(p, _apiPortCtrl, 'API 端口', itemW),
                      _numField(p, _rdvPortCtrl, '信号端口 (TCP/UDP)', itemW),
                      _numField(p, _natPortCtrl, 'NAT 检测端口', itemW),
                      _numField(p, _wsPortCtrl, '信号 WS 端口', itemW),
                      _numField(p, _relayPortCtrl, '中继端口', itemW),
                      _numField(p, _relayWsPortCtrl, '中继 WS 端口', itemW),
                    ];
                    return Wrap(spacing: gap, runSpacing: gap, children: fields);
                  },
                ),
                Divider(height: 28, color: p.border),
                Text(
                  '扩展多端口监听（动态增删）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 12),
                _buildExtraPortEditor(
                  title: '额外 API HTTP 端口',
                  ports: _extraApiPorts,
                  inputCtrl: _newExtraApiCtrl,
                ),
                const SizedBox(height: 14),
                _buildExtraPortEditor(
                  title: '额外信号 (hbbs TCP/UDP) 端口',
                  ports: _extraRdvPorts,
                  inputCtrl: _newExtraRdvCtrl,
                ),
                const SizedBox(height: 14),
                _buildExtraPortEditor(
                  title: '额外中继 (hbbr TCP) 端口',
                  ports: _extraRelayPorts,
                  inputCtrl: _newExtraRelayCtrl,
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: accountPrimaryBtnStyle(p, height: 38),
                      onPressed: _submitting ? null : _savePorts,
                      icon: const Icon(Icons.save, size: 17),
                      label: const Text('保存并应用端口配置'),
                    ),
                    OutlinedButton(
                      style: accountOutlineBtnStyle(p, height: 38),
                      onPressed: _syncFormsFromOverview,
                      child: const Text('从服务端重置'),
                    ),
                    TextButton.icon(
                      style: accountTonalBtnStyle(p, height: 38),
                      onPressed: () {
                        final uri =
                            Uri.tryParse(gFFI.userModel.serverAddress.value);
                        final prefill = CloudFirewallPrefill(
                          targetIp: uri?.host ?? '',
                          ports: {
                            'api_port':
                                int.tryParse(_apiPortCtrl.text.trim()) ?? 21114,
                            'rendezvous_port':
                                int.tryParse(_rdvPortCtrl.text.trim()) ?? 21116,
                            'nat_port':
                                int.tryParse(_natPortCtrl.text.trim()) ?? 21115,
                            'ws_port':
                                int.tryParse(_wsPortCtrl.text.trim()) ?? 21118,
                            'relay_port':
                                int.tryParse(_relayPortCtrl.text.trim()) ??
                                    21117,
                            'relay_ws_port':
                                int.tryParse(_relayWsPortCtrl.text.trim()) ??
                                    21119,
                            'extra_api_ports': List<int>.from(_extraApiPorts),
                            'extra_rendezvous_ports':
                                List<int>.from(_extraRdvPorts),
                            'extra_relay_ports':
                                List<int>.from(_extraRelayPorts),
                          },
                        );
                        if (isDesktop) {
                          DesktopTabPage.onAddCloudFirewall(prefill: prefill);
                        } else {
                          cloudFirewallPrefill.value = prefill;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const CloudFirewallPage(),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.security_outlined, size: 16),
                      label: const Text('同步放行云安全组'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRelayTab() {
    final p = AccountPalette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: AccountSurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '中继与带宽限速策略（支持热更新）',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _alwaysUseRelay,
                  onChanged: (v) => setState(() => _alwaysUseRelay = v),
                  title: Text('强制走中继转发 (always_use_relay)',
                      style: TextStyle(color: p.text, fontSize: 13.5)),
                  subtitle: Text('开启后 P2P 打洞将被跳过，所有远控流量强制经过 hbbr',
                      style: TextStyle(color: p.muted, fontSize: 11.5)),
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (ctx, c) {
                    final cols = c.maxWidth >= 600 ? 3 : 2;
                    const gap = 10.0;
                    final itemW = (c.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        _numField(p, _singleBwCtrl, '单连接上限 (Mbps)', itemW),
                        _numField(p, _totalBwCtrl, '全局总上限 (Mbps)', itemW),
                        _numField(p, _limitSpeedCtrl, '降级后限速 (Mbps)', itemW),
                        _numField(p, _downgradeThresholdCtrl, '降级阈值 (0~1)', itemW),
                        _numField(p, _downgradeSecsCtrl, '降级延迟 (秒)', itemW),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: accountPrimaryBtnStyle(p, height: 40),
                  onPressed: _submitting ? null : _saveRelayPolicy,
                  icon: const Icon(Icons.bolt, size: 17),
                  label: const Text('保存并热更新策略'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUsersDevicesTab() {
    final p = AccountPalette.of(context);
    return Obx(() {
      final users = _model.users;
      final devices = _model.devices;
      final currentUsername = gFFI.userModel.userName.value;
      return SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: LayoutBuilder(
              builder: (ctx, c) {
                final isNarrow = c.maxWidth < 600;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '用户列表 (${users.length})',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                        ElevatedButton.icon(
                          style: accountPrimaryBtnStyle(p, height: 34),
                          onPressed: _showCreateUserDialog,
                          icon: const Icon(Icons.person_add, size: 16),
                          label: const Text('新建用户'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (users.isEmpty)
                      AccountSurfaceCard(
                        child: Center(
                          child: Text('暂无用户', style: TextStyle(color: p.muted)),
                        ),
                      )
                    else
                      ...users.map((u) {
                        final isSelf = u.username == currentUsername;
                        final enabled = u.status == 1;
                        final isUserAdmin = u.role == 'admin';
                        final avatarChar = u.username.isEmpty
                            ? '?'
                            : u.username[0].toUpperCase();

                        final infoRow = Row(
                          children: [
                            isUserAdmin
                                ? AccountIconBadge(
                                    icon: Icons.admin_panel_settings_outlined,
                                    bgColor: p.warnSoft,
                                    fgColor: p.warnText,
                                    size: 34,
                                    iconSize: 18,
                                  )
                                : CircleAvatar(
                                    radius: 17,
                                    backgroundColor: p.primarySoft,
                                    child: Text(
                                      avatarChar,
                                      style: TextStyle(
                                        color: p.primaryText,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                            const SizedBox(width: 10),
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
                                        u.username,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: p.text,
                                        ),
                                      ),
                                      isUserAdmin
                                          ? AccountPill.amber(p, '管理员')
                                          : AccountPill.neutral(p, '普通用户'),
                                      enabled
                                          ? AccountPill.green(p, '启用')
                                          : AccountPill.danger(p, '已禁用'),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '绑定 ${u.deviceCount} 台 · ${formatShortTimestamp(u.createdAt)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: p.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );

                        final actions = Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton(
                              style: accountOutlineBtnStyle(
                                p,
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                radius: 8,
                              ),
                              onPressed: isSelf
                                  ? null
                                  : () async {
                                      final nextRole =
                                          isUserAdmin ? 'user' : 'admin';
                                      final err = await _model.updateUser(
                                          u.id,
                                          role: nextRole);
                                      if (err != null) {
                                        _showMsg(err, isError: true);
                                      }
                                    },
                              child: Text(isUserAdmin ? '设为普通' : '设为管理员',
                                  style: const TextStyle(fontSize: 11.5)),
                            ),
                            OutlinedButton(
                              style: accountOutlineBtnStyle(
                                p,
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                radius: 8,
                              ),
                              onPressed: isSelf
                                  ? null
                                  : () async {
                                      final err = await _model.updateUser(
                                          u.id,
                                          status: enabled ? 0 : 1);
                                      if (err != null) {
                                        _showMsg(err, isError: true);
                                      }
                                    },
                              child: Text(enabled ? '禁用' : '启用',
                                  style: const TextStyle(fontSize: 11.5)),
                            ),
                            TextButton(
                              style: accountTonalBtnStyle(
                                p,
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                radius: 8,
                              ),
                              onPressed: () => _showResetPasswordDialog(u),
                              child: const Text('重置密码',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                            TextButton(
                              style: accountDangerSoftBtnStyle(
                                p,
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                radius: 8,
                              ),
                              onPressed: isSelf
                                  ? null
                                  : () async {
                                      final ok = await _confirmDialog(
                                          '删除用户',
                                          '确定删除账号 "${u.username}" 及其所有绑定设备吗？');
                                      if (!ok) return;
                                      final err =
                                          await _model.deleteUser(u.id);
                                      if (err != null) {
                                        _showMsg(err, isError: true);
                                      }
                                    },
                              child: const Text('删除',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        );

                        return AccountSurfaceCard(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(13),
                          child: isNarrow
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    infoRow,
                                    const SizedBox(height: 10),
                                    Divider(height: 1, color: p.border),
                                    const SizedBox(height: 10),
                                    actions,
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(child: infoRow),
                                    const SizedBox(width: 12),
                                    actions,
                                  ],
                                ),
                        );
                      }),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '全服设备 (${devices.length})',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          style: accountOutlineBtnStyle(p, height: 34),
                          onPressed: _model.fetchDevices,
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('刷新'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (devices.isEmpty)
                      AccountSurfaceCard(
                        child: Center(
                          child:
                              Text('暂无已绑定设备', style: TextStyle(color: p.muted)),
                        ),
                      )
                    else
                      ...devices.map((d) {
                        final meta = singleLineDeviceMeta(
                          deviceId: d.deviceId,
                          owner: d.username,
                          os: d.os,
                          ip: d.lastIp,
                        );
                        return AccountSurfaceCard(
                          margin: const EdgeInsets.only(bottom: 9),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 11),
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: d.online ? p.ok : p.muted,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d.hostname.isEmpty
                                          ? d.deviceId
                                          : d.hostname,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: p.text,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          meta,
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
                              const SizedBox(width: 10),
                              TextButton(
                                style: accountDangerSoftBtnStyle(
                                  p,
                                  height: 30,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10),
                                  radius: 8,
                                ),
                                onPressed: () async {
                                  final ok = await _confirmDialog(
                                    '踢下线设备',
                                    '确定强制踢下线并解绑设备 ${d.deviceId} (${d.username}) 吗？',
                                  );
                                  if (!ok) return;
                                  final err =
                                      await _model.kickDevice(d.deviceId);
                                  if (err != null) {
                                    _showMsg('踢下线失败: $err', isError: true);
                                  } else {
                                    _showMsg('设备 ${d.deviceId} 已被强制踢下线');
                                  }
                                },
                                child: const Text('踢下线',
                                    style: TextStyle(fontSize: 11.5)),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                );
              },
            ),
          ),
        ),
      );
    });
  }

  Widget _buildLogsTab() {
    final p = AccountPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          AccountSurfaceCard(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 112,
                  child: DropdownButtonFormField<String>(
                    value: _logService,
                    isExpanded: true,
                    decoration: accountInputDecoration(p, labelText: '服务'),
                    items: const [
                      DropdownMenuItem(value: 'hbbs', child: Text('hbbs')),
                      DropdownMenuItem(value: 'hbbr', child: Text('hbbr')),
                    ],
                    onChanged: (v) {
                      setState(() => _logService = v ?? 'hbbs');
                    },
                  ),
                ),
                SizedBox(
                  width: 108,
                  child: DropdownButtonFormField<int>(
                    value: _logLinesCount,
                    isExpanded: true,
                    decoration: accountInputDecoration(p, labelText: '行数'),
                    items: const [
                      DropdownMenuItem(value: 100, child: Text('100 行')),
                      DropdownMenuItem(value: 200, child: Text('200 行')),
                      DropdownMenuItem(value: 500, child: Text('500 行')),
                    ],
                    onChanged: (v) {
                      setState(() => _logLinesCount = v ?? 200);
                    },
                  ),
                ),
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _logQueryCtrl,
                    decoration:
                        accountInputDecoration(p, hintText: '关键词过滤（可选）'),
                  ),
                ),
                ElevatedButton.icon(
                  style: accountPrimaryBtnStyle(p, height: 38),
                  onPressed: () => _model.fetchLogs(
                    service: _logService,
                    lines: _logLinesCount,
                    q: _logQueryCtrl.text,
                  ),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('刷新日志'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Obx(() {
              final lines = _model.logLines;
              final content = lines.join('\n');
              return WbTerminalBox(
                title: '$_logService.log · ${lines.length} lines',
                text: content,
                emptyText: '暂无匹配的日志输出（已启用敏感凭据脱敏）',
                expand: true,
                trailing: lines.isEmpty
                    ? null
                    : InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: content));
                          _showMsg('已复制 ${lines.length} 行日志');
                        },
                        child: const Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.copy,
                                  size: 13, color: AccountPalette.termMuted),
                              SizedBox(width: 4),
                              Text(
                                '复制',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AccountPalette.termMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _numField(
    AccountPalette p,
    TextEditingController ctrl,
    String label,
    double width,
  ) {
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccountFieldLabel(label),
          TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            style: TextStyle(color: p.text, fontSize: 13),
            decoration: accountInputDecoration(p),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return Obx(() {
      if (!gFFI.userModel.isLogin || !gFFI.userModel.isAdmin.value) {
        return Scaffold(
          backgroundColor: p.bg,
          appBar: accountFlatAppBar(
            context,
            automaticallyImplyLeading: !isDesktop,
            title: const Text('服务端管理控制台'),
          ),
          body: Center(
            child: Text(
              '无权限访问：请先以管理员账号登录',
              style: TextStyle(fontSize: 15, color: p.danger),
            ),
          ),
        );
      }
      final usersCount = _model.users.length;
      final devicesCount = _model.devices.length;
      final tabItems = [
        const WbSegTabItem(label: '概览', icon: Icons.dashboard_outlined),
        const WbSegTabItem(label: '端口', icon: Icons.lan_outlined),
        const WbSegTabItem(label: '中继', icon: Icons.speed_outlined),
        WbSegTabItem(
          label: '用户设备',
          icon: Icons.devices_outlined,
          badge: '$usersCount/$devicesCount',
        ),
        const WbSegTabItem(label: '日志', icon: Icons.terminal),
      ];
      final tabBodies = [
        _buildOverviewTab(),
        _buildPortsTab(),
        _buildRelayTab(),
        _buildUsersDevicesTab(),
        _buildLogsTab(),
      ];

      return Scaffold(
        backgroundColor: p.bg,
        appBar: accountFlatAppBar(
          context,
          title: const Text('服务端管理控制台'),
          automaticallyImplyLeading: !isDesktop,
          actions: [
            IconButton(
              tooltip: '全部刷新',
              onPressed: () => _loadAll(forceSyncForms: true),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: p.card,
                border: Border(bottom: BorderSide(color: p.border, width: 1)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1020),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: WbSegmentedTabs(
                      items: tabItems,
                      selectedIndex: _selectedTabIndex,
                      onChanged: (idx) =>
                          setState(() => _selectedTabIndex = idx),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _selectedTabIndex,
                children: tabBodies,
              ),
            ),
          ],
        ),
      );
    });
  }
}
