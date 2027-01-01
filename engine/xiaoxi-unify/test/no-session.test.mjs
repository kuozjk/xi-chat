import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createRoutes } from '../lib/routes.js'

// 真机复现：填了 DeepSeek 钥匙但还没建任何对话，模型页/消息页报
// 「钥匙同步没成：本体里还没有可用会话」，横幅常驻，开新对话才消失。
// 钥匙、默认模型、主动开关、权限等状态不属于某个会话，没聊天也得能同步/读。

async function mount() {
  const sessions = []
  const selectModelCalls = []
  const tasks = []
  let taskSeq = 0
  const settingsState = {
    'agent-default-model': {
      value: {
        provider: 'deepseek-official',
        model: 'deepseek-flash',
        reasoningEffort: 'high',
        rememberLastSelection: false,
      },
      revision: 1,
    },
    'llm-pi-ai': { value: { providers: {} }, revision: 1 },
  }
  const settings = {
    describe: () => Object.entries(settingsState).map(([ns, v]) => ({
      ns,
      value: structuredClone(v.value),
      revision: v.revision,
    })),
    async update(ns, patch) {
      const cur = settingsState[ns]
      if (ns === 'llm-pi-ai' && patch.providers) {
        cur.value.providers = { ...cur.value.providers, ...patch.providers }
      } else {
        cur.value = { ...cur.value, ...patch }
      }
      cur.revision++
    },
    async mutate(ns, ops) {
      const cur = settingsState[ns]
      for (const op of ops) {
        if (op.op !== 'unset') continue
        let obj = cur.value
        for (const key of op.path.slice(0, -1)) obj = obj[key]
        delete obj[op.path.at(-1)]
      }
      cur.revision++
    },
  }
  const credentials = new Map()
  const creds = {
    async set(ref, value) { credentials.set(ref, value) },
    async unset(ref) { credentials.delete(ref) },
    async describe(ref) {
      return credentials.has(ref)
        ? { configured: true, masked: 'sk-***' }
        : { configured: false, masked: '' }
    },
    async resolve(ref) {
      return credentials.has(ref) ? { value: credentials.get(ref) } : null
    },
  }
  const schedule = {
    async list() { return { items: tasks.slice() } },
    async create(req) {
      const task = { id: `t${++taskSeq}`, ...req }
      tasks.push(task)
      return task
    },
    async edit(req) {
      const i = tasks.findIndex((t) => t.id === req.id)
      if (req.action === 'delete' && i >= 0) tasks.splice(i, 1)
      return { id: req.id }
    },
  }
  const plugin = {
    config: {
      prefix: '/xiaoxi',
      sessionId: '',
      cwd: '/root/workspace',
      uploadDir: '/tmp',
      publicDir: '/tmp',
      maxBodyBytes: 1024 * 1024,
    },
    store: { state: { sessionId: '', uploads: {} }, save() {} },
    auth: { isAuthed: () => true },
    approvals: { pending: new Map(), autoAllow: new Map(), log: [] },
    attachmentIndex: new Map(),
    ctx: {
      get(name) {
        if (name === 'settings') return settings
        if (name === 'credentials') return creds
        if (name === 'schedule') return schedule
        // 目录服务还没列出 deepseek-official：官方渠道靠凭据露面
        if (name === 'llm') {
          return {
            listProviders: () => [],
            listModels: async () => [],
            resolveModelInfo: async () => null,
          }
        }
        return undefined
      },
      sessionController: {
        async list() { return { items: sessions.slice() } },
        async create() {
          const sessionId = `sess-${sessions.length + 1}`
          sessions.push({ sessionId, blank: true, cwd: '/root/workspace' })
          return { sessionId }
        },
        async state() { return { running: false } },
        async projections() { return { values: { title: '新聊天' } } },
        async events() { return { records: [], hasMore: false } },
        async selectModel(req) {
          selectModelCalls.push(req)
          return { selected: { provider: req.provider, model: req.model } }
        },
      },
    },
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
  return {
    srv,
    plugin,
    sessions,
    tasks,
    settingsState,
    selectModelCalls,
    get: (path) => call('GET', path),
    post: (path, body) => call('POST', path, body),
  }
}

test('no session: key sync path (channel + select model + default) succeeds', async () => {
  const { srv, get, post, settingsState, selectModelCalls } = await mount()
  try {
    // 当前模型：没聊天显示固定默认，不报错
    let r = await get('/api/model')
    assert.equal(r.status, 200)
    assert.equal(r.j.noSession, true)
    assert.equal(r.j.source, 'default')
    assert.deepEqual(r.j.selected, {
      provider: 'deepseek-official',
      model: 'deepseek-flash',
      reasoningEffort: 'high',
    })

    // 同步三步：写钥匙 -> 选模型 -> 固定默认，全程无会话
    r = await post('/api/channels', {
      category: 'official',
      providerId: 'deepseek-official',
      apiKey: 'sk-test-only',
    })
    assert.equal(r.status, 200)
    assert.equal(r.j.id, 'deepseek-official')

    r = await post('/api/model', {
      provider: 'deepseek-official',
      model: 'deepseek-flash',
      reasoningEffort: 'low',
    })
    assert.equal(r.status, 200, '没会话选模型不能再抛还没有可用会话')
    assert.equal(r.j.noSession, true)
    assert.equal(selectModelCalls.length, 0, '无会话不该调会话级 selectModel')
    assert.equal(settingsState['agent-default-model'].value.reasoningEffort, 'low')

    r = await post('/api/channels/default', {
      provider: 'deepseek-official',
      model: 'deepseek-flash',
      reasoningEffort: 'low',
    })
    assert.equal(r.status, 200)

    // 清单回读：官方渠道露面且已配置，界面据此变「已配置」撤横幅
    r = await get('/api/channels')
    assert.equal(r.status, 200)
    const official = r.j.channels.find((c) => c.id === 'deepseek-official')
    assert.ok(official, '凭据已配置时官方渠道必须出现在清单里')
    assert.equal(official.keyConfigured, true)
    assert.equal(r.j.default.provider, 'deepseek-official')
    assert.equal(r.j.default.model, 'deepseek-flash')

    // 思考等级无会话也能改（写固定默认）
    r = await post('/api/model', {
      provider: 'deepseek-official',
      model: 'deepseek-flash',
      reasoningEffort: 'none',
    })
    assert.equal(r.status, 200)
    assert.equal(settingsState['agent-default-model'].value.reasoningEffort, 'off')
  } finally { srv.close() }
})

test('no session: status endpoints answer empty/default instead of 409', async () => {
  const { srv, get, post } = await mount()
  try {
    let r = await get('/api/session')
    assert.equal(r.status, 200)
    assert.equal(r.j.sessionId, '')
    assert.equal(r.j.noSession, true)

    r = await get('/api/history?limit=10')
    assert.equal(r.status, 200)
    assert.deepEqual(r.j.messages, [])
    assert.equal(r.j.noSession, true)

    r = await get('/api/export')
    assert.equal(r.status, 200)
    assert.equal(r.j.count, 0)

    r = await get('/api/approvals')
    assert.equal(r.status, 200)
    assert.deepEqual(r.j.items, [])
    assert.equal(r.j.autoAllow, false)

    r = await post('/api/approval', { decision: 'revoke_session' })
    assert.equal(r.status, 200)

    r = await get('/api/plan')
    assert.equal(r.status, 200)
    r = await post('/api/plan', { active: true })
    assert.equal(r.status, 200)
    assert.equal(r.j.active, true)

    r = await get('/api/compact')
    assert.equal(r.status, 200)
    assert.equal(r.j.noSession, true)
    assert.equal(r.j.usage.tokens, 0)
    r = await post('/api/compact', { tokenMode: 'save', compact: false })
    assert.equal(r.status, 200)
    assert.equal(r.j.tokenMode, 'save')
    r = await post('/api/compact', {})
    assert.equal(r.status, 400)
    assert.match(r.j.error, /还没有聊天/)

    r = await get('/api/goal')
    assert.equal(r.status, 200)
    assert.equal(r.j.available, false)

    r = await get('/api/queue')
    assert.equal(r.status, 200)
    assert.deepEqual(r.j.items, [])

    r = await post('/api/cancel', {})
    assert.equal(r.status, 409)
    assert.match(r.j.error, /没有在回复/)
  } finally { srv.close() }
})

test('no session: proactive switch saves, tasks build once a chat exists', async () => {
  const { srv, get, post, tasks } = await mount()
  try {
    let r = await post('/api/proactive', { on: true, timeZone: 'Asia/Shanghai' })
    assert.equal(r.status, 200, '没聊天开主动不能报错')
    assert.equal(r.j.proactive.on, true)
    assert.equal(r.j.proactive.applying, true, '任务还没目标会话，如实标正在生效')
    assert.equal(tasks.length, 0)

    r = await get('/api/proactive')
    assert.equal(r.status, 200)
    assert.equal(r.j.proactive.on, true)

    // 建了聊天后自动对齐建任务
    r = await post('/api/session/new', { characterId: 'char-1' })
    assert.equal(r.status, 200)
    await new Promise((resolve) => setTimeout(resolve, 50))
    r = await get('/api/proactive')
    assert.equal(r.status, 200)
    assert.ok(tasks.length > 0, '有会话后主动任务应自动建成')
    assert.equal(r.j.proactive.tasks, tasks.length)
    assert.equal(tasks[0].target.sessionId, 'sess-1')

    // 有会话但 agent 还没选过模型：仍显示固定默认，不报没确认到
    r = await get('/api/model')
    assert.equal(r.status, 200)
    assert.equal(r.j.noSession, false)
    assert.equal(r.j.source, 'default')
    assert.equal(r.j.selected.model, 'deepseek-flash')
  } finally { srv.close() }
})
