/**
 * Cross-platform download catalog for Android, Linux, and Windows clients.
 * Supports:
 *   1. Public GitHub Releases URLs (`https://github.com/<repo>/releases/latest/download/...`)
 *   2. User-overridden custom mirror URLs (saved in `~/.dsh/rustdesk-plugin.json`)
 *   3. Local built artifacts (when running inside the repo workspace) streamed via
 *      `/rustdesk/api/downloads/<platform>` with lazy SHA-256 caching.
 */
import { createHash } from 'node:crypto';
import { createReadStream, existsSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_REPO, DEFAULT_VERSION } from './config-store.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');

const shaCache = new Map();

function computeSha256Cached(filePath) {
  try {
    const st = statSync(filePath);
    const cacheKey = `${filePath}:${st.size}:${st.mtimeMs}`;
    if (shaCache.has(cacheKey)) return shaCache.get(cacheKey);
    return null; // computed lazily only when requested or via async helper
  } catch {
    return null;
  }
}

export async function computeSha256Async(filePath) {
  try {
    const st = statSync(filePath);
    const cacheKey = `${filePath}:${st.size}:${st.mtimeMs}`;
    if (shaCache.has(cacheKey)) return shaCache.get(cacheKey);
    const hash = createHash('sha256');
    await new Promise((resolve, reject) => {
      const s = createReadStream(filePath);
      s.on('data', (chunk) => hash.update(chunk));
      s.on('end', resolve);
      s.on('error', reject);
    });
    const hex = hash.digest('hex');
    shaCache.set(cacheKey, hex);
    return hex;
  } catch {
    return null;
  }
}

function buildGithubAssetUrl(repo, tag, filename) {
  const cleanRepo = (repo || DEFAULT_REPO).replace(/^https?:\/\/github\.com\//i, '').replace(/\/+$/, '');
  if (!tag || tag === 'latest') {
    return `https://github.com/${cleanRepo}/releases/latest/download/${filename}`;
  }
  return `https://github.com/${cleanRepo}/releases/download/${encodeURIComponent(tag)}/${filename}`;
}

export const PLATFORM_SPECS = {
  android: {
    id: 'android',
    name: 'Android 客户端 (RemoteOps)',
    arch: 'arm64-v8a (APK)',
    version: DEFAULT_VERSION,
    releaseAsset: `remoteops-${DEFAULT_VERSION}-android-arm64.apk`,
    mimeType: 'application/vnd.android.package-archive',
    localCandidates: [
      path.join(REPO_ROOT, 'rustdesk', `remoteops-${DEFAULT_VERSION}-android-arm64.apk`),
      path.join(REPO_ROOT, 'rustdesk', 'flutter', 'build', 'app', 'outputs', 'flutter-apk', 'app-arm64-v8a-release.apk'),
    ],
    installHint: '支持 Android 8.0+ 手机/平板（纯账号零 Key、Workbench UI、左上角连接模式浮层）',
  },
  linux: {
    id: 'linux',
    name: 'Linux 桌面客户端',
    arch: 'x86_64 (.deb)',
    version: DEFAULT_VERSION,
    releaseAsset: `rustdesk-${DEFAULT_VERSION}-linux-amd64.deb`,
    mimeType: 'application/vnd.debian.binary-package',
    localCandidates: [
      path.join(REPO_ROOT, 'rustdesk', `rustdesk-${DEFAULT_VERSION}.deb`),
    ],
    installHint: `Ubuntu / Debian：sudo dpkg -i rustdesk-${DEFAULT_VERSION}-linux-amd64.deb && sudo apt-get -f install`,
  },
  windows: {
    id: 'windows',
    name: 'Windows 桌面客户端',
    arch: 'x64 (.zip / 安装包)',
    version: DEFAULT_VERSION,
    releaseAsset: `rustdesk-${DEFAULT_VERSION}-windows-x64.zip`,
    mimeType: 'application/zip',
    localCandidates: [
      path.join(REPO_ROOT, 'rustdesk', `rustdesk-${DEFAULT_VERSION}-windows-x64.zip`),
      path.join(REPO_ROOT, 'rustdesk', `rustdesk-${DEFAULT_VERSION}-x86_64.exe`),
    ],
    installHint: '解压或安装后自动运行独立后台服务与托盘，DSH 插件自动探测并接管配置',
  },
};

export function resolveLocalArtifact(platformId) {
  const spec = PLATFORM_SPECS[platformId];
  if (!spec) return null;
  for (const candidate of spec.localCandidates) {
    if (existsSync(candidate)) {
      const st = statSync(candidate);
      if (st.isFile() && st.size > 0) {
        return {
          path: candidate,
          size: st.size,
          mtime: st.mtime.toISOString(),
          filename: spec.releaseAsset,
          mimeType: spec.mimeType,
          sha256: computeSha256Cached(candidate),
        };
      }
    }
  }
  return null;
}

export async function getDownloadCatalog(pluginCfg, { includeSha256 = false } = {}) {
  const repo = pluginCfg?.releaseRepo || DEFAULT_REPO;
  const tag = pluginCfg?.releaseTag || 'latest';
  const overrides = pluginCfg?.downloads || {};
  const releasesPage = `https://github.com/${repo}/releases`;

  const items = [];
  for (const key of ['android', 'linux', 'windows']) {
    const spec = PLATFORM_SPECS[key];
    const local = resolveLocalArtifact(key);
    let sha256 = local?.sha256 || null;
    if (includeSha256 && local && !sha256) {
      sha256 = await computeSha256Async(local.path);
    }
    const githubUrl = buildGithubAssetUrl(repo, tag, spec.releaseAsset);
    const customUrl = overrides[key] || '';
    items.push({
      id: spec.id,
      name: spec.name,
      arch: spec.arch,
      version: spec.version,
      filename: spec.releaseAsset,
      installHint: spec.installHint,
      downloadUrl: customUrl || githubUrl,
      githubUrl,
      customUrl,
      localAvailable: Boolean(local),
      localUrl: local ? `/rustdesk/api/downloads/${spec.id}` : null,
      localSize: local ? local.size : null,
      localUpdatedAt: local ? local.mtime : null,
      sha256,
    });
  }

  return {
    repo,
    tag,
    releasesPage,
    items,
  };
}
