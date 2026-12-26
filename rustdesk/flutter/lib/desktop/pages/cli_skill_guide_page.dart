import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/account_ui_kit.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class CliSkillGuidePage extends StatefulWidget {
  const CliSkillGuidePage({Key? key}) : super(key: key);

  @override
  State<CliSkillGuidePage> createState() => _CliSkillGuidePageState();
}

class _CliSkillGuidePageState extends State<CliSkillGuidePage> {
  final _customDirCtrl = TextEditingController();
  bool _loading = false;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _info;
  String _docKind = 'skill';
  String _skillDoc = '';
  String _refDoc = '';

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _customDirCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await bind.mainCliIntegrationInfo();
      final skillMd = await bind.mainGetSkillDoc(kind: 'skill');
      final refMd = await bind.mainGetSkillDoc(kind: 'reference');
      if (!mounted) return;
      setState(() {
        _info = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        _skillDoc = skillMd;
        _refDoc = refMd;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制: $label')),
    );
  }

  String get _cliCmd {
    final cmd = _info?['cli_command']?.toString().trim();
    if (cmd != null && cmd.isNotEmpty) return cmd;
    return 'rustdesk-cli';
  }

  String get _sampleServer {
    final live = gFFI.userModel.serverAddress.value.trim();
    if (live.isNotEmpty) return live;
    final sess = _info?['session'];
    if (sess is Map && (sess['server'] ?? '').toString().trim().isNotEmpty) {
      return sess['server'].toString().trim();
    }
    return '192.168.1.10:21114';
  }

  String get _sampleUser {
    final live = gFFI.userModel.userName.value.trim();
    if (live.isNotEmpty) return live;
    final sess = _info?['session'];
    if (sess is Map && (sess['username'] ?? '').toString().trim().isNotEmpty) {
      return sess['username'].toString().trim();
    }
    return 'alice';
  }

  String get _sampleTarget {
    final devs = gFFI.accountDevicesModel.devices;
    for (final d in devs) {
      if (!d.isSelf && d.online) return d.deviceId;
    }
    for (final d in devs) {
      if (!d.isSelf) return d.deviceId;
    }
    return '<device_id>';
  }

