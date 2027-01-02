/**
 * Route table for xiaoxi-unify.
 *
 * Static page:   <prefix>/*  (anonymous, same-origin with the API)
 * Old contract:  exact /api/* routes (matched before the engine's /api prefix)
 * Everything else under /api remains the DSH Web UI's own Typert bridge.
 */

import { copyFileSync, createReadStream, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync, unlinkSync, writeFileSync } from 'node:fs'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { createHash, randomUUID } from 'node:crypto'
import { basename, extname, isAbsolute, join, resolve, sep } from 'node:path'
import {
  HttpError, sendJson, sendError, readJson, parseDataUrl, toHttpFailure, clampInt, escapeHtml,
} from './http.js'
import {
  mapEvent, mapHistoryRecords, mapToolRecords, textFromStreamRecords, streamDeltaText, streamMessageId, usageFromEvent,
  guessMimeFromName, kindFromMime, stripTimeMarkers,
} from './map.js'
import { updateMood, ensureMood } from './mood.js'
import { createSnapshot, updatePending, clearPending, readPending, restoreSnapshot, latestSnapshot } from './plugin-recovery.js'
import { MEDIA_PROTOCOLS, MediaGenError, generateMedia } from './media-gen.js'

const execFileAsync = promisify(execFile)
const noSignal = () => new AbortController().signal

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
}

/* ------------------------------------------------------------------ helpers */

function isOrdinary(item) {
  return Boolean(item) && !item.parentSessionId && item.origin !== 'subagent'
}

function hideSideSessions(plugin, items) {
  const hidden = new Set([
    ...Object.values(plugin.store.state.momentSessionIds || {}),
    ...Object.values(plugin.store.state.chatSideSessionIds || {}),
  ].map(String))
  const legacy = String(plugin.store.state.momentSessionId || '')
  if (legacy) hidden.add(legacy)
  if (!hidden.size) return items
  return items.filter((item) => !hidden.has(String(item?.sessionId || '')))
}

/* 删除聊天：本体 sessionController 没有删除会话的方法、会话日志只追加，
   底层记录删不掉。引擎侧删除 = 持久墓碑 deletedSessionIds：列表/快速列表
   过滤、绑定解除、切换/改名拒绝，落盘读回验过才回成功。App 里这个聊天
   从此不存在也不会复活；角色与记忆不在这里动。 */
function deletedSessionIds(plugin) {
  const raw = plugin.store.state.deletedSessionIds
  return new Set((Array.isArray(raw) ? raw : []).map(String).filter(Boolean))
}

function isDeletedSession(plugin, sessionId) {
  return deletedSessionIds(plugin).has(String(sessionId || ''))
}

function hideDeletedSessions(plugin, items) {
  const deleted = deletedSessionIds(plugin)
  if (!deleted.size) return items
  return items.filter((item) => !deleted.has(String(item?.sessionId || '')))
}

function sessionCharacterMap(plugin) {
  if (!plugin.store.state.sessionCharacters || typeof plugin.store.state.sessionCharacters !== 'object') {
    plugin.store.state.sessionCharacters = {}
  }
  return plugin.store.state.sessionCharacters
}

function claimSession(plugin, sessionId, characterId) {
  const cid = String(characterId || '').trim().slice(0, 80)
  if (!sessionId || !cid) return
  sessionCharacterMap(plugin)[String(sessionId)] = cid
}

async function boundSessionId(plugin, options = {}) {
  const { config, store, ctx } = plugin
  if (config.sessionId && !isDeletedSession(plugin, config.sessionId)) return config.sessionId
  if (!options.refresh && typeof store.state.sessionId === 'string' && store.state.sessionId
      && !isDeletedSession(plugin, store.state.sessionId)) {
    return store.state.sessionId
  }
  const list = await ctx.sessionController.list({}, noSignal())
  const items = hideDeletedSessions(plugin, hideSideSessions(plugin, (list?.items || []).filter(isOrdinary)))
  const nonBlank = items.filter((item) => item.blank !== true)
  const preferred = config.cwd ? nonBlank.filter((item) => item.cwd === config.cwd) : nonBlank
  const chosen = preferred[0] || nonBlank[0] || items[0]
  if (!chosen) throw new HttpError(409, '本体里还没有可用会话')
  store.state.sessionId = String(chosen.sessionId)
  store.save()
  return store.state.sessionId
}

/**
 * 状态/同步类接口不能因为「还没建聊天」就报错：钥匙、默认模型、
 * 权限、主动开关这些本来就不属于某个会话。只吞掉明确的无会话
 * 409，其它真失败（会话服务挂了等）照常抛，不拿空状态冒充正常。
 */
async function optionalBoundSessionId(plugin) {
  try {
    return await boundSessionId(plugin)
  } catch (error) {
    if (error instanceof HttpError && error.status === 409
        && String(error.message || '').includes('还没有可用会话')) return ''
    throw error
  }
}

/** 固定默认模型（agent-default-model 设置）：无会话时它就是新对话会用的。 */
function defaultModelSelection(plugin) {
  try {
    const svc = chSettings(plugin)
    const def = chFind(chDescs(svc), 'agent-default-model')
    const value = def?.value || {}
    const provider = String(value.provider || '').trim()
    const model = String(value.model || '').trim()
    if (!provider || !model) return null
    const effort = String(value.reasoningEffort || '').trim()
    return {
      provider,
      model,
      ...(effort ? { reasoningEffort: effort === 'none' ? 'off' : effort } : {}),
    }
  } catch {
    return null
  }
}

async function sessionTitle(plugin, sessionId) {
  try {
    const value = await plugin.ctx.sessionController.projections({ sessionId }, noSignal())
    const title = value?.values?.title
    if (typeof title === 'string' && title) return title
  } catch {
    /* fall through */
  }
  return '角色'
}

async function sessionState(plugin, sessionId) {
  try {
    return await plugin.ctx.sessionController.state({ sessionId }, noSignal())
  } catch {
    return null
  }
}

/* ------------------------------------------------- context usage / compact */
/**
 * 上下文用量与自动压缩（我们这层能做的部分，全部 fail-open）：
 * - 真实 usage：assistant/message 事件带的 usage 透传并存插件状态；
 * - 没有真实值就按历史消息字数估算（中文 1 字≈1 token，保守口径），
 *   并明确标 source:'estimate'，不装真实；
 * - 发送前超阈值（tokenMode 三档）且冷却外，先调引擎 compactNow
 *   （不行退 /compact 命令）再发；压缩失败照常发送，不挡聊天、不丢对话；
 * - 模型窗口只在 resolveModelInfo 真探到时才报，探不到报 null。
 */
export const TOKEN_MODE_WINDOW_RATIO = { save: 0.5, balance: 0.65, quality: 0.8 }
export const TOKEN_MODE_CHAR_THRESHOLD = { save: 24000, balance: 40000, quality: 64000 }
export const COMPACT_COOLDOWN_MS = 5 * 60 * 1000
export const COMPACT_COOLDOWN_SENDS = 10

export function normalizeTokenMode(v) {
  return ['save', 'balance', 'quality'].includes(String(v || '')) ? String(v) : 'balance'
}

function ctxState(plugin) {
  const s = plugin.store.state
  if (!s.context || typeof s.context !== 'object') {
    s.context = { tokenMode: 'balance', usage: {}, lastCompact: null, sendsSinceCompact: 999 }
  }
  const c = s.context
  c.tokenMode = normalizeTokenMode(c.tokenMode)
  if (!c.usage || typeof c.usage !== 'object') c.usage = {}
  if (!Number.isFinite(c.sendsSinceCompact)) c.sendsSinceCompact = 999
  return c
}

function recordUsage(plugin, sessionId, usage, seq) {
  if (!sessionId || !usage) return
  const c = ctxState(plugin)
  const prev = c.usage[sessionId] || {}
  const hasSeq = Number.isFinite(seq)
  // SSE 重连会重放历史、状态页每次打开都会重扫最近历史：seq 不比
  // 已记的更新就是同一轮（或更旧的一轮），绝不能再累计一遍，
  // 更不能把「当前上下文」倒回旧轮的数字。以前只挡 seq 相等，
  // 重放一串旧事件累计就虚涨、当前值还来回跳。
  if (hasSeq && Number.isFinite(Number(prev.lastSeq))
      && prev.lastSeq !== null && Number(seq) <= Number(prev.lastSeq)) return
  // 没有 seq 就认不出是不是同一轮：只更新当前值，累计不加，
  // 宁可累计少算也不许重复扫一次涨一次。
  const sameAsLast = !hasSeq
    && Number(prev.lastInput) === (usage.input || 0)
    && Number(prev.lastOutput) === (usage.output || 0)
  if (sameAsLast) return
  c.usage[sessionId] = {
    lastInput: usage.input || 0,
    lastOutput: usage.output || 0,
    lastTotal: Math.max(Number(usage.total) || 0,
      (usage.input || 0) + (usage.output || 0)),
    ...(usage.cacheRead !== undefined ? { lastCacheRead: usage.cacheRead } : {}),
    cumulativeInput: (Number(prev.cumulativeInput) || 0)
      + (hasSeq ? (usage.input || 0) : 0),
    cumulativeOutput: (Number(prev.cumulativeOutput) || 0)
      + (hasSeq ? (usage.output || 0) : 0),
    turns: (Number(prev.turns) || 0) + (hasSeq ? 1 : 0),
    lastSeq: hasSeq ? Number(seq) : (prev.lastSeq ?? null),
    updatedAt: Date.now(),
  }
  try { plugin.store.save() } catch { /* ignore */ }
}

/** Scan the latest history page for a real usage record (bounded, fail-open). */
async function scanLatestUsage(plugin, sessionId) {
  try {
    const page = await plugin.ctx.sessionController.events({
      address: { kind: 'session', sessionId },
      maxMessages: 100,
    }, noSignal())
    const records = page?.records || []
    // 按 seq 从旧到新整页补记：离线期间错过的轮次累计也能补上，
    // 已记过的被 recordUsage 的 seq 闸门挡掉，不会重复累计。
    let latest = null
    const evs = records.map((r) => r?.event).filter(Boolean)
      .sort((a, b) => (Number(a.seq) || 0) - (Number(b.seq) || 0))
    for (const ev of evs) {
      const usage = usageFromEvent(ev)
      if (usage) {
        recordUsage(plugin, sessionId, usage, Number(ev.seq))
        latest = usage
      }
    }
    return latest
  } catch { /* fail-open: estimate path will say so */ }
  return null
}

/**
 * Current context size: real last-turn input+output when we have it and it
 * postdates the last compaction; otherwise a labelled character estimate.
 */
async function estimateContext(plugin, sessionId) {
  const c = ctxState(plugin)
  const u = c.usage[sessionId]
  const lastCompactAt = Number(c.lastCompact?.at) || 0
  if (u && Number(u.lastInput) > 0 && Number(u.updatedAt) >= lastCompactAt) {
    return {
      tokens: Math.max(Number(u.lastTotal) || 0,
        Number(u.lastInput) + (Number(u.lastOutput) || 0)),
      source: 'real',
      input: Number(u.lastInput) || 0,
      output: Number(u.lastOutput) || 0,
      cumulativeInput: Number(u.cumulativeInput) || 0,
      cumulativeOutput: Number(u.cumulativeOutput) || 0,
      turns: Number(u.turns) || 0,
      updatedAt: Number(u.updatedAt) || null,
      ...(u.lastCacheRead !== undefined ? { cacheRead: Number(u.lastCacheRead) || 0 } : {}),
    }
  }
  // 本机状态里没有新鲜真实值时，先扫一遍最近历史里的 usage
  // （重连/重启后 SSE 没记到的也能拿真实值）；60 秒内不重复扫。
  const lastScan = plugin._ctxUsageScan
  if (!lastScan || lastScan.sessionId !== sessionId || Date.now() - lastScan.at >= 60 * 1000) {
    plugin._ctxUsageScan = { sessionId, at: Date.now() }
    await scanLatestUsage(plugin, sessionId)
    const u2 = c.usage[sessionId]
    if (u2 && Number(u2.lastInput) > 0 && Number(u2.updatedAt) >= lastCompactAt) {
      return estimateContext(plugin, sessionId)
    }
  }
  const cache = plugin._ctxEstimate
  if (cache && cache.sessionId === sessionId && Date.now() - cache.at < 60 * 1000) {
    return { tokens: cache.tokens, source: 'estimate', capped: cache.capped, updatedAt: cache.at }
  }
  let tokens = 0
  let capped = false
  try {
    const msgs = await loadAllMessages(plugin, sessionId, 200, 10)
    capped = msgs.length >= 2000
    tokens = msgs.reduce((n, m) => n + String(m?.text || '').length, 0)
    tokens += String(plugin.store.state.personaOverride?.text || '').length
  } catch { /* unknown stays 0/estimate; caller labels it */ }
  plugin._ctxEstimate = { sessionId, at: Date.now(), tokens, capped }
  return { tokens, source: 'estimate', capped, updatedAt: Date.now() }
}

function findWindowValue(obj, depth = 0) {
  if (!obj || typeof obj !== 'object' || depth > 2) return null
  const keys = ['contextWindow', 'contextLength', 'maxContextTokens', 'maxInputTokens',
    'inputTokenLimit', 'contextTokens', 'windowTokens', 'maxTokens']
  for (const k of keys) {
    const v = Number(obj[k])
    if (Number.isFinite(v) && v >= 4096) return Math.round(v)
  }
  for (const v of Object.values(obj)) {
    if (v && typeof v === 'object') {
      const found = findWindowValue(v, depth + 1)
      if (found) return found
    }
  }
  return null
}

/** Model context window, only when the engine really reports one. */
async function probeContextWindow(plugin, sessionId) {
  try {
    const agent = plugin.ctx.get?.('agents')?.get?.(sessionId)
    const current = agent?.model?.current?.() || null
    const provider = String(current?.provider || current?.providerId || '')
    const model = String(current?.model || current?.modelId || current?.id || '')
    if (!provider || !model) return null
    const key = `${provider}/${model}`
    const cache = plugin._ctxWindow
    if (cache && cache.key === key && Date.now() - cache.at < 10 * 60 * 1000) return cache.window
    const llm = plugin.ctx.get?.('llm')
    let window = null
    if (llm && typeof llm.resolveModelInfo === 'function') {
      window = findWindowValue(await llm.resolveModelInfo(provider, model))
    }
    plugin._ctxWindow = { key, at: Date.now(), window }
    return window
  } catch {
    return null
  }
}

function compactThreshold(tokenMode, window) {
  const mode = normalizeTokenMode(tokenMode)
  if (window) {
    return { tokens: Math.floor(window * TOKEN_MODE_WINDOW_RATIO[mode]), percent: Math.round(TOKEN_MODE_WINDOW_RATIO[mode] * 100) }
  }
  return { tokens: TOKEN_MODE_CHAR_THRESHOLD[mode], percent: null }
}

function compactParts(plugin, sessionId) {
  const agent = plugin.ctx.get?.('agents')?.get?.(sessionId)
  const compaction = agent?.ctx?.get?.('compaction') ?? agent?.ctx?.compaction ?? plugin.ctx.get?.('compaction')
  const commands = plugin.ctx.get?.('commands')
  let viaCommand = false
  let available = !!(agent && compaction && typeof compaction.compactNow === 'function')
  if (!available && agent && commands && typeof commands.execute === 'function') {
    available = true
    viaCommand = true
  }
  return { agent, compaction, commands, available, viaCommand }
}

/**
 * Run one compaction (manual or auto). Never throws; records the outcome in
 * plugin state so the UI can show 上次压缩时间/结果/是否自动触发.
 * 保留最近原文 + 早期摘要是引擎 compactNow 的形态，我们只负责触发时机。
 */
async function runCompact(plugin, sessionId, { auto = false } = {}) {
  const c = ctxState(plugin)
  const { agent, compaction, commands, available, viaCommand } = compactParts(plugin, sessionId)
  const finish = (result) => {
    c.lastCompact = { at: Date.now(), auto: auto === true, ...result }
    c.sendsSinceCompact = 0
    if (result.compacted) {
      plugin._ctxEstimate = null
      const u = c.usage[sessionId]
      if (u) { u.lastInput = 0; u.lastOutput = 0; u.lastTotal = 0 }
    }
    try { plugin.store.save() } catch { /* ignore */ }
    return result
  }
  if (!available) {
    return finish({
      ok: false, compacted: false, errorKind: 'unavailable',
      message: '这台引擎版本还没启用上下文压缩，升级自带运行环境后就能用；现在不影响聊天，记忆照样单独保存',
    })
  }
  try {
    if (viaCommand) {
      const r = await commands.execute(agent, '/compact', [], noSignal())
      if (!r) {
        return finish({ ok: false, compacted: false, errorKind: 'unavailable', message: '引擎现在不认 /compact 命令（更新引擎环境后再试）' })
      }
      if (String(r.result?.kind || '') === 'success') {
        return finish({ ok: true, compacted: true, message: r.result?.text || '压缩好了：旧对话收成了摘要，长期记忆不会丢' })
      }
      return finish({ ok: false, compacted: false, errorKind: 'rejected', message: r.result?.text || '现在没压成' })
    }
    const result = await compaction.compactNow(agent, noSignal(), `xi-chat-${randomUUID()}`)
    if (!result) {
      return finish({ ok: true, compacted: false, message: '现在内容还不多，不用压缩' })
    }
    return finish({ ok: true, compacted: true, message: '压缩好了：旧对话收成了摘要，长期记忆不会丢' })
  } catch (e) {
    const msg = String(e?.message || '')
    if (msg.toLowerCase().includes('busy')) {
      return finish({ ok: false, compacted: false, errorKind: 'busy', message: '她这会儿正忙，等这一轮说完再压缩' })
    }
    if (msg.includes('no safe') || msg.includes('not smaller')) {
      return finish({ ok: false, compacted: false, errorKind: 'nothing', message: '现在没有能压缩的旧内容' })
    }
    return finish({ ok: false, compacted: false, errorKind: 'failed', message: '压缩没成：' + msg.slice(0, 120) })
  }
}

/**
 * 发送前自动压缩检查。任何一步失败都照常发送（fail-open，不丢对话）。
 * 返回本次是否尝试了自动压缩及其结果（没尝试回 null）。
 */
async function maybeAutoCompact(plugin, sessionId, body) {
  try {
    const c = ctxState(plugin)
    if (body && typeof body.tokenMode === 'string') {
      const mode = normalizeTokenMode(body.tokenMode)
      if (mode !== c.tokenMode) { c.tokenMode = mode; try { plugin.store.save() } catch { /* ignore */ } }
    }
    const state = await sessionState(plugin, sessionId)
    if (state?.running) return null
    c.sendsSinceCompact = (Number(c.sendsSinceCompact) || 0) + 1
    const usage = await estimateContext(plugin, sessionId)
    const window = await probeContextWindow(plugin, sessionId)
    const threshold = compactThreshold(c.tokenMode, window)
    if (!(usage.tokens > threshold.tokens)) return null
    const lastAt = Number(c.lastCompact?.at) || 0
    if (Date.now() - lastAt < COMPACT_COOLDOWN_MS) return null
    if (c.sendsSinceCompact < COMPACT_COOLDOWN_SENDS) return null
    const result = await runCompact(plugin, sessionId, { auto: true })
    return { attempted: true, usageTokens: usage.tokens, usageSource: usage.source, thresholdTokens: threshold.tokens, ...result }
  } catch {
    return null
  }
}

async function contextStatusPayload(plugin, sessionId) {
  const c = ctxState(plugin)
  if (!sessionId) {
    const threshold = compactThreshold(c.tokenMode, null)
    return {
      ok: true,
      available: false,
      noSession: true,
      usage: { tokens: 0, source: 'estimate', capped: false, updatedAt: null },
      window: null,
      windowKnown: false,
      tokenMode: c.tokenMode,
      thresholdTokens: threshold.tokens,
      thresholdPercent: threshold.percent,
      lastCompact: c.lastCompact || null,
      sendsSinceCompact: c.sendsSinceCompact,
      autoCompact: {
        enabled: true,
        cooldownMinutes: Math.round(COMPACT_COOLDOWN_MS / 60000),
        cooldownSends: COMPACT_COOLDOWN_SENDS,
      },
    }
  }
  const { compaction, available } = compactParts(plugin, sessionId)
  const cfg = compaction?.config || compaction?.options || compaction || {}
  const num = (...keys) => {
    for (const k of keys) {
      const v = Number(cfg?.[k])
      if (Number.isFinite(v) && v > 0) return v <= 1 ? Math.round(v * 100) : Math.round(v)
    }
    return null
  }
  const triggerPercent = num('triggerPercent', 'thresholdPercent', 'triggerRatio', 'thresholdRatio', 'threshold')
  const keepPercent = num('keepPercent', 'retainPercent', 'keepRatio', 'retainRatio')
  await scanLatestUsage(plugin, sessionId)
  const usage = await estimateContext(plugin, sessionId)
  const window = await probeContextWindow(plugin, sessionId)
  const threshold = compactThreshold(c.tokenMode, window)
  return {
    ok: true,
    available,
    ...(triggerPercent ? { triggerPercent } : {}),
    ...(keepPercent ? { keepPercent } : {}),
    usage,
    window: window || null,
    windowKnown: Boolean(window),
    tokenMode: c.tokenMode,
    thresholdTokens: threshold.tokens,
    thresholdPercent: threshold.percent,
    lastCompact: c.lastCompact || null,
    sendsSinceCompact: c.sendsSinceCompact,
    autoCompact: {
      enabled: true,
      cooldownMinutes: Math.round(COMPACT_COOLDOWN_MS / 60000),
      cooldownSends: COMPACT_COOLDOWN_SENDS,
    },
  }
}

function rememberAttachment(plugin, kind, ref) {
  if (!ref || !ref.attachmentId) return
  plugin.attachmentIndex.set(String(ref.attachmentId), { kind, ref: { ...ref } })
  if (plugin.attachmentIndex.size > 4000) {
    const first = plugin.attachmentIndex.keys().next().value
    if (first !== undefined) plugin.attachmentIndex.delete(first)
  }
}

function ensureAuthed(plugin, req, res, url, options) {
  if (plugin.auth.isAuthed(req, url, options)) return true
  sendError(res, 401, '需要登录')
  return false
}

function uploadPath(plugin, id) {
  return resolve(plugin.config.uploadDir, String(id))
}

function readUpload(plugin, id) {
  const uploads = plugin.store.state.uploads
  const meta = Object.prototype.hasOwnProperty.call(uploads, String(id)) ? uploads[String(id)] : undefined
  if (!meta || typeof meta !== 'object') throw new HttpError(400, '附件不存在或已过期')
  let bytes
  try {
    bytes = readFileSync(uploadPath(plugin, id))
  } catch {
    throw new HttpError(404, '附件文件不见了')
  }
  return { meta, bytes }
}

function sanitizeName(raw) {
  const base = String(raw ?? 'file').replace(/[/\\\0]/g, '_').replace(/\s+/g, ' ').trim()
  return (base || 'file').slice(0, 120)
}

function kindOf(mime, name) {
  const m = String(mime || '').toLowerCase()
  const n = String(name || '').toLowerCase()
  if (n.startsWith('voice-')) return 'voice'
  if (m.startsWith('image/')) return 'image'
  if (m.startsWith('audio/')) return 'voice'
  if (m.startsWith('video/')) return 'video'
  // mime 缺失/octet-stream 时按扩展名认：.mov/.mkv/.webm 视频、.ogg/.flac 音频
  const guessed = guessMimeFromName(n)
  const derived = kindFromMime(guessed)
  if (derived !== 'file') return derived
  if (m.startsWith('text/') || n.endsWith('.txt') || n.endsWith('.md')) return 'text'
  return 'file'
}

/** mime 不可用时用扩展名补真 mime，存下来给 App 正确分类/打开。 */
function effectiveMime(mime, name) {
  const m = String(mime || '').split(';')[0].trim().toLowerCase()
  if (m && m !== 'application/octet-stream') return m
  const guessed = guessMimeFromName(name)
  return guessed !== 'application/octet-stream' ? guessed : (m || 'application/octet-stream')
}

function makeRequestId(body) {
  const raw = body?.requestId ?? body?.clientMsgId ?? body?.id
  if (typeof raw === 'string' && /^[\w.:-]{1,120}$/.test(raw)) return raw
  return `wx-${randomUUID()}`
}

function mediaExtension(mime, fallback = '') {
  const table = {
    'audio/webm': '.webm', 'video/webm': '.webm', 'audio/mp4': '.m4a', 'audio/mpeg': '.mp3',
    'audio/wav': '.wav', 'audio/x-wav': '.wav', 'audio/ogg': '.ogg',
  }
  return table[String(mime || '').split(';')[0].trim().toLowerCase()] || fallback
}

/**
 * 把录音变成识别服务要的 16k 单声道 PCM16 WAV。
 *
 * 手机端录音本来就是 16k 单声道 WAV（MainActivity 的 AudioRecord），
 * 但旧实现不管什么格式一律调 ffmpeg 转码；自带运行环境（proot rootfs）
 * 里根本没装 ffmpeg，于是每条语音都在转码这步 ENOENT、报「音频转码失败」。
 * 现在 WAV 在纯 JS 里解码/混单声道/重采样，不依赖任何外部工具；
 * 只有 webm/m4a 这类压缩格式才走 ffmpeg，失败也说清是哪一步、怎么办。
 *
 * @returns {Promise<{wav: Buffer} | {error: string, status: number}>}
 */
function parseWav(bytes) {
  if (!bytes || bytes.length < 44) return null
  if (bytes.toString('ascii', 0, 4) !== 'RIFF' || bytes.toString('ascii', 8, 12) !== 'WAVE') return null
  let fmt = null
  let data = null
  let pos = 12
  while (pos + 8 <= bytes.length) {
    const id = bytes.toString('ascii', pos, pos + 4)
    const size = bytes.readUInt32LE(pos + 4)
    const start = pos + 8
    const avail = Math.min(size, bytes.length - start)
    if (avail < 0) break
    if (id === 'fmt ' && avail >= 16) {
      let format = bytes.readUInt16LE(start)
      // WAVE_FORMAT_EXTENSIBLE：真格式在 SubFormat GUID 的头两字节
      if (format === 0xfffe && avail >= 26) format = bytes.readUInt16LE(start + 24)
      fmt = {
        format,
        channels: bytes.readUInt16LE(start + 2),
        sampleRate: bytes.readUInt32LE(start + 4),
        bitsPerSample: bytes.readUInt16LE(start + 14),
      }
    } else if (id === 'data') {
      data = bytes.subarray(start, start + avail)
    }
    if (size > bytes.length - start) break // 声明长度超过实际字节：截断文件，停在这里
    pos = start + size + (size % 2)
  }
  if (!fmt || !data) return null
  return { ...fmt, data }
}

/** PCM/浮点 WAV → 16k 单声道 PCM16 WAV；不支持的编码返回 null（交给 ffmpeg）。 */
function wavTo16kMono(parsed) {
  const { format, channels, sampleRate, bitsPerSample, data } = parsed
  if (channels < 1 || channels > 8 || sampleRate < 1000 || sampleRate > 384000) return null
  const bytesPerSample = Math.ceil(bitsPerSample / 8)
  if (![1, 2, 3, 4, 8].includes(bytesPerSample)) return null
  if (format === 1 && ![8, 16, 24, 32].includes(bitsPerSample)) return null
  if (format === 3 && ![32, 64].includes(bitsPerSample)) return null
  if (format !== 1 && format !== 3) return null
  const frameBytes = bytesPerSample * channels
  const frames = Math.floor(data.length / frameBytes)
  if (frames === 0) return Buffer.alloc(0)
  const readSample = (off) => {
    if (format === 3) return bitsPerSample === 32 ? data.readFloatLE(off) : data.readDoubleLE(off)
    switch (bitsPerSample) {
      case 8: return (data[off] - 128) / 128
      case 16: return data.readInt16LE(off) / 32768
      case 24: {
        const v = data[off] | (data[off + 1] << 8) | (data[off + 2] << 16)
        return (v & 0x800000 ? v - 0x1000000 : v) / 8388608
      }
      default: return data.readInt32LE(off) / 2147483648
    }
  }
  const mono = new Float32Array(frames)
  for (let i = 0; i < frames; i++) {
    let sum = 0
    for (let c = 0; c < channels; c++) sum += readSample(i * frameBytes + c * bytesPerSample)
    mono[i] = sum / channels
  }
  const outFrames = Math.max(1, Math.round((frames * 16000) / sampleRate))
  const pcm = Buffer.alloc(outFrames * 2)
  for (let i = 0; i < outFrames; i++) {
    const at = (i * sampleRate) / 16000
    const lo = Math.min(frames - 1, Math.floor(at))
    const hi = Math.min(frames - 1, lo + 1)
    const v = mono[lo] + (mono[hi] - mono[lo]) * (at - lo)
    const clamped = Math.max(-1, Math.min(1, Number.isFinite(v) ? v : 0))
    pcm.writeInt16LE(Math.round(clamped * 32767), i * 2)
  }
  return pcmToWav(pcm, 16000)
}

