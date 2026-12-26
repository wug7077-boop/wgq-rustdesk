/**
 * Cross-platform (Linux & Windows) in-plugin installer / uninstaller for the
 * RustDesk desktop client.
 *
 * Security invariants:
 * - Strictly lazy: never runs at DSH startup.
 * - Linux `sudoPassword` is passed ONLY via `sudo -S` stdin (never in argv, never logged, never persisted).
 * - Validates download URLs (`http:`/`https:`) and `.deb` archive magic (`!<arch>\n`) before installing.
 * - Cleans up temporary downloaded packages in `finally`.
 */
import { execFile, spawn } from 'node:child_process';
import {
  createWriteStream,
  existsSync,
  mkdtempSync,
  openSync,
  readSync,
  closeSync,
  rmSync,
  statSync,
} from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { resolveRustDeskConfigDir } from './config-store.js';
import { getDownloadCatalog, resolveLocalArtifact } from './downloads.js';
import {
  discoverRustDeskBinary,
  inspectRuntimeStatus,
  resolveTrayAutostartPath,
  spawnDetached,
} from './platform.js';

function execFileAsync(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    execFile(
      cmd,
      args,
      {
        timeout: opts.timeout ?? 10000,
        windowsHide: true,
        maxBuffer: 2 * 1024 * 1024,
        ...opts,
      },
      (error, stdout, stderr) => {
        resolve({
          ok: !error,
          code: error && typeof error.code === 'number' ? error.code : error ? 1 : 0,
          stdout: String(stdout || ''),
          stderr: String(stderr || ''),
          error: error ? error.message : null,
        });
      },
    );
  });
}

function runSpawnAsync(cmd, args, { stdinText = '', timeoutMs = 180000, env = process.env } = {}) {
  return new Promise((resolve) => {
    let stdout = '';
    let stderr = '';
    let settled = false;

    const child = spawn(cmd, args, {
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });

    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      try { child.kill('SIGKILL'); } catch {}
      resolve({
        ok: false,
        code: 124,
        stdout,
        stderr,
        error: `操作超时 (${Math.round(timeoutMs / 1000)}s)`,
      });
    }, timeoutMs);
    if (timer.unref) timer.unref();

    child.stdout.on('data', (chunk) => {
      if (stdout.length < 512 * 1024) stdout += chunk.toString('utf8');
    });
    child.stderr.on('data', (chunk) => {
      if (stderr.length < 512 * 1024) stderr += chunk.toString('utf8');
    });

    child.on('error', (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({ ok: false, code: 1, stdout, stderr, error: err.message });
    });

    child.on('close', (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({
        ok: code === 0,
        code: typeof code === 'number' ? code : 1,
        stdout: stdout.trim(),
        stderr: stderr.trim(),
        error: code === 0 ? null : (stderr.trim() || stdout.trim() || `退出码 ${code}`),
      });
    });

    try {
      if (stdinText) child.stdin.write(stdinText);
      child.stdin.end();
    } catch {}
  });
}

export function validateDownloadUrl(raw) {
  const s = String(raw || '').trim();
  if (!s) return null;
  try {
    const u = new URL(s);
    if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;
    return u.toString();
  } catch {
    return null;
  }
}

export function isValidDebFile(filePath) {
  try {
    const st = statSync(filePath);
    if (!st.isFile() || st.size < 1024) return false;
    const fd = openSync(filePath, 'r');
    try {
      const buf = Buffer.alloc(8);
      const n = readSync(fd, buf, 0, 8, 0);
      return n === 8 && buf.toString('ascii') === '!<arch>\n';
    } finally {
      closeSync(fd);
    }
  } catch {
    return false;
  }
}

async function downloadToFile(url, destPath, { fetchImpl = globalThis.fetch, timeoutMs = 180000 } = {}) {
  const valid = validateDownloadUrl(url);
  if (!valid) throw new Error('无效的下载链接（仅支持 http:// 或 https://）');
  if (typeof fetchImpl !== 'function') throw new Error('当前 Node 环境不支持 fetch 下载');

  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), timeoutMs);
  if (timer.unref) timer.unref();
  try {
    const resp = await fetchImpl(valid, { redirect: 'follow', signal: ac.signal });
    if (!resp.ok || !resp.body) {
      throw new Error(`下载失败: HTTP ${resp.status} (${valid})`);
    }
    const ws = createWriteStream(destPath, { mode: 0o644 });
    await pipeline(Readable.fromWeb(resp.body), ws);
    const st = statSync(destPath);
    if (!st.isFile() || st.size < 1024) {
      throw new Error(`下载的安装包异常（大小仅 ${st.size} 字节）`);
    }
    return { size: st.size, url: valid };
  } finally {
    clearTimeout(timer);
  }
}

