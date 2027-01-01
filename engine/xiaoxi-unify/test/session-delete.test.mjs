/**
 * 删除聊天接口：POST /api/session/delete
 * 本体 sessionController 没有删除会话的方法，引擎侧是持久墓碑：
 * 列表过滤、绑定解除、切换/改名拒绝、落盘验读回、重复删幂等。
 */
import { createServer } from 'node:http'
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import { apply } from '../index.js'

const tmp = mkdtempSync(join(tmpdir(), 'xiaoxi-session-delete-'))
writeFileSync(join(tmp, 'pin.txt'), '1234\n')
mkdirSync(join(tmp, 'public'), { recursive: true })
writeFileSync(join(tmp, 'public', 'index.html'), '<html>ok</html>')

const now = Date.now()
let running = false
const cancelled = []
const fakeController = {
  async list() {
    return {
      items: [
        { sessionId: 'sess-del', blank: false, updatedAt: now, running, cwd: '/root/workspace', projections: { values: { title: '要删的聊天' } } },
        { sessionId: 'sess-keep', blank: false, updatedAt: now - 1000, running: false, cwd: '/root/workspace', projections: { values: { title: '留下的聊天' } } },
      ],
    }
  },
  async projections({ sessionId }) {
    return { values: { title: sessionId === 'sess-del' ? '要删的聊天' : '留下的聊天' } }
  },
  async state() { return { running, queue: [], pendingInput: [] } },
  cancel({ sessionId }) { cancelled.push(sessionId); running = false; return { accepted: true } },
  async rename({ sessionId, title }) { return { sessionId, title } },
  async create() { return { sessionId: 'sess-new' } },
}

const routeMap = new Map()
const fakeCtx = {
  inject(_deps, cb) { cb(fakeCtx) },
  effect(fn) { return fn() },
  on() { return () => {} },
  get() { return undefined },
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
  pinFile: join(tmp, 'pin.txt'),
  stateFile: join(tmp, 'state.json'),
  uploadDir: join(tmp, 'uploads'),
})

const server = createServer((req, res) => {
  const route = routeMap.get(`exact:${new URL(req.url, 'http://x').pathname}`)
  if (!route) { res.writeHead(404); res.end('no route'); return }
  Promise.resolve(route.handler(req, res)).catch((e) => { res.writeHead(500); res.end(String(e)) })
})
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
const base = `http://127.0.0.1:${server.address().port}`

try {
  // 未登录不能删
  let res = await fetch(`${base}/api/session/delete`, {
    method: 'POST', body: JSON.stringify({ sessionId: 'sess-del' }),
  })
  assert.equal(res.status, 401)

  res = await fetch(`${base}/api/login`, { method: 'POST', body: JSON.stringify({ pin: '1234' }) })
  assert.equal(res.status, 200)
  const auth = { cookie: res.headers.get('set-cookie').split(';')[0], 'content-type': 'application/json' }
  const post = (path, body) => fetch(`${base}${path}`, { method: 'POST', headers: auth, body: JSON.stringify(body) })

  // 先绑定到要删的聊天，并标成正在回复：删除应先停下它
  res = await post('/api/session', { sessionId: 'sess-del', characterId: 'char-1' })
  assert.equal(res.status, 200)
  running = true

  res = await post('/api/session/delete', { sessionId: 'sess-del', characterId: 'char-1' })
  assert.equal(res.status, 200)
  const deleted = await res.json()
  assert.equal(deleted.ok, true)
  assert.equal(deleted.deleted, true)
  assert.equal(deleted.alreadyDeleted, false)
  assert.equal(deleted.cancelled, true)
  assert.deepEqual(cancelled, ['sess-del'])
  assert.equal(deleted.bound, '', '绑定已解除，不留空引用')

  // 落盘验读回：墓碑在、绑定清掉、角色归属清掉
  const state = JSON.parse(readFileSync(join(tmp, 'state.json'), 'utf8'))
  assert.deepEqual(state.deletedSessionIds, ['sess-del'])
  assert.equal(state.sessionId, '')
  assert.equal(state.sessionCharacters?.['sess-del'], undefined)

  // 列表不再出现，绑定自动落到剩下的聊天
  res = await fetch(`${base}/api/sessions`, { headers: auth })
  const sessions = await res.json()
  assert.deepEqual(sessions.items.map((i) => i.sessionId), ['sess-keep'])
  assert.equal(sessions.bound, 'sess-keep')

  // 切回去/改名都被拒绝，不复活
  res = await post('/api/session', { sessionId: 'sess-del' })
  assert.equal(res.status, 410)
  res = await post('/api/session/rename', { sessionId: 'sess-del', title: '复活' })
  assert.equal(res.status, 410)

  // 重复删幂等（离线补删靠它），不合法 id 报错
  res = await post('/api/session/delete', { sessionId: 'sess-del' })
  assert.equal(res.status, 200)
  assert.equal((await res.json()).alreadyDeleted, true)
  res = await post('/api/session/delete', { sessionId: '../etc' })
  assert.equal(res.status, 400)
  res = await post('/api/session/delete', {})
  assert.equal(res.status, 400)

  console.log('session-delete: all assertions passed')
} finally {
  server.close()
  rmSync(tmp, { recursive: true, force: true })
}
