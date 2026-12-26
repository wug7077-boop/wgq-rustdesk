import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

/// Lightweight cross-tab prefill payload so SSH deploy / admin pages stay
/// decoupled from cloud firewall internals.
class CloudFirewallPrefill {
  final String? targetIp;
  final Map<String, dynamic>? ports;
  final DateTime timestamp;

  CloudFirewallPrefill({this.targetIp, this.ports})
      : timestamp = DateTime.now();
}

final Rxn<CloudFirewallPrefill> cloudFirewallPrefill =
    Rxn<CloudFirewallPrefill>();

class CloudFirewallPage extends StatefulWidget {
  const CloudFirewallPage({Key? key}) : super(key: key);

  @override
  State<CloudFirewallPage> createState() => _CloudFirewallPageState();
}

class _CloudFirewallPageState extends State<CloudFirewallPage> {
  final _akCtrl = TextEditingController();
  final _skCtrl = TextEditingController();
  final _stsCtrl = TextEditingController();
  final _regionCtrl = TextEditingController(text: 'cn-hangzhou');
  final _sgCtrl = TextEditingController();
  final _instanceCtrl = TextEditingController();
  final _targetIpCtrl = TextEditingController();
  final _cidrCtrl = TextEditingController(text: '0.0.0.0/0');

  final _apiPortCtrl = TextEditingController(text: '21114');
  final _rdvPortCtrl = TextEditingController(text: '21116');
  final _natPortCtrl = TextEditingController(text: '21115');
  final _wsPortCtrl = TextEditingController(text: '21118');
  final _relayPortCtrl = TextEditingController(text: '21117');
  final _relayWsPortCtrl = TextEditingController(text: '21119');
  final _extraApiCtrl = TextEditingController();
  final _extraRdvCtrl = TextEditingController();
  final _extraRelayCtrl = TextEditingController();
  final _customTcpCtrl = TextEditingController();
  final _customUdpCtrl = TextEditingController();

  String _provider = 'aliyun';
  List<Map<String, dynamic>> _providers = [];
  Map<String, dynamic>? _profileSummary;
  List<Map<String, dynamic>> _securityGroups = [];
  List<Map<String, dynamic>> _rules = [];
  String _resolvedSg = '';
  String _resolvedInstance = '';

  bool _saveCreds = false;
  bool _pruneStale = false;
  bool _busy = false;
  String? _statusMsg;
  String? _errorMsg;
  bool _isDryRunResult = false;
  bool _obscureSk = true;
  Worker? _prefillWorker;

  @override
  void initState() {
    super.initState();
    _initLoad();
    _prefillWorker = ever<CloudFirewallPrefill?>(cloudFirewallPrefill, (p) {
      if (p != null && mounted) {
        _applyPrefill(p);
      }
    });
  }

  @override
  void dispose() {
    _prefillWorker?.dispose();
    _akCtrl.dispose();
    _skCtrl.dispose();
    _stsCtrl.dispose();
    _regionCtrl.dispose();
    _sgCtrl.dispose();
    _instanceCtrl.dispose();
    _targetIpCtrl.dispose();
    _cidrCtrl.dispose();
    _apiPortCtrl.dispose();
    _rdvPortCtrl.dispose();
    _natPortCtrl.dispose();
    _wsPortCtrl.dispose();
    _relayPortCtrl.dispose();
    _relayWsPortCtrl.dispose();
    _extraApiCtrl.dispose();
    _extraRdvCtrl.dispose();
    _extraRelayCtrl.dispose();
    _customTcpCtrl.dispose();
    _customUdpCtrl.dispose();
    super.dispose();
  }

  Future<void> _initLoad() async {
    await _loadProviders();
    await _loadProfileSummary();
    final pending = cloudFirewallPrefill.value;
    if (pending != null && mounted) {
      _applyPrefill(pending);
    }
  }

  void _applyPrefill(CloudFirewallPrefill prefill) {
    if (prefill.targetIp != null && prefill.targetIp!.trim().isNotEmpty) {
      _targetIpCtrl.text = prefill.targetIp!.trim();
    }
    final p = prefill.ports;
    if (p != null) {
      _applyPortsMap(p);
    }
    if (mounted) {
      setState(() {
        _statusMsg = '已带入目标服务器 IP 与端口配置，请填写或使用已保存凭证执行检测/同步。';
        _errorMsg = null;
      });
    }
  }

