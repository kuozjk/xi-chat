import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createRoutes } from '../lib/routes.js'
import { createApprovals, handleApprovalRequest } from '../lib/approvals.js'

async function mount() {
  const sessions = [
    { sessionId: 'main-1', blank: false, cwd: '/root/workspace' },
  ]
  const prompts = []
  const cancels = []
  const executed = ['当前任务']
  const inbox = { nextStep: [], nextTurn: [] }
  const recordsBySession = new Map()
  let seq = 0
  const plugin = {
    config: {
      prefix: '/xiaoxi',
      sessionId: 'main-1',
      cwd: '/root/workspace',
      uploadDir: '/tmp',
      publicDir: '/tmp',
      maxBodyBytes: 1024 * 1024,
    },
    store: {
      state: { sessionId: 'main-1', uploads: {}, moments: [] },
      save() {},
    },
    auth: { isAuthed: () => true },
    approvals: createApprovals(),
    attachmentIndex: new Map(),
    ctx: {
      get: (name) => name === 'agents' ? { get: () => ({ inbox }) } : undefined,
      sessionController: {
        async list() { return { items: sessions.slice() } },
        async create() {
          const sessionId = `side-${sessions.length}`
          sessions.push({ sessionId, blank: true, cwd: '/root/workspace' })
          return { sessionId }
        },
        async state({ sessionId }) {
          return { running: sessionId === 'main-1' }
        },
        async projections() { return { values: { title: '主聊天' } } },
        async events({ address }) {
          return {
            records: recordsBySession.get(address.sessionId) || [],
            hasMore: false,
          }
        },
        async prompt(request) {
          prompts.push(request)
          if (request.sessionId === 'main-1' && request.mode === 'queue') {
            inbox.nextTurn.push({
              id: request.requestId,
              content: request.content,
              source: { kind: 'user' },
            })
          }
          const records = recordsBySession.get(request.sessionId) || []
          records.push({
            type: 'event',
            event: {
              type: 'user/message',
              seq: ++seq,
              time: Date.now(),
              data: {
                id: `u-${seq}`,
                content: request.content,
                source: { kind: 'user', rpcId: request.requestId },
              },
            },
          })
          records.push({
            type: 'event',
            event: {
              type: 'assistant/message',
              seq: ++seq,
              time: Date.now(),
              data: {
                message: {
                  id: `a-${seq}`,
                  role: 'assistant',
                  content: [{ type: 'text', text: '在呢，活儿没停，我陪你聊。' }],
                },
              },
            },
          })
          recordsBySession.set(request.sessionId, records)
          return { accepted: true }
        },
        cancel(request) { cancels.push(request); return { accepted: true } },
        async updateQueue({ itemId, action }) {
          if (action.kind === 'remove') {
            inbox.nextTurn = inbox.nextTurn.filter((m) => m.id !== itemId)
          }
          return { accepted: true }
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
    return { status: r.status, json: await r.json() }
  }
  const finishCurrent = () => {
    const next = inbox.nextTurn.shift()
    if (next) executed.push(next.content.map((b) => b.text || '').join(' '))
    return next
  }
  return { srv, plugin, sessions, prompts, cancels, call, inbox, executed, finishCurrent }
}

test('parallel chat uses hidden side session, carries task context, main cancel stays main-only', async () => {
  const { srv, plugin, prompts, cancels, call } = await mount()
  try {
    const sent = await call('POST', '/api/chat-parallel', {
      text: '忙啥呢',
      characterId: 'char-a',
      mainSessionId: 'main-1',
      requestId: 'parallel-1',
      taskContext: '正在做第 3/5 步：生成 PDF，等你点头',
    })
    assert.equal(sent.status, 200)
    assert.equal(sent.json.job.status, 'pending')
    assert.equal(sent.json.job.mainSessionId, 'main-1')
    assert.notEqual(sent.json.job.sideSessionId, 'main-1')
    assert.equal(plugin.store.state.chatSideSessionIds['char-a'], sent.json.job.sideSessionId)
    assert.equal(prompts.length, 1)
    assert.equal(prompts[0].sessionId, sent.json.job.sideSessionId)
    assert.equal(prompts[0].mode, 'queue')
    assert.match(prompts[0].content[0].text, /\[\[xi-parallel-chat:parallel-1\]\]/)
    assert.match(prompts[0].content[0].text, /第 3\/5 步/)
    assert.match(prompts[0].content[0].text, /不要调用任何工具/)

    const status = await call('GET', '/api/chat-parallel?id=parallel-1')
    assert.equal(status.status, 200)
    assert.equal(status.json.job.status, 'done')
    assert.match(status.json.job.reply, /活儿没停/)

    const again = await call('POST', '/api/chat-parallel', {
      text: '再聊一句',
      characterId: 'char-a',
      mainSessionId: 'main-1',
      requestId: 'parallel-2',
      taskContext: '主任务还在做',
    })
    assert.equal(again.json.job.sideSessionId, sent.json.job.sideSessionId)
    assert.equal(prompts.length, 2)

    const sessions = await call('GET', '/api/sessions')
    assert.equal(sessions.status, 200)
    assert.ok(!JSON.stringify(sessions.json).includes(sent.json.job.sideSessionId))

    const cancel = await call('POST', '/api/cancel', {})
    assert.equal(cancel.status, 200)
    assert.deepEqual(cancels, [{ sessionId: 'main-1' }])
  } finally {
    srv.close()
  }
})

test('parallel side session tool approval is rejected without a card', async () => {
  const plugin = {
    store: { state: { chatSideSessionIds: { 'char-a': 'side-1' } } },
    approvals: createApprovals(),
  }
  const out = await handleApprovalRequest(plugin, {
    agent: { session: { id: 'side-1' } },
    toolName: 'bash',
    reason: 'run',
  }, async () => 'allowed-once')
  assert.equal(out, 'rejected')
  assert.equal(plugin.approvals.pending.size, 0)
  assert.equal(plugin.approvals.log.at(-1).reason, 'parallel-chat-no-tools')
})

test('work line queues one at a time in order, cancel queued, chat stays parallel', async () => {
  const { srv, prompts, call, executed, finishCurrent } = await mount()
  try {
    const a = await call('POST', '/api/send', {
      text: '任务甲', steer: false, requestId: 'task-a',
    })
    const b = await call('POST', '/api/send', {
      text: '任务乙', steer: false, requestId: 'task-b',
    })
    assert.equal(a.status, 200)
    assert.equal(b.status, 200)
    assert.deepEqual(
      prompts.filter((p) => p.sessionId === 'main-1').map((p) => [p.requestId, p.mode]),
      [['task-a', 'queue'], ['task-b', 'queue']],
    )

    let queue = await call('GET', '/api/queue')
    assert.deepEqual(queue.json.items.map((q) => q.itemId), ['task-a', 'task-b'])
    assert.deepEqual(queue.json.items.map((q) => q.text), ['任务甲', '任务乙'])

    const chat = await call('POST', '/api/chat-parallel', {
      text: '排队时聊一句', characterId: 'char-a', mainSessionId: 'main-1',
      requestId: 'parallel-queue', taskContext: '当前任务后排队 2 个',
    })
    assert.equal(chat.status, 200)
    assert.notEqual(prompts.at(-1).sessionId, 'main-1')

    const removed = await call('POST', '/api/queue/action', {
      itemId: 'task-b', action: 'remove',
    })
    assert.equal(removed.status, 200)
    queue = await call('GET', '/api/queue')
    assert.deepEqual(queue.json.items.map((q) => q.itemId), ['task-a'])
    assert.deepEqual(executed, ['当前任务'])

    const next = finishCurrent()
    assert.equal(next.id, 'task-a')
    assert.match(executed.at(-1), /任务甲/)
    queue = await call('GET', '/api/queue')
    assert.deepEqual(queue.json.items, [])
  } finally {
    srv.close()
  }
})
