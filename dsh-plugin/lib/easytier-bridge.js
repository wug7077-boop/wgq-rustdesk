/**
 * Optional, strictly-lazy local `etdeck` (wgq-easytier) discovery & direct-connect helper.
 * - Zero boot cost: NEVER called during plugin apply() / boot.
 * - Fails silently when `etdeck` is not installed or not running; never breaks RustDesk.
 */
import http from 'node:http';
import https from 'node:https';
import {
  DEFAULT_EASYTIER_ENDPOINT,
  DEFAULT_ETDECK_URL,
  normalizeDirectEndpoint,
} from './config-store.js';

function httpGetJson(rawUrl, timeoutMs = 1500) {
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
        headers: { Accept: 'application/json' },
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

/**
 * Probe local `etdeck serve` for configured/active port-forward rules.
 */
export async function probeEtdeckForwards(etdeckUrl = DEFAULT_ETDECK_URL, { fetchJson = httpGetJson, timeoutMs = 1500 } = {}) {
  const base = String(etdeckUrl || DEFAULT_ETDECK_URL).trim().replace(/\/+$/, '');
  if (!/^https?:\/\//i.test(base)) {
    return { available: false, etdeckUrl: base, forwards: [], error: 'etdeckUrl 无效' };
  }
  try {
    const payload = await fetchJson(`${base}/api/v1/servers`, timeoutMs);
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

  // Match by hostname token inside comment (e.g. "rustdesk-admin-wuguoqiang-RedmiBook" <-> "wuguoqiang-RedmiBook")
  let matched = null;
  if (normHost && normHost.length >= 3) {
    matched = activeRd.find((f) => {
      const c = normalizeLabel(f.comment);
      return c && (c.includes(normHost) || normHost.includes(c.replace(/^rustdesk/, '')));
    }) || null;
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
