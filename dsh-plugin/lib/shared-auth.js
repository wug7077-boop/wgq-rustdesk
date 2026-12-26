/**
 * Bidirectional shared authentication bridge between the RustDesk desktop client
 * (`RustDesk_local.toml` + `rustdesk --service` IPC `RustDesk2.toml`) and DSH Web.
 *
 * Security invariants:
 * - Zero-key: never returns or logs `key`, `access_token`, or plaintext passwords.
 * - Desktop login -> immediately visible in DSH Web (via `rustdesk-cli status` + shared TOML).
 * - DSH Web login/logout -> writes through `rustdesk-cli` (IPC + `RustDesk_local.toml`),
 *   falling back to direct shared TOML write when the desktop client is not yet installed.
 */
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { runRustDeskCli } from './cli-bridge.js';
import { parseTomlOptions, resolveRustDeskConfigDir, upsertTomlOptions } from './config-store.js';

export function normalizeApiUrl(raw) {
  let trimmed = String(raw || '').trim();
  if (!trimmed) return '';
  while (trimmed.endsWith('/')) trimmed = trimmed.slice(0, -1);
  if (!/^https?:\/\//i.test(trimmed)) {
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      trimmed = `http://${trimmed}:21114`;
    } else if (trimmed.startsWith('[')) {
      trimmed = `http://${trimmed}`;
    } else {
      const colons = (trimmed.match(/:/g) || []).length;
      if (colons > 1) trimmed = `http://[${trimmed}]:21114`;
      else if (colons === 1) trimmed = `http://${trimmed}`;
      else trimmed = `http://${trimmed}:21114`;
    }
  } else {
    try {
      const u = new URL(trimmed);
      if (!u.port && u.protocol === 'http:') {
        const hostFmt = u.hostname.includes(':') && !u.hostname.startsWith('[')
          ? `[${u.hostname}]`
          : u.hostname;
        trimmed = `http://${hostFmt}:21114`;
      }
    } catch {
      // keep raw trimmed value
    }
  }
  return trimmed;
}

function serverHostFromApiUrl(apiUrl) {
  try {
    const u = new URL(normalizeApiUrl(apiUrl));
    return u.hostname.includes(':') && !u.hostname.startsWith('[')
      ? `[${u.hostname}]`
      : u.hostname;
  } catch {
    return '';
  }
}

function atomicWriteFile(filePath, content) {
  mkdirSync(path.dirname(filePath), { recursive: true });
  const tmp = `${filePath}.tmp.${process.pid}.${Date.now()}`;
  writeFileSync(tmp, content, { encoding: 'utf8', mode: 0o600 });
  renameSync(tmp, filePath);
}

/**
 * Read raw shared session from desktop TOML files (`RustDesk_local.toml` + `RustDesk2.toml`).
 * Internal helper — callers MUST strip `token` before sending any response to browsers.
 */
export function readSharedDesktopAuthFiles(opts = {}) {
  const configDir = resolveRustDeskConfigDir(opts);
  const localTomlPath = path.join(configDir, 'RustDesk_local.toml');
  const globalTomlPath = path.join(configDir, 'RustDesk2.toml');

  const localOpts = existsSync(localTomlPath)
    ? parseTomlOptions(readFileSync(localTomlPath, 'utf8'))
    : {};
  const globalOpts = existsSync(globalTomlPath)
    ? parseTomlOptions(readFileSync(globalTomlPath, 'utf8'))
    : {};

  let parsedUserInfo = null;
  if (localOpts.user_info) {
    try {
      parsedUserInfo = JSON.parse(localOpts.user_info);
    } catch {
      parsedUserInfo = null;
    }
  }

  const localToken = String(localOpts.access_token || '').trim();
  const globalToken = String(globalOpts['account-token'] || '').trim();
  const token = localToken || globalToken;

  const username = String(
    localOpts.account_user
      || parsedUserInfo?.name
      || globalOpts['account-user']
      || '',
  ).trim();

  const displayName = String(
    parsedUserInfo?.display_name
      || parsedUserInfo?.name
      || username,
  ).trim();

  const isAdmin = localOpts.account_is_admin === 'Y'
    || globalOpts['account-is-admin'] === 'Y'
    || parsedUserInfo?.is_admin === true;

  const server = normalizeApiUrl(
    globalOpts['api-server']
      || globalOpts['account-server']
      || localOpts['api-server']
      || '',
  );

  return {
    configDir,
    localTomlPath,
    globalTomlPath,
    token,
    username,
    displayName,
    isAdmin,
    server,
    hasLocalToken: Boolean(localToken),
    hasGlobalToken: Boolean(globalToken),
  };
}

