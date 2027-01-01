/**
 * 上下文优化证据测试：静态/动态拆段、usage 透传与显示、自动压缩触发/
 * 冷却/失败照常发送、tokenMode 三档阈值。全部 mock 引擎，fail-open。
 * Run: node --test test/context.test.mjs
 */
import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createHash } from 'node:crypto'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { apply } from '../index.js'
import { mapEvent, normalizeUsage, usageFromEvent } from '../lib/map.js'

const hash = (s) => createHash('sha256').update(s).digest('hex').slice(0, 16)

function makeHarness({ records = [], compactImpl, window = null } = {}) {
  const tmp = mkdtempSync(join(tmpdir(), 'xiaoxi-ctx-test-'))
  writeFileSync(join(tmp, 'pin.txt'), '1234\n')
  mkdirSync(join(tmp, 'public'), { recursive: true })
  writeFileSync(join(tmp, 'public', 'index.html'), '<html>ok</html>')
  const calls = { prompt: 0, compact: 0 }
  const sections = []
  const agent = {
    ctx: {
      get: (name) => (name === 'compaction'
        ? { compactNow: async () => { calls.compact++; return compactImpl ? compactImpl() : { ok: true } } }
        : undefined),
    },
    model: { current: () => ({ provider: 'p1', model: 'm1' }) },
  }
  const controller = {
    async list() {
      return { items: [{ sessionId: 'sess-1', blank: false, cwd: '/root/workspace' }] }
    },
    async events() { return { records, hasMore: false } },
    async projections() { return { values: { title: '测试' } } },
    async state() { return { running: false, queue: [], pendingInput: [] } },
    async prompt() { calls.prompt++; return { accepted: true } },
    cancel() {},
    async *follow() {},
  }
  const routeMap = new Map()
  const ctx = {
    inject: (_deps, cb) => cb(ctx),
    effect: (fn) => fn(),
    on: () => () => {},
    get(name) {
      if (name === 'systemPrompt') {
        return { section: (s) => { sections.push(s); return () => {} } }
      }
      if (name === 'agents') return { get: () => agent }
      if (name === 'llm') {
        return {
          async resolveModelInfo() {
            return window ? { contextWindow: window } : { reasoning: {} }
          },
        }
      }
      return undefined
    },
    webServer: {
      register(route) {
        routeMap.set(`${route.kind}:${route.path}`, route)
        return () => {}
      },
    },
    sessionController: controller,
  }
  apply(ctx, {
    prefix: '/xiaoxi',
    publicDir: join(tmp, 'public'),
    pinFile: join(tmp, 'pin.txt'),
    stateFile: join(tmp, 'state.json'),
    uploadDir: join(tmp, 'uploads'),
    maxBodyBytes: 10 * 1024 * 1024,
    maxUploadBytes: 5 * 1024 * 1024,
  })
  const server = createServer((req, res) => {
    const route = routeMap.get(`exact:${new URL(req.url, 'http://x').pathname}`)
    if (!route) { res.writeHead(404); res.end(); return }
    Promise.resolve(route.handler(req, res)).catch((e) => {
      res.writeHead(e.status || 500, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ ok: false, error: e.message }))
    })
  })
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', async () => {
      const base = `http://127.0.0.1:${server.address().port}`
      const login = await fetch(`${base}/api/login`, {
        method: 'POST', body: JSON.stringify({ pin: '1234' }),
      })
      const cookie = login.headers.get('set-cookie').split(';')[0]
      const api = async (path, body) => {
        const res = await fetch(`${base}${path}`, {
          method: body === undefined ? 'GET' : 'POST',
          headers: { cookie, 'content-type': 'application/json' },
          ...(body === undefined ? {} : { body: JSON.stringify(body) }),
        })
        return { status: res.status, json: await res.json() }
      }
      resolve({
        api, calls, sections,
        close: () => { server.close(); rmSync(tmp, { recursive: true, force: true }) },
      })
    })
  })
}

const assistantRecord = (seq, text, usage) => ({
  type: 'event',
  event: {
    type: 'assistant/message', seq, time: Date.now(),
    data: {
      turn: 1, step: 1,
      message: { id: `a${seq}`, role: 'assistant', content: [{ type: 'text', text }] },
      ...(usage ? { usage } : {}),
    },
  },
})

test('usage 归一化：各家字段名都认，没有就 null 不编', () => {
  assert.deepEqual(normalizeUsage({ inputTokens: 10, outputTokens: 3 }), { input: 10, output: 3 })
  assert.deepEqual(
    normalizeUsage({ prompt_tokens: 7, completion_tokens: 2, total_tokens: 9 }),
    { input: 7, output: 2, total: 9 })
  assert.equal(normalizeUsage(null), null)
  assert.equal(normalizeUsage({}), null)
  const ev = assistantRecord(1, 'hi', { inputTokens: 5, outputTokens: 1 }).event
  assert.deepEqual(usageFromEvent(ev), { input: 5, output: 1 })
  assert.deepEqual(mapEvent(ev).message.usage, { input: 5, output: 1 })
})