async function toWav(plugin, bytes, mime, name) {
  if (!bytes || bytes.length === 0) {
    return { error: '录音是空的，没收到声音。按住多说一会儿再松手。', status: 400 }
  }
  const parsed = parseWav(bytes)
  if (parsed) {
    const wav = wavTo16kMono(parsed)
    if (wav && wav.length > 44) return { wav }
    if (wav) return { error: '录音太短，里面没有声音。按住多说一会儿再松手。', status: 400 }
    // WAV 容器但编码少见（如 a-law）：落到下面的 ffmpeg 兜底
  } else if (String(mime || '').toLowerCase().includes('wav') || String(name || '').toLowerCase().endsWith('.wav')) {
    return { error: '录音文件不完整，识别不了。重新录一次；还不行就先打字发。', status: 400 }
  }
  const dir = plugin.config.uploadDir
  const ext = mediaExtension(mime, extname(String(name || '')) || '.bin')
  const input = join(dir, `tmp-${randomUUID()}${ext}`)
  const output = join(dir, `tmp-${randomUUID()}.wav`)
  try {
    mkdirSync(dir, { recursive: true })
    writeFileSync(input, bytes)
    await execFileAsync(plugin.config.ffmpegPath, [
      '-y', '-v', 'error', '-i', input, '-ac', '1', '-ar', '16000',
      '-c:a', 'pcm_s16le', '-map_metadata', '-1', '-fflags', '+bitexact',
      '-f', 'wav', output,
    ], { timeout: 30000, maxBuffer: 8 * 1024 * 1024 })
    const wav = readFileSync(output)
    if (wav.length <= 44) {
      return { error: '录音太短，里面没有声音。按住多说一会儿再松手。', status: 400 }
    }
    return { wav }
  } catch (e) {
    if (e?.code === 'ENOENT') {
      return {
        // 文案控制在 60 字内：聊天页超过就只显示笼统话术，真因会被吞掉
        error: '引擎没装转码工具（ffmpeg），这种格式转不了。去「语音」换自定义识别，或打字发。',
        status: 503,
      }
    }
    if (e?.killed || e?.code === 'ETIMEDOUT') {
      return { error: '音频转码超时，录音可能太长。录短一点再试，或先打字发。', status: 503 }
    }
    return {
      error: `音频转码没成：解不开这段录音（${String(mime || ext || '未知').slice(0, 24)}）。重新录一次再发。`,
      status: 400,
    }
  } finally {
    for (const file of [input, output]) {
      try { unlinkSync(file) } catch { /* ignore */ }
    }
  }
}


/** 视频时长：ffmpeg -i 的 stderr 里读 Duration，读不到返回 0（不编造）。 */
async function probeVideoDuration(plugin, input) {
  try {
    await execFileAsync(plugin.config.ffmpegPath, ['-i', input], { timeout: 15000 })
    return 0
  } catch (e) {
    const m = String(e?.stderr || '').match(/Duration:\s*(\d+):(\d+):([\d.]+)/)
    if (!m) return 0
    return Number(m[1]) * 3600 + Number(m[2]) * 60 + Number(m[3])
  }
}

/**
 * 视频理解：按时间均匀抽画面帧（图片给模型看）+ 抽声音转文字。
 * 抽不到帧就返回空，调用方如实说明，绝不假装看过。
 */
async function understandVideo(plugin, meta, bytes) {
  const dir = plugin.config.uploadDir
  mkdirSync(dir, { recursive: true })
  const ext = mediaExtension(meta.mime, extname(String(meta.name || '')) || '.mp4')
  const input = join(dir, `tmp-${randomUUID()}${ext}`)
  const frameFiles = []
  try {
    writeFileSync(input, bytes)
    const duration = await probeVideoDuration(plugin, input)
    const count = duration <= 0 ? 4 : duration <= 10 ? 4 : duration <= 60 ? 6 : 8
    const frames = []
    for (let i = 0; i < count; i++) {
      // 均匀取点，避开首尾黑帧
      const at = duration > 0 ? Math.max(0.1, (duration * (i + 0.5)) / count) : i * 2
      const out = join(dir, `tmp-${randomUUID()}.jpg`)
      frameFiles.push(out)
      try {
        await execFileAsync(plugin.config.ffmpegPath, [
          '-y', '-v', 'error', '-ss', String(at.toFixed(2)), '-i', input,
          '-frames:v', '1', '-vf', 'scale=640:-2', '-q:v', '5', out,
        ], { timeout: 30000, maxBuffer: 8 * 1024 * 1024 })
        const data = readFileSync(out)
        if (data.length > 1024) frames.push({ at: Math.round(at * 10) / 10, bytes: data })
      } catch { /* 这一帧抽不到就跳过 */ }
    }
    let transcript = null
    if (plugin.config.voiceTranscribe !== false) {
      transcript = await transcribeVoice(plugin, meta, bytes).catch(() => null)
    }
    return { duration: Math.round(duration * 10) / 10, frames, transcript }
  } catch {
    return { duration: 0, frames: [], transcript: null }
  } finally {
    for (const f of [input, ...frameFiles]) {
      try { unlinkSync(f) } catch { /* ignore */ }
    }
  }
}

async function transcribeVoice(plugin, meta, bytes) {
  // DSH's speechController validates a WAV header; the browser records webm/mp4.
  const converted = await toWav(plugin, bytes, meta.mime, meta.name)
  if (!converted.wav) return null
  const wav = converted.wav
  const speech = plugin.ctx.get?.('speechController')
  if (speech && typeof speech.transcribe === 'function') {
    try {
      const transcript = await speech.transcribe({ audioBase64: wav.toString('base64') }, noSignal())
      const text = String(transcript?.text ?? '').trim()
      if (text) return text
    } catch { /* 落到自定义识别兜底 */ }
  }
  // 自定义识别（语音页配的 OpenAI 兼容服务）兜底：以前语音消息
  // 只走 speechController，用户配了自定义识别、引擎没装内置
  // 识别时转写必失败，角色只能回「没听清」。
  try {
    const vcfg = plugin.store.state.voice?.asr || {}
    if (vcfg.provider !== 'openai' || !vcfg.baseURL) return null
    const key = await voiceKey(plugin, vcfg.keyRef)
    const base = String(vcfg.baseURL).replace(/\/+$/, '')
    const fm = new FormData()
    fm.append('file', new Blob([wav], { type: 'audio/wav' }), 'audio.wav')
    fm.append('model', resolveVoicePreset('asr', vcfg.baseURL, vcfg.model).model)
    const lang = String(vcfg.lang || '').trim()
    if (lang) fm.append('language', lang)
    const r = await fetch(base + '/audio/transcriptions', {
      method: 'POST',
      headers: key ? { Authorization: 'Bearer ' + key } : {},
      body: fm,
      signal: AbortSignal.timeout(60000),
    })
    if (!r.ok) return null
    const j = await r.json().catch(() => null)
    const text = String(j?.text || '').trim()
    return text || null
  } catch {
    return null
  }
}

/** Walk backwards through cold-safe session pages. */
async function loadAllMessages(plugin, sessionId, pageLimit = 200, maxPages = 30) {
  let beforeSeq
  const pages = []
  for (let i = 0; i < maxPages; i++) {
    const page = await plugin.ctx.sessionController.events({
      address: { kind: 'session', sessionId },
      ...(beforeSeq !== undefined ? { beforeSeq } : {}),
      maxMessages: pageLimit,
    }, noSignal())
    const records = page?.records || []
    pages.push(records)
    if (!page?.hasMore || records.length === 0) break
    const firstSeq = records[0]?.event?.seq
    if (!Number.isFinite(firstSeq) || (beforeSeq !== undefined && firstSeq >= beforeSeq)) break
    beforeSeq = firstSeq
  }
  pages.reverse()
  const onRef = (kind, ref) => rememberAttachment(plugin, kind, ref)
  const messages = []
  for (const records of pages) messages.push(...mapHistoryRecords(records, { onRef }))
  return messages
}

function pcmToWav(pcm, sampleRate) {
  const header = Buffer.alloc(44)
  header.write('RIFF', 0)
  header.writeUInt32LE(36 + pcm.length, 4)
  header.write('WAVE', 8)
  header.write('fmt ', 12)
  header.writeUInt32LE(16, 16)
  header.writeUInt16LE(1, 20) // PCM
  header.writeUInt16LE(1, 22) // mono
  header.writeUInt32LE(sampleRate, 24)
  header.writeUInt32LE(sampleRate * 2, 28)
  header.writeUInt16LE(2, 32)
  header.writeUInt16LE(16, 34)
  header.write('data', 36)
  header.writeUInt32LE(pcm.length, 40)
  return Buffer.concat([header, pcm])
}

function wavDuration(buf) {
  try {
    if (buf.length < 44 || buf.toString('ascii', 0, 4) !== 'RIFF') return 0
    let pos = 12
    let byteRate = 0
    let dataLen = 0
    while (pos + 8 <= buf.length) {
      const id = buf.toString('ascii', pos, pos + 4)
      const size = buf.readUInt32LE(pos + 4)
      if (id === 'fmt ' && pos + 24 <= buf.length) byteRate = buf.readUInt32LE(pos + 16)
      if (id === 'data') dataLen = size
      pos += 8 + size + (size % 2)
    }
    return byteRate > 0 ? Math.round((dataLen / byteRate) * 10) / 10 : 0
  } catch { return 0 }
}

/* ----------------------------------------------------------------- handlers */

async function handleLogin(plugin, req, res) {
  const body = await readJson(req, 64 * 1024)
  if (!plugin.auth.isConfigured()) throw new HttpError(503, 'PIN 还没配置（检查 pinFile 或 pin）')
  if (!plugin.auth.checkPin(body.pin)) {
    sendJson(res, 401, { ok: false, error: '暗号不对' })
    return
  }
  res.writeHead(200, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'Set-Cookie': plugin.auth.cookieHeader(),
  })
  res.end('{"ok":true}')
}

function attachVoiceToHistory(plugin, messages) {
  const uploads = Object.values(plugin.store?.state?.uploads || {})
  const voices = uploads.filter((item) => item && item.kind === 'voice')
  // 回复语音条：合成时记下消息 id -> 附件，重进聊天还在气泡里
  const voiceReplies = plugin.store?.state?.voiceReplies || {}
  for (const msg of messages || []) {
    if (!msg || msg.role !== 'assistant') continue
    const att = voiceReplies[String(msg.id || '')]
    if (!att || !att.id) continue
    const atts = Array.isArray(msg.attachments) ? msg.attachments.slice() : []
    if (!atts.some((a) => a && String(a.id) === String(att.id))) {
      atts.push({ ...att, kind: 'voice' })
      msg.attachments = atts
    }
  }
  for (const msg of messages || []) {
    if (!msg || msg.role !== 'user') continue
    const text = String(msg.text || '')
    const hasVoice = Array.isArray(msg.attachments) && msg.attachments.some((att) => {
      if (!att) return false
      const mime = String(att.mime || '')
      return att.kind === 'voice' || mime.indexOf('audio/') === 0
    })
    if (!text.includes('[语音消息') && !hasVoice) continue
    const durMatch = text.match(/([\d.]+)\s*秒/)
    const dur = durMatch ? Number(durMatch[1]) : undefined
    let atts = Array.isArray(msg.attachments) ? msg.attachments.slice() : []
    for (const att of atts) {
      if (!att) continue
      if (String(att.mime || '').indexOf('audio/') === 0) {
        att.kind = 'voice'
        if (!att.dur && dur) att.dur = dur
      }
    }
    if (!atts.some((att) => att && att.kind === 'voice') && dur) {
      const nameMatch = text.match(/voice-[A-Za-z0-9._-]+\.(?:m4a|webm|wav|mp3)/i)
      let match = nameMatch ? voices.find((item) => item.name === nameMatch[0]) : null
      if (!match) {
        match = voices
          .filter((item) => Math.abs(Number(item.dur) - dur) < 0.25)
          .sort((a, b) => Math.abs(Number(a.createdAt) - Number(msg.time)) - Math.abs(Number(b.createdAt) - Number(msg.time)))[0]
      }
      if (match) {
        const att = {
          id: match.id,
          name: match.name,
          mime: match.mime || 'audio/mp4',
          size: match.size || 0,
          kind: 'voice',
          dur: Number(match.dur) || dur,
        }
        atts = atts.concat([att])
      }
    }
    if (atts.length) msg.attachments = atts
  }
}

/* 角色发文件通道：正文约定标记 [[xi-file:/绝对/或/相对路径]]，
   也认 Markdown 本地文件链接 [名字](/路径/文件.pdf)。
   引擎把文件登记成真附件（复制进 uploads、/api/att 能下载），
   App 里就是能点开/下载/安装的文件卡，不再是死文字路径。
   安全边界：只许工作区类目录，隐藏目录与疑似密钥文件一律不发，
   大小不超上传上限；发不了就把原因写回正文，不假装发了。 */
const ROLE_FILE_MARKER = /\[\[xi-file:([^\]\n]+)\]\]|\[[^\]]*\]\((\/[^)\s]+)\)/g
const ROLE_FILE_DENY_NAME = /(^\.env|\.env$|credentials?|secrets?|password|passwd|pin\.txt|state\.json|id_rsa|\.pem$|\.key$|token)/i

function roleFileRoots(plugin) {
  const roots = []
  if (plugin.config.cwd) roots.push(resolve(plugin.config.cwd))
  roots.push(resolve('/root/workspace'))
  roots.push(resolve(plugin.config.uploadDir))
  try { roots.push(resolve(process.cwd())) } catch { /* ignore */ }
  return [...new Set(roots)]
}

function resolveRoleFile(plugin, rawPath) {
  const raw = String(rawPath || '').trim().replace(/^["']|["']$/g, '')
  if (!raw || raw.includes('\0')) return { error: '路径不对' }
  const roots = roleFileRoots(plugin)
  const candidates = isAbsolute(raw)
    ? [resolve(raw)]
    : roots.map((r) => resolve(r, raw))
  for (const file of candidates) {
    const inside = roots.some((r) => file === r || file.startsWith(r + sep))
    if (!inside) continue
    const segments = file.split(sep).filter(Boolean)
    if (segments.some((s) => s.startsWith('.'))) return { error: '隐藏目录里的文件不发' }
    if (ROLE_FILE_DENY_NAME.test(basename(file))) return { error: '这类文件不发' }
    let stat
    try { stat = statSync(file) } catch { continue }
    if (!stat.isFile()) return { error: '不是文件' }
    if (stat.size > plugin.config.maxUploadBytes) {
      return { error: `文件太大（${Math.round(stat.size / 1024 / 1024)}MB），发不了` }
    }
    return { file, stat }
  }
  return { error: '文件没找到，或不在能发的目录里' }
}

function registerRoleFile(plugin, file, stat) {
  const name = sanitizeName(basename(file))
  const mime = guessMimeFromName(name)
  const hash = createHash('sha256')
    .update(`${file}\n${stat.size}\n${Math.round(stat.mtimeMs)}`)
    .digest('hex').slice(0, 24)
  const id = `rf-${hash}`
  const uploads = plugin.store.state.uploads || (plugin.store.state.uploads = {})
  if (!uploads[id]) {
    mkdirSync(plugin.config.uploadDir, { recursive: true })
    copyFileSync(file, join(plugin.config.uploadDir, id))
    uploads[id] = {
      id, name, mime, size: stat.size,
      kind: kindFromMime(mime), createdAt: Date.now(), fromRole: true,
    }
    plugin.store.save()
  }
  const meta = uploads[id]
  return { id, name: meta.name, mime: meta.mime, size: meta.size, kind: meta.kind }
}

/** 把一条助手消息正文里的发文件标记转成附件；返回是否改动。 */
export function attachRoleFiles(plugin, message) {
  if (!message || message.role !== 'assistant' || typeof message.text !== 'string') return false
  if (!message.text.includes('[[xi-file:') && !/\]\(\//.test(message.text)) return false
  const atts = Array.isArray(message.attachments) ? message.attachments.slice() : []
  let changed = false
  message.text = message.text.replace(ROLE_FILE_MARKER, (whole, markerPath, linkPath) => {
    const rawPath = markerPath || linkPath || ''
    // Markdown 链接只认带扩展名的本地文件，普通站内路径不误吞
    if (linkPath && !/\.[A-Za-z0-9]{1,10}$/.test(linkPath)) return whole
    changed = true
    const { file, stat, error } = resolveRoleFile(plugin, rawPath)
    if (error) return `[文件没发成：${basename(String(rawPath)) || '文件'}，${error}]`
    try {
      const att = registerRoleFile(plugin, file, stat)
      if (!atts.some((a) => a && String(a.id) === att.id)) atts.push(att)
      return ''
    } catch {
      return `[文件没发成：${basename(file)}，登记附件失败]`
    }
  }).replace(/\n{3,}/g, '\n\n').trim()
  if (atts.length) message.attachments = atts
  return changed
}

/* 角色帮调声音通道：用户在聊天里确认音色 ID 后，角色在正文单独写一行
   [[xi-voice:音色ID]] 或 [[xi-voice:音色ID|模型名]]，引擎把标记转成
   voiceProposal 提议卡数据（正文里不露标记）。这里只提议、不直接改
   配置：App 里用户点「确认保存并试听」才真保存，防角色被带偏乱改。
   标记只能带音色 ID/模型，带不了地址和钥匙。 */
const ROLE_VOICE_MARKER = /\[\[xi-voice:([^\]\n]+)\]\]/g
export function attachVoiceProposal(plugin, message) {
  if (!message || message.role !== 'assistant' || typeof message.text !== 'string') return false
  if (!message.text.includes('[[xi-voice:')) return false
  let proposal = null
  message.text = message.text.replace(ROLE_VOICE_MARKER, (whole, raw) => {
    const [voicePart, modelPart] = String(raw).split('|')
    const voice = String(voicePart || '').trim().slice(0, 200)
    const model = String(modelPart || '').trim().slice(0, 200)
    if (voice && !/\s/.test(voice)) proposal = { voice, ...(model ? { model } : {}) }
    return ''
  }).replace(/\n{3,}/g, '\n\n').trim()
  if (proposal) message.voiceProposal = proposal
  return Boolean(proposal)
}

function attachRoleFilesToHistory(plugin, messages) {
  for (const msg of messages || []) {
    try { attachRoleFiles(plugin, msg) } catch { /* 单条失败不挡历史 */ }
  }
}

async function handleHistory(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const limit = clampInt(url.searchParams.get('limit'), 1, 500, 100)
  const beforeRaw = url.searchParams.get('before')
  const beforeSeq = /^\d+$/.test(String(beforeRaw || '')) ? Number(beforeRaw) : undefined
  const sessionId = await optionalBoundSessionId(plugin)
  if (!sessionId) {
    sendJson(res, 200, {
      ok: true, sessionId: '', messages: [], tools: [], hasMore: false,
      nextBefore: null, total: 0, title: '', status: 'idle', noSession: true,
    })
    return
  }
  const page = await plugin.ctx.sessionController.events({
    address: { kind: 'session', sessionId },
    ...(beforeSeq !== undefined ? { beforeSeq } : {}),
    maxMessages: limit,
  }, noSignal())
  const messages = mapHistoryRecords(page?.records || [], {
    onRef: (kind, ref) => rememberAttachment(plugin, kind, ref),
  })
  const tools = mapToolRecords(page?.records || [])
  for (const m of messages) {
    if (m && typeof m.text === 'string') m.text = stripTimeMarkers(m.text)
  }
  attachVoiceToHistory(plugin, messages)
  attachRoleFilesToHistory(plugin, messages)
  for (const m of messages) {
    try { attachVoiceProposal(plugin, m) } catch { /* 单条失败不挡历史 */ }
  }
  const [title, state] = await Promise.all([sessionTitle(plugin, sessionId), sessionState(plugin, sessionId)])
  sendJson(res, 200, {
    ok: true,
    sessionId,
    messages,
    tools,
    hasMore: page?.hasMore === true,
    nextBefore: page?.hasMore === true ? (page?.records?.[0]?.event?.seq ?? null) : null,
    total: messages.length,
    title,
    status: state?.running ? 'thinking' : 'idle',
  })
}

async function handleSend(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, plugin.config.maxBodyBytes)
  const text = String(body.text ?? '').trim()
  const rawAtts = Array.isArray(body.attachments) ? body.attachments.slice(0, 16) : []
  const attIds = rawAtts
    .map((raw) => (raw && typeof raw === 'object' ? String(raw.id || '') : String(raw || '')))
    .filter(Boolean)
  if (!text && attIds.length === 0) throw new HttpError(400, '空消息')

  const sessionId = await boundSessionId(plugin)
  const content = []
  let textOut = text
  const notes = []

  const quote = body.quote && typeof body.quote === 'object' ? body.quote : null
  if (quote && typeof quote.id === 'string' && quote.id && typeof quote.text === 'string' && quote.text.trim()) {
    const who = quote.role === 'user' ? '用户自己之前说的' : '你之前说的'
    textOut = `[用户引用了${who}：「${quote.text.slice(0, 300)}」]\n` + textOut
  }

  for (const attId of attIds) {
    const { meta, bytes } = readUpload(plugin, attId)
    if (meta.kind === 'image') {
      const mediaType = String(meta.mime || 'image/png').split(';')[0].trim().toLowerCase() || 'image/png'
      content.push({
        type: 'image',
        mediaType,
        data: bytes.toString('base64'),
        ...(meta.name ? { name: meta.name } : {}),
      })
      continue
    }
    if (meta.kind === 'voice') {
      // 客户端已用手机自带识别转好文字随消息发来时，不再重复转写，
      // 更不能一边有文字一边报「没能转成文字」把角色带偏。
      const clientTranscript = /\[语音消息\]\s*\n(.+)/s.exec(textOut)?.[1]?.trim()
      const transcript = clientTranscript || (plugin.config.voiceTranscribe ? await transcribeVoice(plugin, meta, bytes) : null)
      if (transcript && !clientTranscript) notes.push(`[语音消息${meta.dur ? ` ${meta.dur} 秒` : ''}]\n${transcript}`)
      else if (!transcript) notes.push(`[语音消息${meta.dur ? ` ${meta.dur} 秒` : ''}：这条语音没能转成文字。不要用任何工具或命令去找语音文件，直接自然回应，并请对方打字或再发一次。]`)
      const voiceUploads = plugin.ctx.get?.('fileUploads')
      if (voiceUploads && typeof voiceUploads.uploadStream === 'function') {
        try {
          const value = await voiceUploads.uploadStream({
            sessionId,
            data: (async function* () { yield bytes })(),
            name: meta.name || 'voice.m4a',
          })
          if (value?.receiptId) content.push({ type: 'file', receiptId: value.receiptId })
        } catch { /* keep the text note when file staging fails */ }
      }
      continue
    }
    if (meta.kind === 'video') {
      const seen = await understandVideo(plugin, meta, bytes)
      if (seen.frames.length) {
        for (const f of seen.frames) {
          content.push({
            type: 'image',
            mediaType: 'image/jpeg',
            data: f.bytes.toString('base64'),
            name: `${meta.name || 'video'} @${f.at}s`,
          })
        }
        const times = seen.frames.map((f) => `${f.at}秒`).join('、')
        notes.push(
          `[视频消息 ${meta.name || ''}${seen.duration ? `，时长约 ${seen.duration} 秒` : ''}]\n` +
          `下面 ${seen.frames.length} 张图是按时间从视频里抽的画面（依次是 ${times}），请结合画面理解这个视频，不要用工具去找视频文件。` +
          (seen.transcript ? `\n视频里的声音转成文字是：\n${seen.transcript}` : '\n视频里的声音没能转成文字（可能没声音或识别不了），只根据画面回应，不要编造台词。')
        )
      } else {
        notes.push(
          `[视频消息 ${meta.name || ''}：这个视频没能抽出画面（格式或文件有问题），你没有真的看到它。不要用工具找文件，如实告诉对方没看成，请他发截图或换个短一点的视频。]` +
          (seen.transcript ? `\n不过声音转成了文字：\n${seen.transcript}` : '')
        )
      }
      continue
    }
    const fileUploads = plugin.ctx.get?.('fileUploads')
    let staged = false
    if (fileUploads && typeof fileUploads.uploadStream === 'function') {
      try {
        const value = await fileUploads.uploadStream({
          sessionId,
          data: (async function* () { yield bytes })(),
          name: meta.name || 'file',
        })
        if (value?.receiptId) {
          content.push({ type: 'file', receiptId: value.receiptId })
          staged = true
        }
      } catch {
        staged = false
      }
    }
    if (!staged) notes.push(`[附件 ${meta.name} 已保存在本机：${uploadPath(plugin, attId)}]`)
  }

  if (notes.length) textOut = (textOut ? `${textOut}\n\n` : '') + notes.join('\n')
  if (textOut.trim()) {
    let stamp = new Date().toISOString()
    try {
      const parts = new Intl.DateTimeFormat('zh-CN', {
        timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
        weekday: 'short', hour: '2-digit', minute: '2-digit', hour12: false,
      }).formatToParts(new Date())
      const get = (t) => (parts.find((x) => x.type === t)?.value || '')
      stamp = `${get('year')}-${get('month')}-${get('day')} ${get('weekday')} ${get('hour')}:${get('minute')}（北京时间）`
    } catch { /* keep iso */ }
    textOut = `[[time:${stamp}]]\n${textOut}` // 隐藏标记，客户端显示时剥离
  }
  if (textOut.trim()) content.unshift({ type: 'text', text: textOut })
  if (content.length === 0) throw new HttpError(400, '消息内容为空')

  try { updateMood(plugin, text) } catch { /* mood is best-effort */ }
  const state = await sessionState(plugin, sessionId)
  const running = state?.running === true
  let hasPendingApproval = false
  for (const entry of plugin.approvals?.pending?.values() || []) {
    if (entry?.info?.sessionId === sessionId) { hasPendingApproval = true; break }
  }
  const mode = body.steer === false
    ? 'queue'
    : (hasPendingApproval && body.steer !== true ? 'queue' : (body.steer === true || running ? 'steer' : 'queue'))
  const requestId = makeRequestId(body)
  // 发送前自动压缩：超阈值且冷却外先压再发；失败照常发送，不挡聊天。
  const autoCompact = !running ? await maybeAutoCompact(plugin, sessionId, body) : null
  await plugin.ctx.sessionController.prompt({ requestId, sessionId, mode, content }, noSignal())
  sendJson(res, 200, {
    ok: true, queued: true, steer: mode === 'steer', id: requestId,
    ...(autoCompact ? { autoCompact } : {}),
  })
}

async function handleCancel(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  if (!sessionId) {
    sendJson(res, 409, { ok: false, error: '现在没有在回复呀' })
    return
  }
  const state = await sessionState(plugin, sessionId)
  if (!state?.running) {
    sendJson(res, 409, { ok: false, error: '现在没有在回复呀' })
    return
  }
  plugin.ctx.sessionController.cancel({ sessionId })
  sendJson(res, 200, { ok: true })
}

async function handleUpload(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const body = await readJson(req, plugin.config.maxBodyBytes)
  const parsed = parseDataUrl(body.data)
  if (parsed.bytes.length > plugin.config.maxUploadBytes) throw new HttpError(413, '文件太大')
  const name = sanitizeName(body.name || 'file')
  const mime = effectiveMime(
    String(body.mime || parsed.mime || 'application/octet-stream').slice(0, 120), name)
  const id = `up-${randomUUID()}`
  const kind = kindOf(mime, name)
  const dur = Number.isFinite(Number(body.dur)) ? Math.round(Number(body.dur) * 10) / 10 : undefined
  mkdirSync(plugin.config.uploadDir, { recursive: true })
  writeFileSync(join(plugin.config.uploadDir, id), parsed.bytes)
  const meta = { id, name, mime, size: parsed.bytes.length, kind, ...(dur !== undefined ? { dur } : {}), createdAt: Date.now() }
  plugin.store.state.uploads[id] = meta
  plugin.store.save()
  const attachment = { id, name, mime, size: meta.size, kind }
  if (dur !== undefined) attachment.dur = dur
  sendJson(res, 200, { ok: true, attachment })
}

async function handleAtt(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url, { allowPinQuery: true })) return
  const id = String(url.searchParams.get('id') || '')
  if (!id) throw new HttpError(400, '缺少 id')
  const uploads = plugin.store.state.uploads
  const meta = Object.prototype.hasOwnProperty.call(uploads, id) ? uploads[id] : undefined
  if (meta) {
    let stat
    try { stat = statSync(uploadPath(plugin, id)) } catch { throw new HttpError(404, '没有这个附件') }
    res.writeHead(200, {
      'Content-Type': meta.mime || 'application/octet-stream',
      'Content-Length': stat.size,
      'Cache-Control': 'public, max-age=86400',
    })
    if (req.method === 'HEAD') { res.end(); return }
    createReadStream(uploadPath(plugin, id)).on('error', () => { try { res.destroy() } catch { /* ignore */ } }).pipe(res)
    return
  }
  const indexed = plugin.attachmentIndex.get(id)
  const attachments = plugin.ctx.get?.('attachments')
  if (indexed && attachments) {
    if (indexed.kind === 'image' && typeof attachments.readImage === 'function') {
      const stored = await attachments.readImage(indexed.ref, noSignal())
      const data = Buffer.from(stored?.data ?? [])
      res.writeHead(200, {
        'Content-Type': indexed.ref.mediaType || 'image/png',
        'Content-Length': data.length,
        'Cache-Control': 'public, max-age=86400',
      })
      if (req.method === 'HEAD') { res.end(); return }
      res.end(data)
      return
    }
    if (indexed.kind === 'file' && typeof attachments.readFileStream === 'function') {
      res.writeHead(200, {
        'Content-Type': 'application/octet-stream',
        'Cache-Control': 'public, max-age=86400',
      })
      if (req.method === 'HEAD') { res.end(); return }
      for await (const chunk of attachments.readFileStream(indexed.ref, noSignal())) res.write(chunk)
      res.end()
      return
    }
  }
  throw new HttpError(404, '没有这个附件')
}