/**
 * Persist shared account session directly into desktop TOML files.
 * Used as fallback when `rustdesk-cli` is not yet installed so installing/opening
 * the desktop client immediately inherits the DSH Web login.
 */
export function writeSharedDesktopAuthFiles({
  apiUrl,
  rdvServer = '',
  relayServer = '',
  internalKey = '',
  accessToken,
  username,
  displayName = '',
  isAdmin = false,
  userPayload = null,
}, opts = {}) {
  const configDir = resolveRustDeskConfigDir(opts);
  const localTomlPath = path.join(configDir, 'RustDesk_local.toml');
  const globalTomlPath = path.join(configDir, 'RustDesk2.toml');

  const cachedUser = {
    name: userPayload?.name || username,
    display_name: userPayload?.display_name || displayName || userPayload?.name || username,
    avatar: userPayload?.avatar || '',
    email: userPayload?.email || '',
    note: userPayload?.note || '',
    status: typeof userPayload?.status === 'number' ? userPayload.status : 1,
    is_admin: Boolean(isAdmin),
  };

  const localRaw = existsSync(localTomlPath) ? readFileSync(localTomlPath, 'utf8') : '';
  const nextLocal = upsertTomlOptions(localRaw, {
    access_token: accessToken,
    account_user: username,
    account_is_admin: isAdmin ? 'Y' : 'N',
    user_info: JSON.stringify(cachedUser),
  });
  atomicWriteFile(localTomlPath, nextLocal);

  const globalRaw = existsSync(globalTomlPath) ? readFileSync(globalTomlPath, 'utf8') : '';
  const globalUpdates = {
    'api-server': apiUrl,
    'account-server': apiUrl,
    'account-token': accessToken,
    'account-user': username,
    'account-is-admin': isAdmin ? 'Y' : 'N',
  };
  if (rdvServer) globalUpdates['custom-rendezvous-server'] = rdvServer;
  if (relayServer) globalUpdates['relay-server'] = relayServer;
  if (internalKey) globalUpdates.key = internalKey;
  const nextGlobal = upsertTomlOptions(globalRaw, globalUpdates);
  atomicWriteFile(globalTomlPath, nextGlobal);

  return { configDir, localTomlPath, globalTomlPath };
}

/**
 * Remove keys under `[options]` while keeping all other lines intact.
 */
function removeTomlOptionKeys(rawText, keysToRemove) {
  if (!rawText) return '';
  const removeSet = new Set(keysToRemove);
  let inOptions = false;
  const out = [];
  for (const line of String(rawText).split(/\r?\n/)) {
    const trimmed = line.trim();
    const sec = trimmed.match(/^\[([^\]]+)\]$/);
    if (sec) {
      inOptions = sec[1].trim() === 'options';
      out.push(line);
      continue;
    }
    if (inOptions) {
      const kv = trimmed.match(/^([A-Za-z0-9_.-]+)\s*=/);
      if (kv && removeSet.has(kv[1])) continue;
    }
    out.push(line);
  }
  return out.join('\n').replace(/\n*$/, '\n');
}

export function clearSharedDesktopAuthFiles(opts = {}) {
  const configDir = resolveRustDeskConfigDir(opts);
  const localTomlPath = path.join(configDir, 'RustDesk_local.toml');
  const globalTomlPath = path.join(configDir, 'RustDesk2.toml');

  if (existsSync(localTomlPath)) {
    const nextLocal = upsertTomlOptions(readFileSync(localTomlPath, 'utf8'), {
      access_token: '',
      account_user: '',
      account_is_admin: '',
      user_info: '',
    });
    atomicWriteFile(localTomlPath, nextLocal);
  }
  if (existsSync(globalTomlPath)) {
    const nextGlobal = removeTomlOptionKeys(readFileSync(globalTomlPath, 'utf8'), [
      'key',
      'account-token',
      'account-user',
      'account-is-admin',
    ]);
    atomicWriteFile(globalTomlPath, nextGlobal);
  }
  return { configDir };
}

