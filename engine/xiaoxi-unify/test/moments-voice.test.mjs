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

test('moment delete/edit/comment-delete with character isolation', async () => {
  const { plugin, srv, base, post } = await mount()
  try {
    plugin.store.state.moments = [
      { id: 'm-mine', text: '我发的', time: 1, by: 'me', characterId: 'c1',
        comments: [{ id: 'mc-1', text: '好看', time: 2, by: 'user' },
                   { text: '旧评论', time: 3, by: 'xi' }] },
      { id: 'm-xi', text: '角色发的', time: 4, characterId: 'c1', comments: [] },
      { id: 'm-other', text: '别的角色', time: 5, by: 'me', characterId: 'c2', comments: [] },
    ]
    // 改自己的
    const edited = await post('/api/moment/edit', { id: 'm-mine', text: '改好了', characterId: 'c1' })
    assert.equal(edited.status, 200)
    assert.equal(plugin.store.state.moments[0].text, '改好了')
    assert.ok(plugin.store.state.moments[0].editedAt > 0)
    // 改角色的拒绝；改成空拒绝
    assert.equal((await post('/api/moment/edit', { id: 'm-xi', text: 'x', characterId: 'c1' })).status, 403)
    assert.equal((await post('/api/moment/edit', { id: 'm-mine', text: ' ', characterId: 'c1' })).status, 400)
    // 删评论：按 id、按旧评论时间+原文
    const delC = await post('/api/moment/comment/delete', { id: 'm-mine', characterId: 'c1', commentId: 'mc-1' })
    assert.equal(delC.status, 200)
    assert.equal(plugin.store.state.moments[0].comments.length, 1)
    const delOld = await post('/api/moment/comment/delete', { id: 'm-mine', characterId: 'c1', commentTime: 3, commentText: '旧评论' })
    assert.equal(delOld.status, 200)
    assert.equal(plugin.store.state.moments[0].comments.length, 0)
    assert.equal((await post('/api/moment/comment/delete', { id: 'm-mine', characterId: 'c1', commentId: 'nope' })).status, 404)
    // 串角色删不掉（当不存在，且不真删）
    const cross = await post('/api/moment/delete', { id: 'm-other', characterId: 'c1' })
    assert.equal(cross.json.alreadyGone, true)
    assert.ok(plugin.store.state.moments.some((m) => m.id === 'm-other'))
    // 真删 + 重删不报错
    assert.equal((await post('/api/moment/delete', { id: 'm-mine', characterId: 'c1' })).status, 200)
    assert.ok(!plugin.store.state.moments.some((m) => m.id === 'm-mine'))
    const again = await post('/api/moment/delete', { id: 'm-mine', characterId: 'c1' })
    assert.equal(again.status, 200)
    assert.equal(again.json.alreadyGone, true)
    const list = await (await fetch(base + '/api/moments?characterId=c1')).json()
    assert.deepEqual(list.items.map((m) => m.id), ['m-xi'])
  } finally {
    srv.close()
  }
})

test('overlong moment/edit/comment rejected, not silently truncated', async () => {
  const { plugin, srv, post } = await mount()
  try {
    plugin.store.state.moments = [
      { id: 'm-mine', text: '原文', time: 1, by: 'me', characterId: 'c1', comments: [] },
    ]
    const longPost = await post('/api/moment/new', {
      text: '长'.repeat(501), characterId: 'c1',
    })
    assert.equal(longPost.status, 400)
    assert.match(longPost.json.error, /500/)
    assert.equal(plugin.store.state.moments.length, 1)

    const longEdit = await post('/api/moment/edit', {
      id: 'm-mine', text: '长'.repeat(501), characterId: 'c1',
    })
    assert.equal(longEdit.status, 400)
    assert.equal(plugin.store.state.moments[0].text, '原文')

    const longComment = await post('/api/moment/comment', {
      id: 'm-mine', text: '长'.repeat(201), characterId: 'c1',
    })
    assert.equal(longComment.status, 400)
    assert.match(longComment.json.error, /200/)
    assert.equal(plugin.store.state.moments[0].comments.length, 0)
  } finally {
    srv.close()
  }
})