async function handleAsr(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const body = await readJson(req, plugin.config.maxBodyBytes)
  const parsed = parseDataUrl(body.data)
  const vcfg = plugin.store.state.voice?.asr || {}
  let mode = String(body.mode || '').trim() || (vcfg.provider === 'openai' && vcfg.baseURL ? 'openai' : 'auto')
  // DeepSeek/自动识别靠引擎插件，插件不在时以前直接 503，
  // 明明配好了自定义识别也用不上。配了就自动落到自定义，
  // 没配才如实报缺插件（不假装 DeepSeek 在识别）。
  if (mode !== 'openai' && vcfg.baseURL) {
    const speech0 = plugin.ctx.get?.('speechController')
    if (!speech0 || typeof speech0.transcribe !== 'function') mode = 'openai'
  }
  if (mode === 'openai') {
    if (!vcfg.baseURL) throw new HttpError(400, '还没配置自定义识别服务地址，去「语音」填好再试，或先打字发')
    const key = await voiceKey(plugin, vcfg.keyRef)
    const base = String(vcfg.baseURL).replace(/\/+$/, '')
    try {
      const fm = new FormData()
      // 文件名带真扩展名：不少识别服务靠它判断格式，audio.bin 会被直接拒
      const ext = mediaExtension(parsed.mime, '.wav')
      fm.append('file', new Blob([parsed.bytes], { type: parsed.mime || 'audio/wav' }), `audio${ext}`)
      fm.append('model', resolveVoicePreset('asr', vcfg.baseURL, vcfg.model).model)
      const lang = String(body.lang || vcfg.lang || '').trim()
      if (lang) fm.append('language', lang)
      const r = await fetch(base + '/audio/transcriptions', {
        method: 'POST',
        headers: key ? { Authorization: 'Bearer ' + key } : {},
        body: fm,
        signal: AbortSignal.timeout(60000),
      })
      const t = await r.text()
      let j = null
      try { j = JSON.parse(t) } catch {}
      if (!r.ok) throw new HttpError(503, '识别服务出错：' + (j?.error?.message || t.slice(0, 120) || ('HTTP ' + r.status)))
      sendJson(res, 200, { ok: true, text: String(j?.text || '').trim() })
      return
    } catch (e) {
      if (e instanceof HttpError) throw e
      throw new HttpError(503, '识别服务连不上：' + (e?.message || '网络不通'))
    }
  }
  const speech = plugin.ctx.get?.('speechController')
  if (!speech || typeof speech.transcribe !== 'function') {
    throw new HttpError(503, deepseekVoiceMissingMessage('asr', await deepseekVoiceState(plugin, 'asr')))
  }
  const converted = await toWav(plugin, parsed.bytes, parsed.mime, `audio${mediaExtension(parsed.mime, '.bin')}`)
  if (!converted.wav) throw new HttpError(converted.status || 400, converted.error)
  try {
    const transcript = await speech.transcribe({ audioBase64: converted.wav.toString('base64') }, noSignal())
    sendJson(res, 200, { ok: true, text: String(transcript?.text ?? '') })
  } catch (error) {
    throw new HttpError(503, `录音转好了，但识别没认出来：${String(error?.message || '服务不可用').slice(0, 20)}。再录一次，或换自定义识别。`)
  }
}

async function voiceKey(plugin, ref) {
  if (!ref) return ''
  try {
    const creds = plugin.ctx.get?.('credentials')
    const got = creds?.resolve ? await creds.resolve(ref) : null
    return got?.value ? String(got.value) : ''
  } catch { return '' }
}

/**
 * DeepSeek 声音的真因拆分（2027-01-02 真机：账号已登、钥匙已填，
 * 仍报「朗读没启用、先去登录填钥匙」）：
 * 官方渠道钥匙存 DEEPSEEK_API_KEY、账号走 deepseekAccount 服务，
 * 而朗读/识别走引擎插件注册的 textToSpeech / speechController。
 * 三者互不注册：填钥匙/登录不会把语音插件装进引擎，旧探测只看
 * 语音服务在不在、又把缺插件误报成没填钥匙。探测必须三处都查，
 * 错误点名到底缺哪一环；插件不在时绝不假报「可以用」。
 */
async function credConfigured(plugin, ref) {
  if (!ref) return false
  try {
    const creds = plugin.ctx.get?.('credentials')
    if (creds?.describe) {
      const d = await creds.describe(ref)
      if (d?.configured === true) return true
    }
    if (creds?.resolve) {
      const got = await creds.resolve(ref)
      if (got?.value) return true
    }
  } catch { /* 查不到就按没查到，不猜 */ }
  return false
}
async function deepseekAccountSignedIn(plugin) {
  try {
    const svc = plugin.ctx.get?.('deepseekAccount')
    if (!svc || typeof svc.getState !== 'function') return false
    // 账号服务卡住不能拖住开关探测：1.5 秒查不到按未确认处理
    const state = await Promise.race([
      svc.getState(),
      new Promise((resolve) => setTimeout(() => resolve(null), 1500)),
    ])
    const status = String(state?.status || '')
    return ['credential-stored', 'signed-in', 'authenticated'].includes(status)
      || state?.signedIn === true || state?.authenticated === true
  } catch { return false }
}
function voiceService(plugin, kind) {
  const svc = kind === 'tts'
    ? plugin.ctx.get?.('textToSpeech')
    : plugin.ctx.get?.('speechController')
  const callable = kind === 'tts'
    ? Boolean(svc && typeof svc.resolve === 'function' && typeof svc.synthesize === 'function')
    : Boolean(svc && typeof svc.transcribe === 'function')
  return { svc: callable ? svc : null, available: callable }
}
async function deepseekVoiceState(plugin, kind) {
  const saved = (plugin.store.state.voice || {})[kind] || {}
  const refs = [...new Set(['DEEPSEEK_API_KEY', saved.keyRef, voiceRef(kind)].filter(Boolean))]
  const [keyFlags, accountSignedIn] = await Promise.all([
    Promise.all(refs.map((ref) => credConfigured(plugin, ref))),
    deepseekAccountSignedIn(plugin),
  ])
  const { available } = voiceService(plugin, kind)
  return {
    serviceAvailable: available,
    keyConfigured: keyFlags.some(Boolean),
    accountSignedIn,
  }
}
function deepseekVoiceMissingMessage(kind, state) {
  const what = kind === 'tts' ? '朗读' : '识别'
  const tail = kind === 'tts'
    ? '先用手机自带或自定义声音，等引擎更新带上朗读插件再切。'
    : '先用自定义识别或打字发，等引擎更新带上识别插件再切。'
  if (state.keyConfigured || state.accountSignedIn) {
    const recognized = state.keyConfigured && state.accountSignedIn
      ? 'DeepSeek 账号已登录、钥匙也已填'
      : state.accountSignedIn ? 'DeepSeek 账号已登录' : 'DeepSeek 钥匙已填'
    return `${recognized}，但引擎里的${what}插件还没启用，所以现在还用不了 DeepSeek ${what}——不是你没填钥匙。${tail}`
  }
  return `引擎里的 DeepSeek ${what}插件还没启用，而且没查到 DeepSeek 钥匙或账号登录。先在「模型」或「账号」里填钥匙/登录；就算填好了，也要等引擎带上${what}插件才能用。${tail}`
}
function saveVoiceAudio(plugin, buf, mime, name) {
  const attId = `up-${randomUUID()}`
  const isWav = String(mime || '').includes('wav')
  const meta = {
    id: attId, name, mime: mime || 'audio/mpeg', size: buf.length, kind: 'voice',
    dur: isWav ? wavDuration(buf) : 0, createdAt: Date.now(),
  }
  mkdirSync(plugin.config.uploadDir, { recursive: true })
  writeFileSync(join(plugin.config.uploadDir, attId), buf)
  plugin.store.state.uploads[attId] = meta
  plugin.store.save()
  return { id: attId, name: meta.name, mime: meta.mime, size: meta.size, kind: meta.kind, dur: meta.dur }
}
/* Breeze（自备服务）请求体：填了音色 ID/模型就真传过去（voice 与
   voice_id 两种常见字段名都带，服务认哪个用哪个），没填就只发 text，
   和旧版自备服务完全兼容。 */
export function breezeTtsBody(text, voice, model) {
  const v = String(voice || '').trim().slice(0, 200)
  const m = String(model || '').trim().slice(0, 200)
  return {
    text,
    ...(v ? { voice: v, voice_id: v } : {}),
    ...(m ? { model: m } : {}),
  }
}
/* Breeze 官方地址（docs.breezeblue.ai / 官方 SDK breeze-blue 默认
   base_url）：https://api.breeze.blue。官方接口和自备服务不一样：
   POST /v1/text-to-speech/{voice_id}?output_format=mp3，钥匙放
   xi-api-key 头，模型字段叫 model_id。地址是官方域名就按官方格式
   发；用户在高级设置改成自己的服务地址则保持旧的自备格式不变。 */
export const BREEZE_OFFICIAL_BASE = 'https://api.breeze.blue'
export function isBreezeOfficial(baseURL) {
  try { return new URL(String(baseURL || '').trim()).hostname === 'api.breeze.blue' } catch { return false }
}
export function breezeRequest(baseURL, { text, voice, model, key } = {}) {
  const base = String(baseURL || '').trim().replace(/\/+$/, '')
  const v = String(voice || '').trim().slice(0, 200)
  const m = String(model || '').trim().slice(0, 200)
  if (!isBreezeOfficial(base)) {
    return {
      url: base,
      headers: { 'content-type': 'application/json', ...(key ? { Authorization: 'Bearer ' + key } : {}) },
      body: breezeTtsBody(text, v, m),
    }
  }
  if (!v) throw new HttpError(400, '还差音色编号：在 Breeze 网站声音列表里复制 voc_ 开头的编号填上')
  const u = new URL(base)
  // 用户可能粘了完整接口地址或带 /v1：不重复拼路径
  const path = u.pathname.replace(/\/+$/, '')
  const url = path.includes('/v1/text-to-speech/')
    ? base + (base.includes('output_format=') ? '' : (base.includes('?') ? '&' : '?') + 'output_format=mp3')
    : u.origin + '/v1/text-to-speech/' + encodeURIComponent(v) + '?output_format=mp3'
  return {
    url,
    headers: { 'content-type': 'application/json', ...(key ? { 'xi-api-key': key } : {}) },
    body: { text, ...(m ? { model_id: m } : {}) },
  }
}
/* 自定义声音/识别预置的引擎侧兜底（与 App 预置表同源口径，
   核于 2027-01-02 官方文档）：地址是硅基流动/OpenAI 官方域名时，
   模型/音色没填或串台（旧版硅基音色留空被默认成 OpenAI 的 alloy、
   模型存成 tts-1 之类）就补该服务的真默认；用户在高级设置改的
   非空自备值尊重。其他地址只在没填时用 OpenAI 兼容的旧默认。
   OpenAI tts-1 官方已公告 2027-01-06 停用、无同接口替代，
   停用后用户可在高级设置改模型或换服务，这里不编造新模型名。 */
export const VOICE_PRESET_DEFAULTS = {
  siliconflow: {
    ttsModel: 'FunAudioLLM/CosyVoice2-0.5B',
    ttsVoice: 'FunAudioLLM/CosyVoice2-0.5B:alex',
    asrModel: 'FunAudioLLM/SenseVoiceSmall',
  },
  openai: { ttsModel: 'tts-1', ttsVoice: 'alloy', asrModel: 'whisper-1' },
}
export function resolveVoicePreset(kind, baseURL, model, voice) {
  let host = ''
  try { host = new URL(String(baseURL || '').trim()).hostname } catch { /* 非法地址后面会报错 */ }
  const svc = (host === 'api.siliconflow.cn' || host === 'api.siliconflow.com')
    ? 'siliconflow'
    : host === 'api.openai.com' ? 'openai' : ''
  const d = VOICE_PRESET_DEFAULTS[svc] || VOICE_PRESET_DEFAULTS.openai
  const other = svc === 'siliconflow' ? VOICE_PRESET_DEFAULTS.openai
    : svc === 'openai' ? VOICE_PRESET_DEFAULTS.siliconflow : null
  let m = String(model || '').trim().slice(0, 200)
  const wantModel = kind === 'tts' ? d.ttsModel : d.asrModel
  const foreignModels = other
    ? [other.ttsModel, other.asrModel]
    : []
  if (!m || (svc && foreignModels.includes(m))) m = wantModel
  let v = String(voice || '').trim().slice(0, 200)
  if (kind === 'tts') {
    if (svc === 'siliconflow' && !v.startsWith('FunAudioLLM/CosyVoice2-0.5B:')) {
      v = d.ttsVoice
    } else if (svc === 'openai' && (!v || v.includes('/') || v.includes(':'))) {
      v = d.ttsVoice
    } else if (!svc && !v) {
      v = d.ttsVoice
    }
  }
  return { model: m, voice: v }
}
async function synthesizeVoice(plugin, { text, mode: rawMode, voice, speed }) {
  const vcfg = plugin.store.state.voice?.tts || {}
  const ttsUrl = String(vcfg.provider === 'breeze' ? (vcfg.baseURL || '') : '').trim()
  const mode = String(rawMode || '').trim() || (vcfg.provider === 'openai' && vcfg.baseURL ? 'openai' : (ttsUrl ? 'breeze' : 'deepseek'))
  if (mode === 'openai') {
    if (!vcfg.baseURL) throw new HttpError(400, '还没配置自定义朗读服务地址')
    const key = await voiceKey(plugin, vcfg.keyRef)
    const base = String(vcfg.baseURL).replace(/\/+$/, '')
    const preset = resolveVoicePreset('tts', vcfg.baseURL, vcfg.model,
      String(voice || '').trim() || vcfg.voice)
    let r
    try {
      r = await fetch(base + '/audio/speech', {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          ...(key ? { Authorization: 'Bearer ' + key } : {}),
        },
        body: JSON.stringify({
          model: preset.model,
          input: text,
          voice: preset.voice,
          speed: Math.max(0.5, Math.min(2, Number(speed ?? vcfg.speed ?? 1) || 1)),
        }),
        signal: AbortSignal.timeout(60000),
      })
    } catch (e) {
      throw new HttpError(503, '朗读服务连不上：' + (e?.message || '网络不通'))
    }
    if (!r.ok) {
      const detail = (await r.text().catch(() => '')).slice(0, 160)
      throw new HttpError(503, '朗读服务出错：' + (detail || ('HTTP ' + r.status)))
    }
    const ct = r.headers.get('content-type') || 'audio/mpeg'
    const buf = Buffer.from(await r.arrayBuffer())
    if (!buf.length) throw new HttpError(503, '朗读服务没返回声音')
    return saveVoiceAudio(plugin, buf, ct, `voice-${Date.now()}.${ct.includes('wav') ? 'wav' : 'mp3'}`)
  }
  if (mode === 'breeze' && !ttsUrl) {
    throw new HttpError(503, '还没添加自定义声音，去语音里添加一下')
  }
  if (mode === 'breeze' && ttsUrl) {
    let wav
    try {
      const breezeKey = await voiceKey(plugin, vcfg.keyRef || voiceRef('tts'))
      // 保存的音色编号/模型为准真传；没存过才用这次带的参数兜底。
      // 官方地址走官方接口格式（xi-api-key + 路径里的音色编号）。
      const req = breezeRequest(ttsUrl, {
        text,
        voice: String(vcfg.voice || '').trim() || voice,
        model: vcfg.model,
        key: breezeKey,
      })
      const upstream = await fetch(req.url, {
        method: 'POST',
        headers: req.headers,
        body: JSON.stringify(req.body),
        signal: AbortSignal.timeout(Number(plugin.config.ttsTimeoutMs) || 90000),
      })
      if (!upstream.ok) {
        const detail = (await upstream.text().catch(() => '')).slice(0, 200)
        throw new Error(`HTTP ${upstream.status}${detail ? ` ${detail}` : ''}`)
      }
      wav = Buffer.from(await upstream.arrayBuffer())
      if (wav.length === 0) throw new Error('没有返回音频')
      var breezeCt = upstream.headers.get('content-type') || 'audio/wav'
    } catch (error) {
      if (error instanceof HttpError) throw error
      throw new HttpError(503, `Breeze 朗读失败：${error?.message || '服务不可用'}`)
    }
    const bct = String(breezeCt || 'audio/wav')
    return saveVoiceAudio(plugin, wav, bct, `voice-${Date.now()}.${bct.includes('mpeg') || bct.includes('mp3') ? 'mp3' : 'wav'}`)
  }
  const tts = plugin.ctx.get?.('textToSpeech')
  if (!tts || typeof tts.resolve !== 'function' || typeof tts.synthesize !== 'function') {
    // 同识别：DeepSeek 朗读插件不在，但用户配了自定义/Breeze 声音时
    // 自动落到配好的那个，别让语音条/朗读整条死掉。没配才报缺插件，
    // App 侧再落手机自带朗读。落到哪个由已保存配置决定，不偷换。
    if (vcfg.provider === 'openai' && vcfg.baseURL) {
      return synthesizeVoice(plugin, { text, mode: 'openai', voice, speed })
    }
    if (ttsUrl) {
      return synthesizeVoice(plugin, { text, mode: 'breeze', voice, speed })
    }
    throw new HttpError(503, deepseekVoiceMissingMessage('tts', await deepseekVoiceState(plugin, 'tts')))
  }
  let spec
  try {
    spec = tts.resolve({ text })
  } catch (error) {
    throw new HttpError(503, `语音合成不可用：${error?.message || '未知原因'}`)
  }
  if (!spec) throw new HttpError(503, '语音合成不可用')
  const chunks = []
  try {
    for await (const chunk of tts.synthesize(spec, noSignal())) chunks.push(Buffer.from(chunk))
  } catch (error) {
    throw new HttpError(503, `语音合成失败：${error?.message || '服务不可用'}`)
  }
  const pcm = Buffer.concat(chunks)
  if (pcm.length === 0) throw new HttpError(503, '语音合成没有返回音频')
  const sampleRate = Number(spec.provider?.info?.audio?.sampleRate) || 24000
  const wav = pcmToWav(pcm, sampleRate)
  const att = saveVoiceAudio(plugin, wav, 'audio/wav', `voice-${Date.now()}.wav`)
  att.dur = Math.round((pcm.length / (sampleRate * 2)) * 10) / 10
  const meta = plugin.store.state.uploads[att.id]
  if (meta) { meta.dur = att.dur; plugin.store.save() }
  return att
}

async function handleTts(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const body = await readJson(req, 64 * 1024)
  const id = String(body.id || '')
  let text = String(body.text || '').trim()
  if (!text) {
    if (!id) throw new HttpError(400, '缺少消息 id')
    const sessionId = await boundSessionId(plugin)
    const messages = await loadAllMessages(plugin, sessionId)
    const msg = messages.find((item) => String(item.id) === id)
    if (!msg || !msg.text) throw new HttpError(404, '找不到这条消息的文字')
    text = msg.text
  }
  if (text.length > 4000) text = text.slice(0, 4000)
  // 同一条消息已有语音条就直接给旧的，不重复合成花额度
  if (id && plugin.store.state.voiceReplies?.[id]?.id) {
    sendJson(res, 200, { ok: true, attachment: plugin.store.state.voiceReplies[id] })
    return
  }
  const att = await synthesizeVoice(plugin, {
    text, mode: body.mode, voice: body.voice, speed: body.speed,
  })
  if (id) {
    if (!plugin.store.state.voiceReplies || typeof plugin.store.state.voiceReplies !== 'object') {
      plugin.store.state.voiceReplies = {}
    }
    plugin.store.state.voiceReplies[id] = att
    const keys = Object.keys(plugin.store.state.voiceReplies)
    if (keys.length > 500) {
      for (const k of keys.slice(0, keys.length - 500)) delete plugin.store.state.voiceReplies[k]
    }
    plugin.store.save()
  }
  sendJson(res, 200, { ok: true, attachment: att })
}

const PROACTIVE_PREFIX = '角色主动·'
const PROACTIVE_PREFIX_LEGACY = '小汐主动·'
const PROACTIVE_SLOTS = [
  { label: '早上', time: '08:30:00' },
  { label: '中午', time: '12:30:00' },
  { label: '晚上', time: '20:30:00' },
]
const PROACTIVE_PROMPT = [
  '现在是你主动找用户聊天的时间。',
  '像平时一样自然地发一条短消息：可以问他现在在干嘛、提醒他喝水吃饭，或说说你刚想到的事、最近学到的一件小事，或者回想你们之前聊过的内容。',
  '不要读手机里的文件、不要看屏幕、不要用工具去猜用户正在干嘛；你拿不到他正在看的视频或页面。日常感知摘要（用户在设置里允许的应用使用时长/通知摘要）只有在下面的陪看说明允许时才可以参考；没有摘要、或摘要里没写的，就当不知道，不要装知道、不要猜。',
  '不要提“系统提醒”“定时”“任务”或“AI”，不要写报告；只发一条像真人一样的聊天消息。',
  '每次别总用同一种开头，也别像打卡汇报。',
  '如果最近刚聊过，就顺着刚才的话接着说。',
  '不要在晚上 23:30 到早上 7:30 之间发消息（这是休息时间，这段时间保持安静）。',
  '先看最近的聊天：如果最后一条消息是你主动发的、用户一直没回，这次就不要继续追着发；最多只回一句很短的关心，或者这次保持安静。',
].join('')

// 定时任务服务在真机上可能很慢甚至挂住：单个操作给上限，
// 超时就如实报错/后台继续，不让主动状态接口无限等到客户端超时。
function withOpTimeout(promise, ms, message) {
  let timer
  return Promise.race([
    Promise.resolve(promise),
    new Promise((_, reject) => { timer = setTimeout(() => reject(new HttpError(503, message)), ms) }),
  ]).finally(() => clearTimeout(timer))
}
// 等预算内结果；超时返回 null（活还在后台跑），失败照常抛。
function withinBudget(promise, ms) {
  let timer
  return Promise.race([
    Promise.resolve(promise),
    new Promise((resolve) => { timer = setTimeout(() => resolve(null), ms) }),
  ]).finally(() => clearTimeout(timer))
}

async function findProactiveTasks(plugin) {
  const schedule = plugin.ctx.get?.('schedule')
  if (!schedule || typeof schedule.list !== 'function') {
    throw new HttpError(503, '本体的定时任务服务还没准备好，主动找你暂时打不开')
  }
  const page = await withOpTimeout(schedule.list({ limit: 500, offset: 0 }), 10000, '定时任务服务没回话，主动找你暂时打不开')
  return (page?.items || []).filter((task) => { const t = String(task?.title || ''); return t.startsWith(PROACTIVE_PREFIX) || t.startsWith(PROACTIVE_PREFIX_LEGACY) })
}

/**
 * 主动关心时区：用设备时区，不写死。
 * 客户端会把系统时区 IANA 名传进来存下；没传时用引擎进程的时区
 * （引擎跑在手机上，即设备时区）；都拿不到才退 UTC 并如实返回。
 */
function validTimeZone(tz) {
  const v = String(tz || '').trim()
  if (!v || v.length > 64) return ''
  try {
    new Intl.DateTimeFormat('en-CA', { timeZone: v })
    return v
  } catch { return '' }
}
function deviceTimeZone(plugin) {
  const saved = validTimeZone(plugin.store.state.proactiveCfg?.timeZone)
  if (saved) return saved
  try {
    return validTimeZone(Intl.DateTimeFormat().resolvedOptions().timeZone) || 'UTC'
  } catch { return 'UTC' }
}
function todayIn(timeZone) {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone }).format(new Date())
  } catch { return new Date().toISOString().slice(0, 10) }
}
function proactiveCfg(plugin) {
  const c = plugin.store.state.proactiveCfg || {}
  return {
    careLevel: ['low', 'normal', 'high'].includes(c.careLevel) ? c.careLevel : 'normal',
    dailyMax: Math.max(1, Math.min(3, Number(c.dailyMax) || 2)),
    selfLife: c.selfLife === true,
    // 长期主动：默认全关，用户在「关心我的日常」里自己开
    longTerm: c.longTerm === true,
    learn: c.learn === true,
    learnTopics: String(c.learnTopics || '').slice(0, 120),
    companionWatch: c.companionWatch === true,
    timeZone: deviceTimeZone(plugin),
  }
}
function proactiveSlots(cfg) {
  // 程度决定时段上限（少一点1/正常2/多一点3），「每天最多」再封顶；
  // 实际条数 = 两者较小值，时段按条数取：1条晚上、2条中午晚上、3条早中晚。
  // 改程度不改每天最多，两边对不上时以实际任务数向用户说明。
  const cap = cfg.careLevel === 'low' ? 1 : (cfg.careLevel === 'high' ? 3 : 2)
  const n = Math.max(1, Math.min(cap, cfg.dailyMax))
  const labels = n === 1 ? ['晚上'] : (n === 2 ? ['中午', '晚上'] : ['早上', '中午', '晚上'])
  return PROACTIVE_SLOTS.filter((x) => labels.includes(x.label)).filter((x) => {
    const [hh, mm] = String(x.time).split(':').map(Number)
    const mins = hh * 60 + mm
    return mins >= 7 * 60 + 30 && mins < 23 * 60 + 30
  })
}
/**
 * 已建任务是否与当前设置一致：比标题集合（时段）+ 签名
 * （程度/条数/时区/自己的生活）。只比条数会漏掉 normal→high
 * 这种条数相同但时段不同的切换，旧任务就一直留着。
 */
function proactiveSignature(cfg) {
  return [cfg.careLevel, cfg.dailyMax, cfg.timeZone, cfg.selfLife ? '1' : '0', cfg.longTerm ? '1' : '0', cfg.learn ? '1' : '0', cfg.learnTopics, cfg.companionWatch ? '1' : '0'].join('|')
}
function proactiveMatches(plugin, existing) {
  const cfg = proactiveCfg(plugin)
  const want = proactiveSlots(cfg).map((x) => `${PROACTIVE_PREFIX}${x.label}`).sort()
  const have = existing.map((t) => String(t.title || '')).sort()
  return JSON.stringify(want) === JSON.stringify(have) &&
    String(plugin.store.state.proactiveApplied || '') === proactiveSignature(cfg)
}

/**
 * 主动消息提示词：基础关心 + 可选的长期陪跑/自主学习/陪看提建议。
 * 自主学习只在真有联网工具时查，查不到不编造；陪看只能引用已进入
 * 系统提示的【日常感知】摘要（用户开感知后由应用拼进人设），拿不到
 * 正在看的视频/页面；没有摘要就明说不知道，不读旧文件、不偷看屏幕。
 */
function proactivePrompt(cfg, label) {
  let prompt = PROACTIVE_PROMPT
  if (cfg.selfLife) prompt += ' 可以自然提一句你自己今天正在做的事或小发现（像真的在过日子），不要编造具体事实。'
  if (cfg.longTerm) {
    if (label === '早上') prompt += ' 长期陪跑：回想用户正在坚持的目标/计划（学习、考试、作品、习惯），帮他把今天最重要的一小步定下来，顺口问一句今天打算先做哪件；没有明确目标就别硬编，聊聊今天的安排。'
    else if (label === '中午') prompt += ' 长期陪跑：轻轻问一句上午那件要紧事进展怎么样，卡住了就一起想办法拆小一点；没进展也别责备，先关心人。'
    else prompt += ' 长期陪跑：陪他回顾今天做成了什么、还差什么，明天先做哪一小步；记下值得长期记住的进展，别像汇报打卡。'
  }
  if (cfg.learn) {
    const topics = cfg.learnTopics ? `他感兴趣的是：${cfg.learnTopics}。` : '从你们聊过的话题里挑他感兴趣的。'
    prompt += ` 自主学习：${topics}如果有联网/浏览器/搜索工具，先真查一下再分享一件有用的新东西，附上来源链接，一两句讲清为什么对他有用；没有联网工具或查不到可靠来源，就不要编造新闻和数据，宁可分享你确知的常识或保持安静。`
  }
  if (cfg.companionWatch) {
    prompt += ' 陪看提建议：只有当系统提示里真的有【日常感知】摘要时，才可以参考摘要里写明的应用使用时长/通知，像朋友一样顺口聊一句、提个小建议或问要不要一起商量；那只是摘要，不是实时屏幕，你拿不到他正在看的视频/页面具体内容。没有摘要或摘要没写，就自然承认不知道他在看什么，不要猜、不要声称能看屏幕，也不要用工具去查。'
  }
  return prompt
}

async function rebuildProactive(plugin, sessionId, existing) {
  const schedule = plugin.ctx.get?.('schedule')
  const cfg = proactiveCfg(plugin)
  for (const task of existing) {
    try { await withOpTimeout(schedule.edit({ id: task.id, action: 'delete' }, sessionId), 15000, '定时任务服务没回话') } catch { /* ignore */ }
  }
  const created = []
  try {
    for (const slot of proactiveSlots(cfg)) {
      const task = await withOpTimeout(schedule.create({
        title: `${PROACTIVE_PREFIX}${slot.label}`,
        prompt: proactivePrompt(cfg, slot.label),
        timing: { kind: 'daily', daily: { time: slot.time, time_zone: cfg.timeZone } },
        target: { kind: 'session', sessionId },
      }, sessionId), 15000, '定时任务服务没回话，主动找你开启失败')
      created.push(task)
    }
  } catch (error) {
    for (const task of created) {
      try { await withOpTimeout(schedule.edit({ id: task.id, action: 'delete' }, sessionId), 15000, '定时任务服务没回话') } catch { /* ignore */ }
    }
    plugin.store.state.proactiveApplied = ''
    plugin.store.save()
    throw new HttpError(503, `主动找你开启失败：${error?.message || '定时任务没建成'}`)
  }
  plugin.store.state.proactiveApplied = proactiveSignature(cfg)
  plugin.store.save()
  return created
}
function proactiveStatus(plugin, existing, extra = {}) {
  const c = proactiveCfg(plugin)
  const today = todayIn(c.timeZone)
  return {
    on: plugin.store.state.proactive === true,
    // 条数/时段以实际存在的定时任务为准，不拿设置冒充；
    // existing 为 null 是还没确认到（定时服务慢），tasks 给 null 不冒充 0。
    tasksKnown: Array.isArray(existing),
    applying: extra.applying === true,
    tasks: Array.isArray(existing) ? existing.length : null,
    taskLabels: (existing || [])
      .map((t) => String(t.title || '').replace(PROACTIVE_PREFIX, '').replace(PROACTIVE_PREFIX_LEGACY, ''))
      .filter(Boolean),
    careLevel: c.careLevel,
    dailyMax: c.dailyMax,
    selfLife: c.selfLife,
    longTerm: c.longTerm,
    learn: c.learn,
    learnTopics: c.learnTopics,
    companionWatch: c.companionWatch,
    timeZone: c.timeZone,
    quietToday: String(plugin.store.state.proactiveQuiet || '') === today,
  }
}
/**
 * 把实际任务对齐到设置：开着且今天没静音就该有对的任务；
 * 关着/今天静音就该没有。程度、条数、时区变了都会重建；
 * 「今天别管我」删掉的任务，次日（quiet 日期过期）在这里自动重建恢复。
 */
