import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { probeBreeze, createRoutes } from '../lib/routes.js'

// 新鲜安装种子默认填了 ttsUrl=127.0.0.1:9882，但 Breeze 服务不一定在跑。
// 探活必须真连：连不上就报不可用，不能只看「填没填」假报可用。

async function deadPort() {
  const srv = createServer()
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  const { port } = srv.address()
  await new Promise((r) => srv.close(r))
  return port
}

async function liveBreeze() {
  const methods = []
  const srv = createServer((req, res) => {
    methods.push(req.method)
    // 真 Breeze 只收 POST /tts 合成；GET 探活回 405 也算服务在听
    res.writeHead(req.method === 'POST' ? 200 : 405, { 'content-type': 'text/plain' })
    res.end(req.method === 'POST' ? 'wav' : 'method not allowed')
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  return { srv, methods, url: `http://127.0.0.1:${srv.address().port}/tts` }
}

test('probeBreeze: unconfigured', async () => {
  assert.deepEqual(await probeBreeze(''), { configured: false, available: false, status: 'unconfigured' })
  assert.equal((await probeBreeze('  ')).available, false)
})

test('probeBreeze: seed url but no service -> unavailable', async () => {
  const port = await deadPort()
  const r = await probeBreeze(`http://127.0.0.1:${port}/tts`, { timeoutMs: 800 })
  assert.equal(r.configured, true)
  assert.equal(r.available, false)
  assert.equal(r.status, 'unreachable')
})

test('probeBreeze: service listening -> available, GET only (no synthesis)', async () => {
  const { srv, methods, url } = await liveBreeze()
  try {
    const r = await probeBreeze(url, { timeoutMs: 800 })
    assert.equal(r.available, true)
    assert.equal(r.status, 'available')
    assert.deepEqual(methods, ['GET'])
  } finally {
    srv.close()
  }
})

test('probeBreeze: hanging service times out -> unavailable', async () => {
  const srv = createServer(() => { /* never reply */ })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  try {
    const r = await probeBreeze(`http://127.0.0.1:${srv.address().port}/tts`, { timeoutMs: 200 })
    assert.equal(r.available, false)
    assert.equal(r.status, 'unreachable')
  } finally {
    srv.closeAllConnections?.()
    srv.close()
  }
})

async function mountVoice(ttsUrl) {
  const plugin = {
    config: { prefix: '/xiaoxi', uploadDir: '/tmp', ttsProbeTimeoutMs: 800 },
    store: { state: ttsUrl ? { voice: { tts: { provider: 'breeze', baseURL: ttsUrl } } } : {}, save() {} },
    auth: { isAuthed: () => true },
    ctx: { get: () => null },
    attachmentIndex: new Map(),
  }
  const routes = createRoutes(plugin)
  const srv = createServer((req, res) => {
    const url = new URL(req.url, 'http://x')
    const route = routes.find((r) => r.kind === 'exact' && r.path === url.pathname)
    if (!route) { res.writeHead(404); res.end('{}'); return }
    route.handler(req, res, url)
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  return { srv, base: `http://127.0.0.1:${srv.address().port}` }
}

test('GET /api/voice: user-added breeze unreachable -> not available', async () => {
  const port = await deadPort()
  const { srv, base } = await mountVoice(`http://127.0.0.1:${port}/tts`)
  try {
    const j = await (await fetch(base + '/api/voice')).json()
    assert.equal(j.breezeConfigured, true)
    assert.equal(j.breezeAvailable, false)
    assert.equal(j.breezeStatus, 'unreachable')
    // 测连接也不能假报「可以用」
    const t = await fetch(base + '/api/voice/test', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'tts', provider: 'breeze' }),
    })
    assert.equal(t.status, 503)
  } finally {
    srv.close()
  }
})

test('GET /api/voice: user-added breeze up -> available', async () => {
  const breeze = await liveBreeze()
  const { srv, base } = await mountVoice(breeze.url)
  try {
    const j = await (await fetch(base + '/api/voice')).json()
    assert.equal(j.breezeAvailable, true)
    assert.equal(j.breezeStatus, 'available')
    const t = await fetch(base + '/api/voice/test', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'tts', provider: 'breeze' }),
    })
    assert.equal(t.status, 200)
  } finally {
    srv.close()
    breeze.srv.close()
  }
})

test('GET /api/voice: generic default has no preset breeze', async () => {
  const { srv, base } = await mountVoice('')
  try {
    const j = await (await fetch(base + '/api/voice')).json()
    assert.equal(j.breezeConfigured, false)
    assert.equal(j.breezeAvailable, false)
    assert.equal(j.breezeStatus, 'unconfigured')
  } finally {
    srv.close()
  }
})

// 自定义服务测连接必须真发：/models 通但模型错时不能假报连上
test('POST /api/voice/test openai tts: really synthesizes', async () => {
  const hits = []
  const up = createServer((req, res) => {
    hits.push(req.method + ' ' + req.url)
    let body = ''
    req.on('data', (c) => { body += c })
    req.on('end', () => {
      if (req.url === '/v1/audio/speech') {
        const j = JSON.parse(body || '{}')
        if (j.model !== 'good-tts') { res.writeHead(404); res.end('model not found'); return }
        res.writeHead(200, { 'content-type': 'audio/mpeg' })
        res.end(Buffer.alloc(500, 1))
        return
      }
      res.writeHead(200, { 'content-type': 'application/json' }); res.end('{"data":[]}')
    })
  })
  await new Promise((r) => up.listen(0, '127.0.0.1', r))
  const { srv, base } = await mountVoice('')
  try {
    const upBase = `http://127.0.0.1:${up.address().port}/v1`
    const bad = await fetch(base + '/api/voice/test', {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'tts', provider: 'openai', baseURL: upBase, model: 'wrong', voice: 'alloy', apiKey: 'k' }),
    })
    assert.equal(bad.status, 400)
    const good = await fetch(base + '/api/voice/test', {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'tts', provider: 'openai', baseURL: upBase, model: 'good-tts', voice: 'alloy', apiKey: 'k' }),
    })
    assert.equal(good.status, 200)
    assert.ok(hits.every((h) => h === 'POST /v1/audio/speech'), hits.join(','))
  } finally { srv.close(); up.close() }
})

test('POST /api/voice/test openai asr: really transcribes a tiny wav', async () => {
  const hits = []
  const up = createServer((req, res) => {
    hits.push(req.method + ' ' + req.url)
    const chunks = []
    req.on('data', (c) => chunks.push(c))
    req.on('end', () => {
      const body = Buffer.concat(chunks)
      assert.ok(body.includes(Buffer.from('RIFF')), 'must send a real wav')
      assert.ok(body.includes(Buffer.from('whisper-1')), 'must send the model')
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end('{"text":""}')
    })
  })
  await new Promise((r) => up.listen(0, '127.0.0.1', r))
  const { srv, base } = await mountVoice('')
  try {
    const t = await fetch(base + '/api/voice/test', {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ kind: 'asr', provider: 'openai', baseURL: `http://127.0.0.1:${up.address().port}/v1`, model: 'whisper-1', apiKey: 'k' }),
    })
    assert.equal(t.status, 200)
    assert.deepEqual(hits, ['POST /v1/audio/transcriptions'])
  } finally { srv.close(); up.close() }
})