  void _applyPortsMap(Map<String, dynamic> p) {
    if (p['api_port'] != null) _apiPortCtrl.text = '${p['api_port']}';
    if (p['rendezvous_port'] != null) {
      _rdvPortCtrl.text = '${p['rendezvous_port']}';
    }
    if (p['nat_port'] != null) _natPortCtrl.text = '${p['nat_port']}';
    if (p['ws_port'] != null) _wsPortCtrl.text = '${p['ws_port']}';
    if (p['relay_port'] != null) _relayPortCtrl.text = '${p['relay_port']}';
    if (p['relay_ws_port'] != null) {
      _relayWsPortCtrl.text = '${p['relay_ws_port']}';
    }
    String fmtList(dynamic v) =>
        (v is List) ? v.map((e) => e.toString()).join(', ') : '';
    if (p.containsKey('extra_api_ports')) {
      _extraApiCtrl.text = fmtList(p['extra_api_ports']);
    }
    if (p.containsKey('extra_rendezvous_ports')) {
      _extraRdvCtrl.text = fmtList(p['extra_rendezvous_ports']);
    }
    if (p.containsKey('extra_relay_ports')) {
      _extraRelayCtrl.text = fmtList(p['extra_relay_ports']);
    }
  }

  Future<void> _loadProviders() async {
    try {
      final raw = await bind.mainCloudFirewallProviders();
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final list = (decoded['providers'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _providers = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      });
    } catch (_) {}
  }

  Future<void> _loadProfileSummary() async {
    try {
      final raw =
          await bind.mainCloudFirewallProfileSummary(provider: _provider);
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (!mounted) return;
      setState(() {
        _profileSummary = decoded;
        if (decoded['saved'] == true) {
          final reg = (decoded['region_id'] ?? '').toString().trim();
          if (reg.isNotEmpty) _regionCtrl.text = reg;
          final sg = (decoded['security_group_id'] ?? '').toString().trim();
          if (sg.isNotEmpty && _sgCtrl.text.trim().isEmpty) {
            _sgCtrl.text = sg;
          }
          final ip = (decoded['target_ip'] ?? '').toString().trim();
          if (ip.isNotEmpty && _targetIpCtrl.text.trim().isEmpty) {
            _targetIpCtrl.text = ip;
          }
          final inst = (decoded['instance_id'] ?? '').toString().trim();
          if (inst.isNotEmpty && _instanceCtrl.text.trim().isEmpty) {
            _instanceCtrl.text = inst;
          }
          final cidr = (decoded['source_cidr'] ?? '').toString().trim();
          if (cidr.isNotEmpty) _cidrCtrl.text = cidr;
        }
      });
    } catch (_) {}
  }

  int _parsePort(TextEditingController ctrl, String label) {
    final v = int.tryParse(ctrl.text.trim());
    if (v == null || v <= 0 || v > 65535) {
      throw FormatException('$label 必须是 1-65535 之间的端口');
    }
    return v;
  }

  List<int> _parseCsvPorts(TextEditingController ctrl, String label) {
    final raw = ctrl.text.trim();
    if (raw.isEmpty) return [];
    final out = <int>[];
    for (final part in raw.split(RegExp(r'[,;\s]+'))) {
      final p = part.trim();
      if (p.isEmpty) continue;
      final v = int.tryParse(p);
      if (v == null || v <= 0 || v > 65535) {
        throw FormatException('$label 包含无效端口: "$p"');
      }
      out.add(v);
    }
    return out;
  }

  String _buildCredsJson() {
    final hasSaved = _profileSummary?['saved'] == true;
    return jsonEncode({
      'provider': _provider,
      'access_key_id': _akCtrl.text.trim(),
      'access_key_secret': _skCtrl.text.trim(),
      'security_token': _stsCtrl.text.trim(),
      'region_id': _regionCtrl.text.trim(),
      'security_group_id': _sgCtrl.text.trim(),
      'instance_id': _instanceCtrl.text.trim(),
      'target_ip': _targetIpCtrl.text.trim(),
      'source_cidr':
          _cidrCtrl.text.trim().isEmpty ? '0.0.0.0/0' : _cidrCtrl.text.trim(),
      'use_saved_profile': hasSaved,
      'save_profile': _saveCreds,
    });
  }

