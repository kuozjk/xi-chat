import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createRoutes } from '../lib/routes.js'

// 主动关心：程度切换重建、条数真实、设备时区、今天别管我次日恢复。
// 备份：引擎记忆带角色归属，恢复保留。

async function mount(opts = {}) {
  const tasks = []
  let seq = 0
  const delay = (ms) => new Promise((r) => setTimeout(r, ms))
  const schedule = {
    async list() { if (opts.listDelay) await delay(opts.listDelay); return { items: tasks.slice() } },
    async create(req) {
      if (opts.createDelay) await delay(opts.createDelay)
      const t = { id: `t${++seq}`, ...req }
      tasks.push(t)
      return t
    },
    async edit(req) {
      const i = tasks.findIndex((t) => t.id === req.id)
      if (req.action === 'delete' && i >= 0) tasks.splice(i, 1)
      return { id: req.id }
    },
  }
  const plugin = {
    config: { prefix: '/xiaoxi', sessionId: 'sess-1', uploadDir: '/tmp' },
    store: { state: { sessionId: 'sess-1' }, save() {} },
    auth: { isAuthed: () => true },
    ctx: {
      get: (name) => (name === 'schedule' ? schedule : null),
      sessionController: {
        async list() { return { items: [{ sessionId: 'sess-1', blank: false }] } },
      },
    },
    attachmentIndex: new Map(),
    proactiveGetBudgetMs: opts.getBudget,
    proactivePostBudgetMs: opts.postBudget,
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
  const post = async (path, body) => {
    const r = await fetch(base + path, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
    })
    return { status: r.status, j: await r.json() }
  }
  const get = async (path) => (await fetch(base + path)).json()
  return { srv, plugin, tasks, post, get }
}

test('proactive: level switch rebuilds tasks, counts are real, device tz used', async () => {
  const { srv, tasks, post, get } = await mount()
  try {
    // 开：默认 normal/2条 -> 中午、晚上，时区用客户端传的设备时区
    let r = await post('/api/proactive', { on: true, timeZone: 'America/New_York' })
    assert.equal(r.status, 200)
    assert.equal(r.j.proactive.tasks, 2)
    assert.deepEqual(r.j.proactive.taskLabels.sort(), ['中午', '晚上'])
    assert.equal(r.j.proactive.timeZone, 'America/New_York')
    assert.equal(tasks[0].timing.daily.time_zone, 'America/New_York')

    // normal -> high 且条数 2->3：真重建为早中晚 3 条
    r = await post('/api/proactive', { careLevel: 'high', dailyMax: 3 })
    assert.equal(r.j.proactive.tasks, 3)
    assert.deepEqual(r.j.proactive.taskLabels.sort(), ['中午', '早上', '晚上'])

    // 每天最多封顶：high/2 = 实际 2 条中午、晚上（条数与时段对齐说明）
    r = await post('/api/proactive', { dailyMax: 2 })
    assert.equal(r.j.proactive.tasks, 2)
    assert.deepEqual(r.j.proactive.taskLabels.sort(), ['中午', '晚上'])

    // low = 晚上 1 条
    r = await post('/api/proactive', { careLevel: 'low', dailyMax: 1 })
    assert.equal(r.j.proactive.tasks, 1)
    assert.deepEqual(r.j.proactive.taskLabels, ['晚上'])

    // 时区变了重建，任务带新时区
    r = await post('/api/proactive', { timeZone: 'Asia/Tokyo' })
    assert.equal(r.j.proactive.timeZone, 'Asia/Tokyo')
    assert.equal(tasks[0].timing.daily.time_zone, 'Asia/Tokyo')

    // 非法时区不采纳、不写死上海
    r = await post('/api/proactive', { timeZone: 'Mars/Olympus' })
    assert.equal(r.j.proactive.timeZone, 'Asia/Tokyo')

    const g = await get('/api/proactive')
    assert.equal(g.proactive.tasks, tasks.length)
  } finally { srv.close() }
})

test('proactive: quiet today deletes, next day GET rebuilds', async () => {
  const { srv, plugin, tasks, post, get } = await mount()
  try {
    await post('/api/proactive', { on: true, timeZone: 'Asia/Shanghai' })
    assert.equal(tasks.length, 2)

    let r = await post('/api/proactive', { quietToday: true })
    assert.equal(r.j.proactive.quietToday, true)
    assert.equal(r.j.proactive.tasks, 0)
    assert.equal(tasks.length, 0)

    // 当天读状态不重建
    let g = await get('/api/proactive')
    assert.equal(g.proactive.tasks, 0)
    assert.equal(g.proactive.quietToday, true)

    // 次日：quiet 日期过期，读状态自动恢复任务
    plugin.store.state.proactiveQuiet = '2000-01-01'
    g = await get('/api/proactive')
    assert.equal(g.proactive.quietToday, false)
    assert.equal(g.proactive.tasks, 2)
    assert.equal(tasks.length, 2)

    // 关掉真删任务
    r = await post('/api/proactive', { on: false })
    assert.equal(r.j.proactive.tasks, 0)
    assert.equal(tasks.length, 0)
  } finally { srv.close() }
})

