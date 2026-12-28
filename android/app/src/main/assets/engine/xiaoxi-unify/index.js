/**
 * xiaoxi-unify — 小汐微信外壳的本体统一入口（Cordis Host-only bundle）。
 *
 * Runs INSIDE the DSH Go web profile engine. It adds no engine, no session
 * store and no memory store: every conversation action goes through the
 * engine's own `ctx.sessionController` / agent / session services, so the
 * persona, memory plugin and tool set are exactly the Web UI's.
 *
 * Routes registered on the engine's WebServer:
 *   <prefix>/*   static WeChat shell page (same-origin with the API)
 *   /api/* exact old WeChat gateway contract (login/history/events/send/...)
 * Exact /api/* routes win over the engine's /api prefix route
 * (dsh-host-webserver route match: exact first, then longest prefix).
 */

import { resolveConfig } from './lib/config.js'
import { JsonStore } from './lib/store.js'
import { createAuth } from './lib/auth.js'
import { createRoutes } from './lib/routes.js'
import { createApprovals, handleApprovalRequest } from './lib/approvals.js'

/** Cordis plugin name. */
export const name = 'xiaoxi-unify'

/**
 * Cordis plugin entry.
 * @param {import('@deepseek-ai/cordis').Context} ctx
 * @param {Record<string, unknown>} rawConfig
 */
export function apply(ctx, rawConfig = {}) {
  // Optional-style injection: only activates when both services exist in this
  // profile. They are core to the shipped web profile; nothing else changes.
  ctx.inject(['webServer', 'sessionController'], (webCtx) => {
    const config = resolveConfig(rawConfig)
    /** @type {any} */
    const plugin = {
      ctx: webCtx,
      config,
      store: new JsonStore(config.stateFile, { sessionId: '', proactive: false, uploads: {} }),
      auth: createAuth(config),
      attachmentIndex: new Map(),
      approvals: createApprovals(),
    }

    webCtx.effect(() => {
      const disposers = []
      try {
        for (const route of createRoutes(plugin)) {
          disposers.push(webCtx.webServer.register(route))
        }
      } catch (error) {
        for (const dispose of disposers.reverse()) {
          try { dispose() } catch { /* ignore */ }
        }
        throw error
      }
      return () => {
        for (const dispose of disposers.reverse()) {
          try { dispose() } catch { /* ignore */ }
        }
      }
    }, 'xiaoxi-unify: routes')

    webCtx.effect(() => {
      const off = webCtx.on('approval/request', (req, next) => handleApprovalRequest(plugin, req, next))
      return () => {
        try { if (typeof off === 'function') off() } catch { /* ignore */ }
        for (const entry of plugin.approvals.pending.values()) entry.settle('cancelled')
        plugin.approvals.listeners.clear()
      }
    }, 'xiaoxi-unify: approvals')
  })
}
