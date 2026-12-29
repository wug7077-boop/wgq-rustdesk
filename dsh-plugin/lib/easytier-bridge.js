/**
 * Optional, strictly-lazy local `etdeck` (wgq-easytier) discovery & direct-connect helper.
 * - Zero boot cost: NEVER called during plugin apply() / boot.
 * - Fails silently when `etdeck` is not installed or not running; never breaks RustDesk.
 */
import { existsSync, readFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import os from 'node:os';
import path from 'node:path';
import {
  DEFAULT_EASYTIER_ENDPOINT,
  DEFAULT_ETDECK_URL,
  normalizeDirectEndpoint,
} from './config-store.js';

function isLoopbackHost(hostname) {
  const h = String(hostname || '').trim().toLowerCase().replace(/^\[|\]$/g, '');
  return h === '127.0.0.1' || h === 'localhost' || h === '::1';
}

export function readLocalEtdeckToken({ env = process.env, homedir = os.homedir() } = {}) {
  const envToken = String(env?.ETDECK_API_TOKEN || '').trim();
  if (envToken) return envToken;
  try {
    const etHome = String(env?.ETDECK_HOME || '').trim() || path.join(homedir, '.etdeck');
    const tokenPath = path.join(etHome, 'api.token');
    if (!existsSync(tokenPath)) return '';
    return readFileSync(tokenPath, 'utf8').trim();
  } catch {
    return '';
  }
}

function httpGetJson(rawUrl, timeoutMs = 1500, extraHeaders = {}) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(rawUrl);
    } catch (err) {
      reject(err);
      return;
    }
    const transport = parsed.protocol === 'https:' ? https : http;
    const req = transport.request(
      {
        hostname: parsed.hostname,
        port: Number(parsed.port || (parsed.protocol === 'https:' ? 443 : 80)),
        path: `${parsed.pathname}${parsed.search}`,
        method: 'GET',
        timeout: timeoutMs,
        headers: { Accept: 'application/json', ...extraHeaders },
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          if ((res.statusCode || 500) >= 400) {
            reject(new Error(`HTTP ${res.statusCode}`));
            return;
          }
          try {
            resolve(JSON.parse(text));
          } catch (err) {
            reject(err);
          }
        });
      },
    );
    req.on('error', reject);
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.end();
  });
}

function splitHostPort(addr) {
  const s = String(addr || '').trim();
  const idx = s.lastIndexOf(':');
  if (idx <= 0) return { host: s, port: '' };
  return { host: s.slice(0, idx), port: s.slice(idx + 1) };
}

function normalizeLabel(s) {
  return String(s || '').toLowerCase().replace(/[^a-z0-9]+/g, '');
}

function tokenizeLabel(s) {
  return String(s || '').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
}

function commentMatchesHostname(comment, hostname) {
  const normHost = normalizeLabel(hostname);
  const normComment = normalizeLabel(comment);
  if (!normHost || normHost.length < 3 || !normComment) return false;
  if (normComment.includes(normHost)) return true;

  const stripped = normComment.replace(/^rustdesk/, '');
  if (stripped.length >= 3 && normHost.includes(stripped)) return true;

  // Handle `rustdesk-<account>-<possibly-truncated-hostname>` comments such as
  // `rustdesk-admin-wuguoqiang-B860M-GAMING` matching `wuguoqiang-B860M-GAMING-WIFI6`.
  const hostTokens = tokenizeLabel(hostname);
  const commentTokens = tokenizeLabel(comment);
  if (hostTokens.length === 0 || commentTokens.length === 0) return false;
  let body = commentTokens[0] === 'rustdesk' ? commentTokens.slice(1) : commentTokens.slice();
  if (body.length > 1 && body[0] !== hostTokens[0]) {
    const startIdx = body.indexOf(hostTokens[0]);
    if (startIdx > 0 && startIdx <= 2) {
      body = body.slice(startIdx);
    }
  }
  const bodyNorm = body.join('');
  if (bodyNorm.length >= 6 && (normHost.startsWith(bodyNorm) || bodyNorm.startsWith(normHost))) {
    return true;
  }
  return false;
}

/**
 * Probe local `etdeck serve` for configured/active port-forward rules.
 */