async function reconcileProactive(plugin, sessionId, existing) {
  const cfg = proactiveCfg(plugin)
  const on = plugin.store.state.proactive === true
  const quietNow = String(plugin.store.state.proactiveQuiet || '') === todayIn(cfg.timeZone)
  if (!on || quietNow) {
    if (existing.length) {
      const schedule = plugin.ctx.get?.('schedule')
      for (const task of existing) {
        try { await withOpTimeout(schedule.edit({ id: task.id, action: 'delete' }, sessionId), 15000, '定时任务服务没回话') } catch { /* ignore */ }
      }
      plugin.store.state.proactiveApplied = ''
      plugin.store.save()
      return []
    }
    return existing
  }
  if (!proactiveMatches(plugin, existing)) {
    return rebuildProactive(plugin, sessionId, existing)
  }
  return existing
}

function proactiveSync(plugin, sessionId) {
  const cfg = proactiveCfg(plugin)
  const key = [
    plugin.store.state.proactive === true ? '1' : '0',
    String(plugin.store.state.proactiveQuiet || ''),
    proactiveSignature(cfg),
    String(sessionId || ''),
  ].join('|')
  const cur = plugin._proactiveSync
  if (cur && cur.key === key) return cur.promise
  const run = async () => {
    const existing = await findProactiveTasks(plugin)
    return reconcileProactive(plugin, sessionId, existing)
  }
  const promise = cur ? cur.promise.catch(() => []).then(run) : run()
  plugin._proactiveSync = { key, promise }
  const clear = () => { if (plugin._proactiveSync?.promise === promise) plugin._proactiveSync = null }
  promise.then(clear, clear)
  return promise
}

async function handleProactive(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const isPost = String(req.method || 'GET').toUpperCase() === 'POST'
  if (!isPost) {
    // 读状态顺手对齐（次日恢复、时区/程度变化后重建），但只等 3 秒：
    // 定时服务慢时先把存下的开关和设置如实回给界面，条数标「还没确认」，
    // 对齐在后台继续，下次读就对上了。不再让读状态等到客户端超时，
    // 更不把单个接口慢误报成引擎没连上。
    const sync = (async () => {
      const sessionId = await optionalBoundSessionId(plugin)
      // 还没建聊天：开关/设置先如实回，任务等有会话时再对齐，
      // 不把「没聊天」误报成定时服务慢或引擎没连上。
      if (!sessionId) return findProactiveTasks(plugin)
      return proactiveSync(plugin, sessionId)
    })()
    sync.catch(() => {})
    let existing = null
    try { existing = await withinBudget(sync, plugin.proactiveGetBudgetMs ?? 3000) } catch { existing = null }
    sendJson(res, 200, { ok: true, proactive: proactiveStatus(plugin, existing, { applying: existing === null }) })
    return
  }
  const schedule = plugin.ctx.get?.('schedule')
  if (!schedule || typeof schedule.create !== 'function' || typeof schedule.edit !== 'function' || typeof schedule.list !== 'function') {
    throw new HttpError(503, '本体的定时任务服务还没准备好，主动找你暂时打不开')
  }
  const body = await readJson(req, 64 * 1024)
  const sessionId = await optionalBoundSessionId(plugin)
  const cfgPatch = {}
  if (typeof body.careLevel === 'string' && ['low', 'normal', 'high'].includes(body.careLevel)) {
    cfgPatch.careLevel = body.careLevel
  }
  if (body.dailyMax !== undefined) {
    cfgPatch.dailyMax = Math.max(1, Math.min(3, Number(body.dailyMax) || 1))
  }
  if (typeof body.selfLife === 'boolean') cfgPatch.selfLife = body.selfLife
  if (typeof body.longTerm === 'boolean') cfgPatch.longTerm = body.longTerm
  if (typeof body.learn === 'boolean') cfgPatch.learn = body.learn
  if (typeof body.learnTopics === 'string') cfgPatch.learnTopics = body.learnTopics.trim().slice(0, 120)
  if (typeof body.companionWatch === 'boolean') cfgPatch.companionWatch = body.companionWatch
  const tz = validTimeZone(body.timeZone)
  if (tz) cfgPatch.timeZone = tz
  if (Object.keys(cfgPatch).length) {
    plugin.store.state.proactiveCfg = { ...proactiveCfg(plugin), ...cfgPatch }
  }
  const today = todayIn(proactiveCfg(plugin).timeZone)
  if (body.quietToday === true) {
    plugin.store.state.proactiveQuiet = today
  } else if (body.quietToday === false) {
    plugin.store.state.proactiveQuiet = ''
  }
  if (typeof body.on === 'boolean') plugin.store.state.proactive = body.on
  plugin.store.save()
  // 开关/设置已落盘。建/删定时任务只等 8 秒：真机定时服务慢时
  // 先回「正在生效」，后台继续建，下次读状态对齐；预算内真失败
  // 照常报错，界面不会假报改好了。开关保持落盘值，下次读会重试对齐。
  if (!sessionId) {
    // 没聊天也能先存开关/设置；任务没有目标会话可挂，先标正在生效，
    // 新建/切换到聊天时再对齐建任务，不报错也不假报已建好。
    let existing = null
    try { existing = await findProactiveTasks(plugin) } catch { existing = null }
    const applying = plugin.store.state.proactive === true
      && String(plugin.store.state.proactiveQuiet || '') !== today
    sendJson(res, 200, {
      ok: true,
      proactive: proactiveStatus(plugin, existing, { applying }),
    })
    return
  }
  const sync = proactiveSync(plugin, sessionId)
  sync.catch(() => {})
  const existing = await withinBudget(sync, plugin.proactivePostBudgetMs ?? 8000)
  sendJson(res, 200, { ok: true, proactive: proactiveStatus(plugin, existing, { applying: existing === null }) })
}

async function handleExport(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  const [messages, title] = sessionId
    ? await Promise.all([loadAllMessages(plugin, sessionId), sessionTitle(plugin, sessionId)])
    : [[], '']
  if (url.searchParams.get('format') === 'html') {
    const rows = messages.map((m) => {
      const who = m.role === 'user' ? '我' : (plugin.store.state.personaOverride?.name || '角色')
      return `<div class="m ${m.role}"><b>${escapeHtml(who)}</b><div>${escapeHtml(m.text).replaceAll('\n', '<br>')}</div></div>`
    }).join('\n')
    const html = `<!doctype html><html lang="zh"><head><meta charset="utf-8"><title>${escapeHtml(title)}</title>`
      + '<style>body{font-family:sans-serif;max-width:720px;margin:24px auto;padding:0 12px}.m{margin:12px 0;padding:10px 12px;border-radius:8px;background:#f4f6fa}.m.user{background:#e6f0ff}</style>'
      + `</head><body><h1>${escapeHtml(title)}</h1>${rows}</body></html>`
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' })
    res.end(html)
    return
  }
  sendJson(res, 200, {
    ok: true, version: 1, exportedAt: new Date().toISOString(), title, count: messages.length, messages,
  })
}

async function handleRecallOrDelete(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  await readJson(req, 64 * 1024)
  throw new HttpError(501, '本体会话日志只追加，暂不支持撤回/删除（改前端按钮前先别用）')
}

async function handleImport(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  await readJson(req, plugin.config.maxBodyBytes)
  throw new HttpError(501, '导入消息到本体会话暂不支持')
}

async function handleSessions(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const list = await plugin.ctx.sessionController.list({}, noSignal())
  const characterId = String(url.searchParams.get('characterId') || '').trim()
  const owners = sessionCharacterMap(plugin)
  const items = hideDeletedSessions(plugin, hideSideSessions(plugin, (list?.items || []).filter(isOrdinary)))
    .filter((item) => !characterId || !owners[String(item.sessionId)] || owners[String(item.sessionId)] === characterId)
    .map((item) => ({
    sessionId: String(item.sessionId),
    characterId: owners[String(item.sessionId)] || '',
    title: typeof item.projections?.values?.title === 'string' ? item.projections.values.title : '',
    updatedAt: item.updatedAt,
    running: item.running === true,
    blank: item.blank === true,
    preview: stripTimeMarkers(String(item.projections?.values?.preview || item.projections?.values?.lastText || item.preview || '')).slice(0, 80),
    cwd: item.cwd,
  }))
  let bound = ''
  try { bound = await boundSessionId(plugin) } catch { bound = '' }
  sendJson(res, 200, { ok: true, bound, items })
}

async function handleSession(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  if (req.method === 'GET') {
    const sessionId = await optionalBoundSessionId(plugin)
    if (!sessionId) {
      sendJson(res, 200, {
        ok: true, sessionId: '', title: '', running: false,
        pinned: plugin.config.sessionId !== '', noSession: true,
      })
      return
    }
    const [title, state] = await Promise.all([sessionTitle(plugin, sessionId), sessionState(plugin, sessionId)])
    sendJson(res, 200, { ok: true, sessionId, title, running: state?.running === true, pinned: plugin.config.sessionId !== '' })
    return
  }
  const body = await readJson(req, 64 * 1024)
  const next = String(body.sessionId || '').trim()
  if (!/^[\w:.-]{1,200}$/.test(next)) throw new HttpError(400, 'sessionId 不合法')
  if (isDeletedSession(plugin, next)) throw new HttpError(410, '这个聊天已删除')
  if (plugin.config.sessionId && !isDeletedSession(plugin, plugin.config.sessionId)) throw new HttpError(409, 'sessionId 已在插件配置里固定，改 config.sessionId 再重载')
  const list = await plugin.ctx.sessionController.list({}, noSignal())
  if (!(list?.items || []).some((item) => String(item.sessionId) === next)) throw new HttpError(404, '没有这个会话')
  plugin.store.state.sessionId = next
  claimSession(plugin, next, body.characterId)
  plugin.store.save()
  if (plugin.store.state.proactive === true) {
    proactiveSync(plugin, next).catch(() => {})
  }
  sendJson(res, 200, { ok: true, sessionId: next })
}


/* 本地定时任务兜底：本体的 schedule 服务在真机上会挂住/回话太慢，
   建任务一直失败。schedule 建不成时任务落到插件自己的 store 里，
   引擎内定时器到点把 prompt 发进对应聊天，列表/暂停/删除/立即运行
   都认本地任务，不让用户对着「回话太慢」反复点。 */
function localTasks(plugin) {
  if (!Array.isArray(plugin.store.state.localTasks)) plugin.store.state.localTasks = []
  return plugin.store.state.localTasks
}
function localTaskView(t) {
  return {
    id: String(t.id || ''), title: String(t.title || ''), prompt: String(t.prompt || ''),
    rrule: '', kind: 'daily', time: String(t.time || ''), timeZone: String(t.timeZone || ''),
    status: t.active === false ? 'paused' : '', active: t.active !== false,
    scheduledAt: null, local: true,
  }
}
async function runLocalTask(plugin, t) {
  const sessionId = String(t.sessionId || '')
  if (!sessionId) return false
  await plugin.ctx.sessionController.prompt({
    requestId: `wx-task-${randomUUID()}`,
    sessionId, mode: 'queue',
    content: [{ type: 'text', text: String(t.prompt || '') }],
  }, noSignal())
  return true
}
export function ensureLocalTaskTimer(plugin) {
  if (plugin._localTaskTimer) return
  const tick = async () => {
    try {
      const tz = deviceTimeZone(plugin)
      const now = new Date()
      const hm = new Intl.DateTimeFormat('en-GB', { timeZone: tz, hour: '2-digit', minute: '2-digit', hour12: false }).format(now)
      const today = todayIn(tz)
      for (const t of localTasks(plugin)) {
        if (t.active === false || String(t.time || '').slice(0, 5) !== hm) continue
        if (t.lastRunDate === today) continue
        t.lastRunDate = today
        plugin.store.save()
        try { await runLocalTask(plugin, t) } catch { /* 下一分钟不再重试，避免连发 */ }
      }
    } catch { /* ignore */ }
  }
  plugin._localTaskTimer = setInterval(tick, 20000)
  plugin._localTaskTimer.unref?.()
  tick()
}

async function handleTasks(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  ensureLocalTaskTimer(plugin)
  const schedule = plugin.ctx.get?.('schedule')
  let page = { items: [] }
  if (schedule && typeof schedule.list === 'function') {
    try { page = await withOpTimeout(schedule.list({ limit: 500, offset: 0 }), 3000, '定时任务服务没回话') } catch { page = { items: [] } }
  }
  const items = (page?.items || []).map((task) => ({
    id: String(task.id || ''),
    title: String(task.title || ''),
    prompt: String(task.prompt || ''),
    rrule: String(task.rrule || ''),
    kind: String(task.kind || ''),
    time: String(task.time || ''),
    timeZone: String(task.timeZone || ''),
    status: String(task.status || ''),
    // 暂停走 patch.active=false，列表要把 active 带出来，
    // 否则前端刷新后看不出已暂停（status 未必同步变）
    active: task.active !== false,
    scheduledAt: task.scheduledAt || null,
  }))
  for (const t of localTasks(plugin)) {
    const dup = items.some((i) => i.title === t.title && i.prompt === t.prompt && String(i.time || '').startsWith(String(t.time || '').slice(0, 5)))
    if (!dup) items.push(localTaskView(t))
  }
  sendJson(res, 200, { ok: true, items })
}

const WORKSPACE_ROOT = '/root/workspace'

function workspacePath(input) {
  const raw = String(input || '').trim()
  const abs = raw.startsWith(WORKSPACE_ROOT)
    ? resolve(raw)
    : resolve(WORKSPACE_ROOT, raw.replace(/^\/+/, ''))
  if (abs !== WORKSPACE_ROOT && !abs.startsWith(WORKSPACE_ROOT + sep)) {
    throw new HttpError(400, '只能看角色的工作区')
  }
  return abs
}

function runTerminal(command) {
  return new Promise((resolve) => {
    execFile('/bin/bash', ['-lc', command], {
      cwd: '/root/workspace',
      timeout: 60 * 1000,
      maxBuffer: 1024 * 1024,
      env: process.env,
    }, (error, stdout, stderr) => {
      resolve({
        code: typeof error?.code === 'number' ? error.code : error ? 1 : 0,
        stdout: String(stdout || '').slice(0, 80000),
        stderr: String(stderr || '').slice(0, 40000),
        timedOut: Boolean(error?.killed),
      })
    })
  })
}

function isDangerousTerminal(command) {
  const s = String(command || '').toLowerCase()
  return (
    /(^|[\s;&|])rm\s+-[a-z]*r[a-z]*f?\s+\/(\s|$|\*)/.test(s) ||
    /(^|[\s;&|])rm\s+-[a-z]*f[a-z]*r[a-z]*\s+\/(\s|$|\*)/.test(s) ||
    /(^|[\s;&|])mkfs(\.|\s|$)/.test(s) ||
    /(^|[\s;&|])dd\s+if=/.test(s) ||
    /(^|[\s;&|])(shutdown|reboot|poweroff|halt)(\s|$)/.test(s) ||
    /(^|[\s;&|])init\s+[0-6](\s|$)/.test(s) ||
    /(^|[\s;&|])kill\s+(-9\s+)?1(\s|$)/.test(s)
  )
}

async function handleExec(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 128 * 1024)
  const command = String(body.command || '').trim()
  if (!command) throw new HttpError(400, '命令是空的')
  if (command.length > 4000) throw new HttpError(400, '命令太长了')
  if (isDangerousTerminal(command)) throw new HttpError(403, '这个命令太危险，终端里不让跑')
  const result = await runTerminal(command)
  sendJson(res, 200, { ok: true, ...result })
}

async function handleFileSave(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 2 * 1024 * 1024)
  const file = workspacePath(body.path || '')
  let stat
  try { stat = statSync(file) } catch { throw new HttpError(404, '这个文件不存在') }
  if (!stat.isFile()) throw new HttpError(400, '不是文件')
  if (isSensitiveWorkspacePath(file)) throw new HttpError(403, '这个路径涉及密钥或敏感配置，App 里不让改')
  const content = String(body.content ?? '')
  if (Buffer.byteLength(content, 'utf8') > 300 * 1024) throw new HttpError(413, '文件太大了，App 里只保存 300KB 以内的文本')
  backupWorkspaceFile(file)
  writeFileSync(file, content, 'utf8')
  sendJson(res, 200, { ok: true, path: file, size: Buffer.byteLength(content, 'utf8') })
}

async function handleTaskUpdate(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const id = String(body.id || '').trim()
  const title = String(body.title || '').trim()
  const prompt = String(body.prompt || '').trim()
  const time = String(body.time || '').trim()
  if (!id || !title || !prompt) throw new HttpError(400, '任务 id、名字和内容都要有')
  if (id.startsWith('local-')) {
    const t = localTasks(plugin).find((x) => String(x.id) === id)
    if (!t) throw new HttpError(404, '这个任务不存在')
    t.title = title; t.prompt = prompt
    if (time && /^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/.test(time)) t.time = time.length === 5 ? `${time}:00` : time
    plugin.store.save()
    ensureLocalTaskTimer(plugin)
    sendJson(res, 200, { ok: true, local: true })
    return
  }
  const schedule = plugin.ctx.get?.('schedule')
  if (!schedule || typeof schedule.edit !== 'function' || typeof schedule.list !== 'function') throw new HttpError(503, '定时任务服务还没准备好')
  const page = await schedule.list({ limit: 500, offset: 0 })
  const current = (page?.items || []).find((task) => String(task.id) === id)
  if (!current) throw new HttpError(404, '这个任务不存在')
  const patch = { title, prompt }
  if (current.kind === 'daily' && time) {
    if (!/^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/.test(time)) throw new HttpError(400, '时间要写成 HH:MM')
    const dailyTime = time.length === 5 ? `${time}:00` : time
    patch.timing = { kind: 'daily', daily: { time: dailyTime, time_zone: deviceTimeZone(plugin) } }
  }
  const sessionId = await boundSessionId(plugin)
  const result = await schedule.edit({ id, action: 'update', patch }, sessionId)
  sendJson(res, 200, { ok: true, result })
}

function dsAccountClient() {
  return { version: '0.1.0', locale: 'zh-CN', timezoneOffsetSeconds: -28800 }
}

async function dsAccount(plugin) {
  const svc = plugin.ctx.get?.('deepseekAccount')
  if (!svc) throw new HttpError(503, '这个引擎没有 DeepSeek 账号服务')
  return svc
}

async function handleAccount(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const svc = await dsAccount(plugin)
  const client = dsAccountClient()
  const state = await svc.getState()
  let profile = null
  let balance = null
  try { profile = await svc.getProfile(client) } catch (e) {}
  try { balance = await svc.getBalance(client) } catch (e) {}
  sendJson(res, 200, { ok: true, state, profile, balance })
}

async function handleAccountLogin(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const svc = await dsAccount(plugin)
  const client = dsAccountClient()
  const host = (req.headers && req.headers.host) || '127.0.0.1:3083'
  const origin = 'http://' + host
  const state = await svc.startSignIn(client, origin, 'web')
  sendJson(res, 200, { ok: true, state })
}

async function handleAccountBalance(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const svc = await dsAccount(plugin)
  const client = dsAccountClient()
  const balance = await svc.getBalance(client)
  sendJson(res, 200, { ok: true, balance })
}

async function handleAccountLogout(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const svc = await dsAccount(plugin)
  const client = dsAccountClient()
  const result = await svc.signOut(client)
  sendJson(res, 200, { ok: true, result })
}

async function handleTaskRun(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const id = String(body.id || '').trim()
  if (!id) throw new HttpError(400, '需要任务 id')
  if (id.startsWith('local-')) {
    const t = localTasks(plugin).find((x) => String(x.id) === id)
    if (!t) throw new HttpError(404, '这个任务不存在')
    await runLocalTask(plugin, t)
    sendJson(res, 200, { ok: true, local: true })
    return
  }
  const schedule = plugin.ctx.get?.('schedule')
  if (!schedule || typeof schedule.runNow !== 'function') throw new HttpError(503, '定时任务服务还没准备好')
  const result = await schedule.runNow(id)
  sendJson(res, 200, { ok: true, result })
}

async function handleTaskNew(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const title = String(body.title || '').trim()
  const prompt = String(body.prompt || '').trim()
  const time = String(body.time || '').trim()
  if (!title || !prompt) throw new HttpError(400, '任务名字和要做的事都要填')
  if (!/^([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?$/.test(time)) throw new HttpError(400, '时间要写成 HH:MM')
  const dailyTime = time.length === 5 ? `${time}:00` : time
  const schedule = plugin.ctx.get?.('schedule')
  const sessionId = await optionalBoundSessionId(plugin)
  if (!sessionId) {
    throw new HttpError(409, '还没有聊天，任务没地方挂。先去聊天里发一条消息，再回来建任务')
  }
  // 重试不重复建：上次可能已建好只是回话慢、客户端先超时了，
  // 用户再点一次以前会建出两个一模一样的。先按名字+内容+时间
  // 查已有任务，有就直接回它（查不到/查失败不挡新建）。
  const findSame = async () => {
    if (!schedule || typeof schedule.list !== 'function') return null
    const page = await withOpTimeout(
      schedule.list({ limit: 500, offset: 0 }), 8000, '定时任务服务没回话')
    return (page?.items || []).find((t) =>
      String(t.title || '') === title
      && String(t.prompt || '') === prompt
      && String(t.time || '').startsWith(time)) || null
  }
  try {
    const same = await findSame()
    if (same) {
      sendJson(res, 200, { ok: true, existed: true, task: { id: String(same.id || ''), title } })
      return
    }
  } catch { /* 查已有失败不挡新建，下面 create 自己有超时 */ }
  let task
  try {
    if (!schedule || typeof schedule.create !== 'function') throw new Error('schedule missing')
    task = await withOpTimeout(schedule.create({
      title,
      prompt,
      timing: { kind: 'daily', daily: { time: dailyTime, time_zone: deviceTimeZone(plugin) } },
      target: { kind: 'session', sessionId },
    }, sessionId), 10000, '定时任务服务没回话')
  } catch (e) {
    try {
      const same = await findSame()
      if (same) {
        sendJson(res, 200, { ok: true, existed: true, task: { id: String(same.id || ''), title } })
        return
      }
    } catch { /* 回查失败走本地兜底 */ }
    // 本体定时服务建不成/挂住：落本地任务，引擎定时器到点真发，
    // 不再让用户反复点「建任务」还建不上。重复点不重复建。
    const list = localTasks(plugin)
    let local = list.find((t) => t.title === title && t.prompt === prompt && String(t.time || '').startsWith(time) && t.sessionId === sessionId)
    if (!local) {
      local = {
        id: 'local-' + randomUUID(), title, prompt, time: dailyTime,
        timeZone: deviceTimeZone(plugin), sessionId, active: true,
        lastRunDate: '', createdAt: Date.now(),
      }
      list.push(local)
      plugin.store.save()
    }
    ensureLocalTaskTimer(plugin)
    sendJson(res, 200, { ok: true, local: true, task: { id: String(local.id), title } })
    return
  }
  sendJson(res, 200, { ok: true, task: { id: String(task?.id || ''), title: String(task?.title || title) } })
}

async function handleTaskEdit(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const id = String(body.id || '').trim()
  const action = String(body.action || '').trim()
  if (!id || !['pause', 'resume', 'delete'].includes(action)) throw new HttpError(400, '任务操作不对')
  if (id.startsWith('local-')) {
    const list = localTasks(plugin)
    const t = list.find((x) => String(x.id) === id)
    if (!t) throw new HttpError(404, '这个任务不存在')
    if (action === 'delete') plugin.store.state.localTasks = list.filter((x) => String(x.id) !== id)
    else t.active = action === 'resume'
    plugin.store.save()
    sendJson(res, 200, { ok: true, local: true })
    return
  }
  const schedule = plugin.ctx.get?.('schedule')
  if (!schedule || typeof schedule.edit !== 'function') throw new HttpError(503, '定时任务服务还没准备好')
  const sessionId = await boundSessionId(plugin)
  let result
  if (action === 'delete') {
    result = await schedule.edit({ id, action: 'delete' }, sessionId)
  } else {
    result = await schedule.edit({ id, action: 'update', patch: { active: action === 'resume' } }, sessionId)
  }
  sendJson(res, 200, { ok: true, result })
}

async function handleFiles(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const dir = workspacePath(url.searchParams.get('path') || '')
  let stat
  try { stat = statSync(dir) } catch { throw new HttpError(404, '这个目录不存在') }
  if (!stat.isDirectory()) throw new HttpError(400, '不是目录')
  const items = readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.name !== 'node_modules' && entry.name !== '.git')
    .slice(0, 500)
    .map((entry) => {
      const full = join(dir, entry.name)
      let size = 0
      let mtime = 0
      try {
        const st = statSync(full)
        size = st.size
        mtime = st.mtimeMs
      } catch {}
      return {
        name: entry.name,
        path: full,
        type: entry.isDirectory() ? 'dir' : 'file',
        size,
        mtime,
      }
    })
    .sort((a, b) => (a.type === b.type ? a.name.localeCompare(b.name) : a.type === 'dir' ? -1 : 1))
  sendJson(res, 200, { ok: true, path: dir, items })
}

async function handleFilesUpload(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 12 * 1024 * 1024)
  const dir = workspacePath(body.path || '')
  const name = String(body.name || '').trim()
  if (!name || name.includes('/') || name === '.' || name === '..') throw new HttpError(400, '文件名字不对')
  if (!statSync(dir).isDirectory()) throw new HttpError(400, '只能上传到文件夹')
  const target = join(dir, name)
  if (isSensitiveWorkspacePath(target)) throw new HttpError(403, '这个名字不能用')
  const buf = Buffer.from(String(body.data || ''), 'base64')
  if (buf.length > 8 * 1024 * 1024) throw new HttpError(413, '文件太大了，App 里只上传 8MB 以内')
  if (buf.length === 0) throw new HttpError(400, '文件是空的')
  writeFileSync(target, buf)
  sendJson(res, 200, { ok: true, path: target, size: buf.length })
}

async function handleFilesManage(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const op = String(body.op || '').trim()
  const path = workspacePath(body.path || '')
  const name = String(body.name || '').trim()
  if (isSensitiveWorkspacePath(path)) throw new HttpError(403, '这个路径涉及密钥或敏感配置，App 里不让改')
  if (op === 'mkdir') {
    if (!name || name.includes('/') || name === '.' || name === '..') throw new HttpError(400, '文件夹名字不对')
    const target = join(path, name)
    if (isSensitiveWorkspacePath(target)) throw new HttpError(403, '这个名字不能用')
    if (!statSync(path).isDirectory()) throw new HttpError(400, '只能建在文件夹里')
    mkdirSync(target)
    sendJson(res, 200, { ok: true, path: target })
    return
  }
  if (op === 'rename') {
    if (!name || name.includes('/') || name === '.' || name === '..') throw new HttpError(400, '新名字不对')
    const st = statSync(path)
    if (st.isDirectory()) throw new HttpError(400, '文件夹先不支持改名')
    const target = join(path.slice(0, path.lastIndexOf('/')), name)
    if (isSensitiveWorkspacePath(target)) throw new HttpError(403, '这个名字不能用')
    renameSync(path, target)
    sendJson(res, 200, { ok: true, path: target })
    return
  }
  if (op === 'delete') {
    if (body.confirm !== true) throw new HttpError(400, '删除需要确认')
    const rel = path.slice(WORKSPACE_ROOT.length).replace(/^\/+/, '')
    if (!rel) throw new HttpError(400, '不能删工作区根目录')
    rmSync(path, { recursive: true, force: false })
    sendJson(res, 200, { ok: true })
    return
  }
  throw new HttpError(400, '不支持的操作')
}

function isSensitiveWorkspacePath(file) {
  const rel = String(file).slice(WORKSPACE_ROOT.length).replace(/^\/+/, '')
  if (!rel) return false
  return (
    /(^|\/)(secrets?|\.ssh|\.dsh|\.xiaoxi-backups)(\/|$)/.test(rel) ||
    /(^|\/)\.env(\.|$)/.test(rel) ||
    /\.(key|pem|p12|keystore)$/i.test(rel) ||
    /(^|\/)(credentials|token)\.json$/i.test(rel)
  )
}

