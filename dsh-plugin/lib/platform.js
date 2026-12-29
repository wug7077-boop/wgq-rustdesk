/**
 * Cross-platform (Linux & Windows) runtime manager for RustDesk background
 * service & system tray.
 *
 * CRITICAL INVARIANT:
 * All background processes (`--service`, `--tray`, GUI windows) are managed
 * independently via OS service managers or fully detached spawns (`detached: true`,
 * `stdio: 'ignore'`, `unref()`). Starting, stopping, or restarting DSH NEVER
 * terminates or disrupts the background RustDesk client or system tray.
 */
import { execFile, spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

function execAsync(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    execFile(
      cmd,
      args,
      {
        timeout: opts.timeout ?? 5000,
        windowsHide: true,
        maxBuffer: 1024 * 1024,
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

export function getCandidateBinaries({
  platform = process.platform,
  env = process.env,
  customPath = '',
} = {}) {
  const candidates = [];
  if (customPath && customPath.trim()) candidates.push(customPath.trim());
  if (env.RUSTDESK_BIN && env.RUSTDESK_BIN.trim()) candidates.push(env.RUSTDESK_BIN.trim());

  if (platform === 'win32') {
    const pf = env.ProgramFiles || 'C:\\Program Files';
    const pf86 = env['ProgramFiles(x86)'] || 'C:\\Program Files (x86)';
    const localApp = env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local');
    candidates.push(
      path.join(pf, 'RustDesk', 'rustdesk.exe'),
      path.join(pf86, 'RustDesk', 'rustdesk.exe'),
      path.join(localApp, 'Programs', 'RustDesk', 'rustdesk.exe'),
      path.join(localApp, 'RustDesk', 'rustdesk.exe'),
    );
  } else {
    candidates.push(
      '/usr/bin/rustdesk',
      '/usr/local/bin/rustdesk',
      '/usr/share/rustdesk/rustdesk',
    );
  }
  return [...new Set(candidates)];
}

export async function discoverRustDeskBinary({
  platform = process.platform,
  env = process.env,
  customPath = '',
} = {}) {
  for (const candidate of getCandidateBinaries({ platform, env, customPath })) {
    if (existsSync(candidate)) {
      return {
        found: true,
        binary: candidate,
        cliBinary: platform === 'linux' && existsSync('/usr/bin/rustdesk-cli')
          ? '/usr/bin/rustdesk-cli'
          : candidate,
        usesSubcommandCli: !(platform === 'linux' && existsSync('/usr/bin/rustdesk-cli')),
      };
    }
  }

  const probeCmd = platform === 'win32' ? 'where.exe' : 'which';
  const probeTarget = platform === 'win32' ? 'rustdesk.exe' : 'rustdesk';
  const which = await execAsync(probeCmd, [probeTarget], { timeout: 2500 });
  const firstLine = which.stdout.split(/\r?\n/).map((s) => s.trim()).find(Boolean);
  if (which.ok && firstLine) {
    return {
      found: true,
      binary: firstLine,
      cliBinary: platform === 'linux' && existsSync('/usr/bin/rustdesk-cli')
        ? '/usr/bin/rustdesk-cli'
        : firstLine,
      usesSubcommandCli: !(platform === 'linux' && existsSync('/usr/bin/rustdesk-cli')),
    };
  }

  return {
    found: false,
    binary: null,
    cliBinary: null,
    usesSubcommandCli: true,
  };
}

export function resolveTrayAutostartPath({
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
} = {}) {
  if (platform === 'win32') {
    const appData = env.APPDATA || path.join(homedir, 'AppData', 'Roaming');
    return path.join(
      appData,
      'Microsoft',
      'Windows',
      'Start Menu',
      'Programs',
      'Startup',
      'wgq-rustdesk-tray.vbs',
    );
  }
  const xdg = env.XDG_CONFIG_HOME || path.join(homedir, '.config');
  return path.join(xdg, 'autostart', 'wgq-rustdesk-tray.desktop');
}

export function isTrayAutostartEnabled(opts = {}) {
  return existsSync(resolveTrayAutostartPath(opts));
}

export function setTrayAutostart(enabled, binaryPath, opts = {}) {
  const platform = opts.platform || process.platform;
  const target = resolveTrayAutostartPath(opts);
  if (!enabled) {
    if (existsSync(target)) unlinkSync(target);
    return { enabled: false, path: target };
  }
  if (!binaryPath) {
    throw new Error('未检测到 RustDesk 客户端可执行文件，无法配置开机自启托盘');
  }
  mkdirSync(path.dirname(target), { recursive: true });
  if (platform === 'win32') {
    const escaped = binaryPath.replace(/"/g, '""');
    const vbs = [
      'Set WshShell = CreateObject("WScript.Shell")',
      `WshShell.Run """${escaped}"" --tray", 0, False`,
      '',
    ].join('\r\n');
    writeFileSync(target, vbs, 'utf8');
  } else {
    const desktop = [
      '[Desktop Entry]',
      'Type=Application',
      'Name=RustDesk Tray (wgq-rustdesk)',
      'Comment=Independent background tray decoupled from DeepSeek Harness',
      `Exec="${binaryPath}" --tray`,
      'Terminal=false',
      'X-GNOME-Autostart-enabled=true',
      '',
    ].join('\n');
    writeFileSync(target, desktop, 'utf8');
  }
  return { enabled: true, path: target };
}

export async function inspectRuntimeStatus({
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
  customPath = '',
} = {}) {
  const binInfo = await discoverRustDeskBinary({ platform, env, customPath });
  const autostartEnabled = isTrayAutostartEnabled({ platform, env, homedir });

  if (platform === 'win32') {
    const [svcRes, procRes] = await Promise.all([
      execAsync('sc.exe', ['query', 'RustDesk'], { timeout: 3000 }),
      execAsync(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Get-CimInstance Win32_Process -Filter \"Name='rustdesk.exe'\" | Select-Object ProcessId,CommandLine | ConvertTo-Json -Compress",
        ],
        { timeout: 4000 },
      ),
    ]);

    const svcRunning = /STATE\s*:\s*4\s+RUNNING/i.test(svcRes.stdout);
    const svcInstalled = svcRes.ok || /STATE\s*:/i.test(svcRes.stdout);
    let trayRunning = false;
    let serviceProcessRunning = svcRunning;
    try {
      const raw = procRes.stdout.trim();
      if (raw) {
        const parsed = JSON.parse(raw);
        const list = Array.isArray(parsed) ? parsed : [parsed];
        for (const item of list) {
          const cmd = String(item?.CommandLine || '');
          if (/--tray\b/i.test(cmd)) trayRunning = true;
          if (/--service\b/i.test(cmd)) serviceProcessRunning = true;
        }
      }
    } catch {
      // ignore parse failures
    }

    return {
      platform,
      arch: process.arch,
      installed: binInfo.found,
      binaryPath: binInfo.binary,
      serviceManager: 'windows-service',
      serviceInstalled: svcInstalled,
      serviceRunning: serviceProcessRunning,
      trayRunning,
      autostartTray: autostartEnabled,
      directServerListening: null,
      decoupledFromDsh: true,
    };
  }

  // Linux
  const [sysRes, svcProc, trayProc] = await Promise.all([
    execAsync('systemctl', ['is-active', 'rustdesk'], { timeout: 2500 }),
    execAsync('pgrep', ['-f', 'rustdesk.*--service'], { timeout: 2000 }),
    execAsync('pgrep', ['-f', 'rustdesk.*--tray'], { timeout: 2000 }),
  ]);

  const systemdActive = sysRes.ok && sysRes.stdout.trim() === 'active';
  const serviceRunning = systemdActive || svcProc.ok;
  const trayRunning = trayProc.ok;
  const directServerListening = isPortListeningLinux(21118);

  return {
    platform,
    arch: process.arch,
    installed: binInfo.found,
    binaryPath: binInfo.binary,
    serviceManager: systemdActive ? 'systemd' : 'detached',
    serviceInstalled: binInfo.found,
    serviceRunning,
    trayRunning,
    autostartTray: autostartEnabled,
    directServerListening,
    decoupledFromDsh: true,
  };
}

/**
 * Passive, zero-connection check for a listening TCP port on Linux via `/proc/net/tcp{,6}`.
 * Avoids touching port 21118 over loopback (which would emit noisy `direct access` logs).
 */
export function isPortListeningLinux(port = 21118, procPaths = ['/proc/net/tcp', '/proc/net/tcp6']) {
  const hexPort = Number(port).toString(16).toUpperCase().padStart(4, '0');
  for (const procPath of procPaths) {
    try {
      if (!existsSync(procPath)) continue;
      const lines = readFileSync(procPath, 'utf8').split('\n').slice(1);
      for (const line of lines) {
        const cols = line.trim().split(/\s+/);
        if (cols.length < 4) continue;
        const localAddr = cols[1] || '';
        const state = (cols[3] || '').toUpperCase();
        if (state === '0A' && localAddr.toUpperCase().endsWith(`:${hexPort}`)) {
          return true;
        }
      }
    } catch {
      // ignore procfs read errors
    }
  }
  return false;
}

export function spawnDetached(binary, args = [], extraEnv = {}) {
  const child = spawn(binary, args, {
    detached: true,
    stdio: 'ignore',
    windowsHide: true,
    env: { ...process.env, ...extraEnv },
  });
  child.on('error', () => {});
  child.unref();
  return { spawned: true, pid: child.pid ?? null };
}

export async function launchDirectConnection(endpoint, mode = 'desktop', {
  platform = process.platform,
  env = process.env,
  customPath = '',
  spawnFn = spawnDetached,
} = {}) {
  const target = String(endpoint || '').trim();
  if (!target || target.startsWith('-') || /[\s\r\n\0'"\\;$`|&<>]/.test(target)) {
    return { ok: false, error: `无效的直连地址 (${endpoint})，请使用 ip:端口 格式（如 127.0.0.1:22118）` };
  }
  const flagMap = {
    desktop: '--connect',
    file: '--file-transfer',
    'file-transfer': '--file-transfer',
    terminal: '--terminal',
    'port-forward': '--port-forward',
  };
  const flag = flagMap[mode];
  if (!flag) {
    return { ok: false, error: `不支持的连接模式: ${mode}` };
  }
  const binInfo = await discoverRustDeskBinary({ platform, env, customPath });
  if (!binInfo.found || !binInfo.binary) {
    return {
      ok: false,
      error: '本机尚未安装 RustDesk 客户端，请先在「客户端下载」页安装对应平台版本',
    };
  }
  const res = spawnFn(binInfo.binary, [flag, target]);
  return {
    ok: true,
    data: {
      ok: true,
      via: 'easytier',
      endpoint: target,
      mode,
      binary: binInfo.binary,
      pid: res?.pid ?? null,
    },
  };
}

export async function performRuntimeAction(action, {
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
  customPath = '',
  enabled,
} = {}) {
  const binInfo = await discoverRustDeskBinary({ platform, env, customPath });
  if (!binInfo.found || !binInfo.binary) {
    return {
      ok: false,
      error: '本机尚未安装 RustDesk 客户端，请先在「客户端下载」页安装对应平台版本',
    };
  }

  if (action === 'start-tray') {
    const st = await inspectRuntimeStatus({ platform, env, homedir, customPath });
    if (st.trayRunning) {
      return { ok: true, message: '托盘已在独立运行中（不随 DSH 退出）', status: st };
    }
    spawnDetached(binInfo.binary, ['--tray']);
    return { ok: true, message: '已独立拉起系统托盘（与 DSH 生命周期解耦）' };
  }

  if (action === 'open-gui') {
    spawnDetached(binInfo.binary, []);
    return { ok: true, message: '已打开本地 RustDesk 桌面客户端窗口' };
  }

  if (action === 'reopen-gui') {
    // Only refresh the interactive desktop GUI window so it reloads shared login state;
    // NEVER touch `--service`, `--server`, or `--tray`.
    if (platform === 'win32') {
      await execAsync(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Get-CimInstance Win32_Process -Filter \"Name='rustdesk.exe'\" | Where-Object { $_.CommandLine -notmatch '--service|--tray|--server' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }",
        ],
        { timeout: 4000 },
      );
    } else {
      await execAsync(
        '/bin/sh',
        [
          '-c',
          'for p in $(pgrep -x rustdesk 2>/dev/null); do cmd=$(tr "\\0" " " < "/proc/$p/cmdline" 2>/dev/null || true); case "$cmd" in *--service*|*--server*|*--tray*|*--cm*|*cli*) ;; *) kill "$p" 2>/dev/null || true ;; esac; done; sleep 0.4',
        ],
        { timeout: 4000 },
      );
    }
    spawnDetached(binInfo.binary, []);
    return { ok: true, message: '已刷新桌面端窗口以同步最新登录态（后台服务与托盘未中断）' };
  }

  if (action === 'set-autostart') {
    const res = setTrayAutostart(Boolean(enabled), binInfo.binary, { platform, env, homedir });
    return {
      ok: true,
      message: res.enabled ? '已开启独立托盘开机自启' : '已关闭独立托盘开机自启',
      autostart: res,
    };
  }

  if (action === 'start-service' || action === 'restart-service') {
    if (platform === 'win32') {
      const psCmd = action === 'restart-service'
        ? 'Restart-Service -Name RustDesk -ErrorAction Stop'
        : 'Start-Service -Name RustDesk -ErrorAction Stop';
      const res = await execAsync(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', psCmd],
        { timeout: 8000 },
      );
      if (res.ok) {
        return { ok: true, message: 'Windows RustDesk 后台服务操作已执行' };
      }
      if (action === 'start-service') {
        spawnDetached(binInfo.binary, ['--service']);
        return {
          ok: true,
          message: 'Windows 系统服务无管理员权限直接操作，已以独立后台进程方式启动（与 DSH 解耦）',
        };
      }
      return {
        ok: false,
        error: `重启 Windows 服务需要管理员权限：${res.stderr.trim() || res.error || 'Access denied'}`,
      };
    }

    // Linux
    const verb = action === 'restart-service' ? 'restart' : 'start';
    const res = await execAsync('systemctl', [verb, 'rustdesk'], { timeout: 6000 });
    if (res.ok) {
      return { ok: true, message: `systemd rustdesk.service 已执行 ${verb}` };
    }
    if (action === 'start-service') {
      const st = await inspectRuntimeStatus({ platform, env, homedir, customPath });
      if (st.serviceRunning) {
        return { ok: true, message: '后台服务已在运行中' };
      }
      spawnDetached(binInfo.binary, ['--service']);
      return {
        ok: true,
        message: '无 sudo 权限操作 systemd，已以独立后台进程方式启动（与 DSH 解耦）',
      };
    }
    return {
      ok: false,
      error: `systemd 需要提权：请执行 sudo systemctl ${verb} rustdesk（${res.stderr.trim() || res.error || 'permission denied'}）`,
    };
  }

  return { ok: false, error: `不支持的运行操作: ${action}` };
}