export async function probeEtdeckForwards(
  etdeckUrl = DEFAULT_ETDECK_URL,
  { fetchJson = httpGetJson, timeoutMs = 1500, env = process.env, homedir = os.homedir(), apiToken } = {},
) {
  const base = String(etdeckUrl || DEFAULT_ETDECK_URL).trim().replace(/\/+$/, '');
  if (!/^https?:\/\//i.test(base)) {
    return { available: false, etdeckUrl: base, forwards: [], error: 'etdeckUrl 无效' };
  }
  try {
    const parsedBase = new URL(base);
    const headers = {};
    if (isLoopbackHost(parsedBase.hostname)) {
      const token = apiToken !== undefined
        ? String(apiToken || '').trim()
        : readLocalEtdeckToken({ env, homedir });
      if (token) {
        headers['X-Etdeck-Token'] = token;
      }
    }
    const payload = await fetchJson(`${base}/api/v1/servers`, timeoutMs, headers);
    const items = Array.isArray(payload?.data?.items) ? payload.data.items : [];
    const forwards = [];
    for (const item of items) {
      const srv = item?.server || {};
      const run = item?.runner || {};
      const autoRestore = srv.localAutoRestoreForwards !== false;
      const running = Boolean(run.running);
      const rules = Array.isArray(srv.localPortForwards) ? srv.localPortForwards : [];
      for (const rule of rules) {
        const proto = String(rule?.proto || 'tcp').toLowerCase();
        const bindAddr = String(rule?.bindAddr || '').trim();
        const dstAddr = String(rule?.dstAddr || '').trim();
        if (!bindAddr || !dstAddr) continue;
        const bind = splitHostPort(bindAddr);
        const dst = splitHostPort(dstAddr);
        // Convert 0.0.0.0:PORT to connectable 127.0.0.1:PORT for local desktop client
        const connectHost = bind.host === '0.0.0.0' || bind.host === '::' || bind.host === '[::]'
          ? '127.0.0.1'
          : bind.host;
        const connectAddr = bind.port ? `${connectHost}:${bind.port}` : bindAddr;
        forwards.push({
          proto,
          bindAddr,
          connectAddr,
          dstAddr,
          dstHost: dst.host,
          dstPort: dst.port,
          comment: String(rule?.comment || '').trim(),
          serverId: String(srv.id || ''),
          serverName: String(srv.name || srv.host || ''),
          networkName: String(srv.networkName || ''),
          active: running && autoRestore,
          isRustDesk: proto === 'tcp' && (dst.port === '21118' || /rustdesk/i.test(String(rule?.comment || ''))),
        });
      }
    }
    return { available: true, etdeckUrl: base, forwards, error: '' };
  } catch (err) {
    return { available: false, etdeckUrl: base, forwards: [], error: String(err?.message || err) };
  }
}

/**
 * Resolve the effective EasyTier direct endpoint for a RustDesk device.
 * Priority:
 *  1) Explicit per-device override saved in plugin config (`deviceOverrides[device_id]`)
 *     - "__off__" disables automatic EasyTier linking for this device (falls back to RustDesk ID)
 *  2) Auto-matched active `etdeck` RustDesk port-forward (by hostname match, or single active RustDesk forward)
 *  3) None (caller can still manually connect with `defaultEndpoint`, e.g. `127.0.0.1:22118`)
 */
export function resolveEasyTierDirectForDevice(device, etConfig, etSnapshot) {
  const devId = String(device?.device_id || '').trim();
  const hostname = String(device?.hostname || '').trim();
  const enabled = etConfig?.enabled !== false;
  const defaultEndpoint = normalizeDirectEndpoint(etConfig?.defaultEndpoint) || DEFAULT_EASYTIER_ENDPOINT;
  const overrides = etConfig?.deviceOverrides && typeof etConfig.deviceOverrides === 'object'
    ? etConfig.deviceOverrides
    : {};
  const rawOverride = devId ? String(overrides[devId] || '').trim() : '';

  if (rawOverride === '__off__') {
    return {
      enabled,
      active: false,
      endpoint: '',
      source: 'disabled-by-device',
      defaultEndpoint,
      matchedForward: null,
    };
  }

  if (rawOverride) {
    const clean = normalizeDirectEndpoint(rawOverride);
    if (clean) {
      return {
        enabled,
        active: enabled,
        endpoint: clean,
        source: 'override',
        defaultEndpoint,
        matchedForward: null,
      };
    }
  }

  if (!enabled) {
    return {
      enabled: false,
      active: false,
      endpoint: '',
      source: 'disabled',
      defaultEndpoint,
      matchedForward: null,
    };
  }

  const allForwards = Array.isArray(etSnapshot?.forwards) ? etSnapshot.forwards : [];
  const activeRd = allForwards.filter((f) => f.active && f.isRustDesk);
  const normHost = normalizeLabel(hostname);

  // Match by hostname token inside comment (including `rustdesk-<account>-<truncated-host>`).
  let matched = null;
  if (normHost && normHost.length >= 3) {
    matched = activeRd.find((f) => commentMatchesHostname(f.comment, hostname)) || null;
  }

  // If exactly 1 active RustDesk forward exists and hostname didn't disambiguate, check if unambiguous
  if (!matched && activeRd.length === 1 && !normHost) {
    matched = activeRd[0];
  }

  if (matched) {
    return {
      enabled: true,
      active: true,
      endpoint: matched.connectAddr,
      source: 'etdeck-auto',
      defaultEndpoint,
      matchedForward: matched,
    };
  }

  return {
    enabled: true,
    active: false,
    endpoint: '',
    source: 'none',
    defaultEndpoint,
    matchedForward: null,
  };
}