/**
 * Query unified shared session state (CLI IPC + Desktop LocalConfig/RustDesk2.toml).
 * Never exposes `token` or `key`.
 */
export async function getSharedSession({ cliOpts = {}, configOpts = {} } = {}) {
  const [cliRes, fileAuth] = await Promise.all([
    runRustDeskCli(['status', '--json'], { ...cliOpts, timeoutMs: 8000 }),
    Promise.resolve(readSharedDesktopAuthFiles(configOpts)),
  ]);

  const cliData = cliRes.ok && cliRes.data ? cliRes.data : null;
  if (cliData && cliData.logged_in) {
    return {
      session: {
        logged_in: true,
        username: String(cliData.username || fileAuth.username || ''),
        display_name: fileAuth.displayName || String(cliData.username || ''),
        is_admin: Boolean(cliData.is_admin || fileAuth.isAdmin),
        server: String(cliData.server || fileAuth.server || ''),
        device_id: String(cliData.device_id || ''),
        shared_with_desktop: true,
        sync_source: 'desktop-ipc',
        config_dir: fileAuth.configDir,
      },
      sessionError: null,
    };
  }

  if (fileAuth.token && fileAuth.server) {
    return {
      session: {
        logged_in: true,
        username: fileAuth.username,
        display_name: fileAuth.displayName || fileAuth.username,
        is_admin: fileAuth.isAdmin,
        server: fileAuth.server,
        device_id: String(cliData?.device_id || ''),
        shared_with_desktop: true,
        sync_source: 'desktop-config-file',
        config_dir: fileAuth.configDir,
      },
      sessionError: null,
    };
  }

  return {
    session: {
      logged_in: false,
      username: '',
      display_name: '',
      is_admin: false,
      server: String(cliData?.server || fileAuth.server || ''),
      device_id: String(cliData?.device_id || ''),
      shared_with_desktop: true,
      sync_source: 'none',
      config_dir: fileAuth.configDir,
    },
    sessionError: cliRes.ok ? null : (cliRes.exitCode === 127 ? null : cliRes.error),
  };
}

/**
 * Log in from DSH Web and synchronize credentials with the desktop client & service.
 */
export async function loginSharedSession({
  server,
  username,
  password,
  cliOpts = {},
  configOpts = {},
  fetchImpl = globalThis.fetch,
  runCliImpl = runRustDeskCli,
} = {}) {
  const apiUrl = normalizeApiUrl(server);
  if (!apiUrl || !String(username || '').trim() || !String(password || '')) {
    return { ok: false, error: '请填写服务端地址、用户名和密码' };
  }

  // 1. Primary path: `rustdesk-cli login` syncs BOTH `RustDesk_local.toml` and `rustdesk --service` IPC.
  const cliRes = await runCliImpl(
    ['login', '--server', apiUrl, '--username', String(username).trim(), '--password-stdin', '--json'],
    { ...cliOpts, stdinText: `${password}\n`, timeoutMs: 20000 },
  );

  if (cliRes.ok) {
    return {
      ok: true,
      mode: 'cli-ipc',
      sharedWithDesktop: true,
      data: {
        ...(cliRes.data || {}),
        shared_with_desktop: true,
      },
      error: null,
    };
  }

  // If CLI was installed and server rejected credentials (wrong password / unreachable), surface that exact error.
  if (cliRes.exitCode !== 127) {
    return { ok: false, error: cliRes.error || '登录失败' };
  }

  // 2. Fallback when desktop client is not yet installed: log in directly against server API
  //    and persist into RustDesk's shared config directory so installing/opening desktop inherits auth.
  if (typeof fetchImpl !== 'function') {
    return { ok: false, error: cliRes.error || '当前运行环境不支持直接 HTTP 登录' };
  }

  try {
    const resp = await fetchImpl(`${apiUrl}/api/login`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        username: String(username).trim(),
        password: String(password),
        id: '',
        uuid: '',
        autoLogin: true,
        type: 'account',
        deviceInfo: {
          name: os.hostname(),
          os: process.platform,
          type: 'dsh-web',
        },
      }),
    });
    const text = await resp.text();
    let body = {};
    try { body = JSON.parse(text); } catch { body = { error: text }; }
    if (!resp.ok) {
      return { ok: false, error: body.error || body.msg || `HTTP ${resp.status}` };
    }
    const token = String(body.access_token || '').trim();
    if (!token) return { ok: false, error: '服务端响应缺少 access_token' };

    const user = body.user || {};
    const loggedUser = String(user.name || username).trim();
    const isAdmin = Boolean(user.is_admin);
    const cfg = body.server_config || {};
    const ports = cfg.ports && typeof cfg.ports === 'object' ? cfg.ports : cfg;
    const host = serverHostFromApiUrl(apiUrl);
    const scheme = new URL(apiUrl).protocol.replace(/:$/, '') || 'http';
    const apiPort = Number(ports.api_port) || 21114;
    const rdvPort = Number(ports.rendezvous_port) || 21116;
    const relayPort = Number(ports.relay_port) || 21117;
    const finalApiUrl = `${scheme}://${host}:${apiPort}`;
    const rdvServer = host ? `${host}:${rdvPort}` : '';
    const relayServer = host ? `${host}:${relayPort}` : '';
    const internalKey = String(cfg.key || '');

    writeSharedDesktopAuthFiles({
      apiUrl: finalApiUrl,
      rdvServer,
      relayServer,
      internalKey,
      accessToken: token,
      username: loggedUser,
      displayName: user.display_name || loggedUser,
      isAdmin,
      userPayload: user,
    }, configOpts);

    return {
      ok: true,
      mode: 'direct-shared-config',
      sharedWithDesktop: true,
      data: {
        ok: true,
        username: loggedUser,
        is_admin: isAdmin,
        server: finalApiUrl,
        device_id: '',
        shared_with_desktop: true,
      },
      error: null,
    };
  } catch (err) {
    return { ok: false, error: `登录请求失败: ${err?.message || err}` };
  }
}

