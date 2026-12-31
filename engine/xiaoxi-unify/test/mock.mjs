/**
 * Offline smoke test for xiaoxi-unify without touching the running engine.
 * Run: node test/mock.mjs
 * It injects a fake Cordis context + fake sessionController, mounts the
 * plugin's registered routes on a throwaway http.Server, and checks the old
 * /api/* contract shape and the SSE mapping.
 */
import { createServer } from 'node:http'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import { apply } from '../index.js'

const tmp = mkdtempSync(join(tmpdir(), 'xiaoxi-unify-test-'))
writeFileSync(join(tmp, 'pin.txt'), '1234\n')
mkdirSync(join(tmp, 'public'), { recursive: true })
writeFileSync(join(tmp, 'public', 'index.html'), '<html>ok</html>')

const calls = []
let running = false
const now = Date.now()
const records = [
  { type: 'event', event: { type: 'turn/start', seq: 1, time: now, data: { turn: 1 } } },
  {
    type: 'event',
    event: {
      type: 'user/message', seq: 2, time: now,
      data: { id: 'u-real', content: [{ type: 'text', text: '你好' }], source: { kind: 'user', rpcId: 'wx-hist-1' } },
    },
  },
  { type: 'event', event: { type: 'tool/call', seq: 3, time: now, data: { turn: 1, step: 1, callId: 'c1', name: 'bash', arguments: '{}' } } },
  {
    type: 'event',
    event: {
      type: 'assistant/message', seq: 4, time: now,
      data: { turn: 1, step: 1, message: { id: 'a-real', role: 'assistant', content: [{ type: 'text', text: '在呢' }], source: { kind: 'model' } }, stream: [] },
    },
  },
  { type: 'event', event: { type: 'turn/end', seq: 5, time: now, data: { turn: 1, reason: { kind: 'completed' } } } },
]

const fakeController = {
  async list() {
    return { items: [{ sessionId: 'sess-1', blank: false, updatedAt: now, running, agentAvailable: true, cwd: '/root/workspace', projections: { kind: 'cached', asOfSeq: 5, values: { title: '测试会话' } } }] }
  },
  async events() { return { records, hasMore: false, cursor: 5 } },
  async projections() { return { kind: 'sequenced', asOfSeq: 5, values: { title: '测试会话' } } },
  async state() { return { cursor: 5, active: true, running, queue: [], pendingInput: [] } },
  async prompt(request, signal) {
    calls.push({ method: 'prompt', request })
    return { accepted: true }
  },
  cancel(request) { calls.push({ method: 'cancel', request }); running = false; return { accepted: true } },
  async selectModel(request) { calls.push({ method: 'selectModel', request }); return { selected: { provider: request.provider, model: request.model, ...(request.reasoningEffort ? { reasoningEffort: request.reasoningEffort } : {}) } } },
  async *follow(_request, signal) {
    yield { type: 'snapshot', header: { id: 'sess-1' }, cursor: 2, records: [], hasMore: false, projections: { asOfSeq: 2, values: { title: '测试会话' } } }
    yield { type: 'event', event: { type: 'turn/start', seq: 3, time: Date.now(), data: { turn: 2 } } }
    yield { type: 'assistant-stream', frame: { type: 'start', attemptId: 'att-1', revision: 1, startedAfterSeq: 2, turn: 2, step: 1 } }
    yield { type: 'assistant-stream', frame: { type: 'chunk', attemptId: 'att-1', revision: 1, index: 0, time: Date.now(), chunk: { type: 'text-delta', index: 0, text: '在' } } }
    yield { type: 'assistant-stream', frame: { type: 'chunk', attemptId: 'att-1', revision: 1, index: 1, time: Date.now(), chunk: { type: 'text-delta', index: 0, text: '呢' } } }
    yield { type: 'assistant-stream', frame: { type: 'end', attemptId: 'att-1', revision: 1, index: 2, outcome: { kind: 'committed', eventType: 'assistant/message', seq: 4 } } }
    yield { type: 'event', event: { type: 'assistant/message', seq: 4, time: Date.now(), data: { turn: 2, step: 1, message: { id: 'a2-real', role: 'assistant', content: [{ type: 'text', text: '在呢' }], source: { kind: 'model' } }, stream: [] } } }
    yield { type: 'event', event: { type: 'turn/end', seq: 5, time: Date.now(), data: { turn: 2, reason: { kind: 'completed' } } } }
    if (!signal.aborted) {
      await new Promise((resolve) => signal.addEventListener('abort', resolve, { once: true }))
    }
  },
}

