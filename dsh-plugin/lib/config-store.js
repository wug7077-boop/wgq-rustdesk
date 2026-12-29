/**
 * Plugin configuration (`~/.dsh/rustdesk-plugin.json`) and cross-platform
 * RustDesk local options (`RustDesk_local.toml` on Linux & Windows).
 *
 * All reads/writes are strictly on-demand (never executed during plugin boot).
 * Zero-key security invariant: never reads, returns, or writes private/server keys.
 */
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const DEFAULT_REPO = 'wug7077-boop/wgq-rustdesk';
export const DEFAULT_VERSION = '1.5.6';
export const DEFAULT_ETDECK_URL = 'http://127.0.0.1:18510';
export const DEFAULT_EASYTIER_ENDPOINT = '127.0.0.1:22118';

const DIRECT_ENDPOINT_RE = /^(?:\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+):(\d{1,5})$/;

export function normalizeDirectEndpoint(raw) {
  const s = String(raw || '').trim();
  if (!s || s.startsWith('-') || /[\s\r\n\0'"\\;$`|&<>]/.test(s)) return '';
  const m = s.match(DIRECT_ENDPOINT_RE);
  if (!m) return '';
  const port = Number.parseInt(m[1], 10);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return '';
  return s;
}

function sanitizeDeviceOverrides(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const [k, v] of Object.entries(raw)) {
    const devId = String(k || '').trim();
    if (!devId) continue;
    const val = String(v || '').trim();
    if (val === '__off__') {
      out[devId] = '__off__';
    } else {
      const norm = normalizeDirectEndpoint(val);
      if (norm) out[devId] = norm;
    }
  }
  return out;
}

export const ALLOWED_CLIENT_OPTIONS = [
  'enable-bypass-tun',
  'enable-udp-punch',
  'enable-tcp-punch',
  'enable-ipv6-punch',
  'enable-webrtc',
  'enable-lan-discovery',
  'allow-websocket',
  'disable-udp',
  'allow-insecure-tls-fallback',
  'enable-hwcodec',
  'theme',
];

export const SERVER_CONFIG_OPTIONS = [
  'direct-server',
];

export const BOOLEAN_CLIENT_OPTIONS = new Set([
  'enable-bypass-tun',
  'enable-udp-punch',
  'enable-tcp-punch',
  'enable-ipv6-punch',
  'enable-webrtc',
  'enable-lan-discovery',
  'allow-websocket',
  'disable-udp',
  'allow-insecure-tls-fallback',
  'enable-hwcodec',
  'direct-server',
]);

const DEFAULT_BOOL_TRUE = new Set([
  'enable-bypass-tun',
  'enable-udp-punch',
  'enable-tcp-punch',
  'enable-ipv6-punch',
  'enable-webrtc',
  'enable-lan-discovery',
  'enable-hwcodec',
]);

export function resolveDshHome(env = process.env, homedir = os.homedir()) {
  return env.DSH_HOME || path.join(homedir, '.dsh');
}

export function resolvePluginConfigPath(env = process.env, homedir = os.homedir()) {
  return env.DSH_RUSTDESK_CONFIG || path.join(resolveDshHome(env, homedir), 'rustdesk-plugin.json');
}

export function resolveRustDeskConfigDir({
  platform = process.platform,
  env = process.env,
  homedir = os.homedir(),
} = {}) {
  if (env.RUSTDESK_CONFIG_DIR) return env.RUSTDESK_CONFIG_DIR;
  if (platform === 'win32') {
    const appData = env.APPDATA || path.join(homedir, 'AppData', 'Roaming');
    return path.join(appData, 'RustDesk', 'config');
  }
  if (platform === 'darwin') {
    return path.join(homedir, 'Library', 'Preferences', 'com.carriez.RustDesk');
  }
  const xdg = env.XDG_CONFIG_HOME || path.join(homedir, '.config');
  return path.join(xdg, 'rustdesk');
}

export function defaultPluginConfig() {
  return {
    binaryPath: '',
    releaseRepo: DEFAULT_REPO,
    releaseTag: 'latest',
    downloads: {
      android: '',
      linux: '',
      windows: '',
    },
    easytier: {
      enabled: true,
      etdeckUrl: DEFAULT_ETDECK_URL,
      defaultEndpoint: DEFAULT_EASYTIER_ENDPOINT,
      deviceOverrides: {},
    },
  };
}

export function readPluginConfig(opts = {}) {
  const file = resolvePluginConfigPath(opts.env, opts.homedir);
  const defaults = defaultPluginConfig();
  try {
    if (!existsSync(file)) return defaults;
    const parsed = JSON.parse(readFileSync(file, 'utf8'));
    if (!parsed || typeof parsed !== 'object') return defaults;
    const etRaw = parsed.easytier && typeof parsed.easytier === 'object' ? parsed.easytier : {};
    const etdeckUrl = typeof etRaw.etdeckUrl === 'string' && /^https?:\/\//i.test(etRaw.etdeckUrl.trim())
      ? etRaw.etdeckUrl.trim().replace(/\/+$/, '')
      : defaults.easytier.etdeckUrl;
    const defaultEndpoint = normalizeDirectEndpoint(etRaw.defaultEndpoint) || defaults.easytier.defaultEndpoint;
    return {
      binaryPath: typeof parsed.binaryPath === 'string' ? parsed.binaryPath.trim() : '',
      releaseRepo: typeof parsed.releaseRepo === 'string' && parsed.releaseRepo.trim()
        ? parsed.releaseRepo.trim()
        : defaults.releaseRepo,
      releaseTag: typeof parsed.releaseTag === 'string' && parsed.releaseTag.trim()
        ? parsed.releaseTag.trim()
        : defaults.releaseTag,
      downloads: {
        android: typeof parsed.downloads?.android === 'string' ? parsed.downloads.android.trim() : '',
        linux: typeof parsed.downloads?.linux === 'string' ? parsed.downloads.linux.trim() : '',
        windows: typeof parsed.downloads?.windows === 'string' ? parsed.downloads.windows.trim() : '',
      },
      easytier: {
        enabled: etRaw.enabled !== false,
        etdeckUrl,
        defaultEndpoint,
        deviceOverrides: sanitizeDeviceOverrides(etRaw.deviceOverrides),
      },
    };
  } catch {
    return defaults;
  }
}

export function writePluginConfig(patch, opts = {}) {
  const file = resolvePluginConfigPath(opts.env, opts.homedir);
  const current = readPluginConfig(opts);
  const etPatch = patch.easytier && typeof patch.easytier === 'object' ? patch.easytier : null;
  const nextEt = { ...current.easytier, deviceOverrides: { ...current.easytier.deviceOverrides } };
  if (etPatch) {
    if (etPatch.enabled !== undefined) nextEt.enabled = Boolean(etPatch.enabled);
    if (etPatch.etdeckUrl !== undefined) {
      const cleanUrl = String(etPatch.etdeckUrl || '').trim().replace(/\/+$/, '');
      if (/^https?:\/\//i.test(cleanUrl)) nextEt.etdeckUrl = cleanUrl;
    }
    if (etPatch.defaultEndpoint !== undefined) {
      const cleanEp = normalizeDirectEndpoint(etPatch.defaultEndpoint);
      if (cleanEp) nextEt.defaultEndpoint = cleanEp;
    }
    if (etPatch.deviceOverrides && typeof etPatch.deviceOverrides === 'object') {
      nextEt.deviceOverrides = sanitizeDeviceOverrides(etPatch.deviceOverrides);
    }
    if (etPatch.setDeviceOverride && typeof etPatch.setDeviceOverride === 'object') {
      const devId = String(etPatch.setDeviceOverride.deviceId || '').trim();
      const rawEp = String(etPatch.setDeviceOverride.endpoint || '').trim();
      if (devId) {
        if (!rawEp) {
          delete nextEt.deviceOverrides[devId];
        } else if (rawEp === '__off__') {
          nextEt.deviceOverrides[devId] = '__off__';
        } else {
          const clean = normalizeDirectEndpoint(rawEp);
          if (!clean) throw new Error(`无效的直连地址 (${rawEp})，请使用 ip:端口 格式（如 127.0.0.1:22118）`);
          nextEt.deviceOverrides[devId] = clean;
        }
      }
    }
  }
  const next = {
    binaryPath: patch.binaryPath !== undefined ? String(patch.binaryPath || '').trim() : current.binaryPath,
    releaseRepo: patch.releaseRepo !== undefined && String(patch.releaseRepo).trim()
      ? String(patch.releaseRepo).trim()
      : current.releaseRepo,
    releaseTag: patch.releaseTag !== undefined && String(patch.releaseTag).trim()
      ? String(patch.releaseTag).trim()
      : current.releaseTag,
    downloads: {
      android: patch.downloads?.android !== undefined
        ? String(patch.downloads.android || '').trim()
        : current.downloads.android,
      linux: patch.downloads?.linux !== undefined
        ? String(patch.downloads.linux || '').trim()
        : current.downloads.linux,
      windows: patch.downloads?.windows !== undefined
        ? String(patch.downloads.windows || '').trim()
        : current.downloads.windows,
    },
    easytier: nextEt,
  };
  mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.tmp.${process.pid}.${Date.now()}`;
  writeFileSync(tmp, `${JSON.stringify(next, null, 2)}\n`, { encoding: 'utf8', mode: 0o600 });
  renameSync(tmp, file);
  return next;
}

/**
 * Parse `[options]` key/value pairs from RustDesk TOML (`RustDesk_local.toml`).
 */
export function parseTomlOptions(rawText) {
  const options = {};
  if (!rawText) return options;
  let inOptions = false;
  for (const line of String(rawText).split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const sec = trimmed.match(/^\[([^\]]+)\]$/);
    if (sec) {
      inOptions = sec[1].trim() === 'options';
      continue;
    }
    if (!inOptions) continue;
    const kv = trimmed.match(/^([A-Za-z0-9_.-]+)\s*=\s*(.+)$/);
    if (!kv) continue;
    const key = kv[1];
    let val = kv[2].trim();
    if ((val.startsWith("'") && val.endsWith("'")) || (val.startsWith('"') && val.endsWith('"'))) {
      val = val.slice(1, -1);
    }
    options[key] = val;
  }
  return options;
}

/**
 * Update specific keys under `[options]` while preserving all other sections and keys.
 */
export function upsertTomlOptions(rawText, updates) {
  const lines = rawText ? String(rawText).split(/\r?\n/) : [];
  const pending = new Map();
  for (const [k, v] of Object.entries(updates)) {
    const safeVal = String(v ?? '').replace(/'/g, '');
    pending.set(k, safeVal);
  }

  let inOptions = false;
  let sawOptionsSection = false;
  let optionsEndIdx = lines.length;
  const out = [];

  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const trimmed = line.trim();
    const sec = trimmed.match(/^\[([^\]]+)\]$/);
    if (sec) {
      if (inOptions && pending.size > 0) {
        for (const [k, v] of pending.entries()) {
          out.push(`${k} = '${v}'`);
        }
        pending.clear();
      }
      inOptions = sec[1].trim() === 'options';
      if (inOptions) sawOptionsSection = true;
      out.push(line);
      continue;
    }

    if (inOptions) {
      const kv = trimmed.match(/^([A-Za-z0-9_.-]+)\s*=/);
      if (kv && pending.has(kv[1])) {
        const key = kv[1];
        out.push(`${key} = '${pending.get(key)}'`);
        pending.delete(key);
        optionsEndIdx = out.length;
        continue;
      }
      optionsEndIdx = out.length + 1;
    }
    out.push(line);
  }

  if (pending.size > 0) {
    if (!sawOptionsSection) {
      if (out.length > 0 && out[out.length - 1].trim() !== '') out.push('');
      out.push('[options]');
      for (const [k, v] of pending.entries()) {
        out.push(`${k} = '${v}'`);
      }
    } else {
      const additions = [...pending.entries()].map(([k, v]) => `${k} = '${v}'`);
      out.splice(optionsEndIdx, 0, ...additions);
    }
  }

  const joined = out.join('\n').replace(/\n*$/, '\n');
  return joined;
}

export function optionToBool(key, rawValue) {
  if (rawValue === 'Y') return true;
  if (rawValue === 'N') return false;
  return DEFAULT_BOOL_TRUE.has(key);
}

export function readClientOptions(opts = {}) {
  const dir = resolveRustDeskConfigDir(opts);
  const localPath = path.join(dir, 'RustDesk_local.toml');
  const globalPath = path.join(dir, 'RustDesk2.toml');
  const rawLocal = existsSync(localPath) ? readFileSync(localPath, 'utf8') : '';
  const rawGlobal = existsSync(globalPath) ? readFileSync(globalPath, 'utf8') : '';
  const parsedLocal = parseTomlOptions(rawLocal);
  const parsedGlobal = parseTomlOptions(rawGlobal);
  const result = {};
  for (const key of ALLOWED_CLIENT_OPTIONS) {
    if (BOOLEAN_CLIENT_OPTIONS.has(key)) {
      result[key] = optionToBool(key, parsedLocal[key]);
    } else {
      result[key] = parsedLocal[key] || 'system';
    }
  }
  for (const key of SERVER_CONFIG_OPTIONS) {
    result[key] = optionToBool(key, parsedGlobal[key]);
  }
  return { configDir: dir, localTomlPath: localPath, globalTomlPath: globalPath, options: result };
}

export function writeClientOptions(updates, opts = {}) {
  const dir = resolveRustDeskConfigDir(opts);
  const localPath = path.join(dir, 'RustDesk_local.toml');
  const globalPath = path.join(dir, 'RustDesk2.toml');
  mkdirSync(dir, { recursive: true });
  const normalizedLocal = {};
  const normalizedGlobal = {};
  for (const [key, value] of Object.entries(updates || {})) {
    if (ALLOWED_CLIENT_OPTIONS.includes(key)) {
      if (BOOLEAN_CLIENT_OPTIONS.has(key)) {
        normalizedLocal[key] = value ? 'Y' : 'N';
      } else if (key === 'theme') {
        const allowed = new Set(['light', 'dark', 'system']);
        normalizedLocal[key] = allowed.has(String(value)) ? String(value) : 'system';
      }
    } else if (SERVER_CONFIG_OPTIONS.includes(key)) {
      normalizedGlobal[key] = value ? 'Y' : 'N';
    }
  }
  if (Object.keys(normalizedLocal).length > 0) {
    const existingLocal = existsSync(localPath) ? readFileSync(localPath, 'utf8') : '';
    const nextText = upsertTomlOptions(existingLocal, normalizedLocal);
    const tmp = `${localPath}.tmp.${process.pid}.${Date.now()}`;
    writeFileSync(tmp, nextText, { encoding: 'utf8', mode: 0o600 });
    renameSync(tmp, localPath);
  }
  if (Object.keys(normalizedGlobal).length > 0) {
    const existingGlobal = existsSync(globalPath) ? readFileSync(globalPath, 'utf8') : '';
    const nextText = upsertTomlOptions(existingGlobal, normalizedGlobal);
    const tmp = `${globalPath}.tmp.${process.pid}.${Date.now()}`;
    writeFileSync(tmp, nextText, { encoding: 'utf8', mode: 0o600 });
    renameSync(tmp, globalPath);
  }
  return readClientOptions(opts);
}