async function runLinuxPrivileged(script, { sudoPassword = '', env = process.env, timeoutMs = 180000 } = {}) {
  if (typeof process.getuid === 'function' && process.getuid() === 0) {
    return runSpawnAsync('/bin/sh', ['-c', script], { env, timeoutMs });
  }

  const pw = String(sudoPassword || '');
  if (pw) {
    const res = await runSpawnAsync('sudo', ['-S', '-k', '-p', '', '/bin/sh', '-c', script], {
      stdinText: `${pw}\n`,
      env,
      timeoutMs,
    });
    if (!res.ok && /incorrect password|sorry, try again|authentication failure/i.test(res.stderr || res.error || '')) {
      return {
        ...res,
        needsSudoPassword: true,
        error: 'sudo 密码错误，请重新输入本机管理员密码',
      };
    }
    return res;
  }

  // Try passwordless sudo first
  const probeSudo = await execFileAsync('sudo', ['-n', 'true'], { timeout: 2500, env });
  if (probeSudo.ok) {
    return runSpawnAsync('sudo', ['-n', '/bin/sh', '-c', script], { env, timeoutMs });
  }

  // Try desktop pkexec prompt if GUI session is present
  const hasDisplay = Boolean(env.DISPLAY || env.WAYLAND_DISPLAY);
  const probePkexec = hasDisplay ? await execFileAsync('which', ['pkexec'], { timeout: 2000, env }) : { ok: false };
  if (probePkexec.ok) {
    const res = await runSpawnAsync('pkexec', ['/bin/sh', '-c', script], { env, timeoutMs });
    if (res.ok) return res;
    return {
      ...res,
      needsSudoPassword: true,
      error: res.code === 126 || res.code === 127
        ? '桌面提权弹窗已取消或不可用，请输入本机 sudo 密码重试'
        : `提权执行失败：${res.error || '权限不足'}`,
    };
  }

  return {
    ok: false,
    code: 1,
    stdout: '',
    stderr: '',
    needsSudoPassword: true,
    error: '卸载/安装系统包需要管理员权限，请输入本机 sudo 密码重试（密码仅通过 stdin 一次性传递，不会保存）',
  };
}

function shellQuote(value) {
  return `'${String(value).replace(/'/g, "'\\''")}'`;
}

function stopUserLinuxRustDesk() {
  // Only invoked during explicit user Uninstall/Reinstall — never during DSH lifecycle.
  return execFileAsync('/bin/sh', [
    '-c',
    'pkill -x rustdesk 2>/dev/null || true; pkill -f "/usr/share/rustdesk/rustdesk" 2>/dev/null || true; sleep 0.6',
  ], { timeout: 5000 });
}

function removeUserConfigIfRequested(keepConfig, opts) {
  if (keepConfig) return [];
  const removed = [];
  const cfgDir = resolveRustDeskConfigDir(opts);
  if (existsSync(cfgDir)) {
    rmSync(cfgDir, { recursive: true, force: true });
    removed.push(`已清理配置目录: ${cfgDir}`);
  }
  const autostart = resolveTrayAutostartPath(opts);
  if (existsSync(autostart)) {
    rmSync(autostart, { force: true });
    removed.push(`已移除开机自启项: ${autostart}`);
  }
  return removed;
}

/**
 * Uninstall the local RustDesk client (Linux `.deb` / Windows installer or portable dir).
 */
