import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'
import { normalizeUsage } from '../lib/map.js'

// fix3: DeepSeek 声音/识别插件缺失时落自定义、上下文用量不重复累计、
// 定时任务新建重试不重复。

async function mount({ voice = {}, records = [], schedule = null } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-fix3-'))
  const plugin = {
    config: {
      prefix: '/xiaoxi', sessionId: 'sess-1', uploadDir: join(dir, 'uploads'),
      maxBodyBytes: 80 * 1024 * 1024, maxUploadBytes: 64 * 1024 * 1024,
      voiceTranscribe: true, ffmpegPath: join(dir, 'no-ffmpeg'),
    },
    store: {
      state: { sessionId: 'sess-1', uploads: {}, voice },
      save() {},
    },
    auth: { isAuthed: () => true },
    ctx: {
      get: (name) => (name === 'schedule' ? schedule : null),
      sessionController: {
        async list() { return { items: [{ sessionId: 'sess-1', blank: false }] } },
        async state() { return { running: false } },
        async events() { return { records, hasMore: false } },
      },
    },
    attachmentIndex: new Map(),
  }
  const routes = createRoutes(plugin)
  const srv = createServer((req, res) => {
    const url = new URL(req.url, 'http://x')
    const route = routes.find((r) => r.kind === 'exact' && r.path === url.pathname)
    if (!route) { res.writeHead(404); res.end('{}'); return }
    Promise.resolve(route.handler(req, res, url)).catch((e) => {
      res.writeHead(e.status || 500, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ ok: false, error: e.message }))
    })
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  const base = `http://127.0.0.1:${srv.address().port}`
  const call = async (method, path, body) => {
    const r = await fetch(base + path, {
      method,
      headers: { 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    })
    return { status: r.status, j: await r.json() }
  }
  return { srv, call, plugin }
}

test('normalizeUsage: DeepSeek cache hit/miss and Anthropic cache', () => {
  assert.deepEqual(
    normalizeUsage({ prompt_cache_hit_tokens: 900, prompt_cache_miss_tokens: 100, completion_tokens: 50 }),
    { input: 1000, output: 50, cacheRead: 900 })
  assert.deepEqual(
    normalizeUsage({ input_tokens: 100, cache_read_input_tokens: 900, cache_creation_input_tokens: 10, output_tokens: 5 }),
    { input: 1010, output: 5, cacheRead: 900, cacheWrite: 10 })
  // OpenAI cached 是子集，不重复加
  assert.equal(normalizeUsage({ prompt_tokens: 1000, completion_tokens: 5, cachedTokens: 900 }).input, 1000)
})

const rec = (seq, input, output) => ({
  type: 'event',
  event: {
    type: 'assistant/message', seq, time: Date.now(),
    data: {
      turn: seq, step: 1,
      message: { id: `a${seq}`, role: 'assistant', content: [{ type: 'text', text: '好' }] },
      usage: { inputTokens: input, outputTokens: output },
    },
  },
})

test('context usage: rescan does not double-count cumulative', async () => {
  const { srv, call } = await mount({ records: [rec(2, 1000, 100), rec(4, 2000, 200)] })
  try {
    const a = await call('GET', '/api/compact')
    assert.equal(a.j.usage.source, 'real')
    assert.equal(a.j.usage.tokens, 2200)
    assert.equal(a.j.usage.cumulativeInput, 3000)
    assert.equal(a.j.usage.cumulativeOutput, 300)
    const b = await call('GET', '/api/compact')
    assert.equal(b.j.usage.cumulativeInput, 3000, '重扫不许再累计')
    assert.equal(b.j.usage.tokens, 2200, '当前值不倒回旧轮')
  } finally { srv.close() }
})

test('deepseek tts/asr fall back to configured custom service', async () => {
  const upstream = createServer((req, res) => {
    if (req.url.endsWith('/audio/speech')) {
      res.writeHead(200, { 'content-type': 'audio/mpeg' })
      res.end(Buffer.from('fake-mp3'))
    } else if (req.url.endsWith('/audio/transcriptions')) {
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ text: '听到了' }))
    } else { res.writeHead(404); res.end('{}') }
  })
  await new Promise((r) => upstream.listen(0, '127.0.0.1', r))
  const ubase = `http://127.0.0.1:${upstream.address().port}/v1`
  const { srv, call } = await mount({
    voice: {
      tts: { provider: 'openai', baseURL: ubase, model: 'tts-1', voice: 'alloy' },
      asr: { provider: 'openai', baseURL: ubase, model: 'whisper-1' },
    },
  })
  try {
    const t = await call('POST', '/api/tts', { text: '你好', mode: 'deepseek' })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.ok(t.j.attachment?.id)
    const wav = Buffer.alloc(44).toString('base64')
    const a = await call('POST', '/api/asr',
      { data: `data:audio/wav;base64,${wav}`, mode: 'deepseek' })
    assert.equal(a.status, 200, JSON.stringify(a.j))
    assert.equal(a.j.text, '听到了')
  } finally { srv.close(); upstream.close() }
})

test('task new: retry returns existing instead of duplicating', async () => {
  const items = []
  let creates = 0
  const schedule = {
    async list() { return { items } },
    async create(body) {
      creates++
      const task = {
        id: `t${creates}`, title: body.title, prompt: body.prompt,
        time: body.timing.daily.time,
      }
      items.push(task)
      return task
    },
  }
  const { srv, call } = await mount({ schedule })
  try {
    const body = { title: '晨间提醒', prompt: '提醒喝水', time: '09:00' }
    const a = await call('POST', '/api/task/new', body)
    assert.equal(a.status, 200, JSON.stringify(a.j))
    const b = await call('POST', '/api/task/new', body)
    assert.equal(b.status, 200, JSON.stringify(b.j))
    assert.equal(b.j.existed, true)
    assert.equal(creates, 1, '重试不许建出第二个')
    assert.equal(items.length, 1)
  } finally { srv.close() }
})

test('task new: schedule hangs/fails -> local fallback, listed, deletable', async () => {
  const schedule = {
    async list() { return { items: [] } },
    async create() { throw new Error('schedule boom') },
    async edit() { return {} },
  }
  const { srv, call, plugin } = await mount({ schedule })
  try {
    const r = await call('POST', '/api/task/new', { title: '提醒', prompt: '发消息给我', time: '16:08' })
    assert.equal(r.status, 200)
    assert.equal(r.j.local, true)
    assert.ok(String(r.j.task.id).startsWith('local-'))
    // 重复点不重复建
    const r2 = await call('POST', '/api/task/new', { title: '提醒', prompt: '发消息给我', time: '16:08' })
    assert.equal(r2.j.task.id, r.j.task.id)
    const list = await call('GET', '/api/tasks')
    assert.equal(list.j.items.length, 1)
    assert.equal(list.j.items[0].title, '提醒')
    const del = await call('POST', '/api/task', { id: r.j.task.id, action: 'delete' })
    assert.equal(del.status, 200)
    const list2 = await call('GET', '/api/tasks')
    assert.equal(list2.j.items.length, 0)
    assert.equal(plugin.store.state.localTasks.length, 0)
  } finally { srv.close() }
})
