import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { Readable } from 'node:stream';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { apply as applyHost, name as pluginName } from '../index.js';
import { admitRequest } from '../lib/admission.js';
import { createRustDeskApiHandler } from '../lib/api-router.js';
import {
  DEFAULT_EASYTIER_ENDPOINT,
  normalizeDirectEndpoint,
  parseTomlOptions,
  readClientOptions,
  readPluginConfig,
  resolveRustDeskConfigDir,
  upsertTomlOptions,
  writeClientOptions,
  writePluginConfig,
} from '../lib/config-store.js';
import { getDownloadCatalog } from '../lib/downloads.js';
import {
  probeEtdeckForwards,
  resolveEasyTierDirectForDevice,
} from '../lib/easytier-bridge.js';
import { isValidDebFile, validateDownloadUrl } from '../lib/installer.js';
import {
  getCandidateBinaries,
  isPortListeningLinux,
  isTrayAutostartEnabled,
  setTrayAutostart,
} from '../lib/platform.js';
import {
  clearSharedDesktopAuthFiles,
  loginSharedSession,
  normalizeApiUrl,
  readSharedDesktopAuthFiles,
  writeSharedDesktopAuthFiles,
} from '../lib/shared-auth.js';

const PLUGIN_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function makeMockRes() {
  let status = 200;
  let headers = {};
  const chunks = [];
  let finished = false;
  return {
    get headersSent() { return finished; },
    writeHead(code, hdrs) {
      status = code;
      headers = { ...hdrs };
    },
    end(chunk) {
      if (chunk) chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(String(chunk)));
      finished = true;
    },
    json() {
      return JSON.parse(Buffer.concat(chunks).toString('utf8'));
    },
    get status() { return status; },
    get headers() { return headers; },
  };
}

function makeMockReq(method, url, body = null, headers = {}) {
  const payload = body !== null ? JSON.stringify(body) : '';
  const stream = Readable.from(payload ? [Buffer.from(payload)] : []);
  stream.method = method;
  stream.url = url;
  stream.headers = headers;
  return stream;
}

test('host apply() is strictly zero-boot-cost (< 10ms) and disposes cleanly without touching OS daemons', () => {
  assert.equal(pluginName, '@wgq/dsh-rustdesk');
  let registeredRoute = null;
  let unregistered = false;
  let effectCleanup = null;

  const mockWebServer = {
    register(route) {
      registeredRoute = route;
      return () => { unregistered = true; };
    },
  };

  const mockCtx = {
    get(key) {
      return key === 'webServer' ? mockWebServer : undefined;
    },
    inject(deps, cb) {
      if (deps.includes('webServer')) {
        cb({
          get: (k) => (k === 'webServer' ? mockWebServer : undefined),
          effect(fn) {
            effectCleanup = fn();
          },
        });
      }
    },
  };

  const t0 = performance.now();
  applyHost(mockCtx);
  const elapsedMs = performance.now() - t0;

  assert.ok(elapsedMs < 10, `apply() should be < 10ms, got ${elapsedMs.toFixed(2)}ms`);
  assert.equal(registeredRoute?.kind, 'prefix');
  assert.equal(registeredRoute?.path, '/rustdesk/api');
  assert.equal(registeredRoute?.auth, 'required');
  assert.equal(typeof registeredRoute?.handler, 'function');

  // Dispose only unregisters route
  effectCleanup();
  assert.equal(unregistered, true);
});