export async function uninstallClient({
  keepConfig = true,
  sudoPassword = '',
  customPath = '',
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
} = {}) {
  const logs = [];
  if (platform === 'win32') {
    const binInfo = await discoverRustDeskBinary({ platform, env, customPath });
    const ps = [
      'Stop-Service -Name RustDesk -Force -ErrorAction SilentlyContinue',
      'Get-Process -Name rustdesk -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue',
      binInfo.binary ? `if (Test-Path "${binInfo.binary.replace(/"/g, '""')}") { Start-Process -FilePath "${binInfo.binary.replace(/"/g, '""')}" -ArgumentList "--uninstall" -Wait -ErrorAction SilentlyContinue }` : '',
      'sc.exe delete RustDesk 2>$null | Out-Null',
    ].filter(Boolean).join('; ');
    const res = await runSpawnAsync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], {
      env,
      timeoutMs: 60000,
    });
    if (res.stdout) logs.push(res.stdout);
    if (res.stderr) logs.push(res.stderr);

    // Also remove portable install folder under LOCALAPPDATA if present
    const localApp = env.LOCALAPPDATA || path.join(homedir, 'AppData', 'Local');
    const portableDir = path.join(localApp, 'Programs', 'RustDesk');
    if (existsSync(portableDir)) {
      try {
        rmSync(portableDir, { recursive: true, force: true });
        logs.push(`已移除便携安装目录: ${portableDir}`);
      } catch (err) {
        logs.push(`清理便携目录警告: ${err.message}`);
      }
    }
    const autostart = resolveTrayAutostartPath({ platform, env, homedir });
    if (existsSync(autostart)) {
      try { rmSync(autostart, { force: true }); } catch {}
    }
    logs.push(...removeUserConfigIfRequested(keepConfig, { platform, env, homedir }));
    const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath });
    return {
      ok: !runtime.installed || res.ok,
      message: !runtime.installed
        ? (keepConfig ? 'RustDesk 客户端已卸载（已保留账号与配置文件）' : 'RustDesk 客户端及配置已彻底卸载')
        : '卸载指令已执行（如系统目录受保护请以管理员权限确认 UAC 提示）',
      logs: logs.filter(Boolean).join('\n'),
      runtime,
    };
  }

  // Linux (Debian / Ubuntu)
  const dpkgFlag = keepConfig ? '-r' : '-P';
  const script = [
    'set -e',
    'systemctl stop rustdesk 2>/dev/null || true',
    'systemctl disable rustdesk 2>/dev/null || true',
    'pkill -f "/usr/bin/rustdesk" 2>/dev/null || true',
    'pkill -f "/usr/share/rustdesk/rustdesk" 2>/dev/null || true',
    'sleep 0.5',
    `if dpkg -s rustdesk >/dev/null 2>&1; then dpkg ${dpkgFlag} rustdesk; else echo "dpkg: rustdesk 未安装"; fi`,
    keepConfig ? 'echo "已保留用户配置目录"' : 'rm -rf /root/.config/rustdesk 2>/dev/null || true',
  ].join('\n');

  await stopUserLinuxRustDesk();
  const res = await runLinuxPrivileged(script, { sudoPassword, env, timeoutMs: 120000 });
  if (res.stdout) logs.push(res.stdout);
  if (res.stderr) logs.push(res.stderr);
  if (!res.ok) {
    const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath });
    return {
      ok: false,
      needsSudoPassword: Boolean(res.needsSudoPassword),
      error: res.error || '卸载失败',
      logs: logs.filter(Boolean).join('\n'),
      runtime,
    };
  }

  logs.push(...removeUserConfigIfRequested(keepConfig, { platform, env, homedir }));
  const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath });
  return {
    ok: true,
    message: keepConfig
      ? 'RustDesk 客户端已卸载（已保留共享账号与配置文件）'
      : 'RustDesk 客户端及配置文件已彻底清除',
    logs: logs.filter(Boolean).join('\n'),
    runtime,
  };
}

/**
 * Install or reinstall/upgrade the local RustDesk client (Linux `.deb` / Windows `.exe` or `.zip`).
 */
