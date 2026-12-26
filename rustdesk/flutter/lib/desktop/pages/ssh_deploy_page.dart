import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/desktop/pages/cloud_firewall_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

class SshDeployPage extends StatefulWidget {
  final void Function(String server, String username)? onQuickLoginFill;

  const SshDeployPage({Key? key, this.onQuickLoginFill}) : super(key: key);

  @override
  State<SshDeployPage> createState() => _SshDeployPageState();
}

class _SshDeployPageState extends State<SshDeployPage> {
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '22');
  final _sshUserCtrl = TextEditingController(text: 'root');
  final _sshPassCtrl = TextEditingController();
  final _keyPathCtrl = TextEditingController();
  final _passphraseCtrl = TextEditingController();
  String _authType = 'password';

  // Initial server port configuration
  final _apiPortCtrl = TextEditingController(text: '21114');
  final _extraApiPortsCtrl = TextEditingController();
  final _rdvPortCtrl = TextEditingController(text: '21116');
  final _natPortCtrl = TextEditingController(text: '21115');
  final _wsPortCtrl = TextEditingController(text: '21118');
  final _extraRdvPortsCtrl = TextEditingController();
  final _relayPortCtrl = TextEditingController(text: '21117');
  final _relayWsPortCtrl = TextEditingController(text: '21119');
  final _extraRelayPortsCtrl = TextEditingController();
  bool _alwaysUseRelay = false;
  bool _cutoverExistingDocker = false;

  // Direct SSH account registration
  final _regUserCtrl = TextEditingController();
  final _regPassCtrl = TextEditingController();
  final _regConfirmPassCtrl = TextEditingController();
  String _regRole = 'admin';

  bool _inspecting = false;
  bool _deploying = false;
  bool _registering = false;
  bool _obscureSshPass = true;
  bool _obscurePassphrase = true;
  bool _obscureRegPass = true;
  Map<String, dynamic>? _inspectResult;
  String? _statusMessage;
  String? _errorMessage;
  String? _regSuccessMessage;
  String? _regErrorMessage;
  String? _lastRegisteredUser;

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _sshUserCtrl.dispose();
    _sshPassCtrl.dispose();
    _keyPathCtrl.dispose();
    _passphraseCtrl.dispose();
    _apiPortCtrl.dispose();
    _extraApiPortsCtrl.dispose();
    _rdvPortCtrl.dispose();
    _natPortCtrl.dispose();
    _wsPortCtrl.dispose();
    _extraRdvPortsCtrl.dispose();
    _relayPortCtrl.dispose();
    _relayWsPortCtrl.dispose();
    _extraRelayPortsCtrl.dispose();
    _regUserCtrl.dispose();
    _regPassCtrl.dispose();
    _regConfirmPassCtrl.dispose();
    super.dispose();
  }

  int _parsePort(TextEditingController ctrl, String label) {
    final v = int.tryParse(ctrl.text.trim());
    if (v == null || v <= 0 || v > 65535) {
      throw FormatException('$label 必须是 1-65535 之间的端口号');
    }
    return v;
  }

  List<int> _parseExtraPorts(TextEditingController ctrl, String label) {
    final raw = ctrl.text.trim();
    if (raw.isEmpty) return [];
    final parts =
        raw.split(RegExp(r'[,;\s]+')).where((e) => e.trim().isNotEmpty);
    final result = <int>[];
    for (final p in parts) {
      final v = int.tryParse(p.trim());
      if (v == null || v <= 0 || v > 65535) {
        throw FormatException('$label 包含无效端口: "$p"');
      }
      result.add(v);
    }
    return result;
  }

  String _buildSshConfigJson() {
    final host = _hostCtrl.text.trim();
    if (host.isEmpty) {
      throw const FormatException('请填写目标主机 IP 或域名');
    }
    final port = _parsePort(_portCtrl, 'SSH 端口');
    final username = _sshUserCtrl.text.trim();
    if (username.isEmpty) {
      throw const FormatException('请填写 SSH 用户名');
    }
    return jsonEncode({
      'host': host,
      'port': port,
      'username': username,
      'auth_type': _authType,
      'password': _sshPassCtrl.text,
      'private_key_path': _keyPathCtrl.text.trim(),
      'passphrase': _passphraseCtrl.text,
    });
  }

  String _buildPortsJson() {
    return jsonEncode({
      'api_port': _parsePort(_apiPortCtrl, 'API 端口'),
      'extra_api_ports': _parseExtraPorts(_extraApiPortsCtrl, '额外 API 端口'),
      'rendezvous_port': _parsePort(_rdvPortCtrl, '信号端口'),
      'nat_port': _parsePort(_natPortCtrl, 'NAT 端口'),
      'ws_port': _parsePort(_wsPortCtrl, '信号 WebSocket 端口'),
      'extra_rendezvous_ports':
          _parseExtraPorts(_extraRdvPortsCtrl, '额外信号端口'),
      'relay_port': _parsePort(_relayPortCtrl, '中继端口'),
      'relay_ws_port': _parsePort(_relayWsPortCtrl, '中继 WebSocket 端口'),
      'extra_relay_ports':
          _parseExtraPorts(_extraRelayPortsCtrl, '额外中继端口'),
      'always_use_relay': _alwaysUseRelay,
      'cutover_existing_docker': _cutoverExistingDocker,
    });
  }

  Future<void> _inspectServer() async {
    setState(() {
      _inspecting = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      final cfgJson = _buildSshConfigJson();
      final raw = await bind.mainSshInspectServer(cfgJson: cfgJson);
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        setState(() {
          _errorMessage = (parsed['error'] ?? '检测失败').toString();
        });
        return;
      }
      final already = parsed['already_deployed'] == true;
      final hasAdmin = parsed['has_admin'] == true;
      final hasDocker = parsed['has_existing_docker'] == true;
      setState(() {
        _inspectResult = parsed;
        if (already) {
          _cutoverExistingDocker = false;
          _regRole = hasAdmin ? 'user' : 'admin';
          _statusMessage =
              '服务端已通过客户端部署，不重复部署（出于安全原因不返回任何 Key）';
        } else {
          _cutoverExistingDocker = hasDocker;
          _statusMessage = hasDocker
              ? '检测到旧版 Docker RustDesk 容器，勾选原位备份切流后可安全切换并保留一键回退能力'
              : '检测到目标服务器尚未部署客户端托管服务端';
        }
      });
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _inspecting = false;
        });
      }
    }
  }

  Future<void> _deployServer() async {
    setState(() {
      _deploying = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      final cfgJson = _buildSshConfigJson();
      final portsJson = _buildPortsJson();
      final raw = await bind.mainSshDeployServer(
          cfgJson: cfgJson, portsJson: portsJson);
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        setState(() {
          _errorMessage = (parsed['error'] ?? '部署失败').toString();
        });
        return;
      }
      final hasAdmin = parsed['has_admin'] == true;
      setState(() {
        _inspectResult = parsed;
        _regRole = hasAdmin ? 'user' : 'admin';
        _statusMessage =
            (parsed['message'] ?? '服务端检查/部署完成').toString();
      });
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _deploying = false;
        });
      }
    }
  }

  Future<void> _registerAccount() async {
    final username = _regUserCtrl.text.trim();
    final pass = _regPassCtrl.text;
    final confirm = _regConfirmPassCtrl.text;
    setState(() {
      _regErrorMessage = null;
      _regSuccessMessage = null;
    });
    if (username.isEmpty) {
      setState(() => _regErrorMessage = '请输入用户名');
      return;
    }
    if (pass.length < 6) {
      setState(() => _regErrorMessage = '密码长度至少为 6 位');
      return;
    }
    if (pass != confirm) {
      setState(() => _regErrorMessage = '两次输入的密码不一致');
      return;
    }

    setState(() => _registering = true);
    try {
      final cfgJson = _buildSshConfigJson();
      final raw = await bind.mainSshRegisterAccount(
        cfgJson: cfgJson,
        username: username,
        password: pass,
        role: _regRole,
      );
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        setState(() {
          _regErrorMessage = (parsed['error'] ?? '注册账号失败').toString();
        });
        return;
      }
      final userMap = parsed['user'] is Map
          ? Map<String, dynamic>.from(parsed['user'] as Map)
          : <String, dynamic>{};
      final createdName = (userMap['username'] ?? username).toString();
      final createdRole = (userMap['role'] ?? _regRole).toString();
      setState(() {
        _lastRegisteredUser = createdName;
        _regSuccessMessage =
            '账号 "$createdName"（角色: $createdRole）注册成功';
        _regPassCtrl.clear();
        _regConfirmPassCtrl.clear();
      });
      await _inspectServer();
    } catch (e) {
      setState(() => _regErrorMessage = e.toString());
    } finally {
      if (mounted) {
        setState(() => _registering = false);
      }
    }
  }

  void _goToLoginPrefill() {
    var host = _hostCtrl.text.trim();
    if (host.contains(':') && !host.startsWith('[')) {
      host = '[$host]';
    }
    final ports = _inspectResult?['ports'];
    final apiPort = (ports is Map && ports['api_port'] is num)
        ? (ports['api_port'] as num).toInt()
        : (int.tryParse(_apiPortCtrl.text.trim()) ?? 21114);
    final serverAddr = '$host:$apiPort';
    final username = _lastRegisteredUser ?? _regUserCtrl.text.trim();
    gFFI.userModel.setQuickLoginPrefill(serverAddr, username);
    widget.onQuickLoginFill?.call(serverAddr, username);
    try {
      Get.find<DesktopTabController>().jumpTo(0);
    } catch (_) {}
  }

  void _copyText(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制: $label')),
    );
  }

  Widget _sectionHeader(
    AccountPalette p, {
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Row(
      children: [
        AccountIconBadge(
          icon: icon,
          bgColor: p.primarySoft,
          fgColor: p.primaryText,
          size: 34,
          iconSize: 18,
          radius: 9,
        ),
        const SizedBox(width: 10),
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
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: p.muted),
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
    );
  }

  Widget _authChoiceChip(AccountPalette p,
      {required String value, required String label, required IconData icon}) {
    final selected = _authType == value;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: () => setState(() => _authType = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.primarySoft : p.surface2,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? p.primary.withOpacity(0.5) : p.border,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? p.primaryText : p.muted),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? p.primaryText : p.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSshCard(AccountPalette p) {
    return AccountSurfaceCard(
      padding: const EdgeInsets.all(18),
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            p,
            icon: Icons.terminal,
            title: '1. SSH 连接信息',
            subtitle: '仅支持 Linux x86_64 + systemd（自动剥离 http:// 前缀）',
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('目标主机 IP / 域名'),
                    TextField(
                      controller: _hostCtrl,
                      style: TextStyle(
                          color: p.text, fontSize: 13.5, fontFamily: 'monospace'),
                      decoration: accountInputDecoration(
                        p,
                        hintText: '例如 120.24.179.52',
                        prefixIcon:
                            Icon(Icons.dns_outlined, size: 17, color: p.muted),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('SSH 端口'),
                    TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(
                          color: p.text, fontSize: 13.5, fontFamily: 'monospace'),
                      decoration: accountInputDecoration(p, hintText: '22'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('SSH 用户名'),
                    TextField(
                      controller: _sshUserCtrl,
                      style: TextStyle(color: p.text, fontSize: 13.5),
                      decoration: accountInputDecoration(
                        p,
                        hintText: 'root',
                        prefixIcon: Icon(Icons.person_outline,
                            size: 17, color: p.muted),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const AccountFieldLabel('认证方式'),
          Row(
            children: [
              _authChoiceChip(p,
                  value: 'password',
                  label: '密码认证',
                  icon: Icons.password_outlined),
              const SizedBox(width: 8),
              _authChoiceChip(p,
                  value: 'key', label: '私钥文件', icon: Icons.vpn_key_outlined),
            ],
          ),
          const SizedBox(height: 12),
          if (_authType == 'password') ...[
            const AccountFieldLabel('SSH 密码（同时用于 sudo 提权）'),
            TextField(
              controller: _sshPassCtrl,
              obscureText: _obscureSshPass,
              style: TextStyle(color: p.text, fontSize: 13.5),
              decoration: accountInputDecoration(
                p,
                hintText: '请输入 SSH 登录密码',
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureSshPass
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: p.muted,
                  ),
                  onPressed: () =>
                      setState(() => _obscureSshPass = !_obscureSshPass),
                ),
              ),
            ),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AccountFieldLabel('私钥文件路径'),
                      TextField(
                        controller: _keyPathCtrl,
                        style: TextStyle(
                            color: p.text,
                            fontSize: 13,
                            fontFamily: 'monospace'),
                        decoration: accountInputDecoration(
                          p,
                          hintText: '/home/user/.ssh/id_ed25519',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AccountFieldLabel('私钥口令（可选）'),
                      TextField(
                        controller: _passphraseCtrl,
                        obscureText: _obscurePassphrase,
                        style: TextStyle(color: p.text, fontSize: 13.5),
                        decoration: accountInputDecoration(
                          p,
                          hintText: '无口令留空',
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassphrase
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: p.muted,
                            ),
                            onPressed: () => setState(
                                () => _obscurePassphrase = !_obscurePassphrase),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              ElevatedButton.icon(
                style: accountPrimaryBtnStyle(p, height: 38),
                onPressed:
                    (_inspecting || _deploying) ? null : _inspectServer,
                icon: _inspecting
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.search, size: 17),
                label: Text(_inspecting ? '正在检测...' : '检测服务端状态'),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  '提示：若服务端已通过客户端部署，将仅返回基本信息并禁止重复部署，且永不返回任何 Key。',
                  style: TextStyle(fontSize: 12, color: p.muted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeployAndStatusCard(AccountPalette p) {
    final res = _inspectResult;
    final already = res?['already_deployed'] == true;
    final archSupported = res?['arch_supported'] == true;
    final hasSystemd = res?['has_systemd'] == true;
    final hasExistingDocker = res?['has_existing_docker'] == true;
    final existingDockerList = (res?['existing_docker_containers'] is List)
        ? (res!['existing_docker_containers'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];
    final rollbackScript = (res?['rollback_script'] ?? '').toString().trim();
    final canDeploy =
        res != null && !already && archSupported && hasSystemd && !_deploying;

    return AccountSurfaceCard(
      padding: const EdgeInsets.all(18),
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            p,
            icon: Icons.cloud_upload_outlined,
            title: '2. 服务端检测结果与部署',
            subtitle: '支持原位备份 Docker 切流、兼容性预检与失败自动回退',
          ),
          const SizedBox(height: 14),
          if (_errorMessage != null) ...[
            AccountBanner.danger(p, _errorMessage!),
            const SizedBox(height: 10),
          ],
          if (_statusMessage != null) ...[
            already
                ? AccountBanner(
                    text: _statusMessage!,
                    icon: Icons.info_outline,
                    bgColor: p.primarySoft,
                    fgColor: p.primaryText,
                    borderColor: p.primary.withOpacity(0.28),
                  )
                : AccountBanner.ok(p, _statusMessage!),
            const SizedBox(height: 10),
          ],
          if (res == null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Text(
                '请先点击“检测服务端状态”检查目标机器是否已部署、CPU 架构及 systemd 环境。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            )
          else if (already) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                AccountPill.neutral(p, '架构 ${res['arch'] ?? '-'}'),
                (res['hbbs_status'] == 'active')
                    ? AccountPill.green(p, 'hbbs 运行中', showDot: true)
                    : AccountPill.amber(p, 'hbbs ${res['hbbs_status'] ?? '-'}'),
                (res['hbbr_status'] == 'active')
                    ? AccountPill.green(p, 'hbbr 运行中', showDot: true)
                    : AccountPill.amber(p, 'hbbr ${res['hbbr_status'] ?? '-'}'),
                AccountPill.neutral(p, '版本 ${res['version'] ?? '-'}'),
                AccountPill.blue(p, '账号 ${res['user_count'] ?? 0}'),
                res['has_admin'] == true
                    ? AccountPill.green(p, '管理员已就绪')
                    : AccountPill.amber(p, '管理员待创建'),
                AccountPill.neutral(p, '设备 ${res['device_count'] ?? 0}'),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '安装目录: ${res['install_dir'] ?? '-'}   ·   数据目录: ${res['work_dir'] ?? '-'}   ·   安装时间: ${formatShortTimestamp((res['installed_at'] ?? '').toString())}',
                    style: TextStyle(
                        fontSize: 12, color: p.muted, fontFamily: 'monospace'),
                  ),
                  if (res['ports'] is Map) ...[
                    const SizedBox(height: 6),
                    Text(
                      'API=${res['ports']['api_port']}  NAT=${res['ports']['nat_port']}  信号=${res['ports']['rendezvous_port']}  中继=${res['ports']['relay_port']}  WS=${res['ports']['ws_port']}  中继WS=${res['ports']['relay_ws_port']}',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.text,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (rollbackScript.isNotEmpty) ...[
              const SizedBox(height: 10),
              AccountBanner.warn(
                p,
                '一键回退脚本（异常时可随时恢复旧 Docker 服务）：\nsudo $rollbackScript',
                trailing: TextButton.icon(
                  style: accountTonalBtnStyle(p, height: 30),
                  onPressed: () =>
                      _copyText('sudo $rollbackScript', '一键回退命令'),
                  icon: const Icon(Icons.copy, size: 14),
                  label: const Text('复制回退命令',
                      style: TextStyle(fontSize: 11.5)),
                ),
              ),
            ],
            if (res['ports'] is Map) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: accountOutlineBtnStyle(p, height: 36),
                onPressed: () => DesktopTabPage.onAddCloudFirewall(
                  prefill: CloudFirewallPrefill(
                    targetIp: _hostCtrl.text.trim(),
                    ports: Map<String, dynamic>.from(res['ports'] as Map),
                  ),
                ),
                icon: const Icon(Icons.security_outlined, size: 16),
                label: const Text('同步放行云安全组端口'),
              ),
            ],
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                archSupported
                    ? AccountPill.green(
                        p, '架构 ${res['arch'] ?? 'unknown'}（支持）',
                        showDot: true)
                    : AccountPill.danger(
                        p, '架构 ${res['arch'] ?? 'unknown'}（不支持）'),
                hasSystemd
                    ? AccountPill.green(p, 'systemd 可用', showDot: true)
                    : AccountPill.danger(p, 'systemd 不可用'),
                AccountPill.neutral(p, '部署状态: 未部署'),
                if (hasExistingDocker)
                  AccountPill.amber(
                      p, '旧版 Docker: ${existingDockerList.length} 个容器'),
              ],
            ),
            if (hasExistingDocker) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.warnSoft,
                  border: Border.all(color: p.warn.withOpacity(0.38)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 17, color: p.warnText),
                        const SizedBox(width: 6),
                        Text(
                          '检测到目标主机运行着旧版 Docker 服务端容器：',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: p.warnText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ...existingDockerList.map((c) => Padding(
                          padding: const EdgeInsets.only(bottom: 2, left: 23),
                          child: Text(
                            '• ${c['name'] ?? '-'}  (${c['status'] ?? '-'})  ${c['image'] ?? ''}',
                            style: TextStyle(
                              fontSize: 12,
                              fontFamily: 'monospace',
                              color: p.text,
                            ),
                          ),
                        )),
                    const SizedBox(height: 4),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: p.primary,
                      value: _cutoverExistingDocker,
                      onChanged: (v) =>
                          setState(() => _cutoverExistingDocker = v ?? false),
                      title: Text(
                        '原位备份旧版 Docker 服务端并切流（停旧启新，保留原容器与数据，自动生成一键回退脚本，启动失败自动回退）',
                        style: TextStyle(fontSize: 12.5, color: p.text),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            AccountBanner.neutral(
              p,
              '提示：请确保云服务器安全组已放行 API 端口（默认 21114/TCP）及信号/中继端口，可点击“同步放行云安全组”检查。',
              icon: Icons.security_outlined,
            ),
            const SizedBox(height: 6),
            Theme(
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(top: 6, bottom: 6),
                title: Text(
                  '初始化端口配置（部署前可选调整，默认标准端口）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: _portField(p, _apiPortCtrl, 'API TCP (21114)')),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _portField(p, _natPortCtrl, 'NAT TCP (21115)')),
                      const SizedBox(width: 10),
                      Expanded(
                          child:
                              _portField(p, _rdvPortCtrl, '信号 TCP+UDP (21116)')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                          child:
                              _portField(p, _relayPortCtrl, '中继 TCP (21117)')),
                      const SizedBox(width: 10),
                      Expanded(
                          child:
                              _portField(p, _wsPortCtrl, '信号 WS (21118)')),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _portField(
                              p, _relayWsPortCtrl, '中继 WS (21119)')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _portField(
                            p, _extraApiPortsCtrl, '额外 API 端口（逗号分隔）'),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _portField(
                            p, _extraRdvPortsCtrl, '额外信号端口（逗号分隔）'),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _portField(
                            p, _extraRelayPortsCtrl, '额外中继端口（逗号分隔）'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: p.primary,
                    value: _alwaysUseRelay,
                    onChanged: (v) =>
                        setState(() => _alwaysUseRelay = v ?? false),
                    title: Text(
                      '强制所有连接通过中继服务器（always_use_relay）',
                      style: TextStyle(fontSize: 12.5, color: p.text),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: accountPrimaryBtnStyle(p, height: 38),
                  onPressed: canDeploy ? _deployServer : null,
                  icon: _deploying
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.cloud_upload, size: 17),
                  label: Text(_deploying ? '正在上传并启动服务端...' : '一键部署服务端'),
                ),
                OutlinedButton.icon(
                  style: accountOutlineBtnStyle(p, height: 38),
                  onPressed: () {
                    Map<String, dynamic>? portsMap;
                    try {
                      portsMap = Map<String, dynamic>.from(
                          jsonDecode(_buildPortsJson()) as Map);
                    } catch (_) {}
                    DesktopTabPage.onAddCloudFirewall(
                      prefill: CloudFirewallPrefill(
                        targetIp: _hostCtrl.text.trim(),
                        ports: portsMap,
                      ),
                    );
                  },
                  icon: const Icon(Icons.security_outlined, size: 16),
                  label: const Text('同步放行云安全组'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRegisterCard(AccountPalette p) {
    final already = _inspectResult?['already_deployed'] == true;
    final hasAdmin = _inspectResult?['has_admin'] == true;
    return AccountSurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            p,
            icon: Icons.person_add_outlined,
            title: '3. 通过 SSH 在服务端注册账号',
            subtitle: !already
                ? '请先检测或部署服务端，完成后无需访问网页或输入 Key 即可直接注册'
                : (hasAdmin
                    ? '服务端已有管理员，可继续创建普通用户或额外管理员'
                    : '当前服务端尚未创建管理员，首个账号建议创建为管理员 (admin)'),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('用户名'),
                    TextField(
                      controller: _regUserCtrl,
                      enabled: already && !_registering,
                      style: TextStyle(color: p.text, fontSize: 13.5),
                      decoration: accountInputDecoration(
                        p,
                        hintText: '字母/数字/下划线/点/短横线',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('角色'),
                    DropdownButtonFormField<String>(
                      value: _regRole,
                      isExpanded: true,
                      dropdownColor: p.card,
                      style: TextStyle(color: p.text, fontSize: 13.5),
                      decoration: accountInputDecoration(
                        p,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'admin', child: Text('管理员 (admin)')),
                        DropdownMenuItem(
                            value: 'user', child: Text('普通用户 (user)')),
                      ],
                      onChanged: (already && !_registering)
                          ? (v) => setState(() => _regRole = v ?? 'user')
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('账号密码（至少 6 位）'),
                    TextField(
                      controller: _regPassCtrl,
                      enabled: already && !_registering,
                      obscureText: _obscureRegPass,
                      style: TextStyle(color: p.text, fontSize: 13.5),
                      decoration: accountInputDecoration(
                        p,
                        hintText: '请输入账号密码',
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureRegPass
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                            color: p.muted,
                          ),
                          onPressed: () => setState(
                              () => _obscureRegPass = !_obscureRegPass),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AccountFieldLabel('确认密码'),
                    TextField(
                      controller: _regConfirmPassCtrl,
                      enabled: already && !_registering,
                      obscureText: _obscureRegPass,
                      style: TextStyle(color: p.text, fontSize: 13.5),
                      decoration:
                          accountInputDecoration(p, hintText: '再次输入密码'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_regErrorMessage != null) ...[
            const SizedBox(height: 10),
            AccountBanner.danger(p, _regErrorMessage!),
          ],
          if (_regSuccessMessage != null) ...[
            const SizedBox(height: 10),
            AccountBanner.ok(
              p,
              _regSuccessMessage!,
              trailing: ElevatedButton.icon(
                style: accountPrimaryBtnStyle(p, height: 32),
                onPressed: _goToLoginPrefill,
                icon: const Icon(Icons.login, size: 15),
                label: const Text('去登录并填充', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 14),
          ElevatedButton.icon(
            style: accountPrimaryBtnStyle(p, height: 38),
            onPressed: (already && !_registering) ? _registerAccount : null,
            icon: _registering
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.person_add, size: 16),
            label: Text(_registering ? '正在注册...' : '通过 SSH 注册账号'),
          ),
        ],
      ),
    );
  }

  Widget _portField(
      AccountPalette p, TextEditingController ctrl, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: p.muted,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: p.text,
          ),
          decoration: accountInputDecoration(
            p,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: accountFlatAppBar(
        context,
        title: const Text('SSH 远程部署服务端与账号注册'),
        automaticallyImplyLeading: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: AccountPill.neutral(p, 'Linux x86_64 · 零 Key'),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSshCard(p),
                _buildDeployAndStatusCard(p),
                _buildRegisterCard(p),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
