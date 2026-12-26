import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { Readable } from 'node:stream';
import test from 'node:test';

import { apply as applyHost, name as pluginName } from '../index.js';
import { admitRequest } from '../lib/admission.js';
import { createRustDeskApiHandler } from '../lib/api-router.js';
import {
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
  getCandidateBinaries,
  isTrayAutostartEnabled,
  setTrayAutostart,
} from '../lib/platform.js';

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
  assert.ok(byId.android.downloadUrl.includes('wug7077-boop/wgq-rustdesk/releases/latest/download/remoteops-1.5.5-android-arm64.apk'));
  assert.ok(byId.linux.downloadUrl.includes('wug7077-boop/wgq-rustdesk/releases/latest/download/rustdesk-1.5.5-linux-amd64.deb'));
  assert.equal(byId.windows.downloadUrl, 'https://mirror.example/rustdesk-win.zip');
  assert.equal(typeof byId.android.localAvailable, 'boolean');
  assert.equal(typeof byId.linux.localAvailable, 'boolean');
  assert.equal(byId.android.localAvailable, Boolean(byId.android.localUrl));
  assert.equal(byId.linux.localAvailable, Boolean(byId.linux.localUrl));
});