test('API router enforces fail-closed DSH admission (503 / 401 / 403 / 200)', async () => {
  // 1. No connection service -> 503
  {
    const handler = createRustDeskApiHandler({});
    const res = makeMockRes();
    await handler(makeMockReq('GET', '/rustdesk/api/health'), res);
    assert.equal(res.status, 503);
    assert.equal(res.json().error, 'admission-unavailable');
  }

  // 2. Rejected 401
  {
    const ctx = { get: (k) => (k === 'connection' ? { admit: () => ({ rejection: 401 }) } : undefined) };
    const handler = createRustDeskApiHandler(ctx);
    const res = makeMockRes();
    await handler(makeMockReq('GET', '/rustdesk/api/health'), res);
    assert.equal(res.status, 401);
  }

  // 3. Admitted operator (DSH 0.2.x ctx.connection.admit) -> 200 health + downloads
  {
    const ctx = { get: (k) => (k === 'connection' ? { admit: () => ({ peer: { id: 'owner' } }) } : undefined) };
    const handler = createRustDeskApiHandler(ctx);

    const resHealth = makeMockRes();
    await handler(makeMockReq('GET', '/rustdesk/api/health'), resHealth);
    assert.equal(resHealth.status, 200);
    assert.equal(resHealth.json().decoupled, true);

    const resDl = makeMockRes();
    await handler(makeMockReq('GET', '/rustdesk/api/downloads'), resDl);
    assert.equal(resDl.status, 200);
    const ids = resDl.json().items.map((x) => x.id);
    assert.deepEqual(ids, ['android', 'linux', 'windows']);
  }

  // 4. Admitted operator (DSH 0.3.x webServer auth:'required' passes PeerScope as 3rd arg) -> 200
  {
    const handler = createRustDeskApiHandler({});
    const resHealth = makeMockRes();
    await handler(makeMockReq('GET', '/rustdesk/api/health'), resHealth, { id: 'peer-03' });
    assert.equal(resHealth.status, 200);
    assert.equal(resHealth.json().decoupled, true);
  }

  assert.equal(admitRequest(null, {}).unavailable, true);
});

