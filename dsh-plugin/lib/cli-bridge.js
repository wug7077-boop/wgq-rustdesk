/**
 * Async subprocess bridge to `rustdesk-cli` / `rustdesk cli`.
 * - Strictly lazy (only called on explicit HTTP API requests)
 * - Cross-platform (Linux `rustdesk-cli` or `rustdesk cli`, Windows `rustdesk.exe cli`)
 * - Passes passwords & SSH secrets via stdin/env ONLY (never in argv)
 */
import { spawn } from 'node:child_process';
import { discoverRustDeskBinary } from './platform.js';

export async function runRustDeskCli(subArgs, {
  stdinText = '',
  extraEnv = {},
  timeoutMs = 20000,
  customPath = '',
  platform = process.platform,
  env = process.env,
} = {}) {
  const binInfo = await discoverRustDeskBinary({ platform, env, customPath });
  if (!binInfo.found || !binInfo.cliBinary) {
    return {
      ok: false,
      exitCode: 127,
      data: null,
      error: '未在本机找到 RustDesk 客户端（rustdesk / rustdesk-cli），请先从「客户端下载」页安装',
    };
  }

  const finalArgs = binInfo.usesSubcommandCli ? ['cli', ...subArgs] : [...subArgs];

  return new Promise((resolve) => {
    let stdout = '';
    let stderr = '';
    let settled = false;

    const child = spawn(binInfo.cliBinary, finalArgs, {
      env: { ...env, ...extraEnv },
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });

    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      try { child.kill('SIGKILL'); } catch {}
      resolve({
        ok: false,
        exitCode: 124,
        data: null,
        error: `CLI 执行超时 (${Math.round(timeoutMs / 1000)}s)`,
      });
    }, timeoutMs);
    if (timer.unref) timer.unref();

    child.stdout.on('data', (chunk) => {
      if (stdout.length < 2 * 1024 * 1024) stdout += chunk.toString('utf8');
    });
    child.stderr.on('data', (chunk) => {
      if (stderr.length < 512 * 1024) stderr += chunk.toString('utf8');
    });

    child.on('error', (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve({ ok: false, exitCode: 1, data: null, error: err.message });
    });

    child.on('close', (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      const trimmed = stdout.trim();
      let parsed = null;
      if (trimmed) {
        try {
          parsed = JSON.parse(trimmed);
        } catch {
          const lastLine = trimmed.split(/\r?\n/).reverse().find((l) => l.trim().startsWith('{'));
          if (lastLine) {
            try { parsed = JSON.parse(lastLine); } catch {}
          }
        }
      }
      const ok = code === 0 && (parsed ? parsed.ok !== false : true);
      const errMsg = !ok
        ? (parsed?.error || stderr.trim() || trimmed || `CLI 退出码 ${code}`)
        : null;
      resolve({
        ok,
        exitCode: typeof code === 'number' ? code : 1,
        data: parsed,
        stdout: trimmed,
        stderr: stderr.trim(),
        error: errMsg,
      });
    });

    try {
      if (stdinText) child.stdin.write(stdinText);
      child.stdin.end();
    } catch {}
  });
}
