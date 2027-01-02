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
import { createRoutes, ensureLocalTaskTimer } from './lib/routes.js'
import { createApprovals, handleApprovalRequest } from './lib/approvals.js'
import { moodPromptText } from './lib/mood.js'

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
    // 本地定时任务兜底的到点检查（本体 schedule 挂住时建的任务靠它发）
    try { ensureLocalTaskTimer(plugin) } catch { /* ignore */ }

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
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        off = sp.section({
          name: 'xiaoxi-unify:mood',
          order: 10390,
          text: () => moodPromptText(plugin),
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: mood section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        // 静态段：人设+称呼，order 靠前、逐字节稳定，吃服务商前缀缓存。
        // 旧数据没有 staticText 时整段 text 算静态（动态段为空），行为不变。
        off = sp.section({
          name: 'xiaoxi-unify:persona-override',
          order: 10250,
          text: () => {
            const o = plugin.store.state.personaOverride
            if (!o || typeof o !== 'object') return ''
            const staticText = typeof o.staticText === 'string' && o.staticText ? o.staticText : o.text
            if (!staticText) return ''
            return `\n\n[用户最新修改的汐人设·优先覆盖之前的人设设定]\n名字：${o.name || '汐'}\n${String(staticText)}\n`
          },
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: persona override section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        // 动态段：记忆+感知，order 最后——它每轮变也只失效它自己之后，
        // 前面的静态人设/历史前缀仍可命中缓存。
        off = sp.section({
          name: 'xiaoxi-unify:persona-dynamic',
          order: 10400,
          text: () => {
            const o = plugin.store.state.personaOverride
            if (!o || typeof o !== 'object' || !o.dynamicText) return ''
            return `\n${String(o.dynamicText)}\n`
          },
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: persona dynamic section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        off = sp.section({
          name: 'xiaoxi-unify:plan',
          order: 10310,
          text: () => plugin.store.state.planMode === true
            ? '\n\n[计划模式·先出方案] 用户开了「先出方案」：动手前先把方案讲清楚，等用户明确同意再执行；同意之前不要调用会改动东西的工具。照常遵守权限和审批。\n'
            : '',
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: plan section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        off = sp.section({
          name: 'xiaoxi-unify:media-gen',
          order: 10320,
          text: () => {
            const mg = plugin.store.state.mediaGen || {}
            const img = Boolean(mg.image?.baseURL && mg.image?.model)
            const vid = Boolean(mg.video?.baseURL && mg.video?.model)
            if (!img && !vid) {
              return '\n\n[生图生视频] 应用已经适配了各家生图/生视频模型（OpenAI、通义万相、豆包、硅基流动、Gemini 等），但用户还没配置。用户想生成图片或视频时，不要说你不会；请他去「设置 → 数据与工具 → 生图生视频」选一家填自己的钥匙，配好后在聊天附件菜单点「生成图片/生成视频」就能生成。\n'
            }
            const kinds = [img ? '图片' : '', vid ? '视频' : ''].filter(Boolean).join('和')
            return `\n\n[生图生视频] 用户已配置${kinds}生成。用户想生成时，帮他把描述写好，并请他在聊天附件菜单点「生成${img ? '图片' : '视频'}」把描述粘进去生成；不要声称你已经生成了还没生成的图或视频。\n`
          },
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: media-gen section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        // 角色发文件通道：正文标记会被引擎转成真附件卡（可下载/打开/安装）。
        off = sp.section({
          name: 'xiaoxi-unify:send-file',
          order: 10330,
          text: () => '\n\n[给用户发文件] 想把工作区里的文件发给用户时，在回复正文里单独写一行标记：[[xi-file:/文件的绝对路径]]。应用会把它变成可下载打开的文件卡。只发工作区里的普通文件；不要发密钥、密码、配置或隐藏目录里的文件。文件不存在或太大时标记会被换成失败说明，所以先确认文件真的生成好了再发。不要只在正文里写路径让用户自己找。\n',
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: send-file section')

    webCtx.effect(() => {
      let sp = null
      try { sp = webCtx.get?.('systemPrompt') || webCtx.systemPrompt || null } catch { sp = null }
      if (!sp || typeof sp.section !== 'function') return () => {}
      let off = null
      try {
        // 角色帮调声音：引导用户自己登录服务商挑音色复制 ID，确认后用
        // 标记提议，App 里用户点确认才保存试听。不能代登录/拿钥匙。
        off = sp.section({
          name: 'xiaoxi-unify:voice-help',
          order: 10340,
          text: () => '\n\n[帮用户调声音] 用户想换/调自定义声音时这样帮：1) 先问他用的是哪个声音服务（Breeze、OpenAI、硅基流动还是别的），一步步告诉他打开那个服务商网站、进「声音/音色列表」挑一个喜欢的、把那个声音的一串 ID 复制下来发给你；他不会找就耐心拆小步。2) 登录账号、拿钥匙必须他自己来，你不能代登录，也不要让他把钥匙/密码发到聊天里；钥匙没填好的，请他去「语音 → 自定义声音」自己填（Breeze 选好后地址会自动填好，他只填钥匙和音色编号，不要让他填地址）。3) 他把音色 ID 发你后，先把 ID 原样念回去请他确认「就用这个吗」，他明确说好之后，在回复正文里单独写一行标记：[[xi-voice:音色ID]]（还要换模型就写 [[xi-voice:音色ID|模型名]]）。应用会把标记变成一张确认卡，他点「确认保存并试听」就真保存并播放试听，你再问他这个声音行不行。4) 没确认之前不要写标记，不要编造音色 ID，不要声称已经保存好了——保存与否以他点确认卡为准。\n',
          interpolate: false,
        })
      } catch { off = null }
      return () => { try { if (typeof off === 'function') off() } catch { /* ignore */ } }
    }, 'xiaoxi-unify: voice-help section')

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