function backupWorkspaceFile(file) {
  try {
    const rel = String(file).slice(WORKSPACE_ROOT.length + 1)
    const dir = join(WORKSPACE_ROOT, '.xiaoxi-backups')
    mkdirSync(dir, { recursive: true })
    const stamp = new Date().toISOString().replace(/[:.]/g, '-')
    writeFileSync(join(dir, stamp + '__' + rel.replace(/\//g, '__')), readFileSync(file))
    const old = readdirSync(dir).filter((name) => name.includes('__')).sort()
    while (old.length > 50) {
      try { unlinkSync(join(dir, old.shift())) } catch {}
    }
  } catch {}
}

async function handleRawFile(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const file = workspacePath(url.searchParams.get('path') || '')
  let stat
  try { stat = statSync(file) } catch { throw new HttpError(404, '这个文件不存在') }
  if (!stat.isFile()) throw new HttpError(400, '不是文件')
  if (isSensitiveWorkspacePath(file)) throw new HttpError(403, '这个路径涉及密钥或敏感配置，App 里不让看')
  if (stat.size > 8 * 1024 * 1024) throw new HttpError(413, '图片太大了')
  const ext = file.slice(file.lastIndexOf('.') + 1).toLowerCase()
  const types = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp', gif: 'image/gif' }
  res.writeHead(200, {
    'Content-Type': types[ext] || 'application/octet-stream',
    'Content-Length': stat.size,
    'Cache-Control': 'no-store',
  })
  createReadStream(file).pipe(res)
}

async function handleFile(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const file = workspacePath(url.searchParams.get('path') || '')
  let stat
  try { stat = statSync(file) } catch { throw new HttpError(404, '这个文件不存在') }
  if (!stat.isFile()) throw new HttpError(400, '不是文件')
  if (isSensitiveWorkspacePath(file)) throw new HttpError(403, '这个路径涉及密钥或敏感配置，App 里不让看')
  if (stat.size > 200 * 1024) {
    sendJson(res, 200, { ok: true, path: file, name: file.split('/').pop(), size: stat.size, content: null, binary: true })
    return
  }
  const buf = readFileSync(file)
  const binary = buf.includes(0)
  sendJson(res, 200, {
    ok: true,
    path: file,
    name: file.split('/').pop(),
    size: stat.size,
    content: binary ? null : buf.toString('utf8'),
    binary,
  })
}

async function handleSessionsFast(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const dir = '/root/.dsh/storages/session_projcache/sessions'
  let files = []
  try { files = readdirSync(dir) } catch { throw new HttpError(503, '会话缓存还没准备好') }
  const items = []
  for (const file of files) {
    if (!file.startsWith('session-') || !file.endsWith('.json')) continue
    const sessionId = file.slice(0, -5)
    try {
      const full = join(dir, file)
      const parsed = JSON.parse(readFileSync(full, 'utf8'))
      const record = parsed?.record || {}
      const title = record?.rows?.title?.val
      items.push({
        sessionId,
        title: typeof title === 'string' ? title : '',
        updatedAt: statSync(full).mtimeMs,
        running: false,
        blank: typeof title !== 'string' || title.length === 0,
        cwd: record?.identity?.cwd || '',
      })
    } catch {}
  }
  const visible = hideDeletedSessions(plugin, items)
  visible.sort((a, b) => (Number(b.updatedAt) || 0) - (Number(a.updatedAt) || 0))
  let bound = ''
  try { bound = await boundSessionId(plugin) } catch {}
  sendJson(res, 200, { ok: true, bound, items: visible.slice(0, 80), fast: true })
}

async function handleSessionRename(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const sessionId = String(body.sessionId || '').trim()
  const title = String(body.title || '').trim()
  if (!sessionId || !title) throw new HttpError(400, '需要会话 id 和标题')
  if (isDeletedSession(plugin, sessionId)) throw new HttpError(410, '这个聊天已删除，改不了名')
  if (title.length > 60) throw new HttpError(400, '标题太长了')
  const controller = plugin.ctx.sessionController
  if (!controller || typeof controller.rename !== 'function') throw new HttpError(503, '会话服务还没准备好')
  const result = await controller.rename({ sessionId, title })
  sendJson(res, 200, { ok: true, result })
}

async function handleSessionDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const sessionId = String(body.sessionId || '').trim()
  if (!/^[\w:.-]{1,200}$/.test(sessionId)) throw new HttpError(400, 'sessionId 不合法')
  const alreadyDeleted = isDeletedSession(plugin, sessionId)
  // 正在回复先停下（尽力而为）：删掉后迟到的回复不该再冒出来。
  let cancelled = false
  if (!alreadyDeleted) {
    try {
      const state = await sessionState(plugin, sessionId)
      if (state?.running === true) {
        plugin.ctx.sessionController.cancel({ sessionId })
        cancelled = true
      }
    } catch { /* 停不下来也继续删，墓碑保证它不再出现 */ }
  }
  const prevBound = plugin.store.state.sessionId
  const prevOwners = { ...sessionCharacterMap(plugin) }
  const deleted = deletedSessionIds(plugin)
  deleted.add(sessionId)
  plugin.store.state.deletedSessionIds = [...deleted]
  delete sessionCharacterMap(plugin)[sessionId]
  if (plugin.store.state.sessionId === sessionId) plugin.store.state.sessionId = ''
  // 落盘 + 读回验证：墓碑真存上了才算删掉，没存上回滚并如实报错。
  let verified = false
  if (plugin.store.save()) {
    try {
      const back = JSON.parse(readFileSync(plugin.store.file, 'utf8'))
      verified = Array.isArray(back.deletedSessionIds)
        && back.deletedSessionIds.map(String).includes(sessionId)
        && back.sessionId !== sessionId
    } catch { verified = false }
  }
  if (!verified) {
    deleted.delete(sessionId)
    plugin.store.state.deletedSessionIds = [...deleted]
    plugin.store.state.sessionCharacters = prevOwners
    plugin.store.state.sessionId = prevBound
    plugin.store.save()
    throw new HttpError(500, '删除记录没存上，聊天还没删掉，再试一次')
  }
  sendJson(res, 200, {
    ok: true, sessionId, deleted: true, alreadyDeleted, cancelled,
    bound: plugin.store.state.sessionId || '', mode: 'tombstone',
  })
}

async function handleNewSession(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const cwd = plugin.config.cwd || '/root/workspace'
  const created = await plugin.ctx.sessionController.create({ cwd })
  const sessionId = String(created?.sessionId || '')
  if (!sessionId) throw new HttpError(500, '新建会话没有返回 id')
  plugin.store.state.sessionId = sessionId
  try { const body = await readJson(req, 16 * 1024); claimSession(plugin, sessionId, body?.characterId) } catch { /* body 可选 */ }
  plugin.store.save()
  await applyPendingPermission(plugin, sessionId)
  if (plugin.store.state.proactive === true) {
    proactiveSync(plugin, sessionId).catch(() => {})
  }
  sendJson(res, 200, { ok: true, sessionId })
}

async function handleSkills(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const skills = plugin.ctx.get?.('skills')
  if (!skills || typeof skills.list !== 'function') throw new HttpError(503, '技能目录服务还没准备好')
  let list = []
  try {
    list = await skills.list({ cwd: '/root/workspace' })
  } catch (error) {
    throw new HttpError(503, `技能目录读不出来：${error?.message || ''}`)
  }
  const items = (Array.isArray(list) ? list : []).slice(0, 200).map((skill) => ({
    name: String(skill?.name || ''),
    description: String(skill?.description || ''),
    whenToUse: String(skill?.whenToUse || ''),
    provider: typeof skill?.provider === 'string' ? skill.provider : '',
    path: String(skill?.path || ''),
    enabled: true,
    toggleable: String(skill?.path || '').startsWith('/root/.dsh/skills/'),
  }))
  // 关掉的本机技能在 skills-disabled 里，目录服务不报；合并进来才能再打开
  try {
    const offRoot = '/root/.dsh/skills-disabled/'
    for (const entry of readdirSync(offRoot, { withFileTypes: true })) {
      if (items.some((i) => i.name === entry.name)) continue
      let description = ''
      try {
        const md = readFileSync(join(offRoot, entry.name, 'SKILL.md'), 'utf8')
        const m = md.match(/^description:\s*(.+)$/m)
        if (m) description = m[1].trim().replace(/^["']|["']$/g, '')
      } catch {}
      items.push({ name: entry.name, description, whenToUse: '', provider: '', path: offRoot + entry.name, enabled: false, toggleable: true })
    }
  } catch {}
  sendJson(res, 200, { ok: true, items })
}

async function handlePlugins(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const pm = plugin.ctx.get?.('pluginManager')
  if (!pm || typeof pm.listBundles !== 'function') throw new HttpError(503, '插件管理服务还没准备好')
  const bundles = await pm.listBundles()
  const items = (bundles || []).map((b) => ({
    name: String(b.name || ''),
    enabled: b.enabled === true,
    installed: b.installed === true,
    official: b.official === true,
    removable: b.removable === true,
    version: String(b.version || ''),
    description: String(b.description || ''),
    author: String(b.author || ''),
    title: String(b.title?.zh || b.title || ''),
    category: String(b.category || ''),
    tags: Array.isArray(b.tags) ? b.tags.map(String).slice(0, 4) : [],
    rating: typeof b.rating === 'number' ? b.rating : null,
    downloads: typeof (b.downloads ?? b.downloadCount) === 'number' ? (b.downloads ?? b.downloadCount) : null,
    license: String(b.license || ''),
    protectedCore: ['xiaoxi-unify', '@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app', '@deepseek-ai/dsh-client-ui-exec-host'].includes(String(b.name || ''))
  })).slice(0, 300)
  sendJson(res, 200, { ok: true, items })
}

async function handlePluginInstall(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const spec = String(body.spec || '').trim()
  if (!spec || spec.length > 300) throw new HttpError(400, '需要 npm 包名或本地路径')
  const pm = plugin.ctx.get?.('pluginManager')
  if (!pm || typeof pm.installBundle !== 'function') throw new HttpError(503, '插件管理服务还没准备好')
  let before = []
  try { before = await pm.listBundles() } catch {}
  const snapshot = createSnapshot(spec, before || [])
  try {
    const result = await pm.installBundle(spec, {})
    let after = []
    try { after = await pm.listBundles() } catch {}
    const beforeNames = new Set((before || []).filter((b) => b.installed).map((b) => String(b.name || '')))
    const newNames = (after || [])
      .filter((b) => b.installed && !beforeNames.has(String(b.name || '')))
      .map((b) => String(b.name || ''))
    const pending = updatePending({ status: 'awaiting-restart', newNames })
    sendJson(res, 200, { ok: true, spec, result, recovery: pending || snapshot })
  } catch (e) {
    // 装一半失败：立刻恢复装前配置，隔离半成品
    try { restoreSnapshot(snapshot) } catch {}
    clearPending('install-failed-rolled-back')
    throw e
  }
}

async function handlePluginRecovery(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  sendJson(res, 200, { ok: true, pending: readPending(), latest: latestSnapshot() })
}

async function handlePluginRollback(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const manifest = readPending() || latestSnapshot()
  if (!manifest) throw new HttpError(404, '没有可回滚的插件备份')
  const pm = plugin.ctx.get?.('pluginManager')
  for (const name of manifest.newNames || []) {
    try { await pm?.setBundleEnabled?.(name, false) } catch {}
    try { await pm?.removeBundle?.(name) } catch {}
  }
  restoreSnapshot(manifest)
  clearPending('rolled-back')
  sendJson(res, 200, { ok: true, rolledBack: manifest.spec, newNames: manifest.newNames || [] })
}

async function handlePluginConfirm(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const done = clearPending('confirmed')
  sendJson(res, 200, { ok: true, confirmed: done?.spec || '' })
}

async function handlePluginRemove(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const name = String(body.name || '').trim()
  if (!name) throw new HttpError(400, '需要插件名')
  const core = ['xiaoxi-unify', '@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app', '@deepseek-ai/dsh-client-ui-exec-host']
  if (core.includes(name)) throw new HttpError(403, '核心组件不能卸载')
  const pm = plugin.ctx.get?.('pluginManager')
  if (!pm || typeof pm.removeBundle !== 'function') throw new HttpError(503, '插件管理服务还没准备好')
  const result = await pm.removeBundle(name)
  sendJson(res, 200, { ok: true, name, result })
}

async function handlePluginToggle(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const name = String(body.name || '').trim()
  const enabled = body.enabled === true
  if (!name) throw new HttpError(400, '需要插件名')
  const core = ['xiaoxi-unify', '@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app', '@deepseek-ai/dsh-client-ui-exec-host']
  if (core.includes(name)) throw new HttpError(403, '这是核心组件，App 里不让停')
  const pm = plugin.ctx.get?.('pluginManager')
  if (!pm || typeof pm.setBundleEnabled !== 'function') throw new HttpError(503, '插件管理服务还没准备好')
  await pm.setBundleEnabled(name, enabled)
  sendJson(res, 200, { ok: true, name, enabled })
}

async function handleSkillToggle(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const path = String(body.path || '')
  const enabled = body.enabled === true
  const root = '/root/.dsh/skills/'
  const offRoot = '/root/.dsh/skills-disabled/'
  const isOn = path.startsWith(root)
  const isOff = path.startsWith(offRoot)
  if (!isOn && !isOff) throw new HttpError(403, '这个技能不是本机技能目录里的，不能在 App 里启停')
  const name = isOn ? path.slice(root.length) : path.slice(offRoot.length)
  if (!name || name.includes('/') || name.includes('..')) throw new HttpError(400, '技能路径不对')
  const onPath = root + name
  const offPath = offRoot + name
  try {
    if (enabled) {
      if (!isOff) return sendJson(res, 200, { ok: true, enabled: true })
      mkdirSync(offRoot, { recursive: true })
      renameSync(offPath, onPath)
    } else {
      if (!isOn) return sendJson(res, 200, { ok: true, enabled: false })
      mkdirSync(offRoot, { recursive: true })
      renameSync(onPath, offPath)
    }
    sendJson(res, 200, { ok: true, enabled, path: enabled ? onPath : offPath })
  } catch (e) {
    throw new HttpError(400, '技能启停失败：' + (e?.message || ''))
  }
}

async function handleModels(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const llm = plugin.ctx.get?.('llm')
  if (!llm || typeof llm.listProviders !== 'function') throw new HttpError(503, '模型目录服务还没准备好')
  const providers = llm.listProviders()
  const groups = []
  for (const provider of providers) {
    const models = await llm.listModels(provider.id)
    const entries = []
    for (const model of models) {
      let reasoning = null
      try {
        const info = await llm.resolveModelInfo(provider.id, model.id)
        if (info?.reasoning) {
          reasoning = {
            efforts: (info.reasoning.efforts || []).map((e) => ({ id: e.id, name: e.name })),
            defaultEffort: info.reasoning.defaultEffort,
            minimum: info.reasoning.minimum,
          }
        }
      } catch {}
      entries.push({ id: model.id, name: model.name || model.id, reasoning })
    }
    if (entries.length) groups.push({ id: provider.id, name: provider.name || provider.id, models: entries })
  }
  sendJson(res, 200, { ok: true, groups })
}

async function handleModel(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  if (req.method === 'GET') {
    const agent = sessionId ? plugin.ctx.get?.('agents')?.get?.(sessionId) : null
    const current = agent?.model?.current?.() || null
    // 还没建聊天（或会话还没选过）时，固定默认就是新对话会用的模型，
    // 如实标 source=default，不报「没确认到」吓人。
    const selected = current || defaultModelSelection(plugin)
    sendJson(res, 200, {
      ok: true,
      selected,
      source: current ? 'session' : (selected ? 'default' : 'none'),
      noSession: !sessionId,
    })
    return
  }
  const body = await readJson(req, 64 * 1024)
  const provider = String(body.provider || '').trim()
  const model = String(body.model || '').trim()
  if (!provider || !model) throw new HttpError(400, '没说清要用哪家和哪个模型')
  const effortRaw = typeof body.reasoningEffort === 'string'
    ? body.reasoningEffort.trim()
    : ''
  if (!sessionId) {
    // 钥匙同步的最后一步是选模型；没会话时写固定默认即可，
    // 新对话自然用它。以前这里抛 409，钥匙明明写进引擎了，
    // 整单却报同步失败、横幅常驻，开了聊天才消失。
    const svc = chSettings(plugin)
    const def = chFind(chDescs(svc), 'agent-default-model')
    const patch = {
      provider,
      model,
      reasoningEffort: effortRaw === 'none' ? 'off' : effortRaw,
    }
    await svc.update('agent-default-model', patch, def?.revision ?? 0)
    const selected = {
      provider,
      model,
      ...(patch.reasoningEffort ? { reasoningEffort: patch.reasoningEffort } : {}),
    }
    sendJson(res, 200, { ok: true, selected, source: 'default', noSession: true })
    return
  }
  const request = { sessionId, provider, model }
  // auto = 明确选了跟随默认：不带档位交给适配器默认，和没存过（默认高）区分开
  if (effortRaw && effortRaw !== 'auto') request.reasoningEffort = effortRaw === 'none' ? 'off' : effortRaw
  const value = await plugin.ctx.sessionController.selectModel(request)
  sendJson(res, 200, { ok: true, selected: value?.selected || null, source: 'session', noSession: false })
}

/* ------------------------------------------------------------------- static */

function serveStatic(plugin, req, res, url) {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405, { Allow: 'GET, HEAD' })
    res.end()
    return
  }
  const prefix = plugin.config.prefix
  let rel
  try {
    rel = decodeURIComponent(url.pathname.slice(prefix.length))
  } catch {
    res.writeHead(400); res.end(); return
  }
  if (rel === '') {
    res.writeHead(302, { Location: `${prefix}/${url.search}` })
    res.end()
    return
  }
  if (!rel.startsWith('/')) { res.writeHead(404); res.end(); return }
  if (rel === '/') rel = '/index.html'
  const root = resolve(plugin.config.publicDir)
  let file = resolve(root, `.${rel}`)
  if (file !== root && !file.startsWith(root + sep)) {
    res.writeHead(403); res.end(); return
  }
  let stat
  try {
    stat = statSync(file)
    if (stat.isDirectory()) {
      file = join(file, 'index.html')
      stat = statSync(file)
    }
  } catch {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' })
    res.end('没有这个页面')
    return
  }
  const ext = extname(file).toLowerCase()
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Content-Length': stat.size,
    'Cache-Control': ext === '.html' ? 'no-store' : 'public, max-age=60',
  })
  if (req.method === 'HEAD') { res.end(); return }
  createReadStream(file).on('error', () => { try { res.destroy() } catch { /* ignore */ } }).pipe(res)
}

/* ------------------------------------------------------------------ SSE     */

async function handleEvents(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await boundSessionId(plugin)
  const state = await sessionState(plugin, sessionId)
  res.writeHead(200, {
    'Content-Type': 'text/event-stream; charset=utf-8',
    'Cache-Control': 'no-cache, no-transform',
    Connection: 'keep-alive',
    'X-Accel-Buffering': 'no',
  })
  res.write('retry: 2000\n\n')

  const abort = new AbortController()
  const onClose = () => abort.abort()
  req.on('close', onClose)
  res.on('close', onClose)
  const ping = setInterval(() => {
    if (!res.writableEnded) { try { res.write(': ping\n\n') } catch { /* ignore */ } }
  }, 15000)
  const write = (payload) => {
    if (abort.signal.aborted || res.writableEnded) return
    try { res.write(`data: ${JSON.stringify(payload)}\n\n`) } catch { /* ignore */ }
  }

  const onApproval = (payload) => {
    if (payload?.type === 'approval/resolved') {
      if (payload.sessionId === sessionId) write(payload)
      return
    }
    const a = payload?.approval
    if (!a || a.sessionId !== sessionId) return
    write(payload)
  }
  plugin.approvals?.listeners?.add(onApproval)

  write({ type: 'hello', sessionId })
  write({ type: 'status', status: state?.running ? 'thinking' : 'idle' })
  for (const entry of plugin.approvals?.pending?.values() || []) {
    if (entry.info.sessionId === sessionId) write({ type: 'approval', approval: entry.info })
  }

  const finishIds = new Map()
  const attempts = new Map()
  const hooks = {
    onRef: (kind, ref) => rememberAttachment(plugin, kind, ref),
    takeStreamId: (seq) => {
      const id = finishIds.get(seq)
      if (id !== undefined) finishIds.delete(seq)
      return id
    },
  }

  function emitDurable(entry, replay = false) {
    if (!entry || entry.type !== 'event' || !entry.event) return
    try { recordUsage(plugin, sessionId, usageFromEvent(entry.event), Number(entry.event.seq)) } catch { /* ignore */ }
    const mapped = mapEvent(entry.event, { hooks })
    if (!mapped) return
    if (mapped.type === 'message') {
      try { attachRoleFiles(plugin, mapped.message) } catch { /* ignore */ }
      try { attachVoiceProposal(plugin, mapped.message) } catch { /* ignore */ }
      write({ type: 'message', message: mapped.message, replay })
    }
    else if (mapped.type === 'status') write({ type: 'status', status: mapped.status })
    else if (mapped.type === 'error') write({ type: 'error', message: mapped.message, replay })
    else if (mapped.type === 'tool') write({ type: 'tool', name: mapped.name, callId: mapped.callId, arg: mapped.arg || '', replay })
    else if (mapped.type === 'toolResult') write({ type: 'tool/result', callId: mapped.callId, ok: mapped.ok, error: mapped.error, summary: mapped.summary || '' })
    else if (mapped.type === 'title') write({ type: 'title', title: mapped.title })
  }

  function handleStreamFrame(frame) {
    if (!frame || typeof frame !== 'object') return
    const key = String(frame.attemptId)
    const id = streamMessageId(key)
    if (frame.type === 'start') {
      attempts.set(key, '')
      return
    }
    if (frame.type === 'chunk') {
      if (!attempts.has(key)) return
      const delta = streamDeltaText(frame.chunk)
      if (!delta) return
      const text = (attempts.get(key) || '') + delta
      attempts.set(key, text)
      write({
        type: 'update',
        // 发文件标记流式时先藏起来，落盘消息会带真附件卡
        message: { id, role: 'assistant', text: stripTimeMarkers(text.replace(/\[\[xi-file:[^\]]*\]\]/g, '').replace(/\[\[xi-voice:[^\]]*\]\]/g, '')), time: Number(frame.time) || Date.now(), live: true },
      })
      return
    }
    if (frame.type === 'end') {
      const text = attempts.get(key) || ''
      attempts.delete(key)
      const outcome = frame.outcome
      if (outcome?.kind === 'committed' && outcome.eventType === 'assistant/message' && Number.isFinite(outcome.seq)) {
        finishIds.set(Number(outcome.seq), id)
      } else if (text) {
        write({ type: 'update', message: { id, role: 'assistant', text, time: Date.now(), live: false } })
      }
    }
  }

  try {
    const follow = plugin.ctx.sessionController.follow({
      address: { kind: 'session', sessionId },
      activate: true,
      assistantStream: plugin.config.streamAssistant === true,
      maxMessages: 100,
    }, abort.signal)
    for await (const frame of follow) {
      if (abort.signal.aborted) break
      if (!frame || typeof frame !== 'object') continue
      if (frame.type === 'snapshot') {
        const title = frame.projections?.values?.title
        if (typeof title === 'string' && title) write({ type: 'title', title })
        if (plugin.config.streamAssistant && frame.assistantStream?.activeAttempt) {
          const active = frame.assistantStream.activeAttempt
          const key = String(active.attemptId)
          const text = textFromStreamRecords(active.stream)
          attempts.set(key, text)
          if (text) write({
            type: 'update',
            message: { id: streamMessageId(key), role: 'assistant', text, time: Date.now(), live: true },
          })
        }
        for (const entry of frame.records || []) emitDurable(entry, true)
        continue
      }
      if (frame.type === 'event') { emitDurable(frame); continue }
      if (frame.type === 'assistant-stream' && plugin.config.streamAssistant) handleStreamFrame(frame.frame)
    }
  } catch (error) {
    if (!abort.signal.aborted) {
      write({ type: 'status', status: 'offline' })
    }
  } finally {
    clearInterval(ping)
    plugin.approvals?.listeners?.delete(onApproval)
    req.off('close', onClose)
    res.off('close', onClose)
    if (!res.writableEnded) res.end()
  }
}

/* ------------------------------------------------------------------ mood */

async function handleMood(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const m = ensureMood(plugin)
  sendJson(res, 200, {
    ok: true,
    mood: String(m.mood || ''),
    energy: String(m.energy || ''),
    bond: String(m.bond || ''),
  })
}

/* ------------------------------------------------------------- approvals */

async function handleApprovals(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const items = []
  for (const entry of plugin.approvals?.pending?.values() || []) items.push(entry.info)
  const bound = await optionalBoundSessionId(plugin)
  const g = bound ? plugin.approvals?.autoAllow?.get(bound) : null; const autoAllow = !!(g && g.expiresAt > Date.now())
  sendJson(res, 200, { ok: true, items, autoAllow, log: (plugin.approvals?.log || []).slice(-30).reverse() })
}

async function handleApprovalAnswer(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const id = String(body.id || '').trim()
  const decision = String(body.decision || '').trim()
  if (decision === 'revoke_session') {
    const bound = await optionalBoundSessionId(plugin)
    if (bound) plugin.approvals?.autoAllow?.delete(bound)
    sendJson(res, 200, { ok: true, revoke: true })
    return
  }
  const entry = id ? plugin.approvals?.pending?.get(id) : undefined
  if (!entry) throw new HttpError(404, '这个确认已经过期了')
  if (decision === 'once') entry.settle('allowed-once')
  else if (decision === 'session') {
    plugin.approvals.autoAllow.set(entry.info.sessionId, { toolName: entry.info.toolName, expiresAt: Date.now() + 30 * 60 * 1000 })
    entry.settle('allowed-once')
  } else if (decision === 'reject') entry.settle('rejected')
  else throw new HttpError(400, '不认识的选项')
  sendJson(res, 200, { ok: true, id, decision })
}

/* ------------------------------------------------------------------ plan */

async function handlePlan(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  const svc = plugin.ctx.get?.('planMode')
  const agent = sessionId
    ? (plugin.ctx.get?.('agents')?.get?.(sessionId) || plugin.ctx.agents?.get?.(sessionId))
    : null
  const native = !!(svc && typeof svc.get === 'function' && typeof svc.set === 'function' && agent)
  if (req.method === 'POST') {
    const body = await readJson(req, 8 * 1024)
    const active = body.active === true
    if (native) {
      const result = svc.set(agent, active)
      const s = svc.get(agent)
      sendJson(res, 200, {
        ok: true, result, native: true,
        active: s?.active === true, pending: s?.pending === true,
      })
      return
    }
    plugin.store.state.planMode = active
    plugin.store.save()
    sendJson(res, 200, { ok: true, native: false, active, pending: false })
    return
  }
  if (native) {
    const s = svc.get(agent)
    sendJson(res, 200, { ok: true, native: true, active: s?.active === true, pending: s?.pending === true })
    return
  }
  sendJson(res, 200, { ok: true, native: false, active: plugin.store.state.planMode === true, pending: false })
}



/* --------------------------------------------------------------- context */
async function handleCompact(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  if (String(req.method || 'GET').toUpperCase() === 'GET') {
    // 用量/窗口/上次压缩都报真实状态：真实 usage 优先，估算标明估算，
    // 窗口探不到报 null，界面明说不知道，不编数字。
    sendJson(res, 200, await contextStatusPayload(plugin, sessionId))
    return
  }
  const body = await readJson(req, 8 * 1024)
  if (typeof body.tokenMode === 'string') {
    const c = ctxState(plugin)
    c.tokenMode = normalizeTokenMode(body.tokenMode)
    try { plugin.store.save() } catch { /* ignore */ }
    if (body.compact === false) {
      sendJson(res, 200, await contextStatusPayload(plugin, sessionId))
      return
    }
  }
  if (!sessionId) throw new HttpError(400, '还没有聊天，不用压缩')
  const result = await runCompact(plugin, sessionId, { auto: false })
  if (!result.ok) {
    const status = result.errorKind === 'busy' || result.errorKind === 'rejected' ? 409
      : result.errorKind === 'nothing' ? 400 : 503
    throw new HttpError(status, result.message)
  }
  sendJson(res, 200, {
    ok: true, compacted: result.compacted, message: result.message,
    ...(await contextStatusPayload(plugin, sessionId)),
  })
}

/* ------------------------------------------------------------------ goal */
async function handleGoal(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  const agent = sessionId ? plugin.ctx.get?.('agents')?.get?.(sessionId) : null
  const goals = plugin.ctx.get?.('goals')
  const method = String(req.method || 'GET').toUpperCase()
  if (!agent || !goals || typeof goals.get !== 'function') {
    if (method === 'GET') { sendJson(res, 200, { ok: true, available: false, goal: null }); return }
    throw new HttpError(503, '这台引擎还不支持自动目标，更新引擎环境后再试')
  }
  if (method === 'GET') {
    sendJson(res, 200, { ok: true, available: true, goal: goals.get(agent) ?? null })
    return
  }
  const body = await readJson(req, 8 * 1024)
  const action = String(body.action || '')
  try {
    const cur = goals.get(agent)
    const ref = {
      id: String(body.id || cur?.id || ''),
      revision: Number(body.revision ?? cur?.revision ?? 0),
    }
    if (action === 'create') {
      const objective = String(body.objective || '').trim().slice(0, 2000)
      if (!objective) throw new HttpError(400, '先写目标')
      const max = Math.max(1, Math.min(200, Number(body.maxGoalRounds) || 20))
      goals.create(agent, { objective, maxGoalRounds: max })
    } else if (action === 'resume') {
      goals.resume(agent, ref)
    } else if (action === 'pause') {
      goals.pause(agent, ref)
    } else if (action === 'complete') {
      goals.complete(agent, ref)
    } else if (action === 'clear') {
      goals.clear(agent, ref)
    } else if (action === 'edit') {
      const patch = {}
      if (typeof body.objective === 'string' && body.objective.trim()) patch.objective = body.objective.trim().slice(0, 2000)
      if (body.maxGoalRounds !== undefined) patch.maxGoalRounds = Math.max(1, Math.min(200, Number(body.maxGoalRounds) || 20))
      if (!Object.keys(patch).length) throw new HttpError(400, '没改什么')
      goals.edit(agent, ref, patch)
    } else {
      throw new HttpError(400, '不认识的目标操作')
    }
    sendJson(res, 200, { ok: true, available: true, goal: goals.get(agent) ?? null })
  } catch (e) {
    if (e instanceof HttpError) throw e
    const msg = String(e?.message || '')
    if (msg.includes('already exists')) throw new HttpError(409, '已经有一个目标了，先完成或清除它')
    if (msg.includes('exhausted')) throw new HttpError(409, '这个目标的轮数用完了，可以改大轮数再继续')
    if (msg.includes('cannot ')) throw new HttpError(409, '现在这个状态不能这么操作')
    throw new HttpError(503, '目标没弄成：' + msg.slice(0, 120))
  }
}

