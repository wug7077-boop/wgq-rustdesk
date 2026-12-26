/**
 * @wgq/dsh-rustdesk — DSH Host entry (Cordis plugin).
 *
 * ZERO-BOOT-COST DESIGN:
 * - No extra sidecar daemon or HTTP port spawned on boot.
 * - No synchronous I/O, no subprocess calls, no network probes during `apply(ctx)`.
 * - Mounts a single lazy prefix route (`/rustdesk/api`) directly on DSH's `ctx.webServer`.
 * - Completely decoupled from the OS RustDesk service & system tray: DSH startup,
 *   reload, or shutdown NEVER starts/stops/kills the background RustDesk client.
 */
import { attachConnectionWatcher } from './lib/admission.js';
import { API_PREFIX, createRustDeskApiHandler } from './lib/api-router.js';

export const name = '@wgq/dsh-rustdesk';

export function apply(ctx) {
  attachConnectionWatcher(ctx);

  const registerOnWebServer = (targetCtx) => {
    const webServer = typeof targetCtx.get === 'function' ? targetCtx.get('webServer') : targetCtx.webServer;
    if (!webServer || typeof webServer.register !== 'function') return;

    const handler = createRustDeskApiHandler(ctx);
    targetCtx.effect(() => {
      let dispose;
      try {
        dispose = webServer.register({
          kind: 'prefix',
          path: API_PREFIX,
          auth: 'required',
          handler,
        });
      } catch (err) {
        console.warn('[wgq-rustdesk] failed to register web route:', err?.message || err);
        return undefined;
      }
      return () => {
        // Only detach the HTTP route; NEVER touch the independent RustDesk service or tray!
        if (typeof dispose === 'function') dispose();
      };
    }, 'wgq-rustdesk: web api route');
  };

  // Non-blocking attachment: works in Web profiles AND never breaks headless/TUI profiles.
  if (typeof ctx.inject === 'function') {
    ctx.inject(['webServer'], (scoped) => {
      registerOnWebServer(scoped);
    });
  } else {
    registerOnWebServer(ctx);
  }
}
