import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { createRoutes } from '../lib/routes.js'

async function mount() {
  const applied = []
  const plugin = {
    config: { prefix: '/xiaoxi', uploadDir: '/tmp', cwd: '/tmp' },
    store: { state: {}, save() {} },
    auth: { isAuthed: () => true },
    attachmentIndex: new Map(),
    ctx: {
      get: (name) => name === 'permissionPresets' ? {
        catalog: () => ({ defaultPreset: 'workspace-write', options: [] }),
        setPreset: async ({ sessionId, preset }) => { applied.push({ sessionId, preset }); return { currentValue: preset } },
      } : null,
      sessionController: {
        list: async () => ({ items: [] }),
        create: async () => ({ sessionId: 's-new' }),
        projections: async () => ({ projections: { values: {} } }),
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
      res.end(JSON.stringify({ error: e.message }))
    })
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  return { srv, plugin, applied, base: `http://127.0.0.1:${srv.address().port}` }
}

test('no session: permission GET/POST saves pending preset, new session applies it', async () => {
  const { srv, plugin, applied, base } = await mount()
  try {
    const g = await (await fetch(base + '/api/permission')).json()
    assert.equal(g.ok, true)
    const p = await fetch(base + '/api/permission', {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ preset: 'danger-full-access' }),
    })
    assert.equal(p.status, 200)
    const pj = await p.json()
    assert.equal(pj.current, 'danger-full-access')
    assert.equal(pj.pending, true)
    assert.equal(plugin.store.state.pendingPermissionPreset, 'danger-full-access')
    const n = await fetch(base + '/api/session/new', {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}',
    })
    assert.equal(n.status, 200)
    assert.deepEqual(applied, [{ sessionId: 's-new', preset: 'danger-full-access' }])
    assert.equal(plugin.store.state.pendingPermissionPreset, undefined)
  } finally { srv.close() }
})
