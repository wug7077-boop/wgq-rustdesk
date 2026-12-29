/**
 * Lazy HTTP router mounted on DSH `ctx.webServer` at prefix `/rustdesk/api`.
 * Every request is gated by official DSH `ctx.connection.admit()` (fail-closed).
 */
import { createReadStream } from 'node:fs';
import { admitRequest, resolveConnectionHandle } from './admission.js';
import { runRustDeskCli } from './cli-bridge.js';
import {
  normalizeDirectEndpoint,
  readClientOptions,
  readPluginConfig,
  writeClientOptions,
  writePluginConfig,
} from './config-store.js';
import { getDownloadCatalog, resolveLocalArtifact } from './downloads.js';
import {
  probeEtdeckForwards,
  resolveEasyTierDirectForDevice,
} from './easytier-bridge.js';
import { reinstallClient, uninstallClient } from './installer.js';
import {
  inspectRuntimeStatus,
  launchDirectConnection,
  performRuntimeAction,
} from './platform.js';
import {
  fetchSharedDevices,
  getSharedSession,
  loginSharedSession,
  logoutSharedSession,
} from './shared-auth.js';

export const API_PREFIX = '/rustdesk/api';

function sendJson(res, status, body) {
  if (res.headersSent) return;
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
  });
  res.end(JSON.stringify(body));
}

async function readJsonBody(req, maxBytes = 256 * 1024) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) {
      throw Object.assign(new Error('Request body too large'), { statusCode: 413 });
    }
    chunks.push(chunk);
  }
  const text = Buffer.concat(chunks).toString('utf8').trim();
  if (!text) return {};
  try {
    const parsed = JSON.parse(text);
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    throw Object.assign(new Error('Invalid JSON request body'), { statusCode: 400 });
  }
}

function getSubPath(reqUrl) {
  const u = new URL(reqUrl || '/', 'http://127.0.0.1');
  const pathname = u.pathname.startsWith(API_PREFIX)
    ? u.pathname.slice(API_PREFIX.length) || '/'
    : u.pathname;
  return { pathname, searchParams: u.searchParams };
}