  String _buildPortsJson() {
    return jsonEncode({
      'api_port': _parsePort(_apiPortCtrl, 'API 端口'),
      'extra_api_ports': _parseCsvPorts(_extraApiCtrl, '额外 API 端口'),
      'rendezvous_port': _parsePort(_rdvPortCtrl, '信号端口'),
      'nat_port': _parsePort(_natPortCtrl, 'NAT 端口'),
      'ws_port': _parsePort(_wsPortCtrl, '信号 WS 端口'),
      'extra_rendezvous_ports': _parseCsvPorts(_extraRdvCtrl, '额外信号端口'),
      'relay_port': _parsePort(_relayPortCtrl, '中继端口'),
      'relay_ws_port': _parsePort(_relayWsPortCtrl, '中继 WS 端口'),
      'extra_relay_ports': _parseCsvPorts(_extraRelayCtrl, '额外中继端口'),
      'custom_tcp_ports': _parseCsvPorts(_customTcpCtrl, '自定义 TCP 端口'),
      'custom_udp_ports': _parseCsvPorts(_customUdpCtrl, '自定义 UDP 端口'),
    });
  }

  Future<void> _saveProfileOnly() async {
    setState(() {
      _busy = true;
      _errorMsg = null;
      _statusMsg = null;
    });
    try {
      final raw = await bind.mainCloudFirewallSaveProfile(
        reqJson: jsonEncode({
          'provider': _provider,
          'access_key_id': _akCtrl.text.trim(),
          'access_key_secret': _skCtrl.text.trim(),
          'security_token': _stsCtrl.text.trim(),
          'region_id': _regionCtrl.text.trim(),
          'security_group_id': _sgCtrl.text.trim(),
          'instance_id': _instanceCtrl.text.trim(),
          'target_ip': _targetIpCtrl.text.trim(),
          'source_cidr': _cidrCtrl.text.trim().isEmpty
              ? '0.0.0.0/0'
              : _cidrCtrl.text.trim(),
        }),
      );
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '保存凭证失败').toString());
      }
      _skCtrl.clear();
      _stsCtrl.clear();
      await _loadProfileSummary();
      if (!mounted) return;
      setState(() {
        _statusMsg =
            '已保存凭证到本机用户配置目录（chmod 0600，AK: ${parsed['access_key_id_masked']}）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearProfile() async {
    final ok = await _confirm('清空已保存凭证', '确定删除本机保存的云安全组凭证吗？');
    if (!ok) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      await bind.mainCloudFirewallClearProfile(provider: _provider);
      await _loadProfileSummary();
      if (!mounted) return;
      setState(() => _statusMsg = '已清空本机保存的云凭证');
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadFromLoggedInServer() async {
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      await gFFI.serverAdminModel.fetchOverview();
      final ov = gFFI.serverAdminModel.overview.value;
      if (ov == null) {
        throw Exception(gFFI.serverAdminModel.error.value.isNotEmpty
            ? gFFI.serverAdminModel.error.value
            : '未能读取服务端端口配置');
      }
      _applyPortsMap(ov.ports);
      final apiUrl = await bind.mainGetApiServer();
      final uri = Uri.tryParse(apiUrl);
      if (uri != null && uri.host.isNotEmpty) {
        _targetIpCtrl.text = uri.host;
      }
      if (!mounted) return;
      setState(() {
        _statusMsg = '已从当前登录服务端读取主端口及扩展监听端口';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _inspect() async {
    setState(() {
      _busy = true;
      _errorMsg = null;
      _statusMsg = null;
    });
    try {
      final raw = await bind.mainCloudFirewallInspect(
        credsJson: _buildCredsJson(),
      );
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '查询安全组失败').toString());
      }
      final sgs = ((parsed['security_groups'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final rules = ((parsed['rules'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final resolvedSg =
          (parsed['resolved_security_group_id'] ?? '').toString();
      final resolvedInst = (parsed['resolved_instance_id'] ?? '').toString();
      if (_saveCreds) {
        await _loadProfileSummary();
      }
      if (!mounted) return;
      setState(() {
        _securityGroups = sgs;
        _rules = rules;
        _resolvedSg = resolvedSg;
        _resolvedInstance = resolvedInst;
        if (resolvedSg.isNotEmpty) _sgCtrl.text = resolvedSg;
        _statusMsg = resolvedSg.isEmpty
            ? '已获取 ${sgs.length} 个安全组，请选择或填写 SecurityGroupId 后再次检测。'
            : '安全组 $resolvedSg 检测完成：共 ${rules.length} 条入站规则（其中 ${parsed['managed_rule_count'] ?? 0} 条为本工具托管）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync({required bool dryRun}) async {
    if (!dryRun && _pruneStale) {
      final ok = await _confirm(
        '同步并清理旧托管规则',
        '将新增缺失端口规则，并撤销不再需要且带 "wgq-rustdesk-managed" 标记的旧规则；不会修改你原有的安全组规则。确认继续？',
      );
      if (!ok) return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
      _statusMsg = null;
    });
    try {
      final raw = await bind.mainCloudFirewallSync(
        credsJson: _buildCredsJson(),
        portsJson: _buildPortsJson(),
        pruneStale: _pruneStale,
        dryRun: dryRun,
      );
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '同步安全组失败').toString());
      }
      final added = (parsed['added'] as List?) ?? [];
      final skipped = (parsed['skipped'] as List?) ?? [];
      final revoked = (parsed['revoked'] as List?) ?? [];
      final errors = (parsed['errors'] as List?) ?? [];
      final sg = (parsed['security_group_id'] ?? '').toString();
      if (_saveCreds) {
        await _loadProfileSummary();
      }
      if (!mounted) return;
      setState(() {
        _isDryRunResult = dryRun;
        if (sg.isNotEmpty) {
          _resolvedSg = sg;
          _sgCtrl.text = sg;
        }
        final prefix = dryRun ? '[预检 Dry Run] ' : '';
        _statusMsg =
            '$prefix安全组 $sg：${dryRun ? "将新增" : "已新增"} ${added.length} 条，已覆盖跳过 ${skipped.length} 条，${dryRun ? "将清理" : "已清理"} ${revoked.length} 条旧托管规则';
        if (errors.isNotEmpty) {
          _errorMsg = errors.map((e) => e.toString()).join('\n');
        }
      });
      if (!dryRun) {
        await _inspect();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revokeManaged() async {
    final ok = await _confirm(
      '仅清理本工具托管规则',
      '只撤销描述以 "wgq-rustdesk-managed" 开头的入站规则，你原有的 SSH/业务安全组规则不会被改动。确认继续？',
    );
    if (!ok) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
      _statusMsg = null;
    });
    try {
      final raw = await bind.mainCloudFirewallRevoke(
        credsJson: _buildCredsJson(),
        portsJson: '',
        dryRun: false,
      );
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '清理托管规则失败').toString());
      }
      final revoked = (parsed['revoked'] as List?) ?? [];
      final kept = parsed['skipped_non_managed'] ?? 0;
      if (!mounted) return;
      setState(() {
        _isDryRunResult = false;
        _statusMsg = '已撤销 ${revoked.length} 条托管规则，已跳过保护 $kept 条非托管规则';
      });
      await _inspect();
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    return res == true;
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
            fontSize: 13.5,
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

  Widget _responsivePair(
      bool stacked, Widget first, Widget second, {double gap = 12}) {
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [first, SizedBox(height: gap), second],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        SizedBox(width: gap),
        Expanded(child: second),
      ],
    );
  }

  Widget _buildPortGrid(AccountPalette p, int columns) {
    final items = <Widget>[
      _portField(p, _apiPortCtrl, 'API TCP'),
      _portField(p, _natPortCtrl, 'NAT TCP'),
      _portField(p, _rdvPortCtrl, '信号 TCP+UDP'),
      _portField(p, _relayPortCtrl, '中继 TCP'),
      _portField(p, _wsPortCtrl, '信号 WS TCP'),
      _portField(p, _relayWsPortCtrl, '中继 WS TCP'),
    ];
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += columns) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
      final rowChildren = <Widget>[];
      for (var j = 0; j < columns; j++) {
        if (j > 0) rowChildren.add(const SizedBox(width: 10));
        rowChildren.add(
          Expanded(
            child: i + j < items.length ? items[i + j] : const SizedBox(),
          ),
        );
      }
      rows.add(Row(children: rowChildren));
    }
    return Column(children: rows);
  }

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    final saved = _profileSummary?['saved'] == true;
    final maskedAk = (_profileSummary?['access_key_id_masked'] ?? '').toString();
    final isAdmin = gFFI.userModel.isLogin && gFFI.userModel.isAdmin.value;

    final providerItems = (_providers.isEmpty
            ? [
                {'id': 'aliyun', 'display_name': '阿里云 ECS'}
              ]
            : _providers)
        .map(
          (item) => DropdownMenuItem<String>(
            value: item['id'].toString(),
            child: Text(
              '${item['display_name']} (${item['id']})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        )
        .toList();

    return Scaffold(
      backgroundColor: p.bg,
      appBar: accountFlatAppBar(
        context,
        title: const Text('云安全组配置'),
        automaticallyImplyLeading: !isDesktop,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(child: AccountPill.neutral(p, '解耦模块')),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 640;
          final pagePad = isNarrow ? 12.0 : 20.0;
          final portCols = isNarrow ? 2 : 3;

          final providerField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('云厂商 Provider'),
              DropdownButtonFormField<String>(
                value: _provider,
                isExpanded: true,
                decoration: accountInputDecoration(
                  p,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                dropdownColor: p.card,
                style: TextStyle(color: p.text, fontSize: 13.5),
                items: providerItems,
                onChanged: (v) async {
                  if (v == null) return;
                  setState(() => _provider = v);
                  await _loadProfileSummary();
                },
              ),
            ],
          );

          final regionField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('RegionId（地域）'),
              TextField(
                controller: _regionCtrl,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(p, hintText: '例如 cn-hangzhou'),
              ),
            ],
          );

          final akField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('AccessKey ID'),
              TextField(
                controller: _akCtrl,
                style: TextStyle(
                  color: p.text,
                  fontSize: 13.5,
                  fontFamily: 'monospace',
                ),
                decoration: accountInputDecoration(
                  p,
                  hintText: saved ? '留空复用已保存凭证 ($maskedAk)' : 'LTAI5t...',
                ),
              ),
            ],
          );

          final skField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('AccessKey Secret'),
              TextField(
                controller: _skCtrl,
                obscureText: _obscureSk,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(
                  p,
                  hintText: saved ? '留空复用已保存 Secret' : 'RAM 子账号 Secret',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureSk
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.muted,
                    ),
                    onPressed: () =>
                        setState(() => _obscureSk = !_obscureSk),
                  ),
                ),
              ),
            ],
          );

          final stsField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('SecurityToken（STS，可选）'),
              TextField(
                controller: _stsCtrl,
                obscureText: true,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(p, hintText: '临时凭证 Token'),
              ),
            ],
          );

          final cidrField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('来源网段 SourceCidrIp'),
              TextField(
                controller: _cidrCtrl,
                style: TextStyle(
                  color: p.text,
                  fontSize: 13.5,
                  fontFamily: 'monospace',
                ),
                decoration: accountInputDecoration(p, hintText: '默认 0.0.0.0/0'),
              ),
            ],
          );

          final targetIpField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('目标公网 IP（反查安全组）'),
              TextField(
                controller: _targetIpCtrl,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(p, hintText: '选填'),
              ),
            ],
          );

          final instanceField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('ECS 实例 ID'),
              TextField(
                controller: _instanceCtrl,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(p, hintText: 'i-bp1...'),
              ),
            ],
          );

          final sgField = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AccountFieldLabel('SecurityGroupId'),
              TextField(
                controller: _sgCtrl,
                style: TextStyle(color: p.text, fontSize: 13.5),
                decoration: accountInputDecoration(p, hintText: 'sg-bp1...'),
              ),
            ],
          );

          return SingleChildScrollView(
            padding: EdgeInsets.all(pagePad),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_errorMsg != null) ...[
                      AccountBanner.danger(p, _errorMsg!),
                      const SizedBox(height: 10),
                    ],
                    if (_statusMsg != null) ...[
                      _isDryRunResult
                          ? AccountBanner.warn(p, _statusMsg!)
                          : AccountBanner.ok(p, _statusMsg!),
                      const SizedBox(height: 10),
                    ],
                    AccountSurfaceCard(
                      padding: const EdgeInsets.all(15),
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AccountIconBadge(
                                icon: Icons.vpn_key_outlined,
                                bgColor: p.primarySoft,
                                fgColor: p.primaryText,
                                size: 30,
                                iconSize: 16,
                                radius: 8,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '1. 云厂商与凭证',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              if (saved)
                                TextButton(
                                  onPressed: _busy ? null : _clearProfile,
                                  style: TextButton.styleFrom(
                                    foregroundColor: p.danger,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    minimumSize: const Size(0, 28),
                                  ),
                                  child: const Text('清空',
                                      style: TextStyle(fontSize: 12)),
                                ),
                            ],
                          ),
                          if (saved) ...[
                            const SizedBox(height: 8),
                            AccountPill.green(
                              p,
                              '已记住凭证 (0600): $maskedAk',
                              showDot: true,
                            ),
                          ],
                          const SizedBox(height: 12),
                          _responsivePair(isNarrow, providerField, regionField),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final r in [
                                  'cn-hangzhou',
                                  'cn-shanghai',
                                  'cn-beijing',
                                  'cn-shenzhen',
                                  'cn-hongkong'
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(999),
                                      onTap: () =>
                                          setState(() => _regionCtrl.text = r),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: _regionCtrl.text.trim() == r
                                              ? p.primarySoft
                                              : p.surface2,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(
                                            color: _regionCtrl.text.trim() == r
                                                ? p.primary.withOpacity(0.45)
                                                : p.border,
                                          ),
                                        ),
                                        child: Text(
                                          r,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: _regionCtrl.text.trim() == r
                                                ? p.primaryText
                                                : p.muted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          _responsivePair(isNarrow, akField, skField),
                          const SizedBox(height: 6),
                          Theme(
                            data: Theme.of(context)
                                .copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              childrenPadding:
                                  const EdgeInsets.only(top: 6, bottom: 4),
                              title: Text(
                                '高级选项（STS / 来源网段 / 目标反查）',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.muted,
                                ),
                              ),
                              children: [
                                _responsivePair(isNarrow, stsField, cidrField),
                                const SizedBox(height: 10),
                                isNarrow
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          targetIpField,
                                          const SizedBox(height: 10),
                                          instanceField,
                                          const SizedBox(height: 10),
                                          sgField,
                                        ],
                                      )
                                    : Row(
                                        children: [
                                          Expanded(child: targetIpField),
                                          const SizedBox(width: 10),
                                          Expanded(child: instanceField),
                                          const SizedBox(width: 10),
                                          Expanded(child: sgField),
                                        ],
                                      ),
                              ],
                            ),
                          ),
                          if (_securityGroups.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _securityGroups.map((g) {
                                final gid =
                                    (g['security_group_id'] ?? '').toString();
                                final gname = (g['name'] ?? '').toString();
                                final selected = _sgCtrl.text.trim() == gid;
                                return ChoiceChip(
                                  label: Text(
                                    gname.isEmpty ? gid : '$gname ($gid)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: selected ? p.primaryText : p.text,
                                    ),
                                  ),
                                  selectedColor: p.primarySoft,
                                  backgroundColor: p.surface2,
                                  selected: selected,
                                  onSelected: (_) =>
                                      setState(() => _sgCtrl.text = gid),
                                );
                              }).toList(),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              SizedBox(
                                width: 22,
                                height: 22,
                                child: Checkbox(
                                  value: _saveCreds,
                                  activeColor: p.primary,
                                  onChanged: (v) =>
                                      setState(() => _saveCreds = v ?? false),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '记住凭证到本机（0600，仅本地保存，不上传服务端）',
                                  style:
                                      TextStyle(fontSize: 12, color: p.muted),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  style: accountOutlineBtnStyle(p, height: 38),
                                  onPressed: _busy ? null : _saveProfileOnly,
                                  child: const Text('仅保存凭证'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: accountPrimaryBtnStyle(p, height: 38),
                                  onPressed: _busy ? null : _inspect,
                                  icon: const Icon(Icons.search, size: 16),
                                  label: const Text('检测安全组规则'),
                                ),
                              ),
                            ],
                          ),
                          Theme(
                            data: Theme.of(context)
                                .copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Text(
                                '查看推荐最小权限 RAM 策略',
                                style: TextStyle(fontSize: 12, color: p.muted),
                              ),
                              children: [
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: p.surface2,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: SelectableText(
                                    'ecs:DescribeInstances, ecs:DescribeSecurityGroups, ecs:DescribeSecurityGroupAttribute, ecs:AuthorizeSecurityGroup, ecs:RevokeSecurityGroup',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.5,
                                      color: p.text,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    AccountSurfaceCard(
                      padding: const EdgeInsets.all(15),
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AccountIconBadge(
                                icon: Icons.tune_outlined,
                                bgColor: p.primarySoft,
                                fgColor: p.primaryText,
                                size: 30,
                                iconSize: 16,
                                radius: 8,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '2. 端口同步与规则清理',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              if (isAdmin)
                                OutlinedButton.icon(
                                  style: accountOutlineBtnStyle(p,
                                      height: 30,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10)),
                                  onPressed:
                                      _busy ? null : _loadFromLoggedInServer,
                                  icon: const Icon(Icons.download, size: 14),
                                  label: const Text('读取服务端端口',
                                      style: TextStyle(fontSize: 11.5)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _buildPortGrid(p, portCols),
                          const SizedBox(height: 4),
                          Theme(
                            data: Theme.of(context)
                                .copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              childrenPadding:
                                  const EdgeInsets.only(top: 6, bottom: 4),
                              title: Text(
                                '额外与自定义端口（可选）',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.muted,
                                ),
                              ),
                              children: [
                                _portField(
                                    p, _extraApiCtrl, '额外 API TCP（逗号分隔）'),
                                const SizedBox(height: 8),
                                _portField(
                                    p, _extraRdvCtrl, '额外信号 TCP+UDP（逗号分隔）'),
                                const SizedBox(height: 8),
                                _portField(
                                    p, _extraRelayCtrl, '额外中继 TCP（逗号分隔）'),
                                const SizedBox(height: 8),
                                _responsivePair(
                                  isNarrow,
                                  _portField(p, _customTcpCtrl, '自定义 TCP 端口'),
                                  _portField(p, _customUdpCtrl, '自定义 UDP 端口'),
                                  gap: 8,
                                ),
                              ],
                            ),
                          ),
                          SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            activeColor: p.primary,
                            value: _pruneStale,
                            onChanged: (v) => setState(() => _pruneStale = v),
                            title: Text(
                              '同步时清理多余的旧托管规则',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: p.text,
                              ),
                            ),
                            subtitle: Text(
                              '仅影响带 wgq-rustdesk-managed 标记的规则',
                              style: TextStyle(fontSize: 11, color: p.muted),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                style: accountOutlineBtnStyle(p, height: 36),
                                onPressed:
                                    _busy ? null : () => _sync(dryRun: true),
                                icon: const Icon(Icons.preview, size: 15),
                                label: const Text('预检差异'),
                              ),
                              ElevatedButton.icon(
                                style: accountPrimaryBtnStyle(p, height: 36),
                                onPressed:
                                    _busy ? null : () => _sync(dryRun: false),
                                icon: const Icon(Icons.sync, size: 15),
                                label: const Text('一键同步放行端口'),
                              ),
                              TextButton.icon(
                                style: accountDangerSoftBtnStyle(p, height: 36),
                                onPressed: _busy ? null : _revokeManaged,
                                icon: const Icon(Icons.delete_sweep, size: 15),
                                label: const Text('清理托管规则'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    AccountSurfaceCard(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              AccountIconBadge(
                                icon: Icons.rule_outlined,
                                bgColor: p.primarySoft,
                                fgColor: p.primaryText,
                                size: 30,
                                iconSize: 16,
                                radius: 8,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _resolvedSg.isEmpty
                                      ? '3. 入站规则列表'
                                      : '3. 入站规则（$_resolvedSg${_resolvedInstance.isNotEmpty ? " · $_resolvedInstance" : ""}）',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              AccountPill.neutral(p, '${_rules.length} 条'),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_rules.isEmpty)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: p.surface2,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.border),
                              ),
                              child: Text(
                                '暂无规则数据，请先点击“检测安全组规则”。',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: p.muted),
                              ),
                            )
                          else
                            ..._rules.asMap().entries.map((entry) {
                              final r = entry.value;
                              final managed = r['managed'] == true;
                              final proto = (r['protocol'] ?? '')
                                  .toString()
                                  .toUpperCase();
                              final desc = (r['description'] ?? '').toString();
                              return Container(
                                margin: EdgeInsets.only(
                                    bottom:
                                        entry.key == _rules.length - 1 ? 0 : 8),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: p.surface2,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: p.border),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    managed
                                        ? AccountPill.blue(p, '托管')
                                        : AccountPill.neutral(p, '外部'),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '$proto ${r['port_range'] ?? ''} · ${r['source_cidr'] ?? ''} · ${r['policy'] ?? ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              fontFamily: 'monospace',
                                              color: p.text,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            desc.isEmpty
                                                ? '无描述（受保护，不会被本工具删除）'
                                                : desc,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: p.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
