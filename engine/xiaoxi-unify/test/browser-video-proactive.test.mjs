import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'

// 视频理解：抽画面帧 + 声音转文字一起给模型；长期主动：陪跑/学习/陪看进提示词。

async function mount() {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-video-'))
  const tasks = []
  let seq = 0
  const prompts = []
  const schedule = {
    async list() { return { items: tasks.slice() } },
    async create(req) { const t = { id: `t${++seq}`, ...req }; tasks.push(t); return t },
    async edit(req) {
      const i = tasks.findIndex((t) => t.id === req.id)
      if (req.action === 'delete' && i >= 0) tasks.splice(i, 1)
      return { id: req.id }
    },
  }
  const plugin = {
    config: {
      prefix: '/xiaoxi', sessionId: 'sess-1', uploadDir: dir,
      maxBodyBytes: 80 * 1024 * 1024, maxUploadBytes: 64 * 1024 * 1024,
      voiceTranscribe: true, ffmpegPath: 'ffmpeg',
    },
    store: { state: { sessionId: 'sess-1', uploads: {} }, save() {} },
    auth: { isAuthed: () => true },
    ctx: {
      get: (name) => {
        if (name === 'schedule') return schedule
        if (name === 'speechController') {
          return { async transcribe() { return { text: '视频里说：今天也要加油' } } }
        }
        return null
      },
      sessionController: {
        async list() { return { items: [{ sessionId: 'sess-1', blank: false }] } },
        async state() { return { running: false } },
        async prompt(req) { prompts.push(req); return { ok: true } },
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
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body),
    })
    return { status: r.status, j: await r.json() }
  }
  return { srv, plugin, tasks, prompts, post, dir }
}

test('video: frames + transcript reach the model, no file hunting', async () => {
  const { srv, prompts, post, dir } = await mount()
  try {
    const file = join(dir, 'clip.mp4')
    execFileSync('ffmpeg', [
      '-y', '-v', 'error',
      '-f', 'lavfi', '-i', 'testsrc=duration=3:size=320x240:rate=10',
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=3',
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', file,
    ], { timeout: 60000 })
    const data = 'data:video/mp4;base64,' + readFileSync(file).toString('base64')
    const up = await post('/api/upload', { name: 'clip.mp4', mime: 'video/mp4', data })
    assert.equal(up.status, 200)
    assert.equal(up.j.attachment.kind, 'video')

    const sent = await post('/api/send', {
      text: '看看这个视频', attachments: [{ id: up.j.attachment.id }],
    })
    assert.equal(sent.status, 200)
    assert.equal(prompts.length, 1)
    const content = prompts[0].content
    const images = content.filter((c) => c.type === 'image')
    assert.ok(images.length >= 3, `expected frames, got ${images.length}`)
    assert.ok(images.every((c) => c.mediaType === 'image/jpeg' && c.data.length > 1000))
    const text = content.find((c) => c.type === 'text')?.text || ''
    assert.match(text, /视频消息/)
    assert.match(text, /抽的画面/)
    assert.match(text, /今天也要加油/)
    assert.doesNotMatch(text, /已保存在本机/)
  } finally { srv.close() }
})

test('video: unreadable file is honest, never claims watched', async () => {
  const { srv, prompts, post } = await mount()
  try {
    const data = 'data:video/mp4;base64,' + Buffer.from('not a video').toString('base64')
    const up = await post('/api/upload', { name: 'bad.mp4', mime: 'video/mp4', data })
    const sent = await post('/api/send', {
      text: '', attachments: [{ id: up.j.attachment.id }],
    })
    assert.equal(sent.status, 200)
    const text = prompts[0].content.find((c) => c.type === 'text')?.text || ''
    assert.match(text, /没能抽出画面/)
    assert.match(text, /没有真的看到/)
  } finally { srv.close() }
})

test('proactive long-term: companion/learn/watch enter prompt and status', async () => {
  const { srv, tasks, post } = await mount()
  try {
    let r = await post('/api/proactive', {
      on: true, timeZone: 'Asia/Shanghai', careLevel: 'high', dailyMax: 3,
      longTerm: true, learn: true, learnTopics: '英语、飞行模拟',
      companionWatch: true,
    })
    assert.equal(r.status, 200)
    assert.equal(r.j.proactive.longTerm, true)
    assert.equal(r.j.proactive.learn, true)
    assert.equal(r.j.proactive.learnTopics, '英语、飞行模拟')
    assert.equal(r.j.proactive.companionWatch, true)
    assert.equal(tasks.length, 3)
    const all = tasks.map((t) => t.prompt).join('\n')
    assert.match(all, /长期陪跑/)
    assert.match(all, /自主学习/)
    assert.match(all, /英语、飞行模拟/)
    assert.match(all, /来源链接/)
    assert.match(all, /不要编造/)
    assert.match(all, /陪看提建议/)
    assert.match(all, /不要声称能看屏幕/)
    assert.doesNotMatch(all, /companion-latest|DSH-Go/)
    assert.match(all, /没有摘要或摘要没写，就自然承认不知道/)
    // 早上定一小步、晚上回顾，时段提示不同
    const morning = tasks.find((t) => t.title.endsWith('早上'))
    const evening = tasks.find((t) => t.title.endsWith('晚上'))
    assert.match(morning.prompt, /今天最重要的一小步/)
    assert.match(evening.prompt, /回顾今天/)

    // 关掉学习要真重建，提示词里不再有自主学习
    r = await post('/api/proactive', { learn: false })
    assert.equal(r.j.proactive.learn, false)
    assert.doesNotMatch(tasks.map((t) => t.prompt).join('\n'), /自主学习/)
  } finally { srv.close() }
})