export function createRustDeskApiHandler(ctx, deps = {}) {
  const admitFn = deps.admitRequest || admitRequest;
  const resolveHandleFn = deps.resolveConnectionHandle || resolveConnectionHandle;
  const runCliFn = deps.runRustDeskCli || runRustDeskCli;
  const loginSharedFn = deps.loginSharedSession || loginSharedSession;
  const probeEtdeckFn = deps.probeEtdeckForwards || probeEtdeckForwards;
  const launchDirectFn = deps.launchDirectConnection || launchDirectConnection;

  function resolveWgqAuth() {
    if (!ctx || typeof ctx !== 'object') return null;
    const svc = typeof ctx.get === 'function' ? ctx.get('wgqAuth') : ctx.wgqAuth;
    if (!svc || typeof svc !== 'object' || svc.version !== 1 || typeof svc.getStatus !== 'function') {
      return null;
    }
    return svc;
  }

  function buildAuthHubSnapshot() {
    const auth = resolveWgqAuth();
    if (!auth) {
      return {
        available: false,
        state: 'unavailable',
        unlocked: false,
        expiresAt: null,
        sshHosts: [],
        accounts: [],
      };
    }
    const st = auth.getStatus();
    if (!st?.unlocked) {
      return {
        available: true,
        state: st?.state || 'locked',
        unlocked: false,
        expiresAt: null,
        sshHosts: [],
        accounts: [],
      };
    }
    return {
      available: true,
      state: st.state,
      unlocked: true,
      expiresAt: st.expiresAt || null,
      sshHosts: typeof auth.listSshHosts === 'function'
        ? auth.listSshHosts({ consumer: '@wgq/dsh-rustdesk' })
        : [],
      accounts: typeof auth.listAccounts === 'function'
        ? auth.listAccounts({
            consumer: '@wgq/dsh-rustdesk',
            service: 'rustdesk',
            requireFields: ['endpoint', 'username', 'password'],
          })
        : [],
    };
  }

  function buildEasyTierPayload(etConfig, etSnap) {
    const allForwards = Array.isArray(etSnap?.forwards) ? etSnap.forwards : [];
    const rustdeskForwards = allForwards.filter((f) => Boolean(f?.isRustDesk));
    return {
      ...etConfig,
      available: Boolean(etSnap?.available),
      forwards: allForwards,
      rustdeskForwards,
      activeRustdeskCount: rustdeskForwards.filter((f) => Boolean(f?.active)).length,
      error: etSnap?.error || '',
    };
  }

  return async function handleRustDeskApi(req, res, peer) {
    // 1. Official DSH admission gate (fail-closed):
    // - DSH 0.3.x `webServer.register({ auth: 'required' })` enforces `'webserver/authorize'`
    //   before calling `handler(req, res, peer)` and supplies a live `PeerScope` object.
    // - DSH 0.2.x invokes `handler(req, res)` without `peer`; fall back to `ctx.connection.admit()`.
    if (!peer || typeof peer !== 'object') {
      const admission = admitFn(resolveHandleFn(ctx), req.headers);
      if (!admission.ok) {
        const status = 'rejected' in admission ? admission.rejected : 503;
        const msg = 'rejected' in admission
          ? (status === 401 ? 'unauthorized' : 'forbidden')
          : 'admission-unavailable';
        sendJson(res, status, { ok: false, code: status, error: msg });
        return;
      }
    }

    const method = String(req.method || 'GET').toUpperCase();
    const { pathname, searchParams } = getSubPath(req.url);

    try {
      const pluginCfg = readPluginConfig();
      const cliOpts = { customPath: pluginCfg.binaryPath };

      // GET /health
      if (method === 'GET' && pathname === '/health') {
        sendJson(res, 200, {
          ok: true,
          plugin: '@wgq/dsh-rustdesk',
          platform: process.platform,
          arch: process.arch,
          decoupled: true,
        });
        return;
      }

      // GET /overview (lazy snapshot for dashboard — reads shared desktop auth)
      if (method === 'GET' && pathname === '/overview') {
        const [runtime, sharedAuth, downloads, etSnap] = await Promise.all([
          inspectRuntimeStatus({ customPath: pluginCfg.binaryPath }),
          getSharedSession({ cliOpts }),
          getDownloadCatalog(pluginCfg, { includeSha256: false }),
          probeEtdeckFn(pluginCfg.easytier?.etdeckUrl),
        ]);
        const clientCfg = readClientOptions();
        sendJson(res, 200, {
          ok: true,
          runtime,
          session: sharedAuth.session,
          sessionError: sharedAuth.sessionError,
          clientOptions: clientCfg.options,
          clientConfigDir: clientCfg.configDir,
          pluginConfig: pluginCfg,
          downloads,
          authHub: buildAuthHubSnapshot(),
          easytier: buildEasyTierPayload(pluginCfg.easytier, etSnap),
        });
        return;
      }

      // PUT /easytier/config (configure default ip:port, etdeckUrl, enabled, or per-device direct endpoint)
      if ((method === 'PUT' || method === 'PATCH' || method === 'POST') && pathname === '/easytier/config') {
        const body = await readJsonBody(req);
        const etPatch = {};
        if (body.enabled !== undefined) etPatch.enabled = Boolean(body.enabled);
        if (body.etdeckUrl !== undefined) {
          const u = String(body.etdeckUrl || '').trim();
          if (!/^https?:\/\//i.test(u)) {
            sendJson(res, 400, { ok: false, error: 'etdeck 地址需以 http:// 或 https:// 开头' });
            return;
          }
          etPatch.etdeckUrl = u;
        }
        if (body.defaultEndpoint !== undefined) {
          const ep = normalizeDirectEndpoint(body.defaultEndpoint);
          if (!ep) {
            sendJson(res, 400, { ok: false, error: '默认直连地址格式无效，请使用 ip:端口（如 127.0.0.1:22118）' });
            return;
          }
          etPatch.defaultEndpoint = ep;
        }
        if (body.deviceId !== undefined) {
          etPatch.setDeviceOverride = {
            deviceId: String(body.deviceId || '').trim(),
            endpoint: String(body.endpoint ?? '').trim(),
          };
        }
        const nextPlugin = writePluginConfig({ easytier: etPatch });
        const etSnap = await probeEtdeckFn(nextPlugin.easytier?.etdeckUrl);
        sendJson(res, 200, {
          ok: true,
          pluginConfig: nextPlugin,
          easytier: buildEasyTierPayload(nextPlugin.easytier, etSnap),
        });
        return;
      }

      // GET /auth/session (lightweight shared-auth sync check)
      if (method === 'GET' && pathname === '/auth/session') {
        const sharedAuth = await getSharedSession({ cliOpts });
        sendJson(res, 200, {
          ok: true,
          session: sharedAuth.session,
          sessionError: sharedAuth.sessionError,
        });
        return;
      }

      // GET /downloads
      if (method === 'GET' && pathname === '/downloads') {
        const catalog = await getDownloadCatalog(pluginCfg, {
          includeSha256: searchParams.get('sha256') === '1',
        });
        sendJson(res, 200, { ok: true, ...catalog });
        return;
      }

      // GET /downloads/:platform (stream local built package if present)
      const dlMatch = pathname.match(/^\/downloads\/(android|linux|windows)$/);
      if (method === 'GET' && dlMatch) {
        const platformId = dlMatch[1];
        const local = resolveLocalArtifact(platformId);
        if (!local) {
          sendJson(res, 404, {
            ok: false,
            error: `本机未找到 ${platformId} 安装包，请使用 GitHub Releases 链接下载`,
          });
          return;
        }
        res.writeHead(200, {
          'content-type': local.mimeType,
          'content-length': String(local.size),
          'content-disposition': `attachment; filename="${local.filename}"`,
          'cache-control': 'no-store',
        });
        const stream = createReadStream(local.path);
        stream.on('error', () => {
          if (!res.headersSent) sendJson(res, 500, { ok: false, error: '读取安装包失败' });
          else res.destroy();
        });
        stream.pipe(res);
        return;
      }

      // GET /config
      if (method === 'GET' && pathname === '/config') {
        const clientCfg = readClientOptions();
        sendJson(res, 200, {
          ok: true,
          clientOptions: clientCfg.options,
          clientConfigDir: clientCfg.configDir,
          pluginConfig: pluginCfg,
        });
        return;
      }

      // PATCH /config
      if ((method === 'PATCH' || method === 'POST') && pathname === '/config') {
        const body = await readJsonBody(req);
        const nextPlugin = body.pluginConfig ? writePluginConfig(body.pluginConfig) : pluginCfg;
        const nextClient = body.clientOptions
          ? writeClientOptions(body.clientOptions)
          : readClientOptions();
        const downloads = await getDownloadCatalog(nextPlugin);
        let needsServiceRestart = false;
        let runtime = null;
        if (body.clientOptions && Object.prototype.hasOwnProperty.call(body.clientOptions, 'direct-server')) {
          runtime = await inspectRuntimeStatus({ customPath: nextPlugin.binaryPath });
          if (
            runtime.serviceRunning
            && runtime.directServerListening !== null
            && runtime.directServerListening !== Boolean(nextClient.options['direct-server'])
          ) {
            needsServiceRestart = true;
          }
        }
        sendJson(res, 200, {
          ok: true,
          clientOptions: nextClient.options,
          clientConfigDir: nextClient.configDir,
          pluginConfig: nextPlugin,
          downloads,
          needsServiceRestart,
          ...(runtime ? { runtime } : {}),
        });
        return;
      }

      // POST /runtime
      if (method === 'POST' && pathname === '/runtime') {
        const body = await readJsonBody(req);
        const action = String(body.action || '').trim();
        const result = await performRuntimeAction(action, {
          customPath: pluginCfg.binaryPath,
          enabled: body.enabled,
        });
        const runtime = await inspectRuntimeStatus({ customPath: pluginCfg.binaryPath });
        sendJson(res, result.ok ? 200 : 400, { ...result, runtime });
        return;
      }

      // POST /client/uninstall (in-plugin client uninstall — Linux & Windows)
      if (method === 'POST' && pathname === '/client/uninstall') {
        const body = await readJsonBody(req);
        const result = await uninstallClient({
          keepConfig: body.keepConfig !== false,
          sudoPassword: String(body.sudoPassword || ''),
          customPath: pluginCfg.binaryPath,
        });
        const sharedAuth = await getSharedSession({ cliOpts });
        sendJson(res, result.ok ? 200 : 400, {
          ...result,
          session: sharedAuth.session,
        });
        return;
      }

      // POST /client/reinstall (in-plugin client install / reinstall / upgrade — Linux & Windows)
      if (method === 'POST' && pathname === '/client/reinstall') {
        const body = await readJsonBody(req);
        const result = await reinstallClient({
          pluginCfg,
          sourceUrl: String(body.sourceUrl || '').trim(),
          keepConfig: body.keepConfig !== false,
          sudoPassword: String(body.sudoPassword || ''),
        });
        const sharedAuth = await getSharedSession({ cliOpts });
        sendJson(res, result.ok ? 200 : 400, {
          ...result,
          session: sharedAuth.session,
        });
        return;
      }

      // POST /auth/login (bidirectional shared login with desktop client; supports optional wgqAuth injection)
      if (method === 'POST' && pathname === '/auth/login') {
        const body = await readJsonBody(req);
        let server = String(body.server || '').trim();
        let username = String(body.username || '').trim();
        let password = String(body.password || '');

        const accountProfileId = String(body.accountProfileId || '').trim();
        if (accountProfileId) {
          const auth = resolveWgqAuth();
          if (!auth || typeof auth.resolveAccount !== 'function') {
            sendJson(res, 503, { ok: false, code: 'AUTH_UNAVAILABLE', error: '未检测到凭据中心插件 (@wgq/dsh-auth)' });
            return;
          }
          const resolvedAcc = await auth.resolveAccount(accountProfileId, {
            consumer: '@wgq/dsh-rustdesk',
            purpose: 'account.login',
            origin: 'ui',
          });
          server = server || String(resolvedAcc.endpoint || '').trim();
          username = username || String(resolvedAcc.username || '').trim();
          password = password || String(resolvedAcc.password || '');
        }

        if (!server || !username || !password) {
          sendJson(res, 400, { ok: false, error: '请填写服务端地址、用户名和密码（或选择包含完整登录字段的凭据条目）' });
          return;
        }
        const loginRes = await loginSharedFn({
          server,
          username,
          password,
          cliOpts,
        });
        const sharedAuth = loginRes.ok ? await getSharedSession({ cliOpts }) : null;
        sendJson(res, loginRes.ok ? 200 : 400, {
          ok: loginRes.ok,
          mode: loginRes.mode || null,
          sharedWithDesktop: Boolean(loginRes.sharedWithDesktop),
          injectedFromAuthHub: Boolean(accountProfileId),
          data: loginRes.data,
          session: sharedAuth?.session || null,
          error: loginRes.error,
        });
        return;
      }

      // POST /auth/logout (clears both DSH & desktop shared auth)
      if (method === 'POST' && pathname === '/auth/logout') {
        const logoutRes = await logoutSharedSession({ cliOpts });
        const sharedAuth = await getSharedSession({ cliOpts });
        sendJson(res, logoutRes.ok ? 200 : 400, {
          ok: logoutRes.ok,
          sharedWithDesktop: true,
          data: logoutRes.data,
          session: sharedAuth.session,
          error: logoutRes.error,
        });
        return;
      }

      // GET /devices
      if (method === 'GET' && pathname === '/devices') {
        const onlineOnly = searchParams.get('online') === '1';
        const [resDev, etSnap] = await Promise.all([
          fetchSharedDevices({ onlineOnly, cliOpts }),
          probeEtdeckFn(pluginCfg.easytier?.etdeckUrl),
        ]);
        const rawDevices = Array.isArray(resDev.devices) ? resDev.devices : [];
        const devices = rawDevices.map((d) => ({
          ...d,
          easytier_direct: resolveEasyTierDirectForDevice(d, pluginCfg.easytier, etSnap),
        }));
        sendJson(res, resDev.ok ? 200 : 400, {
          ok: resDev.ok,
          devices,
          easytier: buildEasyTierPayload(pluginCfg.easytier, etSnap),
          data: resDev.data,
          error: resDev.error,
        });
        return;
      }

      // POST /devices/connect
      if (method === 'POST' && pathname === '/devices/connect') {
        const body = await readJsonBody(req);
        const target = String(body.target || '').trim();
        const mode = String(body.mode || 'desktop').trim();
        const directRaw = String(body.directEndpoint || '').trim();
        const allowedModes = new Set(['desktop', 'file', 'terminal', 'port-forward']);
        if (!allowedModes.has(mode) || (!target && !directRaw)) {
          sendJson(res, 400, { ok: false, error: '无效的目标设备或连接模式' });
          return;
        }
        if (directRaw) {
          const cleanEp = normalizeDirectEndpoint(directRaw);
          if (!cleanEp) {
            sendJson(res, 400, { ok: false, error: `无效的直连地址 (${directRaw})，请使用 ip:端口 格式（如 127.0.0.1:22118）` });
            return;
          }
          const launchRes = await launchDirectFn(cleanEp, mode, { customPath: pluginCfg.binaryPath });
          sendJson(res, launchRes.ok ? 200 : 400, {
            ok: launchRes.ok,
            data: launchRes.data || null,
            error: launchRes.error || null,
          });
          return;
        }
        const args = ['connect', target, '--mode', mode, '--json'];
        if (body.relay) args.push('--relay');
        const resCli = await runCliFn(args, { ...cliOpts, timeoutMs: 15000 });
        sendJson(res, resCli.ok ? 200 : 400, {
          ok: resCli.ok,
          data: resCli.data,
          error: resCli.error,
        });
        return;
      }

      // POST /devices/unbind
      if (method === 'POST' && pathname === '/devices/unbind') {
        const body = await readJsonBody(req);
        const target = String(body.target || '').trim();
        if (!target) {
          sendJson(res, 400, { ok: false, error: '缺少设备 ID' });
          return;
        }
        const resCli = await runRustDeskCli(['unbind', target, '--json'], { ...cliOpts, timeoutMs: 12000 });
        sendJson(res, resCli.ok ? 200 : 400, {
          ok: resCli.ok,
          data: resCli.data,
          error: resCli.error,
        });
        return;
      }

      // POST /devices/exec (headless remote shell)
      if (method === 'POST' && pathname === '/devices/exec') {
        const body = await readJsonBody(req);
        const target = String(body.target || '').trim();
        const command = String(body.command || '').trim();
        const timeout = Math.min(Math.max(Number(body.timeout) || 30, 5), 120);
        if (!target || !command) {
          sendJson(res, 400, { ok: false, error: '请填写目标设备与执行命令' });
          return;
        }
        const args = ['exec', target, '--timeout', String(timeout), '--json'];
        if (body.relay) args.push('--relay');
        args.push('--', command);
        const resCli = await runRustDeskCli(args, {
          ...cliOpts,
          timeoutMs: (timeout + 10) * 1000,
        });
        sendJson(res, 200, {
          ok: resCli.ok,
          exitCode: resCli.exitCode,
          data: resCli.data,
          stdout: resCli.stdout,
          stderr: resCli.stderr,
          error: resCli.error,
        });
        return;
      }

      // Admin overview / logs / restart / users / devices
      if (method === 'GET' && pathname === '/admin/overview') {
        const [ov, users, devs] = await Promise.all([
          runRustDeskCli(['admin', 'overview', '--json'], { ...cliOpts, timeoutMs: 12000 }),
          runRustDeskCli(['admin', 'users', 'list', '--json'], { ...cliOpts, timeoutMs: 12000 }),
          runRustDeskCli(['admin', 'devices', '--json'], { ...cliOpts, timeoutMs: 12000 }),
        ]);
        sendJson(res, ov.ok ? 200 : 400, {
          ok: ov.ok,
          overview: ov.data,
          users: users.data?.users || [],
          devices: devs.data?.devices || [],
          error: ov.error,
        });
        return;
      }

      if (method === 'GET' && pathname === '/admin/logs') {
        const service = searchParams.get('service') === 'hbbr' ? 'hbbr' : 'hbbs';
        const lines = Math.min(Math.max(Number(searchParams.get('lines')) || 120, 20), 500);
        const q = (searchParams.get('q') || '').trim();
        const args = ['admin', 'logs', '--service', service, '--lines', String(lines), '--json'];
        if (q) args.push('--q', q);
        const resCli = await runRustDeskCli(args, { ...cliOpts, timeoutMs: 12000 });
        sendJson(res, resCli.ok ? 200 : 400, {
          ok: resCli.ok,
          service,
          lines: resCli.data?.lines || [],
          error: resCli.error,
        });
        return;
      }

      if (method === 'POST' && pathname === '/admin/restart') {
        const body = await readJsonBody(req);
        const target = ['hbbs', 'hbbr', 'all'].includes(body.target) ? body.target : 'all';
        const resCli = await runRustDeskCli(['admin', 'restart', target, '--json'], {
          ...cliOpts,
          timeoutMs: 20000,
        });
        sendJson(res, resCli.ok ? 200 : 400, { ok: resCli.ok, data: resCli.data, error: resCli.error });
        return;
      }

      if (method === 'POST' && pathname === '/admin/kick') {
        const body = await readJsonBody(req);
        const deviceId = String(body.deviceId || '').trim();
        if (!deviceId) {
          sendJson(res, 400, { ok: false, error: '缺少设备 ID' });
          return;
        }
        const resCli = await runRustDeskCli(['admin', 'kick', deviceId, '--json'], {
          ...cliOpts,
          timeoutMs: 12000,
        });
        sendJson(res, resCli.ok ? 200 : 400, { ok: resCli.ok, data: resCli.data, error: resCli.error });
        return;
      }

      // SSH remote server inspect / deploy / register (secrets passed via env only; supports optional wgqAuth injection)
      if (method === 'POST' && (pathname === '/ssh/inspect' || pathname === '/ssh/deploy' || pathname === '/ssh/register')) {
        const body = await readJsonBody(req);
        const subCmd = pathname.split('/').pop();
        let host = String(body.host || '').trim();
        let sshPort = String(Number(body.port) || 22);
        let sshUser = String(body.user || 'root').trim();
        let sshPassword = body.password ? String(body.password) : '';
        let sshKeyPath = body.keyPath ? String(body.keyPath).trim() : '';
        let sshPrivateKey = '';
        let sshPassphrase = body.passphrase ? String(body.passphrase) : '';
        let authSvc = null;

        const sshProfileId = String(body.sshProfileId || '').trim();
        if (sshProfileId) {
          authSvc = resolveWgqAuth();
          if (!authSvc || typeof authSvc.resolveSshHost !== 'function') {
            sendJson(res, 503, { ok: false, code: 'AUTH_UNAVAILABLE', error: '未检测到凭据中心插件 (@wgq/dsh-auth)' });
            return;
          }
          const resolvedSsh = await authSvc.resolveSshHost(sshProfileId, {
            consumer: '@wgq/dsh-rustdesk',
            purpose: `ssh.${subCmd}`,
            origin: 'ui',
          });
          host = String(resolvedSsh.host || '').trim();
          sshPort = String(Number(resolvedSsh.port) || 22);
          sshUser = String(resolvedSsh.user || 'root').trim() || 'root';
          sshPassword = resolvedSsh.password ? String(resolvedSsh.password) : '';
          sshKeyPath = resolvedSsh.keyPath ? String(resolvedSsh.keyPath).trim() : '';
          sshPrivateKey = resolvedSsh.privateKey ? String(resolvedSsh.privateKey) : '';
          sshPassphrase = resolvedSsh.passphrase ? String(resolvedSsh.passphrase) : '';
        }

        if (!host) {
          sendJson(res, 400, { ok: false, error: '请填写目标服务器 IP 或域名（或从凭据中心选择 SSH 主机）' });
          return;
        }

        const executeWithKeyPath = async (effectiveKeyPath) => {
          const args = ['server', subCmd, '--host', host, '--ssh-port', sshPort, '--user', sshUser, '--json'];
          const extraEnv = {};
          if (sshPassword) extraEnv.RUSTDESK_SSH_PASSWORD = sshPassword;
          if (effectiveKeyPath) args.push('--key-path', effectiveKeyPath);
          if (sshPassphrase) extraEnv.RUSTDESK_SSH_PASSPHRASE = sshPassphrase;

          if (subCmd === 'deploy') {
            if (body.apiPort) args.push('--api-port', String(Number(body.apiPort)));
            if (body.rdvPort) args.push('--rdv-port', String(Number(body.rdvPort)));
            if (body.relayPort) args.push('--relay-port', String(Number(body.relayPort)));
          }
          if (subCmd === 'register') {
            const account = String(body.account || '').trim();
            const role = body.role === 'admin' ? 'admin' : 'user';
            if (!account || !body.accountPassword) {
              return { validationError: '请填写要注册的账号与密码' };
            }
            args.push('--account', account, '--role', role);
            extraEnv.RUSTDESK_REGISTER_PASSWORD = String(body.accountPassword);
          }

          return runCliFn(args, {
            ...cliOpts,
            extraEnv,
            timeoutMs: subCmd === 'deploy' ? 180000 : 30000,
          });
        };

        const resCli = !sshKeyPath && sshPrivateKey && typeof authSvc?.withTempKeyFile === 'function'
          ? await authSvc.withTempKeyFile(sshPrivateKey, (tmpKeyPath) => executeWithKeyPath(tmpKeyPath))
          : await executeWithKeyPath(sshKeyPath);

        if (resCli?.validationError) {
          sendJson(res, 400, { ok: false, error: resCli.validationError });
          return;
        }

        sendJson(res, resCli.ok ? 200 : 400, {
          ok: resCli.ok,
          injectedFromAuthHub: Boolean(sshProfileId),
          data: resCli.data,
          error: resCli.error,
        });
        return;
      }

      sendJson(res, 404, { ok: false, error: `Unknown route: ${method} ${pathname}` });
    } catch (err) {
      const code = err && typeof err.statusCode === 'number' ? err.statusCode : 500;
      sendJson(res, code, { ok: false, error: err?.message || String(err) });
    }
  };
}