export async function reinstallClient({
  pluginCfg = {},
  sourceUrl = '',
  keepConfig = true,
  sudoPassword = '',
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
  fetchImpl = globalThis.fetch,
} = {}) {
  const logs = [];
  const platformId = platform === 'win32' ? 'windows' : 'linux';
  const catalog = await getDownloadCatalog(pluginCfg, { includeSha256: false });
  const item = catalog.items.find((x) => x.id === platformId);
  const localArtifact = resolveLocalArtifact(platformId);
  const effectiveUrl = validateDownloadUrl(sourceUrl) || item?.downloadUrl || '';

  let tmpDir = '';
  try {
    let pkgPath = '';
    let sourceDesc = '';

    if (!sourceUrl && localArtifact && existsSync(localArtifact.path)) {
      pkgPath = localArtifact.path;
      sourceDesc = `本机安装包 (${path.basename(pkgPath)})`;
      logs.push(`使用本机缓存安装包: ${pkgPath}`);
    } else {
      if (!effectiveUrl) {
        return { ok: false, error: '未配置可用的安装包下载地址' };
      }
      tmpDir = mkdtempSync(path.join(os.tmpdir(), 'wgq-rustdesk-pkg-'));
      const urlPath = new URL(effectiveUrl).pathname;
      const ext = path.extname(urlPath) || (platform === 'win32' ? '.zip' : '.deb');
      pkgPath = path.join(tmpDir, `rustdesk-client${ext}`);
      logs.push(`正在下载安装包: ${effectiveUrl}`);
      const dl = await downloadToFile(effectiveUrl, pkgPath, { fetchImpl, timeoutMs: 240000 });
      sourceDesc = `远程下载 (${(dl.size / 1048576).toFixed(1)} MB)`;
      logs.push(`下载完成: ${(dl.size / 1048576).toFixed(2)} MB`);
    }

    if (platform === 'win32') {
      logs.push(...removeUserConfigIfRequested(keepConfig, { platform, env, homedir }));
      const lower = pkgPath.toLowerCase();
      if (lower.endsWith('.zip')) {
        const localApp = env.LOCALAPPDATA || path.join(homedir, 'AppData', 'Local');
        const targetDir = path.join(localApp, 'Programs', 'RustDesk');
        const ps = [
          'Get-Process -Name rustdesk -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue',
          `New-Item -ItemType Directory -Force -Path "${targetDir.replace(/"/g, '""')}" | Out-Null`,
          `Expand-Archive -Path "${pkgPath.replace(/"/g, '""')}" -DestinationPath "${targetDir.replace(/"/g, '""')}" -Force`,
        ].join('; ');
        const res = await runSpawnAsync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], {
          env,
          timeoutMs: 120000,
        });
        if (res.stdout) logs.push(res.stdout);
        if (res.stderr) logs.push(res.stderr);
        if (!res.ok) {
          return { ok: false, error: res.error || '解压安装 Windows 客户端失败', logs: logs.join('\n') };
        }
        const binInfo = await discoverRustDeskBinary({ platform, env, customPath: pluginCfg.binaryPath });
        if (binInfo.binary) {
          spawnDetached(binInfo.binary, ['--service']);
          spawnDetached(binInfo.binary, ['--tray']);
        }
      } else {
        const ps = `Start-Process -FilePath "${pkgPath.replace(/"/g, '""')}" -ArgumentList "--silent-install" -Verb RunAs -Wait`;
        const res = await runSpawnAsync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], {
          env,
          timeoutMs: 180000,
        });
        if (res.stdout) logs.push(res.stdout);
        if (res.stderr) logs.push(res.stderr);
        if (!res.ok) {
          return { ok: false, error: res.error || '运行 Windows 安装程序失败', logs: logs.join('\n') };
        }
      }
      const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath: pluginCfg.binaryPath });
      return {
        ok: true,
        source: sourceDesc,
        message: `Windows 客户端安装/重装完成（${sourceDesc}）`,
        logs: logs.filter(Boolean).join('\n'),
        runtime,
      };
    }

    // Linux `.deb`
    if (!isValidDebFile(pkgPath)) {
      return {
        ok: false,
        error: '下载的文件不是有效的 Debian (.deb) 安装包，请检查下载地址或镜像源',
        logs: logs.filter(Boolean).join('\n'),
      };
    }

    logs.push(...removeUserConfigIfRequested(keepConfig, { platform, env, homedir }));
    await stopUserLinuxRustDesk();

    const quotedDeb = shellQuote(pkgPath);
    const script = [
      'set -e',
      'systemctl stop rustdesk 2>/dev/null || true',
      keepConfig ? 'echo "保留现有账号与配置"' : 'rm -rf /root/.config/rustdesk 2>/dev/null || true',
      `dpkg -i ${quotedDeb} || (apt-get update -qq && apt-get install -f -y && dpkg -i ${quotedDeb})`,
      'systemctl daemon-reload 2>/dev/null || true',
      'systemctl enable --now rustdesk 2>/dev/null || systemctl restart rustdesk 2>/dev/null || true',
    ].join('\n');

    const res = await runLinuxPrivileged(script, { sudoPassword, env, timeoutMs: 240000 });
    if (res.stdout) logs.push(res.stdout);
    if (res.stderr) logs.push(res.stderr);
    if (!res.ok) {
      const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath: pluginCfg.binaryPath });
      return {
        ok: false,
        needsSudoPassword: Boolean(res.needsSudoPassword),
        error: res.error || '安装失败',
        logs: logs.filter(Boolean).join('\n'),
        runtime,
      };
    }

    // Launch independent tray if GUI display exists and tray isn't already spawned by service
    await new Promise((r) => setTimeout(r, 800));
    const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath: pluginCfg.binaryPath });
    if (runtime.installed && !runtime.trayRunning && (env.DISPLAY || env.WAYLAND_DISPLAY)) {
      spawnDetached(runtime.binaryPath, ['--tray']);
    }
    const finalRuntime = await inspectRuntimeStatus({ platform, env, homedir, customPath: pluginCfg.binaryPath });
    return {
      ok: true,
      source: sourceDesc,
      message: keepConfig
        ? `Linux 客户端已重新安装并启动独立后台服务（${sourceDesc}，已保留登录态与配置）`
        : `Linux 客户端已完成全新安装并启动独立后台服务（${sourceDesc}）`,
      logs: logs.filter(Boolean).join('\n'),
      runtime: finalRuntime,
    };
  } catch (err) {
    const runtime = await inspectRuntimeStatus({ platform, env, homedir, customPath: pluginCfg.binaryPath });
    return {
      ok: false,
      error: err?.message || String(err),
      logs: logs.filter(Boolean).join('\n'),
      runtime,
    };
  } finally {
    if (tmpDir) {
      try { rmSync(tmpDir, { recursive: true, force: true }); } catch {}
    }
  }
}