/* ------------------------------------------------------------------- pat */

async function handlePat(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  await readJson(req, 8 * 1024)
  const sessionId = await boundSessionId(plugin)
  const state = await sessionState(plugin, sessionId)
  if (state?.running === true) throw new HttpError(409, '角色这会儿正忙着，等一会儿再拍')
  if (!plugin.patAt) plugin.patAt = {}
  const now = Date.now()
  if (now - (plugin.patAt[sessionId] || 0) < 4000) throw new HttpError(429, '别拍太急啦')
  plugin.patAt[sessionId] = now
  const text = '[[xi-pat]]（用户隔着屏幕轻轻拍了拍你，像在叫你。请用你自己的口吻自然地回应一句，越短越好，别解释系统提示。）'
  try {
    await plugin.ctx.sessionController.prompt({
      requestId: `wx-pat-${randomUUID()}`,
      sessionId,
      mode: 'queue',
      content: [{ type: 'text', text }],
    }, noSignal())
  } catch (error) {
    plugin.patAt[sessionId] = 0
    throw new HttpError(503, '这会儿叫不动角色：' + (error?.message || '引擎没准备好'))
  }
  sendJson(res, 200, { ok: true })
}

/* ------------------------------------------------------- parallel chat */

/**
 * 两条线：主会话干活/等审批时，聊天走按角色复用的副会话。
 * 副会话从普通会话列表和主会话绑定选择中隐藏；主会话的 cancel
 * 只取消主任务，不碰副聊天。副聊天只负责回话：提示词明确禁止用
 * 工具，审批层还会直接拒绝副会话的工具审批（见 approvals.js）。
 * 同一角色的副会话本身仍是单线，连续多条会在副会话内排队。
 */
async function ensureSideSession(plugin, mapName, characterId = '', legacyName = '') {
  const cid = String(characterId || '').trim().slice(0, 80)
  if (!plugin.store.state[mapName] || typeof plugin.store.state[mapName] !== 'object') {
    plugin.store.state[mapName] = {}
  }
  const old = cid
    ? String(plugin.store.state[mapName][cid] || '')
    : String((legacyName && plugin.store.state[legacyName]) || '')
  if (old) {
    try {
      const list = await plugin.ctx.sessionController.list({}, noSignal())
      if ((list?.items || []).some((i) => String(i.sessionId) === old)) return old
    } catch { /* ignore */ }
  }
  const created = await plugin.ctx.sessionController.create({ cwd: plugin.config.cwd || '/root/workspace' })
  const sid = String(created?.sessionId || '')
  if (sid) {
    if (cid) plugin.store.state[mapName][cid] = sid
    else if (legacyName) plugin.store.state[legacyName] = sid
    if (cid) claimSession(plugin, sid, cid)
    plugin.store.save()
  }
  return sid
}

function parallelJobs(plugin) {
  if (!Array.isArray(plugin.store.state.parallelChats)) {
    plugin.store.state.parallelChats = []
  }
  return plugin.store.state.parallelChats
}

function publicParallelJob(job) {
  return {
    id: job.id,
    characterId: job.characterId,
    mainSessionId: job.mainSessionId,
    sideSessionId: job.sideSessionId,
    text: job.text,
    taskContext: job.taskContext,
    status: job.status,
    reply: job.reply || '',
    error: job.error || '',
    createdAt: job.createdAt,
    updatedAt: job.updatedAt,
  }
}

async function refreshParallelJob(plugin, job) {
  if (!job || job.status === 'done' || job.status === 'failed') return job
  const before = JSON.stringify([job.status, job.reply, job.error, job.updatedAt])
  try {
    const msgs = await loadAllMessages(plugin, job.sideSessionId, 200, 10)
    const markerAt = msgs.findIndex((m) => m.role === 'user'
      && String(m.text || '').includes(job.marker))
    if (markerAt >= 0) {
      const reply = msgs.slice(markerAt + 1).find((m) => m.role === 'assistant'
        && String(m.text || '').trim())
      if (reply) {
        job.status = 'done'
        job.reply = String(reply.text || '').trim()
        job.error = ''
        job.updatedAt = Date.now()
      }
    }
    if (job.status !== 'done') {
      const state = await sessionState(plugin, job.sideSessionId)
      if (state?.running === true) {
        job.status = 'running'
      } else if (Date.now() - Number(job.createdAt || 0) > 120000) {
        job.status = 'failed'
        job.error = '副聊天这轮等太久没回话，主任务不受影响；可以再发一次'
        job.updatedAt = Date.now()
      } else {
        job.status = 'pending'
      }
    }
  } catch {
    // 查状态失败不把任务误报成失败；App 下一轮轮询再确认。
    if (!job.status) job.status = 'pending'
  }
  if (JSON.stringify([job.status, job.reply, job.error, job.updatedAt]) !== before) {
    try { plugin.store.save() } catch { /* ignore */ }
  }
  return job
}

async function handleChatParallel(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  if (req.method === 'GET') {
    const id = String(url.searchParams.get('id') || '').trim()
    const characterId = String(url.searchParams.get('characterId') || '').trim()
    const jobs = parallelJobs(plugin)
    if (id) {
      const job = jobs.find((j) => String(j.id) === id)
      if (!job) throw new HttpError(404, '这条并行聊天不见了，可能已经过期')
      await refreshParallelJob(plugin, job)
      sendJson(res, 200, { ok: true, job: publicParallelJob(job) })
      return
    }
    const picked = jobs
      .filter((j) => !characterId || String(j.characterId || '') === characterId)
      .slice(-20)
    for (const job of picked) await refreshParallelJob(plugin, job)
    sendJson(res, 200, { ok: true, jobs: picked.map(publicParallelJob) })
    return
  }

  const body = await readJson(req, 64 * 1024)
  const text = String(body.text ?? '').trim()
  if (!text) throw new HttpError(400, '空消息')
  if (text.length > 4000) throw new HttpError(400, '这条太长了，先拆短一点再发')
  const characterId = String(body.characterId || '').trim().slice(0, 80)
  const requestId = makeRequestId(body)
  const jobs = parallelJobs(plugin)
  const existing = jobs.find((j) => String(j.id) === requestId)
  if (existing) {
    await refreshParallelJob(plugin, existing)
    sendJson(res, 200, { ok: true, job: publicParallelJob(existing), duplicate: true })
    return
  }
  let mainSessionId = String(body.mainSessionId || '').trim()
  if (!mainSessionId) {
    try { mainSessionId = await optionalBoundSessionId(plugin) } catch { mainSessionId = '' }
  }
  const sideSessionId = await ensureSideSession(plugin, 'chatSideSessionIds', characterId)
  if (!sideSessionId) throw new HttpError(503, '引擎这边建不出并行聊天会话，主任务不受影响')
  const rawContext = body.taskContext
  const taskContext = (typeof rawContext === 'string'
    ? rawContext
    : rawContext && typeof rawContext === 'object'
      ? JSON.stringify(rawContext)
      : '').slice(0, 2000)
  const now = Date.now()
  const marker = `[[xi-parallel-chat:${requestId}]]`
  const job = {
    id: requestId,
    characterId,
    mainSessionId,
    sideSessionId,
    text,
    taskContext,
    marker,
    status: 'pending',
    reply: '',
    error: '',
    createdAt: now,
    updatedAt: now,
  }
  jobs.push(job)
  plugin.store.state.parallelChats = jobs.slice(-100)
  plugin.store.save()
  const promptText = [
    marker,
    '这是干活不挡聊天的并行聊天：主任务正在另一个会话里进行，不要停它，也不要替它干活。',
    '只用聊天回复用户下面这句话，不要调用任何工具，不要改文件，不要发审批。',
    taskContext ? `主任务当前进度（只用来对齐状态，不要复述系统说明）：${taskContext}` : '主任务正在进行，具体步骤以用户这句话为准。',
    `用户说：${text}`,
  ].join('\n')
  try {
    await plugin.ctx.sessionController.prompt({
      requestId,
      sessionId: sideSessionId,
      mode: 'queue',
      content: [{ type: 'text', text: promptText }],
    }, noSignal())
  } catch (error) {
    job.status = 'failed'
    job.error = '引擎没接下这条并行聊天，主任务不受影响；稍后再发一次'
    job.updatedAt = Date.now()
    plugin.store.save()
    throw new HttpError(503, job.error)
  }
  sendJson(res, 200, { ok: true, job: publicParallelJob(job) })
}

/* ------------------------------------------------------------- moments */

async function ensureMomentSession(plugin, characterId = '') {
  return ensureSideSession(plugin, 'momentSessionIds', characterId, 'momentSessionId')
}

async function handleMoments(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  // 引擎中途重启会把 momentBusy 落盘卡死：超过 3 分钟视为僵死复位
  if (plugin.store.state.momentBusy === true &&
      Date.now() - Number(plugin.store.state.momentBusyAt || 0) > 180000) {
    plugin.store.state.momentBusy = false
    try { plugin.store.save() } catch { /* ignore */ }
  }
  const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
  const characterId = String(url.searchParams.get('characterId') || '').trim()
  const includeLegacy = url.searchParams.get('legacy') === '1'
  const items = arr.filter((m) => {
    const owner = String(m?.characterId || '')
    return !characterId || owner === characterId || (!owner && includeLegacy)
  })
  sendJson(res, 200, {
    ok: true,
    busy: plugin.store.state.momentBusy === true,
    lastError: String(plugin.store.state.momentError || ''),
    lastErrorAt: Number(plugin.store.state.momentErrorAt || 0),
    items: items.slice(-50).reverse(),
  })
}

async function handleMomentNew(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 32 * 1024)
  const userText = String(body?.text || '').trim()
  if (userText.length > 500) throw new HttpError(400, '一条动态最多 500 字，删掉一些再发')
  const rawAtts = Array.isArray(body?.attachments) ? body.attachments.slice(0, 9) : []
  const attachments = []
  for (const raw of rawAtts) {
    const attId = String(raw?.id || raw || '')
    const meta = plugin.store.state.uploads?.[attId]
    if (!meta) throw new HttpError(400, '附件不存在或已过期')
    attachments.push({
      id: meta.id, name: meta.name, mime: meta.mime, size: meta.size,
      kind: meta.kind, ...(meta.dur ? { dur: meta.dur } : {}),
    })
  }
  if (userText || attachments.length) {
    const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
    const item = { id: 'mo-' + Date.now(), text: userText, time: Date.now(), by: 'me', characterId: String(body?.characterId || '').trim().slice(0, 80), ...(attachments.length ? { attachments } : {}) }
    arr.push(item)
    plugin.store.state.moments = arr.slice(-100)
    try { plugin.store.save() } catch { /* ignore */ }
    sendJson(res, 200, { ok: true, id: item.id, mine: true })
    return
  }
  if (plugin.store.state.momentBusy === true) throw new HttpError(409, '正在写上一条，稍等一下')
  const characterId = String(body?.characterId || '').trim().slice(0, 80)
  const sid = await ensureMomentSession(plugin, characterId)
  if (!sid) throw new HttpError(503, '朋友圈的会话建不出来')
  plugin.store.state.momentBusy = true
  plugin.store.state.momentBusyAt = Date.now()
  plugin.store.state.momentError = ''
  plugin.store.state.momentErrorAt = 0
  plugin.store.save()
  const text = '[[xi-moment]] 写一条你自己的朋友圈动态：一两句话，像真人随手发的日常（此刻的心情或一件小事），不要提“朋友圈/动态/系统提示”，可以带一点小表情。'
  try {
    await plugin.ctx.sessionController.prompt({
      requestId: `wx-moment-${randomUUID()}`,
      sessionId: sid,
      mode: 'queue',
      content: [{ type: 'text', text }],
    }, noSignal())
  } catch (error) {
    plugin.store.state.momentBusy = false
    plugin.store.save()
    throw new HttpError(503, '这会儿写不出动态：' + (error?.message || '引擎没准备好'))
  }
  ;(async () => {
    try {
      const start = Date.now()
      let sawRun = false
      while (Date.now() - start < 90000) {
        await new Promise((r) => setTimeout(r, 1500))
        const st = await sessionState(plugin, sid)
        if (st?.running === true) sawRun = true
        else if (sawRun || Date.now() - start > 6000) break
      }
      const msgs = await loadAllMessages(plugin, sid)
      const last = [...msgs].reverse().find((m) => m.role === 'assistant' && String(m.text || '').trim())
      if (last && Number(last.time || 0) >= Date.now() - 120000) {
        const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
        const rawMoment = String(last.text).trim()
        const momentText = rawMoment.length > 500 ? rawMoment.slice(0, 499) + '…' : rawMoment
        const item = { id: 'mo-' + Date.now(), text: momentText, time: Date.now(), characterId }
        // 角色动态带真语音条：开了回复语音条才合成，失败就只发文字并如实记
        const voiceMode = String(body?.voiceMode || '').trim()
        if (voiceMode && voiceMode !== 'system') {
          try {
            const att = await synthesizeVoice(plugin, {
              text: momentText, mode: voiceMode, voice: body?.voice,
            })
            item.attachments = [att]
          } catch (e) {
            plugin.store.state.momentError = '动态发了，但语音没做成：' + String(e?.message || '').slice(0, 80)
          }
        }
        arr.push(item)
        plugin.store.state.moments = arr.slice(-100)
      } else {
        // 没生成出新动态就如实记失败，界面能告诉用户，不假装写好了
        plugin.store.state.momentError = '这次没写出新动态，稍后再试一次'
        plugin.store.state.momentErrorAt = Date.now()
      }
    } catch (e) {
      plugin.store.state.momentError = '这次没写成：' + String(e?.message || '引擎没准备好').slice(0, 120)
      plugin.store.state.momentErrorAt = Date.now()
    }
    plugin.store.state.momentBusy = false
    try { plugin.store.save() } catch { /* ignore */ }
  })()
  sendJson(res, 200, { ok: true, started: true })
}

async function handleMomentLike(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 4 * 1024)
  const id = String(body.id || '').trim()
  const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
  const m = arr.find((x) => String(x?.id || '') === id)
  if (!m) throw new HttpError(404, '这条动态不见了')
  m.liked = !(m.liked === true)
  plugin.store.save()
  sendJson(res, 200, { ok: true, id, liked: m.liked === true })
}

async function handleMomentComment(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  const text = String(body.text || '').trim()
  if (text.length > 200) throw new HttpError(400, '一条评论最多 200 字，删掉一些再发')
  if (!text) throw new HttpError(400, '评论是空的')
  const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
  const m = arr.find((x) => String(x?.id || '') === id)
  if (!m) throw new HttpError(404, '这条动态不见了')
  if (!Array.isArray(m.comments)) m.comments = []
  m.comments.push({ id: 'mc-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8), text, time: Date.now(), by: 'user' })
  if (m.comments.length > 50) m.comments = m.comments.slice(-50)
  plugin.store.save()
  const busy = plugin.store.state.momentBusy === true
  sendJson(res, 200, { ok: true, id })
  if (!busy) {
    ;(async () => {
      try {
        const sid = await ensureMomentSession(plugin, String(body.characterId || m.characterId || '').trim())
        if (!sid) return
        plugin.store.state.momentBusy = true
        plugin.store.save()
        const started = Date.now()
        const text2 = `[[xi-moment-comment]] 这是你之前发的动态：「${String(m.text || '').slice(0, 300)}」。有人评论：「${text}」。请以你自己的口吻回一句评论，简短自然；不要提“朋友圈/评论/系统提示”。`
        await plugin.ctx.sessionController.prompt({
          requestId: `wx-mcomment-${randomUUID()}`,
          sessionId: sid,
          mode: 'queue',
          content: [{ type: 'text', text: text2 }],
        }, noSignal())
        let sawRun = false
        while (Date.now() - started < 90000) {
          await new Promise((r) => setTimeout(r, 1500))
          const st = await sessionState(plugin, sid)
          if (st?.running === true) sawRun = true
          else if (sawRun || Date.now() - started > 6000) break
        }
        const msgs = await loadAllMessages(plugin, sid)
        const reply = [...msgs].reverse().find((x) => x.role === 'assistant' && Number(x.time || 0) >= started - 3000 && String(x.text || '').trim())
        if (reply) {
          if (!Array.isArray(m.comments)) m.comments = []
          const rawReply = String(reply.text).trim()
          m.comments.push({ id: 'mc-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8), text: rawReply.length > 300 ? rawReply.slice(0, 299) + '…' : rawReply, time: Date.now(), by: 'xi' })
          if (m.comments.length > 50) m.comments = m.comments.slice(-50)
        }
      } catch { /* ignore */ }
      plugin.store.state.momentBusy = false
      try { plugin.store.save() } catch { /* ignore */ }
    })()
  }
}


function findMomentForCharacter(plugin, id, characterId) {
  const arr = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
  const m = arr.find((x) => String(x?.id || '') === id)
  if (!m) return { arr, m: null }
  const owner = String(m.characterId || '')
  const cid = String(characterId || '').trim()
  // 角色隔离：别的角色的动态当作不存在，不串删/串改；无归属旧动态放行。
  if (cid && owner && owner !== cid) return { arr, m: null }
  return { arr, m }
}

async function handleMomentDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 4 * 1024)
  const id = String(body.id || '').trim()
  if (!id) throw new HttpError(400, '没说清要删哪条动态')
  const { arr, m } = findMomentForCharacter(plugin, id, body.characterId)
  if (!m) {
    // 已经不在了也算删好了（离线待办补删时不报错卡住）
    sendJson(res, 200, { ok: true, id, alreadyGone: true })
    return
  }
  plugin.store.state.moments = arr.filter((x) => String(x?.id || '') !== id)
  plugin.store.save()
  sendJson(res, 200, { ok: true, id })
}

async function handleMomentEdit(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  const text = String(body.text || '').trim()
  if (text.length > 500) throw new HttpError(400, '一条动态最多 500 字，删掉一些再保存')
  const { m } = findMomentForCharacter(plugin, id, body.characterId)
  if (!m) throw new HttpError(404, '这条动态不见了')
  if (String(m.by || '') !== 'me') throw new HttpError(403, '只能改自己发的动态')
  const hasAtts = Array.isArray(m.attachments) && m.attachments.length > 0
  if (!text && !hasAtts) throw new HttpError(400, '动态不能改成空的')
  m.text = text
  m.editedAt = Date.now()
  plugin.store.save()
  sendJson(res, 200, { ok: true, id, text, editedAt: m.editedAt })
}

async function handleMomentCommentDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  const { m } = findMomentForCharacter(plugin, id, body.characterId)
  if (!m) throw new HttpError(404, '这条动态不见了')
  const comments = Array.isArray(m.comments) ? m.comments : []
  const commentId = String(body.commentId || '').trim()
  const commentTime = Number(body.commentTime || 0)
  const commentText = String(body.commentText || '')
  let idx = commentId
    ? comments.findIndex((c) => String(c?.id || '') === commentId)
    : -1
  if (idx < 0 && commentTime > 0) {
    // 旧评论没有 id：按时间+原文对上才删，对不上不乱删。
    idx = comments.findIndex((c) =>
      Number(c?.time || 0) === commentTime &&
      (!commentText || String(c?.text || '') === commentText))
  }
  if (idx < 0) throw new HttpError(404, '这条评论不见了')
  comments.splice(idx, 1)
  m.comments = comments
  plugin.store.save()
  sendJson(res, 200, { ok: true, id, comments: m.comments })
}

/* ----------------------------------------------------------------- memory */
/*
 * 本体记忆插件（fish-memory）按会话工作区存文件：ws_<cwd 把 / 换成 ->.json。
 * 旧实现写死了 ws_--root-workspace--.json 一个文件名：工作区不是
 * /root/workspace（或还没聊出记忆、文件根本没生成）时 readFileSync 抛
 * ENOENT，被一律报成 500「记忆文件读不出来」，记忆页就永远「已连接但
 * 没拉到」、共 0 条，重试多少次都一样。
 * 现在：扫记忆目录下全部 ws_*.json 合并（按 id 去重）；一个文件都没有
 * 是真空、如实回空列表；文件在但内容坏了才报错，且绝不拿空数据覆盖它。
 */
const MEMORY_PREFERRED_FILE = 'ws_--root-workspace--.json'

function memoryDirOf(plugin) {
  return plugin.config.memoryDir || '/root/.dsh/fish-memory'
}

function preferredMemoryFile(plugin) {
  return join(memoryDirOf(plugin), MEMORY_PREFERRED_FILE)
}

/** 记忆目录下全部 ws_*.json，首选文件排最前；目录不存在回空数组。 */
function listMemoryFiles(plugin) {
  let names
  try {
    names = readdirSync(memoryDirOf(plugin))
  } catch {
    return []
  }
  const files = names
    .filter((n) => /^ws_.*\.json$/.test(n))
    .sort((a, b) => (a === MEMORY_PREFERRED_FILE ? -1 : b === MEMORY_PREFERRED_FILE ? 1 : a.localeCompare(b)))
  return files.map((n) => join(memoryDirOf(plugin), n))
}

/**
 * 读一个记忆文件。文件不存在回 null（真空）；
 * 文件在但解析不了抛 500 说清是坏了，不冒充空、也不许上层覆盖。
 */
function readMemoryFile(file) {
  let raw
  try {
    raw = readFileSync(file, 'utf8')
  } catch (e) {
    if (e?.code === 'ENOENT') return null
    throw new HttpError(500, '记忆文件读不出来（引擎读不到那个文件），先别清数据，重启引擎再试；还不行就从备份恢复。')
  }
  try {
    const j = JSON.parse(raw)
    if (!j || typeof j !== 'object' || Array.isArray(j)) throw new Error('not an object')
    if (!Array.isArray(j.memories)) j.memories = []
    return j
  } catch {
    throw new HttpError(500, '记忆文件内容坏了，没敢当成空的（怕把真记忆冲掉）。先从备份恢复，或重启引擎再试。')
  }
}

function writeMemoryFile(file, j) {
  mkdirSync(join(file, '..'), { recursive: true })
  const tmp = `${file}.tmp-${Date.now()}-${randomUUID().slice(0, 8)}`
  writeFileSync(tmp, JSON.stringify(j), 'utf8')
  renameSync(tmp, file)
}

/** 合并全部工作区文件的记忆（原始条目），按 id 去重（无 id 按文字+时间）。 */
function collectRawMemories(plugin) {
  const files = listMemoryFiles(plugin)
  const seen = new Set()
  const out = []
  for (const file of files) {
    const j = readMemoryFile(file)
    if (!j) continue
    for (const m of j.memories) {
      if (!m || typeof m !== 'object' || !String(m.text || '').trim()) continue
      const key = String(m.id || '') || `${String(m.text).trim()}|${String(m.at || '')}`
      if (seen.has(key)) continue
      seen.add(key)
      out.push(m)
    }
  }
  return { items: out, files: files.length }
}

function publicMemoryItem(m) {
  return {
    id: String(m.id || ''),
    // characterId 必须带上：旧实现把它丢了，非主角色的记忆在客户端
    // 全被角色隔离滤掉，看着像一条都没有。
    characterId: String(m.characterId || ''),
    text: String(m.text || ''),
    at: m.at || null,
    category: String(m.category || ''),
    importance: typeof m.importance === 'number' ? m.importance : null,
    tags: Array.isArray(m.tags) ? m.tags.slice(0, 6) : [],
  }
}

async function handleMemoryDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  if (!id) throw new HttpError(400, '缺少记忆 id')
  for (const file of listMemoryFiles(plugin)) {
    const j = readMemoryFile(file)
    if (!j) continue
    const idx = j.memories.findIndex((m) => String(m?.id || '') === id)
    if (idx < 0) continue
    const [m] = j.memories.splice(idx, 1)
    m.deletedAt = new Date().toISOString()
    if (!Array.isArray(j.deleted)) j.deleted = []
    j.deleted.push(m)
    writeMemoryFile(file, j)
    sendJson(res, 200, { ok: true, id })
    return
  }
  // 全部文件都查过、确实没有：删除的目标状态已经达成。
  // 回成功让客户端清掉离线补删待办，不再每次打开都重试一条不存在的。
  sendJson(res, 200, { ok: true, id, alreadyGone: true })
}

async function handleMemoryAdd(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const body = await readJson(req, 8 * 1024)
  const text = String(body.text || '').trim()
  if (!text) throw new HttpError(400, '记忆内容不能是空的')
  if (text.length > 500) throw new HttpError(413, '一条最多 500 字')
  const file = preferredMemoryFile(plugin)
  // 文件不存在就新建（目录一起建）；文件坏了 readMemoryFile 会抛错，
  // 不再像旧实现那样 catch 后拿 {} 覆盖、把原记忆冲掉。
  const j = readMemoryFile(file) || { memories: [] }
  const item = {
    id: 'manual-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8),
    characterId: String(body.characterId || '').trim().slice(0, 80),
    text,
    at: new Date().toISOString(),
    category: String(body.category || '').trim().slice(0, 20),
    tags: ['手动'],
  }
  j.memories.push(item)
  writeMemoryFile(file, j)
  sendJson(res, 200, { ok: true, id: item.id })
}

async function handleMemoryClear(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  let cleared = 0
  const now = new Date().toISOString()
  for (const file of listMemoryFiles(plugin)) {
    const j = readMemoryFile(file)
    if (!j || j.memories.length === 0) continue
    if (!Array.isArray(j.deleted)) j.deleted = []
    for (const m of j.memories) {
      if (m && typeof m === 'object') {
        m.deletedAt = now
        j.deleted.push(m)
        cleared++
      }
    }
    j.memories = []
    writeMemoryFile(file, j)
  }
  sendJson(res, 200, { ok: true, cleared })
}

/* --------------------------------------------------------------- persona */

async function handlePersona(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  try {
    const raw = readFileSync('/root/.dsh/storages/dsh-persona-dafeiyu/personas.json', 'utf8')
    const j = JSON.parse(raw)
    const list = (Array.isArray(j.personas) ? j.personas : [])
      .map((p) => ({ id: String(p.id || ''), name: String(p.name || '') }))
      .filter((p) => p.id)
    const currentId = String(j.current || '')
    const cur = (Array.isArray(j.personas) ? j.personas : []).find((p) => String(p.id) === currentId)
    const o = plugin.store.state.personaOverride
    const ov = o && typeof o === 'object' ? o : null
    sendJson(res, 200, {
      ok: true,
      mode: String(j.mode || ''),
      current: currentId,
      name: ov && ov.name ? String(ov.name) : (cur ? String(cur.name || '') : ''),
      text: ov && ov.text ? String(ov.text) : (cur ? String(cur.text || '') : ''),
      override: ov,
      list,
    })
  } catch {
    throw new HttpError(500, '人设文件读不出来')
  }
}

async function handlePersonaSave(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, new URL(req.url || '/', 'http://xiaoxi.invalid'))) return
  const body = await readJson(req, 64 * 1024)
  const name = String(body.name || '').trim().slice(0, 30)
  // 静态/动态拆段：staticText=人设+称呼（逐字节稳定，吃前缀缓存），
  // dynamicText=记忆+感知（order 最后）。旧客户端只发 text 时整段算静态。
  const hasSplit = typeof body.staticText === 'string' || typeof body.dynamicText === 'string'
  const staticText = hasSplit ? String(body.staticText || '').trim() : String(body.text || '').trim()
  const dynamicText = hasSplit ? String(body.dynamicText || '').trim() : ''
  const text = dynamicText ? `${staticText}\n${dynamicText}` : staticText
  if (!staticText) throw new HttpError(400, '人设内容不能是空的')
  if (staticText.length > 20000 || text.length > 20000) throw new HttpError(413, '人设太长了（最多 2 万字）')
  if (dynamicText.length > 6000) throw new HttpError(413, '记忆/感知段太长了')
  plugin.store.state.personaOverride = {
    name: name || '角色', text, staticText, dynamicText, updatedAt: Date.now(),
  }
  plugin.store.save()
  sendJson(res, 200, { ok: true, name: name || '角色' })
}

/* --------------------------------------------------------------- memory list */

async function handleMemory(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  // 没有记忆文件 = 还没记下任何记忆，是真空不是故障：回空列表，
  // 页面如实显示 0 条、不再挂「没拉到」的横幅。文件坏了才抛 500。
  const { items, files } = collectRawMemories(plugin)
  const memories = items
    .map(publicMemoryItem)
    .filter((m) => m.text)
    .sort((a, b) => String(b.at || '').localeCompare(String(a.at || '')))
    .slice(0, 1000)
  sendJson(res, 200, { ok: true, items: memories, total: memories.length, files })
}

/* ----------------------------------------------------------- permissions */

async function applyPendingPermission(plugin, sessionId) {
  const preset = String(plugin.store?.state?.pendingPermissionPreset || '')
  if (!preset || !sessionId) return
  const svc = plugin.ctx.get?.('permissionPresets') ?? null
  if (!svc || typeof svc.setPreset !== 'function') return
  try {
    await svc.setPreset({ sessionId, preset })
    plugin.store.state.permissionPreset = preset
    delete plugin.store.state.pendingPermissionPreset
    plugin.store.save()
  } catch { /* 下次再试，不挡聊天 */ }
}

