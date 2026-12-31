import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'

async function mount() {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-moments-'))
  writeFileSync(join(dir, 'up-img'), Buffer.from([1, 2, 3]))
  let synthCalls = 0
  const plugin = {
    config: { prefix: '/xiaoxi', uploadDir: dir, cwd: dir },
    store: {
      state: {
        uploads: {
          'up-img': { id: 'up-img', name: '海.jpg', mime: 'image/jpeg', size: 3, kind: 'image', createdAt: 1 },
          'up-vid': { id: 'up-vid', name: '海.mp4', mime: 'video/mp4', size: 9, kind: 'video', createdAt: 1 },
        },
        moments: [],
        voice: {},
      },
      save() {},
    },
    auth: { isAuthed: () => true },
    ctx: {
      get(name) {
        if (name === 'textToSpeech') {
          return {
            resolve: () => ({ provider: { info: { audio: { sampleRate: 24000 } } } }),
            async *synthesize() {
              synthCalls++
              yield Buffer.alloc(24000) // 0.5s PCM
            },
          }
        }
        return null
      },
      sessionController: {
        async list() { return { items: [] } },
        async create() { return { sessionId: 'sess-m' } },
        async state() { return { running: false } },
        async prompt() { return { accepted: true } },
        async events() { return { records: [], hasMore: false } },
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
  const post = async (path, body) => {
    const r = await fetch(base + path, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
    })
    return { status: r.status, json: await r.json() }
  }
  return { plugin, srv, base, post, synth: () => synthCalls }
}

test('moment post keeps image/video attachments, rejects unknown', async () => {
  const { plugin, srv, base, post } = await mount()
  try {
    const ok = await post('/api/moment/new', {
      text: '看海',
      characterId: 'c1',
      attachments: [{ id: 'up-img' }, { id: 'up-vid' }],
    })
    assert.equal(ok.status, 200)
    assert.equal(plugin.store.state.moments.length, 1)
    assert.deepEqual(
      plugin.store.state.moments[0].attachments.map((a) => a.kind),
      ['image', 'video'],
    )
    const list = await (await fetch(base + '/api/moments?characterId=c1')).json()
    assert.equal(list.items[0].attachments.length, 2)

    const bad = await post('/api/moment/new', {
      text: 'x',
      attachments: [{ id: 'nope' }],
    })
    assert.equal(bad.status, 400)
    assert.equal(plugin.store.state.moments.length, 1)

    // 纯附件没文字也能发
    const onlyAtt = await post('/api/moment/new', {
      text: '',
      characterId: 'c1',
      attachments: [{ id: 'up-img' }],
    })
    assert.equal(onlyAtt.status, 200)
    assert.equal(plugin.store.state.moments.length, 2)
  } finally {
    srv.close()
  }
})

test('tts by message id stores voice strip and reuses it', async () => {
  const { plugin, srv, post, synth } = await mount()
  try {
    const first = await post('/api/tts', { id: 'msg-1', text: '在呢，想我啦', mode: 'deepseek' })
    assert.equal(first.status, 200)
    assert.equal(first.json.attachment.kind, 'voice')
    assert.ok(first.json.attachment.dur > 0)
    assert.equal(plugin.store.state.voiceReplies['msg-1'].id, first.json.attachment.id)

    const second = await post('/api/tts', { id: 'msg-1', text: '在呢，想我啦', mode: 'deepseek' })
    assert.equal(second.json.attachment.id, first.json.attachment.id)
    assert.equal(synth(), 1)
  } finally {
    srv.close()
  }
})