test('backup/restore: engine memories keep characterId, moments keep owner', async () => {
  const { srv, plugin, post, get } = await mount()
  try {
    plugin.store.state.moments = [
      { id: 'm1', text: '动态一', characterId: 'char_b' },
    ]
    plugin.store.state.personaOverride = { name: '角色甲', text: '人设甲' }
    const b = await get('/api/backup')
    assert.equal(b.data.moments[0].characterId, 'char_b')
    assert.equal(b.data.persona.name, '角色甲')
    assert.ok(!JSON.stringify(b).includes('apiKey'))

    const r = await post('/api/restore', {
      data: {
        memories: [{ id: 'x1', characterId: 'char_b', text: '恢复的记忆-' + Date.now() }],
        moments: [{ id: 'm2', text: '动态二', characterId: 'char_b' }],
        persona: { name: '角色乙', text: '人设乙' },
      },
    })
    assert.equal(r.status, 200)
    assert.equal(r.j.restored.moments, 1)
    assert.equal(r.j.restored.persona, true)
    assert.equal(plugin.store.state.moments.at(-1).characterId, 'char_b')
  } finally { srv.close() }
})

test('proactive: slow schedule service does not hang GET/POST, applying then real', async () => {
  // 真机复现：聊天连着，主动状态等太久被误报引擎没连上。
  // 定时服务慢时 GET 先回存下的开关（条数标未确认），POST 先回正在生效，
  // 后台建完后下一次 GET 条数真实。
  const opts = { listDelay: 500, createDelay: 500, getBudget: 100, postBudget: 150 }
  const { srv, post, get } = await mount(opts)
  try {
    const t0 = Date.now()
    const g = await get('/api/proactive')
    assert.ok(Date.now() - t0 < 450, 'GET 不能被慢定时服务拖住')
    assert.equal(g.proactive.on, false)
    assert.equal(g.proactive.tasksKnown, false)
    assert.equal(g.proactive.tasks, null, '没确认到条数不冒充 0')

    const t1 = Date.now()
    const r = await post('/api/proactive', { on: true, timeZone: 'Asia/Shanghai' })
    assert.ok(Date.now() - t1 < 900, 'POST 不能等到客户端超时')
    assert.equal(r.status, 200)
    assert.equal(r.j.proactive.on, true, '开关已落盘')
    assert.equal(r.j.proactive.applying, true, '任务还没建完要如实说正在生效')

    // 后台建完后读状态：条数真实（等同步跑完，预算放宽到默认量级）
    await new Promise((res) => setTimeout(res, 2500))
    opts.listDelay = 0 // 定时服务恢复正常速度后读状态
    const g2 = await get('/api/proactive')
    assert.equal(g2.proactive.on, true)
    assert.equal(g2.proactive.tasksKnown, true)
    assert.equal(g2.proactive.tasks, 2)
  } finally { srv.close() }
})

test('proactive: prompt never reads old companion file; companionWatch honest without sense summary', async () => {
  const { srv, tasks, post } = await mount()
  try {
    let r = await post('/api/proactive', { on: true, timeZone: 'Asia/Shanghai', companionWatch: true })
    assert.equal(r.status, 200)
    const all = tasks.map((t) => t.prompt).join('\n')
    assert.doesNotMatch(all, /companion-latest|DSH-Go|\/sdcard\//)
    assert.match(all, /不要读手机里的文件/)
    assert.match(all, /拿不到他正在看的视频\/页面/)
    assert.match(all, /没有摘要或摘要没写，就自然承认不知道/)
    assert.match(all, /不要猜/)
  } finally { srv.close() }
})

test('proactive: care level and dailyMax are independent caps, slots match actual count', async () => {
  const { srv, post } = await mount()
  try {
    // 每天最多 3，但程度正常（上限2）：实际 2 条中午晚上，不冒充 3 条
    let r = await post('/api/proactive', { on: true, timeZone: 'Asia/Shanghai', careLevel: 'normal', dailyMax: 3 })
    assert.equal(r.j.proactive.dailyMax, 3)
    assert.equal(r.j.proactive.tasks, 2)
    assert.deepEqual(r.j.proactive.taskLabels.sort(), ['中午', '晚上'])
    // 只改程度到多一点：每天最多保持 3，实际变 3 条早中晚
    r = await post('/api/proactive', { careLevel: 'high' })
    assert.equal(r.j.proactive.dailyMax, 3, '改程度不悄悄改每天最多')
    assert.equal(r.j.proactive.tasks, 3)
    assert.deepEqual(r.j.proactive.taskLabels.sort(), ['中午', '早上', '晚上'])
    // 只改每天最多到 1：程度保持多一点，实际 1 条晚上（不是早上）
    r = await post('/api/proactive', { dailyMax: 1 })
    assert.equal(r.j.proactive.careLevel, 'high')
    assert.equal(r.j.proactive.tasks, 1)
    assert.deepEqual(r.j.proactive.taskLabels, ['晚上'])
  } finally { srv.close() }
})