const scheduledTasks = []
const fakeSchedule = {
  async list() { return { items: scheduledTasks.slice(), shown: scheduledTasks.length, total: scheduledTasks.length } },
  async create(request, actorSessionId) {
    const task = { id: `task-${scheduledTasks.length + 1}`, ...request, actorSessionId, status: 'active' }
    scheduledTasks.push(task)
    return task
  },
  async edit(request) {
    const index = scheduledTasks.findIndex((task) => task.id === request.id)
    if (index >= 0) scheduledTasks.splice(index, 1)
    return { id: request.id, deleted: index >= 0 }
  },
}

const settingsUpdates = []
const fakeSettings = {
  describe() {
    return [
      { ns: 'agent-default-model', value: { provider: 'custom-qr7jjr', model: 'm1', reasoningEffort: '', rememberLastSelection: true }, revision: 1 },
      { ns: 'llm-pi-ai', value: { providers: {} }, revision: 1 },
    ]
  },
  async update(ns, patch, revision) { settingsUpdates.push({ ns, patch, revision }) },
}
const fakeLlm = {
  listProviders() { return [{ id: 'deepseek-official', name: 'DeepSeek' }] },
  async listModels() { return [{ id: 'deepseek-flash', name: 'DeepSeek V4.1 Flash' }] },
  async resolveModelInfo() {
    return { reasoning: { efforts: [{ id: 'off' }, { id: 'low' }, { id: 'high' }, { id: 'max' }], defaultEffort: 'high' } }
  },
}

const routeMap = new Map()
const fakeCtx = {
  inject(_deps, cb) { cb(fakeCtx) },
  effect(fn) { return fn() },
  on() { return () => {} },
  get(name) {
    if (name === 'schedule') return fakeSchedule
    if (name === 'settings') return fakeSettings
    if (name === 'llm') return fakeLlm
    return undefined
  },
  webServer: {
    register(route) {
      const key = `${route.kind}:${route.path}`
      if (routeMap.has(key)) throw new Error(`duplicate ${key}`)
      routeMap.set(key, route)
      return () => routeMap.delete(key)
    },
  },
  sessionController: fakeController,
}

apply(fakeCtx, {
  prefix: '/xiaoxi',
  publicDir: join(tmp, 'public'),
  // sessionId left empty on purpose: exercises lazy binding to the latest non-blank session
  pinFile: join(tmp, 'pin.txt'),
  stateFile: join(tmp, 'state.json'),
  uploadDir: join(tmp, 'uploads'),
  maxBodyBytes: 10 * 1024 * 1024,
  maxUploadBytes: 5 * 1024 * 1024,
})

function match(pathname) {
  const exact = routeMap.get(`exact:${pathname}`)
  if (exact) return exact
  let best
  for (const route of routeMap.values()) {
    if (route.kind !== 'prefix') continue
    if (pathname === route.path || pathname.startsWith(`${route.path}/`)) {
      if (!best || route.path.length > best.path.length) best = route
    }
  }
  return best
}

const server = createServer((req, res) => {
  const route = match(new URL(req.url, 'http://x').pathname)
  if (!route) { res.writeHead(404); res.end('no route'); return }
  Promise.resolve(route.handler(req, res)).catch((e) => { res.writeHead(500); res.end(String(e)) })
})
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
const base = `http://127.0.0.1:${server.address().port}`