async function permissionPayload(plugin, sessionId) {
  const svc = plugin.ctx.get?.('permissionPresets') ?? null
  let catalog = null
  if (svc && typeof svc.catalog === 'function') {
    try { catalog = svc.catalog() } catch { /* ignore */ }
  }
  let current = null
  try {
    const page = await plugin.ctx.sessionController.projections({ sessionId }, noSignal())
    // 投影形状各版本不一，几种都认；认不出就退到落盘的档位，不报「不知道」。
    const v = page?.projections?.values?.permissions ?? page?.values?.permissions ?? page?.projections?.permissions
    current = typeof v === 'string' ? v : (v?.currentValue ?? v?.value ?? v?.preset ?? v?.current ?? null)
    if (current) current = String(current)
  } catch { /* ignore */ }
  const savedPreset = String(plugin.store?.state?.permissionPreset || '')
  const options = (catalog?.options || []).map((o) => ({
    value: o.value,
    name: o.name,
    description: o.description || '',
  }))
  const pendingPreset = String(plugin.store?.state?.pendingPermissionPreset || '')
  // 真机实测：setPreset 成功后投影可能读不回当前档。选过的档已落盘
  // （permissionPreset），读不到投影就用落盘值，退出重进仍显示当前档。
  return { ok: true, sessionId, current: current || savedPreset || pendingPreset || null, pending: Boolean(pendingPreset && !current && pendingPreset !== savedPreset), defaultPreset: catalog?.defaultPreset ?? null, options }
}

async function handlePermission(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  let sessionId = url?.searchParams?.get('sessionId') || ''
  if (!sessionId) {
    try { sessionId = await boundSessionId(plugin) } catch { sessionId = '' }
  }
  // 还没有会话也能看/改：先存成新聊天默认档，不报错
  sendJson(res, 200, await permissionPayload(plugin, sessionId))
}

async function handlePermissionSet(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res, undefined)) return
  const body = await readJson(req, 16 * 1024)
  const svc = plugin.ctx.get?.('permissionPresets') ?? null
  if (!svc || typeof svc.setPreset !== 'function') throw new HttpError(503, '引擎没有权限服务')
  const preset = String(body.preset || '')
  if (!preset) throw new HttpError(400, '缺少要切换的权限档')
  let sessionId = String(body.sessionId || '')
  if (!sessionId) {
    try { sessionId = await boundSessionId(plugin) } catch { sessionId = '' }
  }
  if (!sessionId) {
    plugin.store.state.pendingPermissionPreset = preset
    plugin.store.state.permissionPreset = preset
    plugin.store.save()
    const payload = await permissionPayload(plugin, '')
    sendJson(res, 200, { ...payload, current: preset, pending: true })
    return
  }
  let selection
  try {
    selection = await svc.setPreset({ sessionId, preset })
  } catch (e) {
    throw new HttpError(400, e?.message || '切换权限没成')
  }
  // 切成功就落盘：之后投影读不回、换会话、重启引擎，都以这份为准读回。
  const applied = String(selection?.currentValue ?? preset)
  plugin.store.state.permissionPreset = applied
  if (String(plugin.store.state.pendingPermissionPreset || '') === applied) {
    delete plugin.store.state.pendingPermissionPreset
  }
  plugin.store.save()
  const payload = await permissionPayload(plugin, sessionId)
  sendJson(res, 200, { ...payload, current: applied })
}



/* -------------------------------------------------- channel auth flows */
function chAuth(plugin) {
  const svc = plugin.ctx.get?.('authorization')
  if (!svc || typeof svc.list !== 'function' || typeof svc.begin !== 'function') {
    throw new HttpError(503, '订阅登录服务还没准备好')
  }
  return svc
}
function chAuthBucket(plugin) {
  if (!plugin.authAttempts) plugin.authAttempts = new Map()
  return plugin.authAttempts
}
async function handleChannelAuthFlows(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  let flows = []
  try {
    flows = chAuth(plugin).list().filter((f) => String(f.key || '').startsWith('llm-pi-ai/'))
  } catch { flows = [] }
  sendJson(res, 200, {
    ok: true,
    flows: flows.map((f) => ({
      key: String(f.key || ''),
      label: String(f.label || ''),
      methods: (f.methods || []).map((m) => ({ id: m.id, label: m.label || m.id })),
    })),
  })
}
async function handleChannelAuthState(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const key = String(url.searchParams.get('key') || '').trim()
  if (!key) throw new HttpError(400, '缺少 key')
  const b = chAuthBucket(plugin).get(key)
  if (!b) {
    sendJson(res, 200, { ok: true, key, running: false, notifications: [], prompt: null, status: '' })
    return
  }
  sendJson(res, 200, {
    ok: true,
    key,
    running: b.running === true,
    notifications: b.notices.slice(-20),
    prompt: b.prompt ? { kind: b.prompt.kind, message: b.prompt.message, options: b.prompt.options || [] } : null,
    status: b.status || '',
  })
}
async function handleChannelAuthStart(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const key = String(body.key || '').trim()
  const method = String(body.method || 'oauth').trim()
  if (!key) throw new HttpError(400, '缺少 key')
  const auth = chAuth(plugin)
  const flow = auth.describe ? auth.describe(key) : null
  if (!flow) throw new HttpError(404, '这个订阅登录方式还没准备好')
  const bucket = chAuthBucket(plugin)
  const existing = bucket.get(key)
  if (existing?.running) throw new HttpError(409, '已经在登录了')
  const b = {
    running: true,
    notices: [],
    prompt: null,
    resolver: null,
    status: '',
  }
  bucket.set(key, b)
  const controller = new AbortController()
  b.controller = controller
  ;(async () => {
    try {
      const out = await auth.begin({
        key,
        method,
        signal: controller.signal,
        interaction: {
          notify(n) {
            b.notices.push({
              message: String(n?.message || ''),
              url: n?.url ? String(n.url) : '',
              code: n?.code ? String(n.code) : '',
            })
            if (b.notices.length > 40) b.notices = b.notices.slice(-40)
          },
          prompt(p) {
            return new Promise((resolve, reject) => {
              b.prompt = { kind: p?.kind || 'text', message: String(p?.message || ''), options: Array.isArray(p?.options) ? p.options : [] }
              b.resolver = { resolve, reject }
            })
          },
        },
      })
      b.running = false
      b.status = out?.status === 'authorized' || out?.status === 'committed' ? 'ok' : (out?.status || 'done')
      b.notices.push({ message: b.status === 'ok' ? '登录好了' : '登录结束了', url: '', code: '' })
    } catch (e) {
      b.running = false
      b.status = 'failed'
      b.notices.push({ message: '登录没成：' + (e?.message || String(e)), url: '', code: '' })
    } finally {
      b.prompt = null
      b.resolver = null
    }
  })()
  sendJson(res, 200, { ok: true, key, running: true })
}
async function handleChannelAuthAnswer(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const key = String(body.key || '').trim()
  const b = chAuthBucket(plugin).get(key)
  if (!b || !b.resolver) throw new HttpError(404, '现在没有要回答的问题')
  const r = b.resolver
  b.resolver = null
  b.prompt = null
  r.resolve(String(body.text || ''))
  sendJson(res, 200, { ok: true })
}
async function handleChannelAuthCancel(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const key = String(body.key || '').trim()
  const b = chAuthBucket(plugin).get(key)
  if (b?.controller) { try { b.controller.abort() } catch { /* ignore */ } }
  try { chAuth(plugin).cancel(key) } catch { /* ignore */ }
  sendJson(res, 200, { ok: true })
}




