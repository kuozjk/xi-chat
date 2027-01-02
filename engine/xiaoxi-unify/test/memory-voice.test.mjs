import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'

// 回归：真机两条——
// 1. 语音「没听清：音频转码失败」：手机录的本就是 16k 单声道 WAV，
//    旧实现却一律调 rootfs 里不存在的 ffmpeg。
// 2. 记忆「已连接但没拉到」共 0 条：旧实现写死一个工作区文件名，
//    文件不存在/工作区不同就 500，重试永远没用。

function makeWav({ sampleRate = 16000, channels = 1, seconds = 0.25, freq = 440 } = {}) {
  const frames = Math.floor(sampleRate * seconds)
  const data = Buffer.alloc(frames * channels * 2)
  for (let i = 0; i < frames; i++) {
    const v = Math.round(Math.sin((2 * Math.PI * freq * i) / sampleRate) * 12000)
    for (let c = 0; c < channels; c++) data.writeInt16LE(v, (i * channels + c) * 2)
  }
  const header = Buffer.alloc(44)
  header.write('RIFF', 0)
  header.writeUInt32LE(36 + data.length, 4)
  header.write('WAVE', 8)
  header.write('fmt ', 12)
  header.writeUInt32LE(16, 16)
  header.writeUInt16LE(1, 20)
  header.writeUInt16LE(channels, 22)
  header.writeUInt32LE(sampleRate, 24)
  header.writeUInt32LE(sampleRate * channels * 2, 28)
  header.writeUInt16LE(channels * 2, 32)
  header.writeUInt16LE(16, 34)
  header.write('data', 36)
  header.writeUInt32LE(data.length, 40)
  return Buffer.concat([header, data])
}