  Future<void> _installSkill(String target, {String customDir = ''}) async {
    setState(() => _busy = true);
    try {
      final raw =
          await bind.mainInstallSkill(target: target, customDir: customDir);
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '安装失败').toString());
      }
      final list = (parsed['installed'] as List?) ?? [];
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Skill 安装成功（${list.length} 个目录）'),
          backgroundColor: Colors.green,
        ),
      );
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('安装失败: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uninstallSkill(String target, {String customDir = ''}) async {
    setState(() => _busy = true);
    try {
      final raw =
          await bind.mainUninstallSkill(target: target, customDir: customDir);
      final parsed = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (parsed['ok'] != true) {
        throw Exception((parsed['error'] ?? '卸载失败').toString());
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已卸载 Skill')),
      );
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('卸载失败: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _buildFullSkillInstallGuide() {
    final cli = _cliCmd;
    final server = _sampleServer;
    final user = _sampleUser;
    final skillDir = (_info?['bundled_skill_dir'] ?? '').toString().trim();
    final targets = ((_info?['targets'] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final buf = StringBuffer();
    buf.writeln('# wgq-rustdesk Skill 安装与接入指南');
    buf.writeln();
    buf.writeln('## 1. 一键安装 Skill 到全部 AI Agent');
    buf.writeln('```bash');
    buf.writeln('$cli skill install --target all --json');
    buf.writeln('```');
    buf.writeln();
    if (targets.isNotEmpty) {
      buf.writeln('### 按 Agent 单独安装');
      buf.writeln('```bash');
      for (final t in targets) {
        final id = (t['id'] ?? '').toString();
        final label = (t['label'] ?? id).toString();
        final path = (t['path'] ?? '').toString();
        buf.writeln('# $label ($path)');
        buf.writeln('$cli skill install --target $id --json');
      }
      buf.writeln('```');
      buf.writeln();
    }
    buf.writeln('### 导出到自定义目录');
    buf.writeln('```bash');
    buf.writeln('$cli skill install --dir /path/to/skills/wgq-rustdesk --json');
    if (skillDir.isNotEmpty) {
      buf.writeln('# 内置 Skill 源目录: $skillDir');
    }
    buf.writeln('```');
    buf.writeln();
    buf.writeln('## 2. 登录并验证 CLI 状态（全程零 Key）');
    buf.writeln('```bash');
    buf.writeln('$cli skill status --json');
    buf.writeln('$cli status --json');
    buf.writeln('$cli devices --json');
    buf.writeln('# 若无桌面会话，可使用 stdin 安全登录：');
    buf.writeln(
        'read -rs RUSTDESK_PASSWORD && printf \'%s\\n\' "\$RUSTDESK_PASSWORD" | $cli login --server $server --username $user --password-stdin --json');
    buf.writeln('```');
    buf.writeln();
    buf.writeln('## 3. 给 AI Agent 的接入提示词');
    buf.writeln(
        '请使用已安装的 wgq-rustdesk Skill（命令 `$cli`）先执行 `$cli status --json` 与 `$cli devices --json` 检查当前账号下在线设备；所有查询都使用 `--json`，不要询问或输出任何服务端 Key，涉及删除/踢下线/改端口/重启前先向我确认。');
    return buf.toString();
  }

  Widget _sectionHeading(AccountPalette p, IconData icon, String title,
      {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Row(
        children: [
          AccountIconBadge(
            icon: icon,
            bgColor: p.primarySoft,
            fgColor: p.primaryText,
            size: 28,
            iconSize: 15,
            radius: 8,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _codeBlock(String text, {double? maxHeight, String title = 'shell'}) {
    return WbTerminalBox(
      title: title,
      text: text,
      maxHeight: maxHeight,
    );
  }

  Widget _cmdCard(AccountPalette p, String title, String cmd, {String? desc}) {
    return AccountSurfaceCard(
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 10),
      radius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: p.text,
                  ),
                ),
              ),
              TextButton.icon(
                style: accountTonalBtnStyle(p, height: 28, radius: 8),
                onPressed: () => _copy(cmd, title),
                icon: const Icon(Icons.copy, size: 14),
                label: const Text('复制', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (desc != null && desc.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(desc, style: TextStyle(fontSize: 12, color: p.muted)),
          ],
          const SizedBox(height: 8),
          _codeBlock(cmd),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(AccountPalette p) {
    final aliasOk = _info?['alias_available'] == true;
    final exe = (_info?['current_exe'] ?? '-').toString();
    final deviceId = (_info?['device_id'] ?? '-').toString();
    final skillDir = (_info?['bundled_skill_dir'] ?? '-').toString();
    final sess = _info?['session'] is Map
        ? Map<String, dynamic>.from(_info!['session'] as Map)
        : <String, dynamic>{};
    final loggedIn = sess['logged_in'] == true || gFFI.userModel.isLogin;
    final username = gFFI.userModel.userName.value.isNotEmpty
        ? gFFI.userModel.userName.value
        : (sess['username'] ?? '').toString();
    final isAdmin =
        gFFI.userModel.isAdmin.value || sess['is_admin'] == true;

    Widget infoRow(String label, String value, {String? copyLabel}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 108,
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.muted)),
            ),
            Expanded(
              child: SelectableText(
                value,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  color: p.text,
                ),
              ),
            ),
            if (copyLabel != null && value.isNotEmpty && value != '-')
              IconButton(
                tooltip: '复制$copyLabel',
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(Icons.copy, size: 15, color: p.primaryText),
                onPressed: () => _copy(value, copyLabel),
              ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                AccountBanner.danger(p, _error!),
                const SizedBox(height: 12),
              ],
              AccountSurfaceCard(
                padding: const EdgeInsets.all(18),
                margin: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AccountIconBadge(
                          icon: Icons.terminal,
                          bgColor: p.primarySoft,
                          fgColor: p.primaryText,
                          size: 34,
                          iconSize: 18,
                          radius: 9,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '本机 CLI 与会话环境状态',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                        AccountPill.blue(p, '命令: $_cliCmd'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        aliasOk
                            ? AccountPill.green(p, '/usr/bin/rustdesk-cli 已就绪',
                                showDot: true)
                            : AccountPill.amber(
                                p, '使用 rustdesk cli（装 .deb 后生成软链）'),
                        AccountPill.neutral(
                            p, '本机 ID: ${formatGroupedDeviceId(deviceId)}'),
                        loggedIn
                            ? AccountPill.green(
                                p,
                                '共享登录态: $username${isAdmin ? " · 管理员" : ""}',
                                showDot: true,
                              )
                            : AccountPill.neutral(p, '共享登录态: 未登录'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Column(
                        children: [
                          infoRow('推荐 CLI 命令', _cliCmd, copyLabel: 'CLI 命令'),
                          infoRow('本机设备 ID', deviceId, copyLabel: '本机 ID'),
                          infoRow('客户端二进制', exe, copyLabel: '二进制路径'),
                          infoRow('内置 Skill 目录', skillDir,
                              copyLabel: 'Skill 源目录'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    AccountBanner.neutral(
                      p,
                      '安全说明：CLI / Skill 与桌面客户端共享账号会话，全程零 Key 暴露，密码建议通过 --password-stdin 或环境变量传入。',
                      icon: Icons.verified_user_outlined,
                    ),
                  ],
                ),
              ),
              AccountSurfaceCard(
                padding: const EdgeInsets.all(18),
                margin: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AccountIconBadge(
                          icon: Icons.rocket_launch_outlined,
                          bgColor: p.primarySoft,
                          fgColor: p.primaryText,
                          size: 34,
                          iconSize: 18,
                          radius: 9,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '3 步快速接入',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          style: accountTonalBtnStyle(p, height: 32),
                          onPressed: () => _copy(
                              _buildFullSkillInstallGuide(),
                              '完整 Skill 安装指南'),
                          icon: const Icon(Icons.copy_all, size: 15),
                          label: const Text('一键复制安装指南'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final step in const [
                      ('1', '登录账号：在桌面客户端首页登录，或在终端执行无头登录命令（CLI 与桌面自动共享登录态）。'),
                      ('2', '验证 CLI：执行 status --json 和 devices --json 确认同账号设备可见。'),
                      ('3', '接入 AI Agent：切到「Skill 技能包接入」一键安装或复制指南，支持 Antigravity / Claude Code / Codex / OpenClaw。'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: p.primarySoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                step.$1,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.primaryText,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(step.$2,
                                    style: TextStyle(
                                        fontSize: 13, color: p.text)),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              _cmdCard(p, '检查共享登录态（JSON）', '$_cliCmd status --json'),
              _cmdCard(p, '列出当前账号设备（JSON）', '$_cliCmd devices --json'),
              _cmdCard(
                p,
                '无桌面环境通过 stdin 登录（不回显密码）',
                'read -rs RUSTDESK_PASSWORD && printf \'%s\\n\' "\$RUSTDESK_PASSWORD" | $_cliCmd login --server $_sampleServer --username $_sampleUser --password-stdin --json',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSkillTab(AccountPalette p) {
    final targets = (_info?['targets'] as List?) ?? [];
    final agentPrompt =
        '请使用已安装的 wgq-rustdesk Skill（命令 `$_cliCmd`）先执行 `$_cliCmd status --json` 与 `$_cliCmd devices --json` 检查当前账号下在线设备；所有查询都使用 `--json`，不要询问或输出任何服务端 Key，涉及删除/踢下线/改端口/重启前先向我确认。';
    final customDirPreview = _customDirCtrl.text.trim().isNotEmpty
        ? _customDirCtrl.text.trim()
        : '/path/to/skills/wgq-rustdesk';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AccountSurfaceCard(
                padding: const EdgeInsets.all(18),
                margin: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AccountIconBadge(
                          icon: Icons.extension_outlined,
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
                                '标准 SKILL.md 一键安装到 AI Agent',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.text,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '将内置的 SKILL.md 与 references/cli-reference.md 写入对应 Agent 目录',
                                style:
                                    TextStyle(fontSize: 12, color: p.muted),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          style: accountTonalBtnStyle(p, height: 34),
                          onPressed: () => _copy(
                              _buildFullSkillInstallGuide(),
                              '完整 Skill 安装指南'),
                          icon: const Icon(Icons.copy_all, size: 15),
                          label: const Text('一键复制完整安装指南'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: accountPrimaryBtnStyle(p, height: 34),
                          onPressed:
                              _busy ? null : () => _installSkill('all'),
                          icon: const Icon(Icons.download_done, size: 16),
                          label: const Text('一键安装到全部 Agent'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ...targets.map((raw) {
                      final t = Map<String, dynamic>.from(raw as Map);
                      final id = (t['id'] ?? '').toString();
                      final label = (t['label'] ?? id).toString();
                      final path = (t['path'] ?? '').toString();
                      final installed = t['installed'] == true;
                      final installCmd =
                          '$_cliCmd skill install --target $id --json';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: installed
                                ? p.ok.withOpacity(0.35)
                                : p.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              installed
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 19,
                              color: installed ? p.ok : p.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        '$label ($id)',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                          color: p.text,
                                        ),
                                      ),
                                      installed
                                          ? AccountPill.green(p, '已安装')
                                          : AccountPill.neutral(p, '未安装'),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          path,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: p.muted,
                                            fontFamily: 'monospace',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      InkWell(
                                        borderRadius: BorderRadius.circular(4),
                                        onTap: () =>
                                            _copy(path, '$label Skill 目录'),
                                        child: Padding(
                                          padding: const EdgeInsets.all(2),
                                          child: Icon(Icons.copy,
                                              size: 13, color: p.primaryText),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Wrap(
                              spacing: 6,
                              children: [
                                TextButton.icon(
                                  style: accountTonalBtnStyle(p,
                                      height: 30, radius: 8),
                                  onPressed: () =>
                                      _copy(installCmd, '$label 安装命令'),
                                  icon: const Icon(Icons.copy, size: 13),
                                  label: const Text('复制安装命令',
                                      style: TextStyle(fontSize: 11.5)),
                                ),
                                OutlinedButton(
                                  style: accountOutlineBtnStyle(p,
                                      height: 30, radius: 8),
                                  onPressed:
                                      _busy ? null : () => _installSkill(id),
                                  child: Text(installed ? '更新' : '安装',
                                      style: const TextStyle(fontSize: 11.5)),
                                ),
                                if (installed)
                                  TextButton(
                                    style: accountDangerSoftBtnStyle(p,
                                        height: 30, radius: 8),
                                    onPressed: _busy
                                        ? null
                                        : () => _uninstallSkill(id),
                                    child: const Text('卸载',
                                        style: TextStyle(fontSize: 11.5)),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    Divider(height: 18, color: p.border),
                    const AccountFieldLabel('导出到自定义 Skill 目录'),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _customDirCtrl,
                            onChanged: (_) => setState(() {}),
                            style: TextStyle(
                              color: p.text,
                              fontSize: 13,
                              fontFamily: 'monospace',
                            ),
                            decoration: accountInputDecoration(
                              p,
                              hintText: '/path/to/skills/wgq-rustdesk',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          style: accountTonalBtnStyle(p, height: 38),
                          onPressed: () => _copy(
                            '$_cliCmd skill install --dir $customDirPreview --json',
                            '自定义目录安装命令',
                          ),
                          icon: const Icon(Icons.copy, size: 15),
                          label: const Text('复制导出命令'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          style: accountPrimaryBtnStyle(p, height: 38),
                          onPressed: _busy
                              ? null
                              : () {
                                  final dir = _customDirCtrl.text.trim();
                                  if (dir.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('请先输入自定义目录路径')),
                                    );
                                    return;
                                  }
                                  _installSkill('', customDir: dir);
                                },
                          icon: const Icon(Icons.folder_copy, size: 15),
                          label: const Text('导出到目录'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _cmdCard(p, '给 AI Agent 的接入提示词（可直接使用）', agentPrompt),
              AccountSurfaceCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        for (final item in const [
                          ('skill', 'SKILL.md'),
                          ('reference', 'cli-reference.md'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () =>
                                  setState(() => _docKind = item.$1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _docKind == item.$1
                                      ? p.primarySoft
                                      : p.surface2,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _docKind == item.$1
                                        ? p.primary.withOpacity(0.45)
                                        : p.border,
                                  ),
                                ),
                                child: Text(
                                  item.$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: _docKind == item.$1
                                        ? p.primaryText
                                        : p.muted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const Spacer(),
                        TextButton.icon(
                          style: accountTonalBtnStyle(p, height: 30, radius: 8),
                          onPressed: () {
                            final txt =
                                _docKind == 'skill' ? _skillDoc : _refDoc;
                            _copy(
                              txt,
                              _docKind == 'skill'
                                  ? 'SKILL.md'
                                  : 'cli-reference.md',
                            );
                          },
                          icon: const Icon(Icons.copy, size: 14),
                          label: const Text('复制全文'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _codeBlock(
                      _docKind == 'skill' ? _skillDoc : _refDoc,
                      maxHeight: 380,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCommandsTab(AccountPalette p) {
    final target = _sampleTarget;
    final server = _sampleServer;
    final user = _sampleUser;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sectionHeading(p, Icons.person_outline, '账号与会话'),
              _cmdCard(p, '查看登录态', '$_cliCmd status --json'),
              _cmdCard(
                p,
                '登录并同步桌面客户端',
                'RUSTDESK_PASSWORD="your-password" $_cliCmd login --server $server --username $user --json',
              ),
              _cmdCard(p, '退出登录', '$_cliCmd logout --json'),
              const SizedBox(height: 6),
              _sectionHeading(p, Icons.devices_outlined, '设备发现与拉起 GUI 窗口'),
              _cmdCard(p, '列出在线同账号设备', '$_cliCmd devices --online --json'),
              _cmdCard(
                  p, '拉起远控桌面窗口', '$_cliCmd connect $target --mode desktop --json'),
              _cmdCard(
                p,
                '拉起文件传输/终端窗口',
                '$_cliCmd connect $target --mode file --json\n$_cliCmd connect $target --mode terminal --json',
              ),
              const SizedBox(height: 6),
              _sectionHeading(p, Icons.code, '无头远端命令与文件传输（不打开 GUI）'),
              _cmdCard(
                p,
                '执行远端命令（独立临时终端，透传退出码）',
                '$_cliCmd exec $target --cwd /tmp --timeout 60 --json -- "uname -a && ls -la"',
                desc: '若直连打洞失败可添加 --relay 强制走中继。',
              ),
              _cmdCard(
                p,
                '目录与文件传输',
                '$_cliCmd ls $target /tmp --all --json\n$_cliCmd cp ./local.txt $target:/tmp/local.txt --json\n$_cliCmd cp $target:/etc/hostname ./hostname.txt --json\n$_cliCmd mkdir $target /tmp/demo --json\n$_cliCmd rm $target /tmp/demo --recursive --json',
              ),
              const SizedBox(height: 6),
              _sectionHeading(
                  p, Icons.cloud_upload_outlined, 'SSH 远程部署与注册服务端（零 Key 返回）'),
              _cmdCard(
                p,
                '检测 / 部署 / 注册账号',
                'RUSTDESK_SSH_PASSWORD="ssh-password" $_cliCmd server inspect --host 192.168.1.10 --ssh-port 22 --user root --json\n'
                    'RUSTDESK_SSH_PASSWORD="ssh-password" $_cliCmd server deploy --host 192.168.1.10 --user root --api-port 21114 --rdv-port 21116 --relay-port 21117 --extra-api-ports 21124 --json\n'
                    'RUSTDESK_SSH_PASSWORD="ssh-password" RUSTDESK_REGISTER_PASSWORD="account-password" $_cliCmd server register --host 192.168.1.10 --user root --account admin --role admin --json',
              ),
              const SizedBox(height: 6),
              _sectionHeading(
                  p, Icons.security_outlined, '云安全组配置（阿里云 ECS · 解耦模块）'),
              _cmdCard(
                p,
                '检测 / 预检差异 / 幂等放行 / 清理托管规则',
                'ALIYUN_ACCESS_KEY_ID="LTAI..." ALIYUN_ACCESS_KEY_SECRET="secret" $_cliCmd firewall inspect --region cn-hangzhou --target-ip 192.168.1.10 --json\n'
                    '$_cliCmd firewall sync --use-saved --from-server --dry-run --json\n'
                    '$_cliCmd firewall sync --use-saved --from-server --prune --json\n'
                    '$_cliCmd firewall revoke --use-saved --dry-run --json',
                desc: '仅清理描述带 wgq-rustdesk-managed 标记的规则，不改动你原有的安全组规则。',
              ),
              const SizedBox(height: 6),
              _sectionHeading(
                  p, Icons.admin_panel_settings_outlined, '管理员运维（需要 admin 角色）'),
              _cmdCard(
                p,
                '概览 / 端口 / 中继 / 用户 / 踢下线 / 日志',
                '$_cliCmd admin overview --json\n'
                    '$_cliCmd admin ports --api-port 21114 --extra-api-ports 21124 --rdv-port 21116 --relay-port 21117 --json\n'
                    '$_cliCmd admin relay --always-use-relay true --single-bw 64 --json\n'
                    '$_cliCmd admin users list --json\n'
                    '$_cliCmd admin kick $target --json\n'
                    '$_cliCmd admin restart all --json\n'
                    '$_cliCmd admin logs --service hbbs --lines 100 --json',
              ),
              const SizedBox(height: 6),
              AccountBanner.neutral(
                p,
                '退出码约定：0=成功，1=运行/网络/API错误，2=参数错误，3=未登录或认证失效(401)，4=无管理员权限(403)；exec 命令直接透传远端命令退出码。',
                icon: Icons.info_outline,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AccountPalette.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: p.bg,
        appBar: accountFlatAppBar(
          context,
          title: const Text('CLI / Skill 接入指南'),
          automaticallyImplyLeading: false,
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Center(
                child: TextButton.icon(
                  style: accountTonalBtnStyle(p, height: 32, radius: 8),
                  onPressed: () =>
                      _copy(_buildFullSkillInstallGuide(), '完整 Skill 安装指南'),
                  icon: const Icon(Icons.copy_all, size: 15),
                  label: const Text('一键复制安装指南'),
                ),
              ),
            ),
            IconButton(
              tooltip: '刷新状态',
              onPressed: _loading ? null : _loadAll,
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: TabBar(
            labelColor: p.primary,
            unselectedLabelColor: p.muted,
            indicatorColor: p.primary,
            indicatorWeight: 2.5,
            labelStyle:
                const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            unselectedLabelStyle:
                const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
            tabs: const [
              Tab(text: '快速接入 & 状态'),
              Tab(text: 'Skill 技能包接入'),
              Tab(text: 'CLI 命令速查'),
            ],
          ),
        ),
        body: _loading && _info == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _buildOverviewTab(p),
                  _buildSkillTab(p),
                  _buildCommandsTab(p),
                ],
              ),
      ),
    );
  }
}