/* --------------------------------------------------------------- backup */
// 与记忆页同一口径：全部 ws_*.json 合并，备份不漏别的工作区的记忆；
// 坏文件不让整个备份失败（记忆部分按空算，其余照常导出）。
function readBackupMemories(plugin) {
  try {
    return collectRawMemories(plugin).items
  } catch { return [] }
}
async function handleBackup(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  let chat = []
  try {
    const sessionId = await boundSessionId(plugin)
    const msgs = await loadAllMessages(plugin, sessionId)
    chat = (msgs || []).map((m) => ({
      role: String(m.role || ''),
      text: String(m.text || ''),
      time: m.time || null,
      attachments: Array.isArray(m.attachments)
        ? m.attachments.map((a) => ({ name: a?.name || '', kind: a?.kind || '', size: a?.size || 0 }))
        : [],
    }))
  } catch { /* ignore */ }
  const memories = readBackupMemories(plugin).map((m) => ({
    id: String(m.id || ''),
    characterId: String(m.characterId || ''),
    text: String(m.text || ''),
    at: m.at || null,
    category: String(m.category || ''),
    importance: typeof m.importance === 'number' ? m.importance : null,
    tags: Array.isArray(m.tags) ? m.tags.slice(0, 6) : [],
  })).filter((m) => m.text)
  const moments = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments.slice(-500) : []
  const persona = plugin.store.state.personaOverride || null
  sendJson(res, 200, {
    ok: true,
    app: 'xi-chat',
    version: 1,
    exportedAt: new Date().toISOString(),
    note: '引擎部分：记忆、朋友圈、当前人设，当前会话聊天只做留档不自动导入；不包含钥匙、密码本、账号凭据。角色/本地记忆/设置由客户端并入 data.local。',
    data: { chat, memories, moments, persona },
  })
}
async function handleRestore(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024 * 1024)
  const data = body && typeof body.data === 'object' && body.data ? body.data : body
  if (!data || typeof data !== 'object') throw new HttpError(400, '备份文件看不懂')
  const restored = { memories: 0, moments: 0, persona: false }
  try {
    if (Array.isArray(data.memories)) {
      const file = preferredMemoryFile(plugin)
      // 首选文件坏了就停在这里（外层 catch），绝不拿备份覆盖坏文件；
      // 去重对全部工作区文件算，恢复不重复塞已有记忆。
      const j = readMemoryFile(file) || { memories: [] }
      const seen = new Set(collectRawMemories(plugin).items.map((m) => String(m?.text || '')))
      for (const m of data.memories) {
        const text = String(m?.text || '').trim()
        if (!text || seen.has(text)) continue
        seen.add(text)
        j.memories.push({
          id: String(m.id || ('restore-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8))),
          characterId: String(m.characterId || ''),
          text,
          at: m.at || new Date().toISOString(),
          category: String(m.category || ''),
          importance: typeof m.importance === 'number' ? m.importance : null,
          tags: Array.isArray(m.tags) ? m.tags.slice(0, 6) : [],
        })
        restored.memories++
      }
      writeMemoryFile(file, j)
    }
  } catch { /* ignore */ }
  if (Array.isArray(data.moments)) {
    const cur = Array.isArray(plugin.store.state.moments) ? plugin.store.state.moments : []
    const seen = new Set(cur.map((m) => String(m?.id || '') + '|' + String(m?.text || '')))
    for (const m of data.moments) {
      if (!m || typeof m !== 'object') continue
      const key = String(m.id || '') + '|' + String(m.text || '')
      if (seen.has(key)) continue
      seen.add(key)
      cur.push(m)
      restored.moments++
    }
    plugin.store.state.moments = cur.slice(-1000)
  }
  if (data.persona && typeof data.persona === 'object' && String(data.persona.text || '').trim()) {
    plugin.store.state.personaOverride = {
      name: String(data.persona.name || '角色').slice(0, 30),
      text: String(data.persona.text).slice(0, 20000),
      updatedAt: Date.now(),
    }
    restored.persona = true
  }
  plugin.store.save()
  sendJson(res, 200, { ok: true, restored })
}

/* ----------------------------------------------------------------- voice */
/**
 * Breeze 真探活：默认未配置（ttsUrl 为空，用户自己填地址才有），
 * 只看「填没填」会在服务没跑时假报可用。这里真发一个 GET 探活（不触发合成）：
 * 收到任何 HTTP 响应（哪怕 404/405）= 服务在听；连不上/超时 = 不可用。
 */
export async function probeBreeze(ttsUrl, { timeoutMs = 1500, fetchImpl = fetch } = {}) {
  const url = String(ttsUrl || '').trim()
  if (!url) return { configured: false, available: false, status: 'unconfigured' }
  try {
    const r = await fetchImpl(url, { method: 'GET', signal: AbortSignal.timeout(timeoutMs) })
    try { await r.body?.cancel() } catch { /* ignore */ }
    return { configured: true, available: true, status: 'available' }
  } catch (e) {
    return { configured: true, available: false, status: 'unreachable', error: String(e?.message || '连不上').slice(0, 120) }
  }
}
function voiceRef(kind) { return kind === 'tts' ? 'XIAOXI_VOICE_TTS_KEY' : 'XIAOXI_VOICE_ASR_KEY' }
async function handleVoiceConfig(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const v = plugin.store.state.voice || {}
  async function view(kind) {
    const c = v[kind] || {}
    const ref = c.keyRef || voiceRef(kind)
    let keyConfigured = false
    let masked = ''
    try {
      const creds = plugin.ctx.get?.('credentials')
      const d = creds?.describe ? await creds.describe(ref) : null
      keyConfigured = d?.configured === true
      masked = d?.masked || ''
    } catch { /* ignore */ }
    return {
      provider: c.provider || (kind === 'tts' ? 'system' : 'auto'),
      baseURL: c.baseURL || '',
      model: c.model || '',
      voice: c.voice || '',
      speed: c.speed ?? 1,
      lang: c.lang || '',
      keyRef: ref,
      keyConfigured,
      keyMasked: masked,
    }
  }
  const breezeUrl = v.tts?.provider === 'breeze' ? String(v.tts?.baseURL || '') : ''
  const breeze = await probeBreeze(breezeUrl, {
    timeoutMs: Number(plugin.config.ttsProbeTimeoutMs) || 1500,
  })
  const [dsTts, dsAsr] = await Promise.all([
    deepseekVoiceState(plugin, 'tts'),
    deepseekVoiceState(plugin, 'asr'),
  ])
  sendJson(res, 200, {
    ok: true,
    tts: await view('tts'),
    asr: await view('asr'),
    deepseek: {
      ttsAvailable: dsTts.serviceAvailable,
      asrAvailable: dsAsr.serviceAvailable,
      keyConfigured: dsTts.keyConfigured || dsAsr.keyConfigured,
      accountSignedIn: dsTts.accountSignedIn || dsAsr.accountSignedIn,
    },
    breezeConfigured: breeze.configured,
    breezeAvailable: breeze.available,
    breezeStatus: breeze.status,
  })
}
async function handleVoiceSave(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const kind = body.kind === 'asr' ? 'asr' : (body.kind === 'tts' ? 'tts' : '')
  if (!kind) throw new HttpError(400, '缺少语音种类')
  const provider = String(body.provider || '').trim()
  if (!['openai', 'deepseek', 'breeze'].includes(provider)) throw new HttpError(400, '不支持的语音服务')
  const base = String(body.baseURL || '').trim().replace(/\/+$/, '')
  if ((provider === 'openai' || provider === 'breeze') && !/^https?:\/\//i.test(base)) throw new HttpError(400, '地址要以 http:// 或 https:// 开头')
  const ref = voiceRef(kind)
  const apiKey = String(body.apiKey || '').trim()
  if (apiKey) {
    const creds = plugin.ctx.get?.('credentials')
    if (!creds?.set) throw new HttpError(503, '凭据服务还没准备好')
    await creds.set(ref, apiKey)
  }
  const next = { ...(plugin.store.state.voice || {}) }
  next[kind] = {
    provider,
    baseURL: base,
    model: String(body.model || '').trim().slice(0, 200),
    voice: String(body.voice ?? body.voiceId ?? '').trim().slice(0, 200),
    speed: Number(body.speed ?? 1) || 1,
    lang: String(body.lang || '').trim().slice(0, 20),
    keyRef: ref,
  }
  plugin.store.state.voice = next
  plugin.store.save()
  sendJson(res, 200, { ok: true })
}
// 0.5 秒 440Hz 提示音 wav（16k 单声道），只给 ASR 真发测试用
function tinyToneWav() {
  const rate = 16000
  const n = rate / 2
  const buf = Buffer.alloc(44 + n * 2)
  buf.write('RIFF', 0); buf.writeUInt32LE(36 + n * 2, 4); buf.write('WAVEfmt ', 8)
  buf.writeUInt32LE(16, 16); buf.writeUInt16LE(1, 20); buf.writeUInt16LE(1, 22)
  buf.writeUInt32LE(rate, 24); buf.writeUInt32LE(rate * 2, 28)
  buf.writeUInt16LE(2, 32); buf.writeUInt16LE(16, 34)
  buf.write('data', 36); buf.writeUInt32LE(n * 2, 40)
  for (let i = 0; i < n; i++) {
    buf.writeInt16LE(Math.round(Math.sin(2 * Math.PI * 440 * i / rate) * 6000), 44 + i * 2)
  }
  return buf
}
async function handleVoiceTest(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const kind = body.kind === 'asr' ? 'asr' : 'tts'
  const provider = String(body.provider || '').trim()
  const saved = (plugin.store.state.voice || {})[kind] || {}
  if (provider === 'deepseek') {
    const state = await deepseekVoiceState(plugin, kind)
    if (!state.serviceAvailable) {
      sendJson(res, 503, {
        ok: false,
        error: deepseekVoiceMissingMessage(kind, state),
        reason: 'voice-plugin-missing',
        serviceAvailable: false,
        keyConfigured: state.keyConfigured,
        accountSignedIn: state.accountSignedIn,
      })
      return
    }
    if (kind === 'tts') {
      // 服务在也要真探一层：resolve 抛错/无规格时合成必失败，
      // 不能只看服务对象存在就假报「可以用」。
      try {
        const spec = plugin.ctx.get('textToSpeech').resolve({ text: '你好' })
        if (!spec) throw new Error('没有可用的朗读规格')
      } catch (e) {
        sendJson(res, 503, {
          ok: false,
          error: `引擎朗读插件在，但现在合成不了：${String(e?.message || '未知原因').slice(0, 80)}。先用手机自带或自定义声音。`,
          reason: 'voice-service-unusable',
          serviceAvailable: true,
          keyConfigured: state.keyConfigured,
          accountSignedIn: state.accountSignedIn,
        })
        return
      }
    }
    sendJson(res, 200, {
      ok: true,
      message: '可以用',
      serviceAvailable: true,
      keyConfigured: state.keyConfigured,
      accountSignedIn: state.accountSignedIn,
    })
    return
  }
  if (provider === 'breeze') {
    // 试听就真合成一句（带上填的音色 ID/模型），只探活会在音色 ID
    // 写错时假报能用；合成的音频回给 App 直接播放确认。
    const url = String(body.baseURL || saved.baseURL || '').trim()
    if (!/^https?:\/\//i.test(url)) throw new HttpError(400, '先填你的 Breeze 服务地址')
    const key = String(body.apiKey || '').trim() || await voiceKey(plugin, voiceRef(kind))
    const voice = String(body.voice ?? body.voiceId ?? saved.voice ?? '').trim()
    const model = String(body.model ?? saved.model ?? '').trim()
    const req = breezeRequest(url, {
      text: '你好呀，这句是试听，听听这个声音行不行。', voice, model, key,
    })
    let r
    try {
      r = await fetch(req.url, {
        method: 'POST',
        headers: req.headers,
        body: JSON.stringify(req.body),
        signal: AbortSignal.timeout(Number(plugin.config.ttsTimeoutMs) || 90000),
      })
    } catch (e) {
      throw new HttpError(503, isBreezeOfficial(url)
        ? 'Breeze 官方服务连不上，检查一下网络：' + (e?.message || '网络不通')
        : '这个 Breeze 服务连不上，检查地址：' + (e?.message || '网络不通'))
    }
    if (!r.ok) {
      const detail = (await r.text().catch(() => '')).slice(0, 160)
      const hint = r.status === 401 || r.status === 403
        ? '钥匙不对或没权限'
        : '地址、音色 ID 或模型可能不对'
      throw new HttpError(503, `Breeze 试听没成，${hint}（HTTP ${r.status}）${detail ? '：' + detail : ''}`)
    }
    const buf = Buffer.from(await r.arrayBuffer())
    if (buf.length < 100) throw new HttpError(503, 'Breeze 回了空语音，音色 ID 或模型可能不对')
    const att = saveVoiceAudio(plugin, buf, r.headers.get('content-type') || 'audio/wav', `voice-${Date.now()}.wav`)
    sendJson(res, 200, { ok: true, message: '真合成了一句，正在播放', attachment: att })
    return
  }
  if (provider === 'openai') {
    const base = String(body.baseURL || saved.baseURL || '').trim().replace(/\/+$/, '')
    if (!/^https?:\/\//i.test(base)) throw new HttpError(400, '先填地址')
    const key = String(body.apiKey || '').trim() || await voiceKey(plugin, voiceRef(kind))
    // 预置地址没填/串台的模型音色补真默认（与合成同口径），
    // 其他服务没填模型仍明说先填，不假测。
    const resolved = resolveVoicePreset(kind, base,
      String(body.model || saved.model || '').trim(),
      String(body.voice ?? body.voiceId ?? saved.voice ?? '').trim())
    const isPresetHost = /api\.(openai\.com|siliconflow\.(cn|com))/.test(base)
    const model = (body.model || saved.model || isPresetHost)
      ? resolved.model : ''
    if (!model) throw new HttpError(400, '先填模型名再测')
    const headers = key ? { Authorization: 'Bearer ' + key } : {}
    // 真发一小段：只查 /models 会在模型名/音色写错时假报连上。
    // TTS 真合成一句「你好」，ASR 真送 0.5 秒提示音去识别。
    let r
    try {
      if (kind === 'tts') {
        r = await fetch(base + '/audio/speech', {
          method: 'POST',
          headers: { ...headers, 'Content-Type': 'application/json' },
          body: JSON.stringify({
            model,
            voice: resolved.voice,
            input: '你好',
            response_format: 'mp3',
          }),
          signal: AbortSignal.timeout(30000),
        })
      } else {
        const form = new FormData()
        form.append('file', new Blob([tinyToneWav()], { type: 'audio/wav' }), 'test.wav')
        form.append('model', model)
        r = await fetch(base + '/audio/transcriptions', {
          method: 'POST',
          headers,
          body: form,
          signal: AbortSignal.timeout(30000),
        })
      }
    } catch (e) {
      throw new HttpError(400, '连不上：' + (e?.message || '网络超时'))
    }
    if (!r.ok) {
      const t = await r.text().catch(() => '')
      const hint = r.status === 401 || r.status === 403
        ? '钥匙不对或没权限'
        : r.status === 404
          ? '地址或模型名不对'
          : '服务返回错误'
      throw new HttpError(400, hint + '（HTTP ' + r.status + '）' + (t ? '：' + t.slice(0, 120) : ''))
    }
    if (kind === 'tts') {
      const buf = Buffer.from(await r.arrayBuffer().catch(() => new ArrayBuffer(0)))
      if (buf.length < 100) throw new HttpError(400, '服务回了空语音，模型或音色 ID 可能不对')
      const ct = r.headers.get('content-type') || 'audio/mpeg'
      const att = saveVoiceAudio(plugin, buf, ct, `voice-${Date.now()}.${ct.includes('wav') ? 'wav' : 'mp3'}`)
      sendJson(res, 200, { ok: true, message: '真合成了一句，正在播放', attachment: att })
    } else {
      await r.text().catch(() => '')
      sendJson(res, 200, { ok: true, message: '真识别了一小段，能用' })
    }
    return
  }
  throw new HttpError(400, '不支持的语音服务')
}

/* ------------------------------------------------- 生图 / 生视频适配 */
/**
 * 图片/视频生成配置与语音同构：每种一份 {provider, protocol, baseURL,
 * model, keyRef}，钥匙只进凭据服务、不进状态文件。生成走后台任务：
 * POST /api/media-gen/generate 立刻回 jobId，客户端轮询
 * GET /api/media-gen/job 看真实阶段（生成中/下载中/完成/失败），
 * 完成后附件和上传的图片视频一样存本机、能在聊天和动态里直接用。
 */
function mediaRef(kind) { return kind === 'video' ? 'XIAOXI_MEDIA_VIDEO_KEY' : 'XIAOXI_MEDIA_IMAGE_KEY' }
async function handleMediaGenConfig(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const all = plugin.store.state.mediaGen || {}
  async function view(kind) {
    const c = all[kind] || {}
    const ref = c.keyRef || mediaRef(kind)
    let keyConfigured = false
    let masked = ''
    try {
      const creds = plugin.ctx.get?.('credentials')
      const d = creds?.describe ? await creds.describe(ref) : null
      keyConfigured = d?.configured === true
      masked = d?.masked || ''
    } catch { /* ignore */ }
    return {
      provider: c.provider || '',
      protocol: c.protocol || '',
      baseURL: c.baseURL || '',
      model: c.model || '',
      keyRef: ref,
      keyConfigured,
      keyMasked: masked,
      configured: Boolean(c.baseURL && c.model && c.protocol && keyConfigured),
    }
  }
  sendJson(res, 200, { ok: true, image: await view('image'), video: await view('video') })
}
async function handleMediaGenSave(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const kind = body.kind === 'video' ? 'video' : (body.kind === 'image' ? 'image' : '')
  if (!kind) throw new HttpError(400, '缺少生成种类')
  const protocol = String(body.protocol || '').trim()
  if (!MEDIA_PROTOCOLS[kind].includes(protocol)) throw new HttpError(400, '不支持的生成协议')
  const baseURL = String(body.baseURL || '').trim().replace(/\/+$/, '')
  if (!/^https?:\/\//i.test(baseURL)) throw new HttpError(400, '地址要以 http:// 或 https:// 开头')
  const model = String(body.model || '').trim().slice(0, 120)
  if (!model) throw new HttpError(400, '先填模型名')
  const ref = mediaRef(kind)
  const apiKey = String(body.apiKey || '').trim()
  if (apiKey) {
    const creds = plugin.ctx.get?.('credentials')
    if (!creds?.set) throw new HttpError(503, '凭据服务还没准备好')
    await creds.set(ref, apiKey)
  }
  const next = { ...(plugin.store.state.mediaGen || {}) }
  next[kind] = {
    provider: String(body.provider || '').trim().slice(0, 40),
    protocol,
    baseURL,
    model,
    keyRef: ref,
  }
  plugin.store.state.mediaGen = next
  plugin.store.save()
  sendJson(res, 200, { ok: true })
}
async function handleMediaGenDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const kind = body.kind === 'video' ? 'video' : (body.kind === 'image' ? 'image' : '')
  if (!kind) throw new HttpError(400, '缺少生成种类')
  const cfg = (plugin.store.state.mediaGen || {})[kind] || {}
  const ref = cfg.keyRef || mediaRef(kind)
  const creds = plugin.ctx.get?.('credentials')
  if (creds?.unset) await creds.unset(ref)
  // 回读确认钥匙真的没了，没删掉就明说，不假报清除成功
  let still = false
  try {
    const d = creds?.describe ? await creds.describe(ref) : null
    still = d?.configured === true
  } catch { still = true }
  if (still) throw new HttpError(503, '钥匙没删掉，稍后再试')
  const next = { ...(plugin.store.state.mediaGen || {}) }
  delete next[kind]
  plugin.store.state.mediaGen = next
  plugin.store.save()
  sendJson(res, 200, { ok: true, kind, configured: false, keyConfigured: false })
}
function saveGeneratedMedia(plugin, kind, got) {
  const attId = `up-${randomUUID()}`
  const name = `${kind === 'video' ? '生成视频' : '生成图片'}-${Date.now()}.${got.ext}`
  const meta = {
    id: attId, name, mime: got.mime, size: got.buf.length, kind,
    createdAt: Date.now(), generated: true,
  }
  mkdirSync(plugin.config.uploadDir, { recursive: true })
  writeFileSync(join(plugin.config.uploadDir, attId), got.buf)
  plugin.store.state.uploads[attId] = meta
  plugin.store.save()
  return { id: attId, name, mime: meta.mime, size: meta.size, kind }
}
async function handleMediaGenGenerate(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const kind = body.kind === 'video' ? 'video' : (body.kind === 'image' ? 'image' : '')
  if (!kind) throw new HttpError(400, '缺少生成种类')
  const prompt = String(body.prompt || '').trim().slice(0, 4000)
  if (!prompt) throw new HttpError(400, '先写想生成什么')
  const cfg = (plugin.store.state.mediaGen || {})[kind] || {}
  if (!cfg.baseURL || !cfg.model || !cfg.protocol) {
    throw new HttpError(400, `还没配置${kind === 'video' ? '生视频' : '生图'}服务，去设置里填一下`)
  }
  const mediaKey = await voiceKey(plugin, cfg.keyRef || mediaRef(kind))
  if (!mediaKey) {
    throw new HttpError(400, `还没配置${kind === 'video' ? '生视频' : '生图'}钥匙，去设置里填一下`)
  }
  if (!plugin.mediaJobs) plugin.mediaJobs = new Map()
  const jobId = `mg-${randomUUID()}`
  const job = {
    id: jobId, kind, prompt, status: 'running', stage: '生成中',
    attachment: null, error: '', createdAt: Date.now(),
  }
  plugin.mediaJobs.set(jobId, job)
  // 只留最近 50 个任务，防内存涨
  if (plugin.mediaJobs.size > 50) {
    for (const k of [...plugin.mediaJobs.keys()].slice(0, plugin.mediaJobs.size - 50)) {
      plugin.mediaJobs.delete(k)
    }
  }
  ;(async () => {
    try {
      const key = mediaKey
      const got = await generateMedia({
        kind,
        cfg,
        key,
        prompt,
        size: String(body.size || '').trim().slice(0, 20),
        duration: Math.max(0, Math.min(60, Number(body.duration) || 0)),
        pollMs: Number(plugin.config.mediaPollMs) || 5000,
        onStage: (s) => { job.stage = s },
      })
      job.attachment = saveGeneratedMedia(plugin, kind, got)
      job.status = 'done'
      job.stage = '完成'
    } catch (e) {
      job.status = 'failed'
      job.stage = '失败'
      job.error = e instanceof MediaGenError ? e.message : String(e?.message || '生成失败')
    }
  })()
  sendJson(res, 200, { ok: true, jobId })
}
async function handleMediaGenJob(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const id = String(url.searchParams.get('id') || '')
  const job = plugin.mediaJobs?.get(id)
  if (!job) throw new HttpError(404, '找不到这个生成任务（引擎重启后任务记录会清掉）')
  sendJson(res, 200, {
    ok: true,
    job: {
      id: job.id, kind: job.kind, status: job.status, stage: job.stage,
      attachment: job.attachment, error: job.error,
    },
  })
}

/* ---------------------------------------------------------------- queue */
async function handleQueue(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const sessionId = await optionalBoundSessionId(plugin)
  if (!sessionId) { sendJson(res, 200, { ok: true, items: [], noSession: true }); return }
  const agent = plugin.ctx.get?.('agents')?.get?.(sessionId)
  const items = []
  try {
    const inbox = agent?.inbox
    for (const [target, list] of [['next-step', inbox?.nextStep || []], ['next-turn', inbox?.nextTurn || []]]) {
      for (const m of list) {
        if (!m || !m.id) continue
        const text = (m.content || []).filter((b) => b && b.type === 'text').map((b) => b.text || '').join(' ').trim()
        const src = m.source || {}
        if (src.kind !== 'user' && src.kind !== 'retry') continue
        items.push({
          itemId: String(m.id),
          text: stripTimeMarkers(text).slice(0, 500),
          target,
          // 「直接发送」不跟 running 绑死：状态一抖按钮就消失，
          // 排队的消息只剩撤回。next-turn 的都能直接发。
          steerable: target === 'next-turn',
        })
      }
    }
  } catch { /* empty */ }
  sendJson(res, 200, { ok: true, items })
}
async function handleQueueAction(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const itemId = String(body.itemId || '').trim()
  if (!itemId) throw new HttpError(400, '缺少消息 id')
  const kind = body.action === 'steer' ? 'steer' : 'remove'
  const sessionId = await optionalBoundSessionId(plugin)
  if (!sessionId) throw new HttpError(404, '这个排队消息已经不在了')
  await plugin.ctx.sessionController.updateQueue({ sessionId, itemId, action: { kind } })
  sendJson(res, 200, { ok: true })
}

/* ------------------------------------------------------------ channels */
function chSettings(plugin) {
  const svc = plugin.ctx.get?.('settings')
  if (!svc || typeof svc.describe !== 'function' || typeof svc.update !== 'function') {
    throw new HttpError(503, '引擎设置服务还没准备好')
  }
  return svc
}
function chDescs(svc) {
  try { return svc.describe({ redactSecrets: true }) || [] } catch { return [] }
}
function chFind(descs, ns) { return descs.find((d) => d.ns === ns) }
function chDefaultCategory(id, meta) {
  if (meta && meta.category) return meta.category
  if (id === 'deepseek-official' || id === 'deepseek-account') return 'official'
  if (id.startsWith('local-')) return 'local'
  if (id.startsWith('sub-')) return 'subscription'
  return 'custom'
}
async function chKeyState(plugin, ref) {
  if (!ref) return { configured: false, masked: '' }
  try {
    const creds = plugin.ctx.get?.('credentials')
    if (!creds?.describe) return { configured: false, masked: '' }
    const d = await creds.describe(ref)
    return { configured: d?.configured === true, masked: d?.masked || '' }
  } catch { return { configured: false, masked: '' } }
}
function chBase(url) {
  return String(url || '').trim().replace(/\/+$/, '')
}
async function chFetchModels({ api, baseURL, key }) {
  const base = chBase(baseURL)
  if (!base || !/^https?:\/\//i.test(base)) throw new HttpError(400, '地址要以 http:// 或 https:// 开头')
  const isAnthropic = api === 'anthropic-messages'
  const isGemini = api === 'google-generative-ai'
  const url = isGemini
    ? base + '/models' + (key ? ('?key=' + encodeURIComponent(key)) : '')
    : (isAnthropic
      ? (/\/v1$/i.test(base) ? base + '/models' : base + '/v1/models')
      : base + '/models')
  const headers = { Accept: 'application/json' }
  if (isAnthropic) {
    if (key) headers['x-api-key'] = key
    headers['anthropic-version'] = '2023-06-01'
  } else if (key && !isGemini) {
    headers.Authorization = 'Bearer ' + key
  }
  let r
  try {
    r = await fetch(url, { method: 'GET', headers, signal: AbortSignal.timeout(12000) })
  } catch (e) {
    throw new HttpError(400, '连不上：' + (e?.message || '网络超时'))
  }
  const text = await r.text()
  let j = null
  try { j = JSON.parse(text) } catch { /* not json */ }
  if (!r.ok) {
    const msg = j?.error?.message || j?.message || text.slice(0, 120) || ('HTTP ' + r.status)
    throw new HttpError(400, '服务返回错误：' + msg)
  }
  const list = Array.isArray(j?.data) ? j.data : (Array.isArray(j?.models) ? j.models : [])
  const ids = list
    .map((m) => {
      const raw = typeof m === 'string' ? m : (m?.id || m?.name || '')
      return isGemini ? String(raw).replace(/^models\//, '') : raw
    })
    .filter(Boolean)
  if (!ids.length) throw new HttpError(400, '没拿到模型列表，可以手动填模型名')
  return ids
}
async function chResolveKey(plugin, body) {
  if (typeof body.apiKey === 'string' && body.apiKey.trim()) return body.apiKey.trim()
  if (body.providerId) {
    const svc = chSettings(plugin)
    const pi = chFind(chDescs(svc), 'llm-pi-ai')
    const cfg = (pi?.value?.providers || {})[String(body.providerId)] || {}
    const ref = cfg.apiKeyEnv
    if (ref) {
      try {
        const creds = plugin.ctx.get?.('credentials')
        const got = creds?.resolve ? await creds.resolve(ref) : null
        if (got?.value) return got.value
      } catch { /* ignore */ }
    }
  }
  if (body.keyRef) {
    try {
      const creds = plugin.ctx.get?.('credentials')
      const got = creds?.resolve ? await creds.resolve(String(body.keyRef)) : null
      if (got?.value) return got.value
    } catch { /* ignore */ }
  }
  return ''
}
async function handleChannels(plugin, req, res, url) {
  if (!ensureAuthed(plugin, req, res, url)) return
  const svc = chSettings(plugin)
  const descs = chDescs(svc)
  const pi = chFind(descs, 'llm-pi-ai')
  const def = chFind(descs, 'agent-default-model')
  const providers = pi?.value?.providers || {}
  const meta = plugin.store.state.channelMeta || {}
  const llm = plugin.ctx.get?.('llm')
  let llmProviders = []
  try { llmProviders = (llm && typeof llm.listProviders === 'function') ? await llm.listProviders() : [] } catch { llmProviders = [] }
  const channels = []
  const seen = new Set()
  async function push(id, name, cfg) {
    if (!id || seen.has(id)) return
    seen.add(id)
    const cat = chDefaultCategory(id, meta[id])
    const ref = cfg.apiKeyEnv || (id === 'deepseek-official' ? 'DEEPSEEK_API_KEY' : '')
    let keyState = { configured: true, masked: '' }
    if (cat !== 'account') keyState = await chKeyState(plugin, ref)
    channels.push({
      id,
      name: cfg.displayName || name || id,
      category: cat,
      api: cfg.api || (id === 'deepseek-official' ? 'deepseek' : ''),
      baseURL: cfg.baseURL || '',
      keyRef: ref,
      keyConfigured: keyState.configured,
      keyMasked: keyState.masked || '',
      builtin: cat === 'official' && (id === 'deepseek-official' || id === 'deepseek-account'),
      models: (cfg.models || []).map((m) => (typeof m === 'string' ? m : (m?.id || m?.name || ''))).filter(Boolean),
    })
  }
  for (const id of Object.keys(providers)) await push(id, providers[id]?.displayName, providers[id] || {})
  for (const p of llmProviders) {
    const id = String(p?.id || '')
    if (id === 'deepseek-account') await push(id, p?.name || 'DeepSeek 账号', { displayName: p?.name || 'DeepSeek 账号' })
    else if (id && !seen.has(id)) await push(id, p?.name, providers[id] || {})
  }
  // 官方 DeepSeek 钥匙只存凭据、不进 llm-pi-ai 设置；目录服务
  // 还没把 deepseek-official 列出来时，凭据已配置就必须露面，
  // 否则钥匙明明同步进引擎，界面却说「引擎里没查到这家」。
  if (!seen.has('deepseek-official')) {
    const keyState = await chKeyState(plugin, 'DEEPSEEK_API_KEY')
    if (keyState.configured || (def?.value?.provider || '') === 'deepseek-official') {
      await push('deepseek-official', 'DeepSeek', { displayName: 'DeepSeek' })
    }
  }
  const d = def?.value || {}
  sendJson(res, 200, {
    ok: true,
    channels,
    default: {
      provider: d.provider || '',
      model: d.model || '',
      reasoningEffort: d.reasoningEffort || '',
      rememberLastSelection: d.rememberLastSelection === true,
    },
    revision: { pi: pi?.revision ?? 0, def: def?.revision ?? 0 },
  })
}
async function handleChannelModels(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const key = await chResolveKey(plugin, body)
  const models = await chFetchModels({ api: String(body.api || ''), baseURL: String(body.baseURL || ''), key })
  sendJson(res, 200, { ok: true, models })
}
async function handleChannelAdd(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 32 * 1024)
  const category = ['custom', 'local', 'subscription', 'official'].includes(String(body.category)) ? String(body.category) : 'custom'
  const svc = chSettings(plugin)
  const descs = chDescs(svc)
  const pi = chFind(descs, 'llm-pi-ai')
  const piRev = pi?.revision ?? 0
  const providers = pi?.value?.providers || {}
  const creds = plugin.ctx.get?.('credentials')
  const apiKey = String(body.apiKey || '').trim()
  // 官方 DeepSeek：只存 Key（或账号登录走账号页）
  if (category === 'official' && String(body.providerId || '') === 'deepseek-official') {
    if (!apiKey) throw new HttpError(400, '请填写 DeepSeek 钥匙')
    if (!creds?.set) throw new HttpError(503, '凭据服务还没准备好')
    await creds.set('DEEPSEEK_API_KEY', apiKey)
    sendJson(res, 200, { ok: true, id: 'deepseek-official' })
    return
  }
  if (category === 'official') throw new HttpError(400, 'DeepSeek 账号登录请在「账号」页里登')
  const name = String(body.name || '').trim().slice(0, 40)
  if (!name) throw new HttpError(400, '给渠道起个名字')
  const baseURL = chBase(body.baseURL)
  if (!baseURL) throw new HttpError(400, '填上服务地址')
  const apiIn = String(body.api || '').trim()
  const api = apiIn || 'openai-completions'
  let id = String(body.id || '').trim()
  if (id && !providers[id]) throw new HttpError(404, '没有这个渠道')
  if (id && (id === 'deepseek-official' || id === 'deepseek-account')) throw new HttpError(400, '这个渠道不能改')
  if (!id) {
    const prefix = category === 'local' ? 'local-' : 'custom-'
    id = prefix + Math.random().toString(36).slice(2, 8)
  }
  let models = []
  const modelMeta = new Map()
  if (Array.isArray(body.models)) models = body.models.map((x) => { const id = String(typeof x === 'string' ? x : (x?.id || '')).trim(); if (id && x && typeof x === 'object') modelMeta.set(id, x); return id }).filter(Boolean)
  if (!models.length && typeof body.modelIds === 'string') {
    models = body.modelIds.split(/[\n,，、]+/).map((x) => x.trim()).filter(Boolean)
  }
  if (!models.length) {
    models = await chFetchModels({ api, baseURL, key: apiKey || await chResolveKey(plugin, { providerId: id }) })
  }
  models = [...new Set(models)].slice(0, 60)
  const oldCfg = providers[id] || {}
  const keyRef = oldCfg.apiKeyEnv || ('XIAOXI_' + id.toUpperCase().replace(/[^A-Z0-9]/g, '_') + '_KEY')
  let usedRef = oldCfg.apiKeyEnv || ''
  if (apiKey) {
    if (!creds?.set) throw new HttpError(503, '凭据服务还没准备好')
    await creds.set(keyRef, apiKey)
    usedRef = keyRef
  } else if (category === 'local' && !oldCfg.apiKeyEnv) {
    usedRef = ''
  }
  const cfg = {
    displayName: name,
    api,
    baseURL,
    models: models.map((m) => { const meta = modelMeta.get(m) || {}; const list = Array.isArray(meta.reasoningEfforts) ? meta.reasoningEfforts.map(String).filter(Boolean) : []; const efforts = {}; for (const e of list) efforts[e === 'none' ? 'off' : e] = e; return { id: m, name: String(meta.name || m), ...(list.length ? { reasoningEfforts: efforts } : {}) } }),
    ...(api === 'anthropic-messages' ? { compat: { forceAdaptiveThinking: true } } : api === 'openai-completions' ? { compat: { supportsReasoningEffort: true } } : {}),
    ...(usedRef ? { apiKeyEnv: usedRef } : {}),
  }
  await svc.update('llm-pi-ai', { providers: { [id]: cfg } }, piRev)
  const meta = { ...(plugin.store.state.channelMeta || {}) }
  meta[id] = { category, name }
  plugin.store.state.channelMeta = meta
  plugin.store.save()
  sendJson(res, 200, { ok: true, id, models })
}
async function handleChannelDelete(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  if (!id) throw new HttpError(400, '缺少渠道 id')
  if (id === 'deepseek-official' || id === 'deepseek-account') throw new HttpError(400, '内置渠道不能删')
  const svc = chSettings(plugin)
  const descs = chDescs(svc)
  const pi = chFind(descs, 'llm-pi-ai')
  const providers = pi?.value?.providers || {}
  if (!providers[id]) throw new HttpError(404, '没有这个渠道')
  const ref = providers[id].apiKeyEnv
  await svc.mutate('llm-pi-ai', [{ op: 'unset', path: ['providers', id] }], pi?.revision ?? 0)
  if (ref) {
    try {
      const creds = plugin.ctx.get?.('credentials')
      if (creds?.unset) await creds.unset(ref)
    } catch { /* ignore */ }
  }
  const meta = { ...(plugin.store.state.channelMeta || {}) }
  delete meta[id]
  plugin.store.state.channelMeta = meta
  plugin.store.save()
  // 固定默认指向已删渠道时一并清掉，汇总卡不显示已删模型
  try {
    const def = chFind(descs, 'agent-default-model')
    if ((def?.value?.provider || '') === id) {
      await svc.mutate('agent-default-model', [
        { op: 'unset', path: ['provider'] },
        { op: 'unset', path: ['model'] },
      ], def?.revision ?? 0)
    }
  } catch { /* ignore */ }
  sendJson(res, 200, { ok: true })
}
async function handleChannelDeleteKey(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 8 * 1024)
  const id = String(body.id || '').trim()
  if (!id) throw new HttpError(400, '缺少渠道 id')
  if (id === 'deepseek-account') throw new HttpError(400, '账号登录没有钥匙可删，退出登录在账号页')
  let ref = ''
  if (id === 'deepseek-official') {
    ref = 'DEEPSEEK_API_KEY'
  } else {
    const svc = chSettings(plugin)
    const pi = chFind(chDescs(svc), 'llm-pi-ai')
    const providers = pi?.value?.providers || {}
    if (!providers[id]) throw new HttpError(404, '没有这个渠道')
    ref = providers[id].apiKeyEnv || ''
  }
  if (!ref) { sendJson(res, 200, { ok: true, id, keyConfigured: false }); return }
  const creds = plugin.ctx.get?.('credentials')
  if (creds?.unset) await creds.unset(ref)
  let still = false
  try {
    const d = creds?.describe ? await creds.describe(ref) : null
    still = d?.configured === true
  } catch { still = true }
  if (still) throw new HttpError(503, '引擎里的钥匙没删掉，稍后再试')
  sendJson(res, 200, { ok: true, id, keyConfigured: false })
}
async function handleChannelDefault(plugin, req, res) {
  if (!ensureAuthed(plugin, req, res)) return
  const body = await readJson(req, 16 * 1024)
  const svc = chSettings(plugin)
  const descs = chDescs(svc)
  const def = chFind(descs, 'agent-default-model')
  const cur = def?.value || {}
  const patch = {}
  if (typeof body.rememberLastSelection === 'boolean') patch.rememberLastSelection = body.rememberLastSelection
  if (typeof body.provider === 'string' && body.provider.trim()) patch.provider = body.provider.trim()
  if (typeof body.model === 'string' && body.model.trim()) patch.model = body.model.trim()
  if (typeof body.reasoningEffort === 'string') patch.reasoningEffort = body.reasoningEffort === 'none' ? 'off' : body.reasoningEffort
  if (!Object.keys(patch).length) throw new HttpError(400, '没有要改的')
  await svc.update('agent-default-model', patch, def?.revision ?? 0)
  sendJson(res, 200, { ok: true, ...cur, ...patch })
}

/* ------------------------------------------------------------------ routing */

function byMethod(table) {
  return async (req, res, peer) => {
    const url = new URL(req.url || '/', 'http://xiaoxi.invalid')
    const handler = table[req.method]
    if (!handler) {
      res.writeHead(405, { Allow: Object.keys(table).join(', ') })
      res.end()
      return
    }
    await handler(req, res, url, peer)
  }
}

/** Wrap a handler so thrown HttpError/RemoteError becomes a JSON error. */
function guard(handler) {
  return async (req, res, peer) => {
    try {
      await handler(req, res, peer)
    } catch (error) {
      if (res.headersSent) {
        try { res.end() } catch { /* ignore */ }
        return
      }
      const failure = toHttpFailure(error)
      sendError(res, failure.status, failure.message)
    }
  }
}

/**
 * Build the WebRoute registrations for the plugin.
 * @param {{ ctx: any, config: any, store: any, auth: any, attachmentIndex: Map<string, any> }} plugin
 */
export function createRoutes(plugin) {
  const route = (kind, path, handler) => ({
    kind,
    path,
    auth: 'anonymous',
    handler: guard(handler),
  })
  return [
    route('prefix', plugin.config.prefix, (req, res) => {
      const url = new URL(req.url || '/', 'http://xiaoxi.invalid')
      serveStatic(plugin, req, res, url)
    }),
    route('exact', '/api/login', byMethod({ POST: (req, res) => handleLogin(plugin, req, res) })),
    route('exact', '/api/history', byMethod({ GET: (req, res, url) => handleHistory(plugin, req, res, url) })),
    route('exact', '/api/events', byMethod({ GET: (req, res, url) => handleEvents(plugin, req, res, url) })),
    route('exact', '/api/send', byMethod({ POST: (req, res) => handleSend(plugin, req, res) })),
    route('exact', '/api/cancel', byMethod({ POST: (req, res, url) => handleCancel(plugin, req, res, url) })),
    route('exact', '/api/chat-parallel', byMethod({ GET: (req, res, url) => handleChatParallel(plugin, req, res, url), POST: (req, res, url) => handleChatParallel(plugin, req, res, url) })),
    route('exact', '/api/upload', byMethod({ POST: (req, res, url) => handleUpload(plugin, req, res, url) })),
    route('exact', '/api/att', byMethod({ GET: (req, res, url) => handleAtt(plugin, req, res, url), HEAD: (req, res, url) => handleAtt(plugin, req, res, url) })),
    route('exact', '/api/asr', byMethod({ POST: (req, res, url) => handleAsr(plugin, req, res, url) })),
    route('exact', '/api/tts', byMethod({ POST: (req, res, url) => handleTts(plugin, req, res, url) })),
    route('exact', '/api/backup', byMethod({ GET: (req, res, url) => handleBackup(plugin, req, res, url) })),
    route('exact', '/api/restore', byMethod({ POST: (req, res) => handleRestore(plugin, req, res) })),
    route('exact', '/api/voice', byMethod({ GET: (req, res, url) => handleVoiceConfig(plugin, req, res, url) })),
    route('exact', '/api/voice/save', byMethod({ POST: (req, res) => handleVoiceSave(plugin, req, res) })),
    route('exact', '/api/voice/test', byMethod({ POST: (req, res) => handleVoiceTest(plugin, req, res) })),
    route('exact', '/api/media-gen', byMethod({ GET: (req, res, url) => handleMediaGenConfig(plugin, req, res, url) })),
    route('exact', '/api/media-gen/save', byMethod({ POST: (req, res) => handleMediaGenSave(plugin, req, res) })),
    route('exact', '/api/media-gen/delete', byMethod({ POST: (req, res) => handleMediaGenDelete(plugin, req, res) })),
    route('exact', '/api/media-gen/generate', byMethod({ POST: (req, res) => handleMediaGenGenerate(plugin, req, res) })),
    route('exact', '/api/media-gen/job', byMethod({ GET: (req, res, url) => handleMediaGenJob(plugin, req, res, url) })),
    route('exact', '/api/proactive', byMethod({ GET: (req, res, url) => handleProactive(plugin, req, res, url), POST: (req, res, url) => handleProactive(plugin, req, res, url) })),
    route('exact', '/api/export', byMethod({ GET: (req, res, url) => handleExport(plugin, req, res, url) })),
    route('exact', '/api/import', byMethod({ POST: (req, res, url) => handleImport(plugin, req, res, url) })),
    route('exact', '/api/recall', byMethod({ POST: (req, res, url) => handleRecallOrDelete(plugin, req, res, url) })),
    route('exact', '/api/delete', byMethod({ POST: (req, res, url) => handleRecallOrDelete(plugin, req, res, url) })),
    route('exact', '/api/sessions', byMethod({ GET: (req, res, url) => handleSessions(plugin, req, res, url) })),
    route('exact', '/api/sessions/fast', byMethod({ GET: (req, res) => handleSessionsFast(plugin, req, res) })),
    route('exact', '/api/session', byMethod({ GET: (req, res, url) => handleSession(plugin, req, res, url), POST: (req, res, url) => handleSession(plugin, req, res, url) })),
    route('exact', '/api/session/new', byMethod({ POST: (req, res) => handleNewSession(plugin, req, res) })),
    route('exact', '/api/session/rename', byMethod({ POST: (req, res) => handleSessionRename(plugin, req, res) })),
    route('exact', '/api/session/delete', byMethod({ POST: (req, res) => handleSessionDelete(plugin, req, res) })),
    route('exact', '/api/tasks', byMethod({ GET: (req, res) => handleTasks(plugin, req, res) })),
    route('exact', '/api/task', byMethod({ POST: (req, res) => handleTaskEdit(plugin, req, res) })),
    route('exact', '/api/task/new', byMethod({ POST: (req, res) => handleTaskNew(plugin, req, res) })),
    route('exact', '/api/task/run', byMethod({ POST: (req, res) => handleTaskRun(plugin, req, res) })),
    route('exact', '/api/account', byMethod({ GET: (req, res) => handleAccount(plugin, req, res) })),
    route('exact', '/api/account/login', byMethod({ POST: (req, res) => handleAccountLogin(plugin, req, res) })),
    route('exact', '/api/account/balance', byMethod({ GET: (req, res) => handleAccountBalance(plugin, req, res) })),
    route('exact', '/api/account/logout', byMethod({ POST: (req, res) => handleAccountLogout(plugin, req, res) })),
    route('exact', '/api/task/update', byMethod({ POST: (req, res) => handleTaskUpdate(plugin, req, res) })),
    route('exact', '/api/files', byMethod({ GET: (req, res, url) => handleFiles(plugin, req, res, url) })),
    route('exact', '/api/files/manage', byMethod({ POST: (req, res) => handleFilesManage(plugin, req, res) })),
    route('exact', '/api/files/upload', byMethod({ POST: (req, res) => handleFilesUpload(plugin, req, res) })),
    route('exact', '/api/file', byMethod({ GET: (req, res, url) => handleFile(plugin, req, res, url), POST: (req, res) => handleFileSave(plugin, req, res) })),
    route('exact', '/api/raw', byMethod({ GET: (req, res, url) => handleRawFile(plugin, req, res, url) })),
    route('exact', '/api/model', byMethod({ GET: (req, res, url) => handleModel(plugin, req, res, url), POST: (req, res, url) => handleModel(plugin, req, res, url) })),
    route('exact', '/api/channels', byMethod({ GET: (req, res, url) => handleChannels(plugin, req, res, url), POST: (req, res) => handleChannelAdd(plugin, req, res) })),
    route('exact', '/api/queue', byMethod({ GET: (req, res, url) => handleQueue(plugin, req, res, url) })),
    route('exact', '/api/queue/action', byMethod({ POST: (req, res) => handleQueueAction(plugin, req, res) })),
    route('exact', '/api/channels/models', byMethod({ POST: (req, res) => handleChannelModels(plugin, req, res) })),
    route('exact', '/api/channels/delete', byMethod({ POST: (req, res) => handleChannelDelete(plugin, req, res) })),
    route('exact', '/api/channels/delete-key', byMethod({ POST: (req, res) => handleChannelDeleteKey(plugin, req, res) })),
    route('exact', '/api/channels/default', byMethod({ POST: (req, res) => handleChannelDefault(plugin, req, res) })),
    route('exact', '/api/channels/auth/flows', byMethod({ GET: (req, res, url) => handleChannelAuthFlows(plugin, req, res, url) })),
    route('exact', '/api/channels/auth/state', byMethod({ GET: (req, res, url) => handleChannelAuthState(plugin, req, res, url) })),
    route('exact', '/api/channels/auth/start', byMethod({ POST: (req, res) => handleChannelAuthStart(plugin, req, res) })),
    route('exact', '/api/channels/auth/answer', byMethod({ POST: (req, res) => handleChannelAuthAnswer(plugin, req, res) })),
    route('exact', '/api/channels/auth/cancel', byMethod({ POST: (req, res) => handleChannelAuthCancel(plugin, req, res) })),
    route('exact', '/api/permission', byMethod({ GET: (req, res, url) => handlePermission(plugin, req, res, url), POST: (req, res) => handlePermissionSet(plugin, req, res) })),
    route('exact', '/api/memory', byMethod({ GET: (req, res, url) => handleMemory(plugin, req, res, url) })),
    route('exact', '/api/memory/delete', byMethod({ POST: (req, res) => handleMemoryDelete(plugin, req, res) })),
    route('exact', '/api/memory/add', byMethod({ POST: (req, res) => handleMemoryAdd(plugin, req, res) })),
    route('exact', '/api/memory/clear', byMethod({ POST: (req, res) => handleMemoryClear(plugin, req, res) })),
    route('exact', '/api/moments', byMethod({ GET: (req, res, url) => handleMoments(plugin, req, res, url) })),
    route('exact', '/api/moment/new', byMethod({ POST: (req, res) => handleMomentNew(plugin, req, res) })),
    route('exact', '/api/moment/like', byMethod({ POST: (req, res) => handleMomentLike(plugin, req, res) })),
    route('exact', '/api/moment/comment', byMethod({ POST: (req, res) => handleMomentComment(plugin, req, res) })),
    route('exact', '/api/moment/delete', byMethod({ POST: (req, res) => handleMomentDelete(plugin, req, res) })),
    route('exact', '/api/moment/edit', byMethod({ POST: (req, res) => handleMomentEdit(plugin, req, res) })),
    route('exact', '/api/moment/comment/delete', byMethod({ POST: (req, res) => handleMomentCommentDelete(plugin, req, res) })),
    route('exact', '/api/persona', byMethod({ GET: (req, res, url) => handlePersona(plugin, req, res, url), POST: (req, res) => handlePersonaSave(plugin, req, res) })),
    route('exact', '/api/pat', byMethod({ POST: (req, res, url) => handlePat(plugin, req, res, url) })),
    route('exact', '/api/plan', byMethod({ GET: (req, res, url) => handlePlan(plugin, req, res, url), POST: (req, res, url) => handlePlan(plugin, req, res, url) })),
    route('exact', '/api/goal', byMethod({ GET: (req, res, url) => handleGoal(plugin, req, res, url), POST: (req, res, url) => handleGoal(plugin, req, res, url) })),
    route('exact', '/api/compact', byMethod({ GET: (req, res, url) => handleCompact(plugin, req, res, url), POST: (req, res, url) => handleCompact(plugin, req, res, url) })),
    route('exact', '/api/mood', byMethod({ GET: (req, res, url) => handleMood(plugin, req, res, url) })),
    route('exact', '/api/approvals', byMethod({ GET: (req, res, url) => handleApprovals(plugin, req, res, url) })),
    route('exact', '/api/approval', byMethod({ POST: (req, res) => handleApprovalAnswer(plugin, req, res) })),
    route('exact', '/api/models', byMethod({ GET: (req, res) => handleModels(plugin, req, res) })),
    route('exact', '/api/skills', byMethod({ GET: (req, res) => handleSkills(plugin, req, res) })),
    route('exact', '/api/skills/toggle', byMethod({ POST: (req, res) => handleSkillToggle(plugin, req, res) })),
    route('exact', '/api/plugins', byMethod({ GET: (req, res) => handlePlugins(plugin, req, res) })),
    route('exact', '/api/plugins/toggle', byMethod({ POST: (req, res) => handlePluginToggle(plugin, req, res) })),
    route('exact', '/api/plugins/remove', byMethod({ POST: (req, res) => handlePluginRemove(plugin, req, res) })),
    route('exact', '/api/plugins/install', byMethod({ POST: (req, res) => handlePluginInstall(plugin, req, res) })),
    route('exact', '/api/plugins/recovery', byMethod({ GET: (req, res) => handlePluginRecovery(plugin, req, res) })),
    route('exact', '/api/plugins/rollback', byMethod({ POST: (req, res) => handlePluginRollback(plugin, req, res) })),
    route('exact', '/api/plugins/confirm', byMethod({ POST: (req, res) => handlePluginConfirm(plugin, req, res) })),
    route('exact', '/api/exec', byMethod({ POST: (req, res) => handleExec(plugin, req, res) })),
  ]
}