test('cross-platform config paths, binary candidates, and tray autostart work for Linux & Windows', () => {
  const linuxDir = resolveRustDeskConfigDir({
    platform: 'linux',
    env: { XDG_CONFIG_HOME: '/home/u/.config' },
    homedir: '/home/u',
  });
  assert.equal(linuxDir, '/home/u/.config/rustdesk');

  const winDir = resolveRustDeskConfigDir({
    platform: 'win32',
    env: { APPDATA: 'C:\\Users\\u\\AppData\\Roaming' },
    homedir: 'C:\\Users\\u',
  });
  assert.ok(winDir.includes('RustDesk') && winDir.endsWith('config'));

  const winBins = getCandidateBinaries({
    platform: 'win32',
    env: { ProgramFiles: 'C:\\Program Files', LOCALAPPDATA: 'C:\\Users\\u\\AppData\\Local' },
  });
  assert.ok(winBins.some((b) => b.toLowerCase().endsWith('rustdesk.exe')));

  const tmp = mkdtempSync(path.join(os.tmpdir(), 'wgq-rd-test-'));
  try {
    // Linux autostart .desktop
    const resL = setTrayAutostart(true, '/usr/bin/rustdesk', {
      platform: 'linux',
      env: { XDG_CONFIG_HOME: tmp },
      homedir: tmp,
    });
    assert.equal(resL.enabled, true);
    assert.ok(readFileSync(resL.path, 'utf8').includes('--tray'));
    assert.equal(isTrayAutostartEnabled({ platform: 'linux', env: { XDG_CONFIG_HOME: tmp }, homedir: tmp }), true);
    setTrayAutostart(false, '/usr/bin/rustdesk', { platform: 'linux', env: { XDG_CONFIG_HOME: tmp }, homedir: tmp });
    assert.equal(isTrayAutostartEnabled({ platform: 'linux', env: { XDG_CONFIG_HOME: tmp }, homedir: tmp }), false);

    // Windows autostart .vbs
    const resW = setTrayAutostart(true, 'C:\\Program Files\\RustDesk\\rustdesk.exe', {
      platform: 'win32',
      env: { APPDATA: tmp },
      homedir: tmp,
    });
    assert.equal(resW.enabled, true);
    assert.ok(readFileSync(resW.path, 'utf8').includes('--tray'));
    setTrayAutostart(false, '', { platform: 'win32', env: { APPDATA: tmp }, homedir: tmp });
    assert.equal(isTrayAutostartEnabled({ platform: 'win32', env: { APPDATA: tmp }, homedir: tmp }), false);
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('TOML options update preserves unrelated sections and round-trips cleanly', () => {
  const original = [
    "id = '123456789'",
    '',
    '[options]',
    "theme = 'dark'",
    "enable-bypass-tun = 'N'",
    '',
    '[other]',
    "keep = 'yes'",
    '',
  ].join('\n');

  const updated = upsertTomlOptions(original, {
    'enable-bypass-tun': 'Y',
    'enable-webrtc': 'Y',
  });
  assert.ok(updated.includes("id = '123456789'"));
  assert.ok(updated.includes("keep = 'yes'"));
  const parsed = parseTomlOptions(updated);
  assert.equal(parsed.theme, 'dark');
  assert.equal(parsed['enable-bypass-tun'], 'Y');
  assert.equal(parsed['enable-webrtc'], 'Y');

  const tmp = mkdtempSync(path.join(os.tmpdir(), 'wgq-rd-cfg-'));
  try {
    writeClientOptions({ 'enable-bypass-tun': false, 'enable-udp-punch': true }, { env: { RUSTDESK_CONFIG_DIR: tmp } });
    const readBack = readClientOptions({ env: { RUSTDESK_CONFIG_DIR: tmp } });
    assert.equal(readBack.options['enable-bypass-tun'], false);
    assert.equal(readBack.options['enable-udp-punch'], true);

    const cfgPath = path.join(tmp, 'plugin.json');
    writePluginConfig({ downloads: { android: 'https://example.com/app.apk' } }, { env: { DSH_RUSTDESK_CONFIG: cfgPath } });
    const plug = readPluginConfig({ env: { DSH_RUSTDESK_CONFIG: cfgPath } });
    assert.equal(plug.downloads.android, 'https://example.com/app.apk');
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('download catalog exposes Android, Linux, and Windows URLs with override support', async () => {
  const catalog = await getDownloadCatalog({
    releaseRepo: 'wug7077-boop/wgq-rustdesk',
    releaseTag: 'latest',
    downloads: { windows: 'https://mirror.example/rustdesk-win.zip' },
  });
  assert.equal(catalog.items.length, 3);
  const byId = Object.fromEntries(catalog.items.map((x) => [x.id, x]));
  assert.ok(byId.android.downloadUrl.includes('wug7077-boop/wgq-rustdesk/releases/latest/download/remoteops-1.5.6-android-arm64.apk'));
  assert.ok(byId.linux.downloadUrl.includes('wug7077-boop/wgq-rustdesk/releases/latest/download/rustdesk-1.5.6-linux-amd64.deb'));
  assert.equal(byId.windows.downloadUrl, 'https://mirror.example/rustdesk-win.zip');
  assert.equal(typeof byId.android.localAvailable, 'boolean');
  assert.equal(typeof byId.linux.localAvailable, 'boolean');
  assert.equal(byId.android.localAvailable, Boolean(byId.android.localUrl));
  assert.equal(byId.linux.localAvailable, Boolean(byId.linux.localUrl));
});

test('plugin manifest exposes Chinese metadata, icon, and omits top-level README above config', () => {
  const pkg = JSON.parse(readFileSync(path.join(PLUGIN_DIR, 'package.json'), 'utf8'));
  const zh = JSON.parse(readFileSync(path.join(PLUGIN_DIR, 'locale', 'zh.json'), 'utf8'));
  const en = JSON.parse(readFileSync(path.join(PLUGIN_DIR, 'locale', 'en.json'), 'utf8'));

  assert.equal(pkg.exports['./locale/*.json'], './locale/*.json');
  assert.equal(pkg.exports['./icon'], './icon.svg');
  assert.ok(/[\u4e00-\u9fff]/.test(zh.meta.title), 'zh meta.title should contain Chinese');
  assert.equal(zh.meta.detail, undefined, 'meta.detail should stay unset so intro does not sit above config');
  assert.ok(en.meta.title);
  assert.equal(existsSync(path.join(PLUGIN_DIR, 'icon.svg')), true);
  assert.equal(existsSync(path.join(PLUGIN_DIR, 'README.md')), false, 'README.md must not sit inside dsh-plugin/ above config');
});

test('shared desktop auth reads/writes/clears TOML cleanly and supports direct DSH login fallback', async () => {
  assert.equal(normalizeApiUrl('192.168.1.10'), 'http://192.168.1.10:21114');
  assert.equal(normalizeApiUrl('https://rd.example.com/'), 'https://rd.example.com');

  const tmp = mkdtempSync(path.join(os.tmpdir(), 'wgq-rd-shared-auth-'));
  try {
    const configOpts = { env: { RUSTDESK_CONFIG_DIR: tmp } };
    writeSharedDesktopAuthFiles({
      apiUrl: 'http://192.168.1.10:21114',
      rdvServer: '192.168.1.10:21116',
      relayServer: '192.168.1.10:21117',
      internalKey: 'internal-pub-key',
      accessToken: 'jwt-secret-token',
      username: 'alice',
      isAdmin: true,
    }, configOpts);

    const readBack = readSharedDesktopAuthFiles(configOpts);
    assert.equal(readBack.username, 'alice');
    assert.equal(readBack.isAdmin, true);
    assert.equal(readBack.server, 'http://192.168.1.10:21114');
    assert.equal(readBack.token, 'jwt-secret-token');

    clearSharedDesktopAuthFiles(configOpts);
    const afterClear = readSharedDesktopAuthFiles(configOpts);
    assert.equal(afterClear.token, '');
    assert.equal(afterClear.username, '');

    // Direct DSH login fallback when CLI binary is absent
    const mockFetch = async () => ({
      ok: true,
      status: 200,
      text: async () => JSON.stringify({
        access_token: 'tok-from-dsh',
        user: { name: 'bob', display_name: 'Bob', is_admin: false },
        server_config: {
          key: 'hidden-key',
          ports: { api_port: 21114, rendezvous_port: 21116, relay_port: 21117 },
        },
      }),
    });
    const loginRes = await loginSharedSession({
      server: '192.168.1.20',
      username: 'bob',
      password: 'secret',
      runCliImpl: async () => ({ ok: false, exitCode: 127, error: 'not installed' }),
      configOpts,
      fetchImpl: mockFetch,
    });
    assert.equal(loginRes.ok, true);
    assert.equal(loginRes.mode, 'direct-shared-config');
    assert.equal(loginRes.sharedWithDesktop, true);
    assert.equal(loginRes.data.key, undefined);
    assert.equal(readSharedDesktopAuthFiles(configOpts).username, 'bob');
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('installer validates download URLs and Debian package magic header', () => {
  assert.equal(validateDownloadUrl('https://github.com/wug7077-boop/wgq-rustdesk/releases/latest/download/a.deb') !== null, true);
  assert.equal(validateDownloadUrl('file:///etc/passwd'), null);
  assert.equal(validateDownloadUrl('javascript:alert(1)'), null);

  const tmp = mkdtempSync(path.join(os.tmpdir(), 'wgq-rd-deb-'));
  try {
    const validDeb = path.join(tmp, 'good.deb');
    const badDeb = path.join(tmp, 'bad.deb');
    writeFileSync(validDeb, Buffer.concat([Buffer.from('!<arch>\n'), Buffer.alloc(2048, 0x20)]));
    writeFileSync(badDeb, '<html>404 Not Found</html>');
    assert.equal(isValidDebFile(validDeb), true);
    assert.equal(isValidDebFile(badDeb), false);
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('optional wgqAuth service integration: works decoupled when absent and injects SSH/account when unlocked', async () => {
  // 1. Without wgqAuth -> sshProfileId returns 503 cleanly, manual mode unaffected
  {
    const handler = createRustDeskApiHandler({});
    const res = makeMockRes();
    await handler(
      makeMockReq('POST', '/rustdesk/api/ssh/inspect', { sshProfileId: 'ssh-1' }),
      res,
      { id: 'peer-1' },
    );
    assert.equal(res.status, 503);
    assert.equal(res.json().code, 'AUTH_UNAVAILABLE');
  }

  // 2. With unlocked wgqAuth -> injects SSH credentials via env + temp key file, and account credentials into login
  const capturedCli = [];
  const capturedLogins = [];
  let tempKeyCleaned = false;

  const mockAuth = {
    version: 1,
    getStatus: () => ({ version: 1, state: 'unlocked', unlocked: true, expiresAt: Date.now() + 60000 }),
    listSshHosts: () => [
      { id: 's1', name: 'Prod Cloud', host: '203.0.113.10', port: 2222, user: 'ubuntu', authMethods: ['key'], isDefault: true },
      { id: 's2', name: 'Backup Cloud', host: '203.0.113.20', port: 22, user: 'root', authMethods: ['password'], isDefault: false },
    ],
    listAccounts: () => [
      { id: 'a1', name: 'RD Main', service: 'rustdesk', endpoint: 'http://203.0.113.10:21114', username: 'admin', matchTier: 'exact-service' },
      { id: 'a2', name: 'Generic Ops', service: 'generic', endpoint: 'http://203.0.113.20:21114', username: 'ops', matchTier: 'generic-compatible' },
    ],
    resolveSshHost: async (id, meta) => {
      assert.equal(meta.consumer, '@wgq/dsh-rustdesk');
      assert.equal(meta.origin, 'ui');
      return {
        id,
        host: '203.0.113.10',
        port: 2222,
        user: 'ubuntu',
        privateKey: '-----BEGIN TEST KEY-----\nSECRET\n-----END TEST KEY-----',
        passphrase: 'key-pass-secret',
      };
    },
    resolveAccount: async (id, meta) => {
      assert.equal(meta.consumer, '@wgq/dsh-rustdesk');
      return {
        id,
        service: 'generic',
        endpoint: 'http://203.0.113.20:21114',
        username: 'ops',
        password: 'acc-pass-secret',
      };
    },
    withTempKeyFile: async (_pem, fn) => {
      const fakePath = '/tmp/mock-ephemeral-key';
      try {
        return await fn(fakePath);
      } finally {
        tempKeyCleaned = true;
      }
    },
  };

  const mockCtx = { get: (k) => (k === 'wgqAuth' ? mockAuth : undefined) };
  const handler = createRustDeskApiHandler(mockCtx, {
    runRustDeskCli: async (args, opts) => {
      capturedCli.push({ args, extraEnv: opts.extraEnv });
      return { ok: true, data: { deployed: true }, error: null };
    },
    loginSharedSession: async (params) => {
      capturedLogins.push(params);
      return { ok: true, mode: 'cli-ipc', sharedWithDesktop: true, data: { ok: true }, error: null };
    },
  });

  // SSH deploy with sshProfileId
  const resSsh = makeMockRes();
  await handler(
    makeMockReq('POST', '/rustdesk/api/ssh/deploy', { sshProfileId: 's1' }),
    resSsh,
    { id: 'peer-1' },
  );
  assert.equal(resSsh.status, 200);
  assert.equal(resSsh.json().injectedFromAuthHub, true);
  assert.equal(tempKeyCleaned, true);
  assert.equal(capturedCli.length, 1);
  assert.ok(capturedCli[0].args.includes('--host') && capturedCli[0].args.includes('203.0.113.10'));
  assert.ok(capturedCli[0].args.includes('--key-path') && capturedCli[0].args.includes('/tmp/mock-ephemeral-key'));
  assert.equal(capturedCli[0].extraEnv.RUSTDESK_SSH_PASSPHRASE, 'key-pass-secret');
  assert.equal(JSON.stringify(capturedCli[0].args).includes('key-pass-secret'), false);

  // Account login with generic compatible accountProfileId
  const resLogin = makeMockRes();
  await handler(
    makeMockReq('POST', '/rustdesk/api/auth/login', { accountProfileId: 'a2' }),
    resLogin,
    { id: 'peer-1' },
  );
  assert.equal(resLogin.status, 200);
  assert.equal(resLogin.json().injectedFromAuthHub, true);
  assert.equal(capturedLogins.length, 1);
  assert.equal(capturedLogins[0].server, 'http://203.0.113.20:21114');
  assert.equal(capturedLogins[0].username, 'ops');
  assert.equal(capturedLogins[0].password, 'acc-pass-secret');
});

test('EasyTier direct-connect linkage: default 127.0.0.1:22118, editable ip:port, etdeck probe, and GUI direct launch', async () => {
  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'rd-et-link-'));
  const prevCfgEnv = process.env.DSH_RUSTDESK_CONFIG;
  process.env.DSH_RUSTDESK_CONFIG = path.join(tmpDir, 'rustdesk-plugin.json');

  try {
    // 1. Default config & endpoint validation
    const cfg0 = readPluginConfig();
    assert.equal(cfg0.easytier.enabled, true);
    assert.equal(cfg0.easytier.defaultEndpoint, DEFAULT_EASYTIER_ENDPOINT);
    assert.equal(cfg0.easytier.defaultEndpoint, '127.0.0.1:22118');
    assert.equal(normalizeDirectEndpoint('127.0.0.1:22118'), '127.0.0.1:22118');
    assert.equal(normalizeDirectEndpoint('10.144.144.10:21118'), '10.144.144.10:21118');
    assert.equal(normalizeDirectEndpoint('[::1]:22118'), '[::1]:22118');
    assert.equal(normalizeDirectEndpoint('--evil'), '');
    assert.equal(normalizeDirectEndpoint('127.0.0.1:99999'), '');
    assert.equal(normalizeDirectEndpoint('127.0.0.1:22118; rm -rf /'), '');

    // 2. probeEtdeckForwards converts 0.0.0.0 bind to 127.0.0.1, sends X-Etdeck-Token on loopback only, and flags active RustDesk forwards
    const etHome = path.join(tmpDir, 'etdeck-home');
    mkdirSync(etHome, { recursive: true });
    writeFileSync(path.join(etHome, 'api.token'), 'et-secret-token-123\n', 'utf8');
    let capturedLoopbackHeaders = null;
    const etSnap = await probeEtdeckForwards('http://127.0.0.1:18510', {
      env: { ETDECK_HOME: etHome },
      fetchJson: async (_url, _timeout, headers) => {
        capturedLoopbackHeaders = headers;
        return {
          ok: true,
          data: {
            items: [
              {
                server: {
                  id: 'srv_1',
                  name: 'aliyun',
                  networkName: 'wgq-mesh',
                  localAutoRestoreForwards: true,
                  localPortForwards: [
                    { proto: 'tcp', bindAddr: '0.0.0.0:22118', dstAddr: '10.144.144.11:21118', comment: 'rustdesk-admin-wuguoqiang-RedmiBook' },
                    { proto: 'tcp', bindAddr: '127.0.0.1:22119', dstAddr: '10.144.144.10:21118', comment: 'rustdesk-admin-wuguoqiang-B860M-GAMING' },
                  ],
                },
                runner: { running: true },
              },
            ],
          },
        };
      },
    });
    assert.equal(capturedLoopbackHeaders['X-Etdeck-Token'], 'et-secret-token-123');
    assert.equal(etSnap.available, true);
    assert.equal(etSnap.forwards.length, 2);
    assert.equal(etSnap.forwards[0].connectAddr, '127.0.0.1:22118');
    assert.equal(etSnap.forwards[0].active, true);
    assert.equal(etSnap.forwards[0].isRustDesk, true);
    assert.equal(JSON.stringify(etSnap).includes('et-secret-token-123'), false, 'token must never leak into snapshot');

    // Never send local api.token to non-loopback remote URLs
    let capturedRemoteHeaders = null;
    await probeEtdeckForwards('https://etdeck.example.com:18510', {
      env: { ETDECK_HOME: etHome },
      fetchJson: async (_url, _timeout, headers) => {
        capturedRemoteHeaders = headers;
        return { ok: true, data: { items: [] } };
      },
    });
    assert.equal(capturedRemoteHeaders['X-Etdeck-Token'], undefined);

    // 3. Auto-match device by hostname (exact & truncated `rustdesk-<user>-<host>`), without cross-matching
    const autoMatch = resolveEasyTierDirectForDevice(
      { device_id: '111222333', hostname: 'wuguoqiang-RedmiBook' },
      cfg0.easytier,
      etSnap,
    );
    assert.equal(autoMatch.active, true);
    assert.equal(autoMatch.endpoint, '127.0.0.1:22118');
    assert.equal(autoMatch.source, 'etdeck-auto');

    const truncatedMatch = resolveEasyTierDirectForDevice(
      { device_id: '444555666', hostname: 'wuguoqiang-B860M-GAMING-WIFI6' },
      cfg0.easytier,
      etSnap,
    );
    assert.equal(truncatedMatch.active, true);
    assert.equal(truncatedMatch.endpoint, '127.0.0.1:22119');
    assert.equal(truncatedMatch.source, 'etdeck-auto');

    const noCrossMatch = resolveEasyTierDirectForDevice(
      { device_id: '777888999', hostname: 'wuguoqiang-OtherPC' },
      cfg0.easytier,
      etSnap,
    );
    assert.equal(noCrossMatch.active, false);
    assert.equal(noCrossMatch.source, 'none');

    // 4. Router: PUT /easytier/config updates defaultEndpoint + per-device override, POST /devices/connect launches direct GUI
    const launchedDirect = [];
    const handler = createRustDeskApiHandler(
      {},
      {
        admitRequest: () => ({ ok: true }),
        probeEtdeckForwards: async () => etSnap,
        launchDirectConnection: async (endpoint, mode) => {
          launchedDirect.push({ endpoint, mode });
          return { ok: true, data: { via: 'easytier', endpoint, mode, pid: 4242 } };
        },
      },
    );

    const resCfg = makeMockRes();
    await handler(
      makeMockReq('PUT', '/rustdesk/api/easytier/config', {
        defaultEndpoint: '127.0.0.1:22119',
        deviceId: '111222333',
        endpoint: '10.144.144.11:21118',
      }),
      resCfg,
      { id: 'peer-1' },
    );
    assert.equal(resCfg.status, 200);
    assert.equal(resCfg.json().easytier.defaultEndpoint, '127.0.0.1:22119');
    assert.equal(resCfg.json().easytier.deviceOverrides['111222333'], '10.144.144.11:21118');

    const resBad = makeMockRes();
    await handler(
      makeMockReq('POST', '/rustdesk/api/devices/connect', { directEndpoint: '--bad-arg', mode: 'desktop' }),
      resBad,
      { id: 'peer-1' },
    );
    assert.equal(resBad.status, 400);

    const resConn = makeMockRes();
    await handler(
      makeMockReq('POST', '/rustdesk/api/devices/connect', { directEndpoint: '127.0.0.1:22118', mode: 'desktop' }),
      resConn,
      { id: 'peer-1' },
    );
    assert.equal(resConn.status, 200);
    assert.equal(resConn.json().data.via, 'easytier');
    assert.deepEqual(launchedDirect, [{ endpoint: '127.0.0.1:22118', mode: 'desktop' }]);

    // 5. Strategy round-trip: override -> __off__ -> empty string restores auto
    const resOff = makeMockRes();
    await handler(
      makeMockReq('PUT', '/rustdesk/api/easytier/config', { deviceId: '111222333', endpoint: '__off__' }),
      resOff,
      { id: 'peer-1' },
    );
    assert.equal(resOff.status, 200);
    assert.equal(resOff.json().easytier.deviceOverrides['111222333'], '__off__');

    const resAuto = makeMockRes();
    await handler(
      makeMockReq('PUT', '/rustdesk/api/easytier/config', { deviceId: '111222333', endpoint: '' }),
      resAuto,
      { id: 'peer-1' },
    );
    assert.equal(resAuto.status, 200);
    assert.equal(resAuto.json().easytier.deviceOverrides['111222333'], undefined);
  } finally {
    if (prevCfgEnv === undefined) delete process.env.DSH_RUSTDESK_CONFIG;
    else process.env.DSH_RUSTDESK_CONFIG = prevCfgEnv;
    rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('direct-server option persists in RustDesk2.toml, rustdeskForwards filters out SSH/runtime, and client.js has no duplicate EasyTier blocks', async () => {
  const tmpDir = mkdtempSync(path.join(os.tmpdir(), 'rd-et-redesign-'));
  const prevCfgEnv = process.env.DSH_RUSTDESK_CONFIG;
  process.env.DSH_RUSTDESK_CONFIG = path.join(tmpDir, 'rustdesk-plugin.json');

  try {
    // 1. direct-server writes to RustDesk2.toml (preserving other keys) and defaults false
    const rdDir = path.join(tmpDir, 'rd-cfg');
    mkdirSync(rdDir, { recursive: true });
    writeFileSync(
      path.join(rdDir, 'RustDesk2.toml'),
      "rendezvous_server = '120.24.179.52'\n\n[options]\ncustom-rendezvous-server = '120.24.179.52'\n",
      'utf8',
    );
    assert.equal(readClientOptions({ env: { RUSTDESK_CONFIG_DIR: rdDir } }).options['direct-server'], false);
    const updated = writeClientOptions(
      { 'direct-server': true, 'enable-udp-punch': true },
      { env: { RUSTDESK_CONFIG_DIR: rdDir } },
    );
    assert.equal(updated.options['direct-server'], true);
    assert.equal(updated.options['enable-udp-punch'], true);
    const globalToml = readFileSync(path.join(rdDir, 'RustDesk2.toml'), 'utf8');
    const localToml = readFileSync(path.join(rdDir, 'RustDesk_local.toml'), 'utf8');
    assert.ok(globalToml.includes("direct-server = 'Y'"));
    assert.ok(globalToml.includes("custom-rendezvous-server = '120.24.179.52'"));
    assert.equal(localToml.includes('direct-server'), false, 'direct-server must stay in RustDesk2.toml only');

    // 2. API router filters rustdeskForwards to isRustDesk only (excludes SSH :22 and runtime :6768)
    const mixedSnap = {
      available: true,
      etdeckUrl: 'http://127.0.0.1:18510',
      error: '',
      forwards: [
        { proto: 'tcp', bindAddr: '127.0.0.1:22118', connectAddr: '127.0.0.1:22118', dstAddr: '10.144.144.11:21118', dstPort: '21118', comment: 'rustdesk-RedmiBook', active: true, isRustDesk: true },
        { proto: 'tcp', bindAddr: '127.0.0.1:22011', connectAddr: '127.0.0.1:22011', dstAddr: '10.144.144.11:22', dstPort: '22', comment: 'orca-redmibook-ssh', active: true, isRustDesk: false },
        { proto: 'tcp', bindAddr: '127.0.0.1:16768', connectAddr: '127.0.0.1:16768', dstAddr: '10.144.144.11:6768', dstPort: '6768', comment: 'orca-redmibook-runtime', active: true, isRustDesk: false },
      ],
    };
    const handler = createRustDeskApiHandler(
      {},
      {
        admitRequest: () => ({ ok: true }),
        probeEtdeckForwards: async () => mixedSnap,
      },
    );
    const resCfg = makeMockRes();
    await handler(
      makeMockReq('PUT', '/rustdesk/api/easytier/config', { enabled: true }),
      resCfg,
      { id: 'peer-1' },
    );
    assert.equal(resCfg.status, 200);
    assert.equal(resCfg.json().easytier.forwards.length, 3);
    assert.equal(resCfg.json().easytier.rustdeskForwards.length, 1);
    assert.equal(resCfg.json().easytier.rustdeskForwards[0].connectAddr, '127.0.0.1:22118');
    assert.equal(resCfg.json().easytier.activeRustdeskCount, 1);

    // 3. Static UI regression guards on dsh-plugin/client.js
    const clientSrc = readFileSync(path.join(PLUGIN_DIR, 'client.js'), 'utf8');
    assert.equal(clientSrc.includes('rd-modal-backdrop'), false, 'strategy modal must use defined rd-modal-mask');
    assert.equal(clientSrc.includes('EasyTier 内网直连联动'), false, 'duplicate EasyTier card must not exist in downloads tab');
    const dlStart = clientSrc.indexOf("tab === 'downloads'");
    const deployStart = clientSrc.indexOf("tab === 'deploy'");
    assert.ok(dlStart > 0 && deployStart > dlStart);
    const dlSlice = clientSrc.slice(dlStart, deployStart);
    assert.equal(dlSlice.includes('easytier'), false, 'downloads tab must not render EasyTier controls');

    // 4. Passive /proc/net/tcp6 listener detection works for port 21118 (0x527E, state 0A)
    const mockProc = path.join(tmpDir, 'mock_tcp6');
    writeFileSync(
      mockProc,
      '  sl  local_address                         remote_address                        st\n'
      + '   4: 00000000000000000000000000000000:527E 00000000000000000000000000000000:0000 0A 00000000:00000000\n',
      'utf8',
    );
    assert.equal(isPortListeningLinux(21118, [mockProc]), true);
    assert.equal(isPortListeningLinux(21119, [mockProc]), false);
  } finally {
    if (prevCfgEnv === undefined) delete process.env.DSH_RUSTDESK_CONFIG;
    else process.env.DSH_RUSTDESK_CONFIG = prevCfgEnv;
    rmSync(tmpDir, { recursive: true, force: true });
  }
});