try {
  // login
  let res = await fetch(`${base}/api/login`, { method: 'POST', body: JSON.stringify({ pin: '0000' }) })
  assert.equal(res.status, 401)
  res = await fetch(`${base}/api/login`, { method: 'POST', body: JSON.stringify({ pin: '1234' }) })
  assert.equal(res.status, 200)
  const cookie = res.headers.get('set-cookie').split(';')[0]
  assert.match(cookie, /^xiaoxi_auth=/)
  const auth = { cookie }

  // 401 without cookie
  res = await fetch(`${base}/api/history`)
  assert.equal(res.status, 401)

  // static shell
  res = await fetch(`${base}/xiaoxi/`)
  assert.equal(res.status, 200)
  assert.match(res.headers.get('content-type'), /text\/html/)
  res = await fetch(`${base}/xiaoxi/..%2fpackage.json`)
  assert.equal(res.status, 403)

  // history
  res = await fetch(`${base}/api/history?limit=50`, { headers: auth })
  const history = await res.json()
  assert.equal(history.ok, true)
  assert.equal(history.title, '测试会话')
  assert.equal(history.status, 'idle')
  assert.deepEqual(history.messages.map((m) => [m.id, m.role, m.text]), [['wx-hist-1', 'user', '你好'], ['a-real', 'assistant', '在呢']])

  // send (idle -> queue), quote prefix + requestId matches returned id
  res = await fetch(`${base}/api/send`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ text: '在吗', quote: { id: 'a-real', text: '在呢', role: 'assistant' }, attachments: [], async: true }),
  })
  const sent = await res.json()
  assert.equal(sent.ok, true)
  assert.equal(sent.steer, false)
  assert.match(sent.id, /^wx-/)
  let last = calls.filter((c) => c.method === 'prompt').at(-1).request
  assert.equal(last.sessionId, 'sess-1')
  assert.equal(last.mode, 'queue')
  assert.equal(last.requestId, sent.id)
  assert.match(last.content[0].text, /\[用户引用了你之前说的：「在呢」\]\n在吗$/)

  // busy -> steer
  running = true
  res = await fetch(`${base}/api/send`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ text: '插一句' }),
  })
  const steer = await res.json()
  assert.equal(steer.steer, true)
  last = calls.filter((c) => c.method === 'prompt').at(-1).request
  assert.equal(last.mode, 'steer')

  // cancel
  res = await fetch(`${base}/api/cancel`, { method: 'POST', headers: auth, body: '{}' })
  assert.equal(res.status, 200)
  res = await fetch(`${base}/api/cancel`, { method: 'POST', headers: auth, body: '{}' })
  assert.equal(res.status, 409)

  // upload text + att
  const data = Buffer.from('hello 小汐').toString('base64')
  res = await fetch(`${base}/api/upload`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ name: 'note.txt', mime: 'text/plain', data: `data:text/plain;base64,${data}` }),
  })
  const uploaded = await res.json()
  assert.equal(uploaded.ok, true)
  assert.equal(uploaded.attachment.kind, 'text')
  res = await fetch(`${base}/api/att?id=${uploaded.attachment.id}`, { headers: auth })
  assert.equal(res.status, 200)
  assert.equal(await res.text(), 'hello 小汐')
  // pin 放 URL 里不再算登录（现行安全行为）
  res = await fetch(`${base}/api/att?id=${uploaded.attachment.id}&pin=1234`)
  assert.equal(res.status, 401)

  // upload image -> send includes image part
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lK3Q6wAAAABJRU5ErkJggg==', 'base64')
  res = await fetch(`${base}/api/upload`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ name: 'a.png', mime: 'image/png', data: `data:image/png;base64,${png.toString('base64')}` }),
  })
  const image = (await res.json()).attachment
  assert.equal(image.kind, 'image')
  res = await fetch(`${base}/api/send`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ text: '看图', attachments: [image] }),
  })
  assert.equal(res.status, 200)
  last = calls.filter((c) => c.method === 'prompt').at(-1).request
  assert.equal(last.content[0].type, 'text')
  assert.equal(last.content[1].type, 'image')
  assert.equal(last.content[1].mediaType, 'image/png')

  // SSE mapping
  const abortSse = new AbortController()
  res = await fetch(`${base}/api/events`, { headers: auth, signal: abortSse.signal })
  assert.equal(res.status, 200)
  assert.match(res.headers.get('content-type'), /text\/event-stream/)
  const reader = res.body.getReader()
  const decoder = new TextDecoder()
  let buf = ''
  const frames = []
  for (;;) {
    const { value, done } = await reader.read()
    if (done) break
    buf += decoder.decode(value, { stream: true })
    let idx
    while ((idx = buf.indexOf('\n\n')) >= 0) {
      const raw = buf.slice(0, idx)
      buf = buf.slice(idx + 2)
      for (const line of raw.split('\n')) {
        if (line.startsWith('data: ')) frames.push(JSON.parse(line.slice(6)))
      }
    }
    if (frames.some((f) => f.type === 'status' && f.status === 'idle')) break
  }
  abortSse.abort()
  const updates = frames.filter((f) => f.type === 'update').map((f) => [f.message.text, !!f.message.live])
  assert.deepEqual(updates, [['在', true], ['在呢', true]])
  const finalMsg = frames.find((f) => f.type === 'message' && f.message.role === 'assistant')
  assert.equal(finalMsg.message.id, 'live:att-1')
  assert.equal(finalMsg.message.text, '在呢')
  assert.ok(frames.some((f) => f.type === 'title' && f.title === '测试会话'))
  assert.ok(frames.some((f) => f.type === 'status' && f.status === 'thinking'))
  assert.ok(frames.some((f) => f.type === 'status' && f.status === 'idle'))

  // model switch is session-scoped
  res = await fetch(`${base}/api/model`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ provider: 'deepseek', model: 'deepseek-chat', reasoningEffort: 'high' }),
  })
  assert.equal(res.status, 200)
  last = calls.filter((c) => c.method === 'selectModel').at(-1).request
  assert.deepEqual(last, { sessionId: 'sess-1', provider: 'deepseek', model: 'deepseek-chat', reasoningEffort: 'high' })

  // 思考等级整条链实证（mock 捕获，不联网、不用真钥匙）：
  // 顶部卡片选档 -> POST /api/model -> sessionController.selectModel
  // 每档发出的 reasoningEffort 与选择一致；none 归一 off，
  // auto（跟随默认）不带档位交给适配器默认。
  for (const [sent, expected] of [['none', 'off'], ['off', 'off'], ['low', 'low'], ['high', 'high'], ['max', 'max']]) {
    res = await fetch(`${base}/api/model`, {
      method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
      body: JSON.stringify({ provider: 'deepseek-official', model: 'deepseek-flash', reasoningEffort: sent }),
    })
    assert.equal(res.status, 200)
    last = calls.filter((c) => c.method === 'selectModel').at(-1).request
    assert.deepEqual(last, { sessionId: 'sess-1', provider: 'deepseek-official', model: 'deepseek-flash', reasoningEffort: expected }, `等级 ${sent} 应发出 ${expected}`)
  }
  res = await fetch(`${base}/api/model`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ provider: 'deepseek-official', model: 'deepseek-flash', reasoningEffort: 'auto' }),
  })
  assert.equal(res.status, 200)
  last = calls.filter((c) => c.method === 'selectModel').at(-1).request
  assert.deepEqual(last, { sessionId: 'sess-1', provider: 'deepseek-official', model: 'deepseek-flash' }, 'auto 不带档位')

  // 存住等级：POST /api/channels/default 只 patch reasoningEffort，
  // 不动固定默认的 provider/model
  for (const effort of ['off', 'low', 'high', 'max', 'auto']) {
    settingsUpdates.length = 0
    res = await fetch(`${base}/api/channels/default`, {
      method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
      body: JSON.stringify({ reasoningEffort: effort }),
    })
    assert.equal(res.status, 200)
    assert.deepEqual(settingsUpdates, [{ ns: 'agent-default-model', patch: { reasoningEffort: effort }, revision: 1 }])
  }

  // 模型目录把宿主声明的真实档位透传给 UI（UI 只在有档位时才让调）
  res = await fetch(`${base}/api/models`, { headers: auth })
  const modelsJson = await res.json()
  assert.deepEqual(modelsJson.groups[0].models[0].reasoning.efforts.map((e) => e.id), ['off', 'low', 'high', 'max'])
  assert.equal(modelsJson.groups[0].models[0].reasoning.defaultEffort, 'high')

  // 渠道保存时模型档位 meta 写入 llm-pi-ai 设置（none->off 映射），
  // 宿主 resolveModelInfo 据此声明可用档位
  settingsUpdates.length = 0
  res = await fetch(`${base}/api/channels`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({
      category: 'local', name: '本地测试', api: 'openai-completions',
      baseURL: 'http://127.0.0.1:11434/v1',
      models: [{ id: 'deepseek-flash', name: 'DeepSeek V4.1 Flash', reasoningEfforts: ['none', 'low', 'high', 'max'], defaultEffort: 'high' }],
    }),
  })
  assert.equal(res.status, 200)
  const chanUpdate = settingsUpdates.find((u) => u.ns === 'llm-pi-ai')
  const chanCfg = Object.values(chanUpdate.patch.providers)[0]
  assert.deepEqual(chanCfg.models[0].reasoningEfforts, { off: 'none', low: 'low', high: 'high', max: 'max' })

  // sessions
  res = await fetch(`${base}/api/sessions`, { headers: auth })
  const sessions = await res.json()
  assert.equal(sessions.bound, 'sess-1')
  assert.equal(sessions.items[0].title, '测试会话')

  // export json
  res = await fetch(`${base}/api/export`, { headers: auth })
  const exported = await res.json()
  assert.equal(exported.ok, true)
  assert.equal(exported.count, 2)

  // session binding helpers
  res = await fetch(`${base}/api/session`, { headers: auth })
  const bound = await res.json()
  assert.equal(bound.sessionId, 'sess-1')
  assert.equal(bound.pinned, false)
  res = await fetch(`${base}/api/session`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ sessionId: 'sess-1' }),
  })
  assert.equal(res.status, 200)
  res = await fetch(`${base}/api/session`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ sessionId: 'nope' }),
  })
  assert.equal(res.status, 404)

  // proactive flag is plugin-local and lazy
  res = await fetch(`${base}/api/proactive`, { headers: auth })
  assert.equal((await res.json()).proactive.on, false)
  res = await fetch(`${base}/api/proactive`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ on: true }),
  })
  assert.equal((await res.json()).proactive.on, true)
  assert.equal(scheduledTasks.length, 2, '主动开启默认创建中午、晚上两条任务')
  assert.deepEqual(
    scheduledTasks.map((task) => task.timing.daily.time),
    ['12:30:00', '20:30:00'],
  )
  res = await fetch(`${base}/api/proactive`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ on: false }),
  })
  assert.equal((await res.json()).proactive.on, false)
  assert.equal(scheduledTasks.length, 0, '主动关闭应删掉三条任务')

  // unsupported write ops are explicit
  res = await fetch(`${base}/api/recall`, { method: 'POST', headers: auth, body: JSON.stringify({ id: 'x' }) })
  assert.equal(res.status, 501)

  console.log('ALL MOCK TESTS PASSED')
} finally {
  server.close()
  rmSync(tmp, { recursive: true, force: true })
}