test('A 静态/动态拆段：静态 order 靠前逐字节稳定，动态 order 最后', async () => {
  const h = await makeHarness()
  try {
    await h.api('/api/persona', {
      name: '汐', text: '人设全文\n记忆一',
      staticText: '人设全文·称呼叫哥', dynamicText: '记忆一：喜欢热美式',
    })
    const byName = Object.fromEntries(h.sections.map((s) => [s.name, s]))
    const staticSec = byName['xiaoxi-unify:persona-override']
    const dynamicSec = byName['xiaoxi-unify:persona-dynamic']
    assert.equal(staticSec.order, 10250)
    assert.equal(dynamicSec.order, 10400)
    assert.ok(h.sections.every((s) => s.order <= dynamicSec.order), '动态段 order 最后')
    assert.match(staticSec.text(), /人设全文/)
    assert.doesNotMatch(staticSec.text(), /热美式/, '静态段不带记忆')
    assert.match(dynamicSec.text(), /热美式/)
    const before = hash(staticSec.text())
    // 记忆变了（动态段变），静态段哈希不变
    await h.api('/api/persona', {
      name: '汐', text: 'x',
      staticText: '人设全文·称呼叫哥', dynamicText: '记忆二：换了',
    })
    assert.equal(hash(staticSec.text()), before, '静态段哈希稳定')
    assert.match(dynamicSec.text(), /记忆二/)
    console.log(`[evidence] static order=${staticSec.order} hash=${before} dynamic order=${dynamicSec.order}`)
  } finally { h.close() }
})

test('D 用量显示：真实 usage + 窗口探到才报 + tokenMode 三档阈值', async () => {
  const h = await makeHarness({
    records: [assistantRecord(4, '在呢', { inputTokens: 6000, outputTokens: 500 })],
    window: 10000,
  })
  try {
    const st = (await h.api('/api/compact')).json
    assert.equal(st.usage.source, 'real')
    assert.equal(st.usage.tokens, 6500)
    assert.equal(st.usage.cumulativeInput, 6000)
    assert.equal(st.window, 10000)
    assert.equal(st.windowKnown, true)
    assert.equal(st.tokenMode, 'balance')
    assert.equal(st.thresholdTokens, 6500, '均衡=窗口65%')
    const save = (await h.api('/api/compact', { tokenMode: 'save', compact: false })).json
    assert.equal(save.thresholdTokens, 5000, '省额度=窗口50%')
    const quality = (await h.api('/api/compact', { tokenMode: 'quality', compact: false })).json
    assert.equal(quality.thresholdTokens, 8000, '效果优先=窗口80%')
    assert.equal(quality.lastCompact, null)
    console.log(`[evidence] usage real=${st.usage.tokens} window=${st.window} thresholds save/balance/quality=5000/6500/8000`)
  } finally { h.close() }
})

test('C 自动压缩：超阈值发送前先压，冷却内不重复压', async () => {
  const h = await makeHarness({
    records: [assistantRecord(4, '在呢', { inputTokens: 9000, outputTokens: 500 })],
    window: 10000,
  })
  try {
    const sent = (await h.api('/api/send', { text: '继续', tokenMode: 'save' })).json
    assert.equal(sent.ok, true)
    assert.equal(sent.autoCompact.attempted, true)
    assert.equal(sent.autoCompact.compacted, true)
    assert.equal(h.calls.compact, 1)
    assert.equal(h.calls.prompt, 1)
    const st = (await h.api('/api/compact')).json
    assert.equal(st.lastCompact.auto, true, '压缩状态可见：自动触发')
    assert.ok(st.lastCompact.at > 0)
    // 冷却内再发：不重复压
    await h.api('/api/send', { text: '再来', tokenMode: 'save' })
    assert.equal(h.calls.compact, 1, '冷却内不重复压缩')
    assert.equal(h.calls.prompt, 2)
    console.log('[evidence] auto-compact attempted=1 cooldown second send compact calls still=1')
  } finally { h.close() }
})

test('C 压缩失败照常发送（fail-open 不丢对话）', async () => {
  const h = await makeHarness({
    records: [assistantRecord(4, '在呢', { inputTokens: 9000, outputTokens: 500 })],
    window: 10000,
    compactImpl: () => { throw new Error('busy') },
  })
  try {
    const sent = (await h.api('/api/send', { text: '继续', tokenMode: 'save' })).json
    assert.equal(sent.ok, true, '压缩失败消息照样发出去')
    assert.equal(sent.autoCompact.ok, false)
    assert.equal(h.calls.prompt, 1)
    const st = (await h.api('/api/compact')).json
    assert.equal(st.lastCompact.ok, false)
    assert.match(st.lastCompact.message, /正忙/)
    console.log('[evidence] compact busy -> send ok, prompt calls=1')
  } finally { h.close() }
})

test('C 无真实 usage 时按字数估算并标注，窗口不知道不编', async () => {
  const long = '聊'.repeat(26000)
  const h = await makeHarness({ records: [assistantRecord(4, long, null)], window: null })
  try {
    const st = (await h.api('/api/compact')).json
    assert.equal(st.usage.source, 'estimate')
    assert.ok(st.usage.tokens >= 26000)
    assert.equal(st.window, null)
    assert.equal(st.windowKnown, false)
    const sent = (await h.api('/api/send', { text: '继续', tokenMode: 'save' })).json
    assert.equal(sent.autoCompact.attempted, true, '估算超省额度档 24000 字阈值触发')
    assert.equal(sent.autoCompact.usageSource, 'estimate')
    console.log(`[evidence] estimate tokens=${st.usage.tokens} window=null threshold(save)=24000`)
  } finally { h.close() }
})