async function mount({ speech = true } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-memvoice-'))
  const memoryDir = join(dir, 'fish-memory')
  const transcribed = []
  const plugin = {
    config: {
      prefix: '/xiaoxi', sessionId: 'sess-1', uploadDir: join(dir, 'uploads'),
      memoryDir,
      maxBodyBytes: 80 * 1024 * 1024, maxUploadBytes: 64 * 1024 * 1024,
      voiceTranscribe: true,
      // 模拟手机 rootfs：根本没有 ffmpeg
      ffmpegPath: join(dir, 'no-such-ffmpeg'),
    },
    store: { state: { sessionId: 'sess-1', uploads: {}, voice: {} }, save() {} },
    auth: { isAuthed: () => true },
    ctx: {
      get: (name) => {
        if (name === 'speechController' && speech) {
          return {
            async transcribe({ audioBase64 }) {
              const wav = Buffer.from(audioBase64, 'base64')
              transcribed.push(wav)
              return { text: '听清了' }
            },
          }
        }
        return null
      },
      sessionController: {
        async list() { return { items: [{ sessionId: 'sess-1', blank: false }] } },
        async state() { return { running: false } },
      },
    },
    attachmentIndex: new Map(),
  }
  const routes = createRoutes(plugin)
  const srv = createServer((req, res) => {
    const url = new URL(req.url, 'http://x')
    const route = routes.find((r) => r.kind === 'exact' && r.path === url.pathname)
    if (!route) { res.writeHead(404); res.end('{}'); return }
    Promise.resolve(route.handler(req, res)).catch((e) => {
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
  return { srv, plugin, dir, memoryDir, transcribed, call }
}

test('asr: phone WAV (16k mono) transcribes without ffmpeg', async () => {
  const { srv, call, transcribed } = await mount()
  try {
    const wav = makeWav()
    const { status, j } = await call('POST', '/api/asr', {
      data: `data:audio/wav;base64,${wav.toString('base64')}`,
    })
    assert.equal(status, 200, JSON.stringify(j))
    assert.equal(j.text, '听清了')
    assert.equal(transcribed.length, 1)
    // 送进识别服务的仍是 16k 单声道 WAV
    assert.equal(transcribed[0].readUInt32LE(24), 16000)
    assert.equal(transcribed[0].readUInt16LE(22), 1)
  } finally { srv.close() }
})

test('asr: stereo 44.1k WAV is downmixed/resampled in pure JS', async () => {
  const { srv, call, transcribed } = await mount()
  try {
    const wav = makeWav({ sampleRate: 44100, channels: 2, seconds: 0.5 })
    const { status, j } = await call('POST', '/api/asr', {
      data: `data:audio/wav;base64,${wav.toString('base64')}`,
    })
    assert.equal(status, 200, JSON.stringify(j))
    const out = transcribed[0]
    assert.equal(out.readUInt32LE(24), 16000)
    assert.equal(out.readUInt16LE(22), 1)
    // 0.5 秒 → 约 8000 帧 * 2 字节 + 44 头
    assert.ok(Math.abs(out.length - (44 + 16000)) < 100, `len=${out.length}`)
  } finally { srv.close() }
})

test('asr: webm without ffmpeg says which step and what to do next', async () => {
  const { srv, call } = await mount()
  try {
    const { status, j } = await call('POST', '/api/asr', {
      data: `data:audio/webm;base64,${Buffer.from('not really webm').toString('base64')}`,
    })
    assert.equal(status, 503)
    assert.match(j.error, /没装转码工具/)
    assert.match(j.error, /自定义识别服务|打字/)
    assert.doesNotMatch(j.error, /^音频转码失败$/)
  } finally { srv.close() }
})

test('asr: broken wav and missing speech service get distinct next steps', async () => {
  const a = await mount()
  try {
    const { status, j } = await a.call('POST', '/api/asr', {
      data: `data:audio/wav;base64,${Buffer.from('RIFFxxxx').toString('base64')}`,
    })
    assert.equal(status, 400)
    assert.match(j.error, /不完整|重新录/)
  } finally { a.srv.close() }

  const b = await mount({ speech: false })
  try {
    const wav = makeWav()
    const { status, j } = await b.call('POST', '/api/asr', {
      data: `data:audio/wav;base64,${wav.toString('base64')}`,
    })
    assert.equal(status, 503)
    assert.match(j.error, /识别插件还没启用/)
    assert.match(j.error, /自定义识别|打字/)
  } finally { b.srv.close() }
})

test('memory: no file yet is a true empty list, not a 500', async () => {
  const { srv, call } = await mount()
  try {
    const { status, j } = await call('GET', '/api/memory')
    assert.equal(status, 200, JSON.stringify(j))
    assert.deepEqual(j.items, [])
    assert.equal(j.total, 0)
  } finally { srv.close() }
})

test('memory: other-workspace file is found, characterId survives', async () => {
  const { srv, call, memoryDir } = await mount()
  try {
    mkdirSync(memoryDir, { recursive: true })
    // 工作区不是 /root/workspace 时的文件名，旧实现永远读不到
    writeFileSync(join(memoryDir, 'ws_--root--.json'), JSON.stringify({
      memories: [
        { id: 'm1', text: '喜欢热美式', at: '2026-12-30T10:00:00Z', characterId: 'xi', tags: [] },
        { id: 'm2', text: '别的角色的', at: '2026-12-31T10:00:00Z', characterId: 'other', tags: [] },
      ],
    }))
    writeFileSync(join(memoryDir, 'ws_--root-workspace--.json'), JSON.stringify({
      memories: [
        { id: 'm1', text: '喜欢热美式', at: '2026-12-30T10:00:00Z', characterId: 'xi', tags: [] },
        { id: 'm3', text: '下周三化学考试', at: '2027-01-01T08:00:00Z', tags: [] },
      ],
    }))
    const { status, j } = await call('GET', '/api/memory')
    assert.equal(status, 200, JSON.stringify(j))
    assert.equal(j.total, 3) // m1 去重
    assert.equal(j.items.find((e) => e.id === 'm2').characterId, 'other')
    assert.equal(j.items[0].id, 'm3') // 时间倒序
  } finally { srv.close() }
})

test('memory: corrupt file errors honestly and is not overwritten by add', async () => {
  const { srv, call, memoryDir } = await mount()
  try {
    mkdirSync(memoryDir, { recursive: true })
    const file = join(memoryDir, 'ws_--root-workspace--.json')
    writeFileSync(file, '{broken json')
    const got = await call('GET', '/api/memory')
    assert.equal(got.status, 500)
    assert.match(got.j.error, /坏了/)
    const added = await call('POST', '/api/memory/add', { text: '新记忆' })
    assert.equal(added.status, 500)
    assert.equal(readFileSync(file, 'utf8'), '{broken json')
  } finally { srv.close() }
})

test('memory: add creates dir/file, delete finds it, re-delete converges', async () => {
  const { srv, call, memoryDir } = await mount()
  try {
    const added = await call('POST', '/api/memory/add', { text: '记住这件事', characterId: 'xi' })
    assert.equal(added.status, 200, JSON.stringify(added.j))
    assert.ok(existsSync(join(memoryDir, 'ws_--root-workspace--.json')))
    const got = await call('GET', '/api/memory')
    assert.equal(got.j.total, 1)
    assert.equal(got.j.items[0].characterId, 'xi')

    const del = await call('POST', '/api/memory/delete', { id: added.j.id })
    assert.equal(del.status, 200)
    assert.equal((await call('GET', '/api/memory')).j.total, 0)
    // 再删同一条：目标状态已达成，回成功让客户端清补删待办
    const again = await call('POST', '/api/memory/delete', { id: added.j.id })
    assert.equal(again.status, 200)
    assert.equal(again.j.alreadyGone, true)
  } finally { srv.close() }
})

test('memory: clear empties every workspace file', async () => {
  const { srv, call, memoryDir } = await mount()
  try {
    mkdirSync(memoryDir, { recursive: true })
    writeFileSync(join(memoryDir, 'ws_--root--.json'),
      JSON.stringify({ memories: [{ id: 'a', text: '一' }] }))
    writeFileSync(join(memoryDir, 'ws_--root-workspace--.json'),
      JSON.stringify({ memories: [{ id: 'b', text: '二' }, { id: 'c', text: '三' }] }))
    const { status, j } = await call('POST', '/api/memory/clear', {})
    assert.equal(status, 200)
    assert.equal(j.cleared, 3)
    assert.equal((await call('GET', '/api/memory')).j.total, 0)
  } finally { srv.close() }
})
