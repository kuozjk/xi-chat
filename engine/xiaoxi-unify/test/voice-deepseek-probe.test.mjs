import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'

// 回归（2027-01-02 真机）：DeepSeek 账号已登、官方钥匙已填，
// 点 DeepSeek 声音仍报「朗读还没启用（先登录或填钥匙）」。
// 真因：官方钥匙存 DEEPSEEK_API_KEY、账号走 deepseekAccount，
// 朗读/识别走引擎插件 textToSpeech/speechController，三者脱节；
// 旧探测只看语音服务在不在，还把缺插件误报成没填钥匙。

async function mount({ creds = {}, account = null, tts = null, speech = null } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-dsvoice-'))
  const plugin = {
    config: {
      prefix: '/xiaoxi', sessionId: 'sess-1', uploadDir: join(dir, 'uploads'),
      maxBodyBytes: 80 * 1024 * 1024, maxUploadBytes: 64 * 1024 * 1024,
      voiceTranscribe: true, ffmpegPath: join(dir, 'no-ffmpeg'),
    },
    store: { state: { sessionId: 'sess-1', uploads: {}, voice: {} }, save() {} },
    auth: { isAuthed: () => true },
    ctx: {
      get: (name) => {
        if (name === 'credentials') {
          return {
            async describe(ref) {
              return creds[ref]
                ? { configured: true, masked: 'sk-…1234' }
                : { configured: false, masked: '' }
            },
            async resolve(ref) {
              return creds[ref] ? { value: creds[ref] } : null
            },
          }
        }
        if (name === 'deepseekAccount' && account) {
          return { async getState() { return { status: account } } }
        }
        if (name === 'textToSpeech') return tts
        if (name === 'speechController') return speech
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
  return { srv, call }
}

test('key+login recognized, missing plugin named as true cause (tts)', async () => {
  const { srv, call } = await mount({
    creds: { DEEPSEEK_API_KEY: 'sk-test' },
    account: 'credential-stored',
  })
  try {
    const { status, j } = await call('POST', '/api/voice/test',
      { kind: 'tts', provider: 'deepseek' })
    assert.equal(status, 503)
    assert.equal(j.reason, 'voice-plugin-missing')
    assert.equal(j.keyConfigured, true)
    assert.equal(j.accountSignedIn, true)
    assert.equal(j.serviceAvailable, false)
    assert.match(j.error, /账号已登录、钥匙也已填/)
    assert.match(j.error, /朗读插件还没启用/)
    assert.match(j.error, /不是你没填钥匙/)
    // 配置接口同样认官方钥匙/登录，不再只认语音专用钥匙
    const cfg = await call('GET', '/api/voice')
    assert.equal(cfg.status, 200)
    assert.equal(cfg.j.deepseek.keyConfigured, true)
    assert.equal(cfg.j.deepseek.accountSignedIn, true)
    assert.equal(cfg.j.deepseek.ttsAvailable, false)
  } finally { srv.close() }
})

test('voice-only key recognized; no key/no login says both missing (asr)', async () => {
  const a = await mount({ creds: { XIAOXI_VOICE_ASR_KEY: 'sk-voice' } })
  try {
    const { status, j } = await a.call('POST', '/api/voice/test',
      { kind: 'asr', provider: 'deepseek' })
    assert.equal(status, 503)
    assert.equal(j.keyConfigured, true)
    assert.equal(j.accountSignedIn, false)
    assert.match(j.error, /钥匙已填/)
    assert.match(j.error, /识别插件还没启用/)
  } finally { a.srv.close() }

  const b = await mount()
  try {
    const { status, j } = await b.call('POST', '/api/voice/test',
      { kind: 'tts', provider: 'deepseek' })
    assert.equal(status, 503)
    assert.equal(j.keyConfigured, false)
    assert.equal(j.accountSignedIn, false)
    assert.match(j.error, /没查到 DeepSeek 钥匙或账号登录/)
  } finally { b.srv.close() }
})

test('service present but unusable does not fake ok; usable passes', async () => {
  const bad = await mount({
    creds: { DEEPSEEK_API_KEY: 'sk-test' },
    tts: {
      resolve() { throw new Error('no provider') },
      async *synthesize() {},
    },
  })
  try {
    const { status, j } = await bad.call('POST', '/api/voice/test',
      { kind: 'tts', provider: 'deepseek' })
    assert.equal(status, 503)
    assert.equal(j.reason, 'voice-service-unusable')
    assert.match(j.error, /合成不了/)
  } finally { bad.srv.close() }

  const good = await mount({
    account: 'signed-in',
    tts: {
      resolve({ text }) { return { text, provider: { info: { audio: { sampleRate: 24000 } } } } },
      async *synthesize() { yield Buffer.alloc(480) },
    },
    speech: { async transcribe() { return { text: '好' } } },
  })
  try {
    const t = await good.call('POST', '/api/voice/test',
      { kind: 'tts', provider: 'deepseek' })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.equal(t.j.serviceAvailable, true)
    assert.equal(t.j.accountSignedIn, true)
    const a = await good.call('POST', '/api/voice/test',
      { kind: 'asr', provider: 'deepseek' })
    assert.equal(a.status, 200, JSON.stringify(a.j))
  } finally { good.srv.close() }
})

test('tts synthesize missing plugin also names key/login truth', async () => {
  const { srv, call } = await mount({
    creds: { DEEPSEEK_API_KEY: 'sk-test' },
  })
  try {
    const { status, j } = await call('POST', '/api/tts',
      { text: '你好', mode: 'deepseek' })
    assert.equal(status, 503)
    assert.match(j.error, /钥匙已填/)
    assert.match(j.error, /朗读插件还没启用/)
    assert.doesNotMatch(j.error, /web profile|TTS 插件/)
  } finally { srv.close() }
})