/**
 * Log out from DSH Web and clear shared desktop/service authentication.
 */
export async function logoutSharedSession({ cliOpts = {}, configOpts = {} } = {}) {
  const cliRes = await runRustDeskCli(['logout', '--json'], { ...cliOpts, timeoutMs: 12000 });
  // Ensure desktop shared config files are also cleared even if CLI was unavailable or service stopped.
  try {
    clearSharedDesktopAuthFiles(configOpts);
  } catch {
    // non-fatal if CLI already succeeded
  }
  if (cliRes.ok || cliRes.exitCode === 127) {
    return { ok: true, data: cliRes.data || { ok: true, shared_with_desktop: true }, error: null };
  }
  return { ok: false, data: cliRes.data, error: cliRes.error };
}

/**
 * Fetch account devices using `rustdesk-cli`, falling back to direct shared-token API query
 * when the desktop client is not currently installed.
 */
export async function fetchSharedDevices({
  onlineOnly = false,
  cliOpts = {},
  configOpts = {},
  fetchImpl = globalThis.fetch,
} = {}) {
  const args = ['devices', '--json'];
  if (onlineOnly) args.push('--online');
  const cliRes = await runRustDeskCli(args, { ...cliOpts, timeoutMs: 12000 });
  if (cliRes.ok) {
    return {
      ok: true,
      devices: cliRes.data?.devices || [],
      data: cliRes.data,
      error: null,
    };
  }

  const fileAuth = readSharedDesktopAuthFiles(configOpts);
  if (fileAuth.token && fileAuth.server && typeof fetchImpl === 'function') {
    try {
      const resp = await fetchImpl(`${fileAuth.server}/api/account/devices`, {
        headers: {
          'content-type': 'application/json',
          authorization: `Bearer ${fileAuth.token}`,
        },
      });
      const body = await resp.json().catch(() => ({}));
      if (!resp.ok) {
        return { ok: false, devices: [], error: body.error || `HTTP ${resp.status}` };
      }
      let devices = Array.isArray(body.devices) ? body.devices : [];
      if (onlineOnly) devices = devices.filter((d) => Boolean(d.online));
      return { ok: true, devices, data: body, error: null };
    } catch (err) {
      return { ok: false, devices: [], error: err?.message || String(err) };
    }
  }

  return { ok: false, devices: [], data: cliRes.data, error: cliRes.error };
}
