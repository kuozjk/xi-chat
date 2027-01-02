import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes, breezeTtsBody, breezeRequest, isBreezeOfficial, BREEZE_OFFICIAL_BASE, attachVoiceProposal, resolveVoicePreset, VOICE_PRESET_DEFAULTS } from '../lib/routes.js'

// 回归（2027-01-02 用户反馈）：自定义声音（如 Breeze）只能填钥匙，
// 没处调音色。真因三层：①App 里 Breeze 时音色/模型字段被藏起来；
// ②引擎 Breeze 合成请求只发 {text}，存了音色 ID 也不传；
// ③Breeze「试试」只探活不合成，音色 ID 写错也假报能用。
// 本测试钉住：保存回读、音色 ID/模型真传到上游请求、试听真合成回附件、
// 没填音色时请求体和旧版一致、角色提议标记只提议不自动改。

async function fakeUpstream() {
  const seen = []
  const srv = createServer((req, res) => {
    let raw = ''
    req.on('data', (c) => { raw += c })
    req.on('end', () => {
      let body = null
      try { body = JSON.parse(raw) } catch { /* ignore */ }
      seen.push({ method: req.method, url: req.url, auth: req.headers.authorization || '', body })
      res.writeHead(200, { 'content-type': 'audio/wav' })
      res.end(Buffer.alloc(400, 7))
    })
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  return { srv, seen, base: `http://127.0.0.1:${srv.address().port}` }
}

async function mount() {
  const dir = mkdtempSync(join(tmpdir(), 'xicore-customvoice-'))
  const creds = {}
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
            async set(ref, value) { creds[ref] = value },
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
  return { srv, call, plugin }
}

test('breezeTtsBody: voice/model only when filled', () => {
  assert.deepEqual(breezeTtsBody('你好', '', ''), { text: '你好' })
  assert.deepEqual(breezeTtsBody('你好', 'v-1', ''),
    { text: '你好', voice: 'v-1', voice_id: 'v-1' })
  assert.deepEqual(breezeTtsBody('你好', 'v-1', 'm-2'),
    { text: '你好', voice: 'v-1', voice_id: 'v-1', model: 'm-2' })
})

test('breeze save readback + tts really sends voice id/model upstream', async () => {
  const up = await fakeUpstream()
  const { srv, call } = await mount()
  try {
    const save = await call('POST', '/api/voice/save', {
      kind: 'tts', provider: 'breeze', baseURL: up.base + '/tts',
      model: 'breeze-model-x', voice: 'voice-id-abc', apiKey: 'sk-breeze',
    })
    assert.equal(save.status, 200, JSON.stringify(save.j))
    const cfg = await call('GET', '/api/voice')
    assert.equal(cfg.j.tts.provider, 'breeze')
    assert.equal(cfg.j.tts.voice, 'voice-id-abc', '保存后读回音色 ID')
    assert.equal(cfg.j.tts.model, 'breeze-model-x', '保存后读回模型')
    assert.equal(cfg.j.tts.keyConfigured, true)

    const tts = await call('POST', '/api/tts', { text: '你好呀', mode: 'breeze' })
    assert.equal(tts.status, 200, JSON.stringify(tts.j))
    assert.ok(tts.j.attachment?.id)
    const sent = up.seen.at(-1)
    assert.equal(sent.body.text, '你好呀')
    assert.equal(sent.body.voice, 'voice-id-abc', '音色 ID 真传到请求')
    assert.equal(sent.body.voice_id, 'voice-id-abc')
    assert.equal(sent.body.model, 'breeze-model-x', '模型真传到请求')
    assert.equal(sent.auth, 'Bearer sk-breeze')
  } finally { srv.close(); up.srv.close() }
})

test('breeze without voice id keeps old {text} body', async () => {
  const up = await fakeUpstream()
  const { srv, call } = await mount()
  try {
    await call('POST', '/api/voice/save', {
      kind: 'tts', provider: 'breeze', baseURL: up.base + '/tts',
      model: '', voice: '', apiKey: '',
    })
    const tts = await call('POST', '/api/tts', { text: '旧服务', mode: 'breeze' })
    assert.equal(tts.status, 200, JSON.stringify(tts.j))
    assert.deepEqual(up.seen.at(-1).body, { text: '旧服务' })
  } finally { srv.close(); up.srv.close() }
})

test('breeze voice test really synthesizes with unsaved voice id, returns attachment', async () => {
  const up = await fakeUpstream()
  const { srv, call } = await mount()
  try {
    const t = await call('POST', '/api/voice/test', {
      kind: 'tts', provider: 'breeze', baseURL: up.base + '/tts',
      model: 'm-9', voice: 'try-voice-1', apiKey: 'sk-try',
    })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.ok(t.j.attachment?.id, '试听回音频附件给 App 播放')
    const sent = up.seen.at(-1)
    assert.equal(sent.method, 'POST', '真合成不是只探活')
    assert.equal(sent.body.voice_id, 'try-voice-1')
    assert.equal(sent.body.model, 'm-9')
    assert.equal(sent.auth, 'Bearer sk-try')
  } finally { srv.close(); up.srv.close() }
})

test('openai save readback + test sends voice and returns attachment', async () => {
  const up = await fakeUpstream()
  const { srv, call } = await mount()
  try {
    await call('POST', '/api/voice/save', {
      kind: 'tts', provider: 'openai', baseURL: up.base + '/v1',
      model: 'tts-1', voice: 'nova', apiKey: 'sk-oai',
    })
    const cfg = await call('GET', '/api/voice')
    assert.equal(cfg.j.tts.voice, 'nova')
    assert.equal(cfg.j.tts.model, 'tts-1')
    const t = await call('POST', '/api/voice/test', {
      kind: 'tts', provider: 'openai', baseURL: up.base + '/v1',
      model: 'tts-1', voice: 'shimmer', apiKey: '',
    })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.ok(t.j.attachment?.id)
    assert.equal(up.seen.at(-1).url, '/v1/audio/speech')
    assert.equal(up.seen.at(-1).body.voice, 'shimmer')
  } finally { srv.close(); up.srv.close() }
})

test('role voice marker becomes proposal only, text stripped', () => {
  const msg = { role: 'assistant', text: '好，就用这个声音。\n[[xi-voice:voice-id-abc|model-x]]' }
  assert.equal(attachVoiceProposal({}, msg), true)
  assert.deepEqual(msg.voiceProposal, { voice: 'voice-id-abc', model: 'model-x' })
  assert.equal(msg.text, '好，就用这个声音。')
  const plain = { role: 'assistant', text: '普通回复' }
  assert.equal(attachVoiceProposal({}, plain), false)
  assert.equal(plain.voiceProposal, undefined)
  const user = { role: 'user', text: '[[xi-voice:x]]' }
  assert.equal(attachVoiceProposal({}, user), false, '用户消息里的标记不算提议')
})

// 2027-01-02 追加：Breeze 改官方地址自动填好，用户只填钥匙+音色编号。
// 官方接口（docs.breezeblue.ai）：POST /v1/text-to-speech/{voice_id}，
// 钥匙放 xi-api-key 头，模型字段 model_id；自备地址保持旧格式不变。
test('breezeRequest: official base builds official endpoint + xi-api-key', () => {
  assert.equal(BREEZE_OFFICIAL_BASE, 'https://api.breeze.blue')
  assert.equal(isBreezeOfficial('https://api.breeze.blue'), true)
  assert.equal(isBreezeOfficial('https://api.breeze.blue/v1'), true)
  assert.equal(isBreezeOfficial('http://127.0.0.1:9/tts'), false)
  const r = breezeRequest(BREEZE_OFFICIAL_BASE,
    { text: '你好', voice: 'voc_abc123', model: '', key: 'brz_test' })
  assert.equal(r.url, 'https://api.breeze.blue/v1/text-to-speech/voc_abc123?output_format=mp3')
  assert.equal(r.headers['xi-api-key'], 'brz_test')
  assert.equal(r.headers.Authorization, undefined)
  assert.deepEqual(r.body, { text: '你好' })
  const r2 = breezeRequest('https://api.breeze.blue/v1/',
    { text: '你好', voice: 'voc_abc123', model: 'breeze-tts-2', key: 'k' })
  assert.equal(r2.url, 'https://api.breeze.blue/v1/text-to-speech/voc_abc123?output_format=mp3')
  assert.deepEqual(r2.body, { text: '你好', model_id: 'breeze-tts-2' })
  // 粘了完整接口地址不重复拼
  const r3 = breezeRequest('https://api.breeze.blue/v1/text-to-speech/voc_x',
    { text: '你好', voice: 'voc_x', model: '', key: 'k' })
  assert.equal(r3.url, 'https://api.breeze.blue/v1/text-to-speech/voc_x?output_format=mp3')
  // 官方没音色编号明说缺什么，不发坏请求
  assert.throws(() => breezeRequest(BREEZE_OFFICIAL_BASE,
    { text: '你好', voice: '', model: '', key: 'k' }), /音色编号/)
  // 自备地址旧格式不变
  const self = breezeRequest('http://127.0.0.1:9/tts',
    { text: '你好', voice: 'v-1', model: 'm', key: 'sk' })
  assert.equal(self.url, 'http://127.0.0.1:9/tts')
  assert.equal(self.headers.Authorization, 'Bearer sk')
  assert.deepEqual(self.body, { text: '你好', voice: 'v-1', voice_id: 'v-1', model: 'm' })
})

test('breeze official: save key+voice only, test+tts hit official format', async () => {
  const { srv, call } = await mount()
  const realFetch = globalThis.fetch
  const seen = []
  globalThis.fetch = async (url, opts) => {
    if (String(url).includes('api.breeze.blue')) {
      seen.push({ url: String(url), headers: opts.headers, body: JSON.parse(opts.body) })
      return new Response(Buffer.alloc(400, 3), { status: 200, headers: { 'content-type': 'audio/mpeg' } })
    }
    return realFetch(url, opts)
  }
  try {
    const save = await call('POST', '/api/voice/save', {
      kind: 'tts', provider: 'breeze', baseURL: BREEZE_OFFICIAL_BASE,
      model: '', voice: 'voc_official1', apiKey: 'brz_key1',
    })
    assert.equal(save.status, 200, JSON.stringify(save.j))
    const t = await call('POST', '/api/voice/test', {
      kind: 'tts', provider: 'breeze', baseURL: BREEZE_OFFICIAL_BASE,
      model: '', voice: 'voc_official1', apiKey: '',
    })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.ok(t.j.attachment?.id, '官方试听回音频附件')
    const tts = await call('POST', '/api/tts', { text: '官方朗读', mode: 'breeze' })
    assert.equal(tts.status, 200, JSON.stringify(tts.j))
    assert.equal(seen.length, 2)
    for (const hit of seen) {
      assert.equal(hit.url, 'https://api.breeze.blue/v1/text-to-speech/voc_official1?output_format=mp3')
      assert.equal(hit.headers['xi-api-key'], 'brz_key1', '保存的钥匙真用上')
    }
    assert.equal(seen[1].body.text, '官方朗读')
  } finally { globalThis.fetch = realFetch; srv.close() }
})

// 2027-01-02 追加：所有自定义声音/识别渠道统一简单——预置服务
// 地址+模型自动填好只填钥匙+音色，引擎侧兜底修旧配置串台
// （硅基音色留空曾被默认成 OpenAI 的 alloy，上游必拒）。
test('resolveVoicePreset: preset defaults, cross-service repair, other untouched', () => {
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://api.siliconflow.cn/v1', '', ''),
    { model: 'FunAudioLLM/CosyVoice2-0.5B', voice: 'FunAudioLLM/CosyVoice2-0.5B:alex' })
  // 旧配置串台：硅基地址 + tts-1 + alloy → 修成硅基真默认
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://api.siliconflow.cn/v1', 'tts-1', 'alloy'),
    { model: 'FunAudioLLM/CosyVoice2-0.5B', voice: 'FunAudioLLM/CosyVoice2-0.5B:alex' })
  // 用户自己选的硅基音色/模型尊重
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://api.siliconflow.cn/v1',
      'FunAudioLLM/CosyVoice2-0.5B', 'FunAudioLLM/CosyVoice2-0.5B:anna'),
    { model: 'FunAudioLLM/CosyVoice2-0.5B', voice: 'FunAudioLLM/CosyVoice2-0.5B:anna' })
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://api.openai.com/v1', '', 'FunAudioLLM/CosyVoice2-0.5B:alex'),
    { model: 'tts-1', voice: 'alloy' })
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://api.openai.com/v1', 'tts-1-hd', 'nova'),
    { model: 'tts-1-hd', voice: 'nova' }, '高级设置改的模型音色尊重')
  assert.deepEqual(
    resolveVoicePreset('asr', 'https://api.siliconflow.cn/v1', 'whisper-1'),
    { model: 'FunAudioLLM/SenseVoiceSmall', voice: '' })
  assert.deepEqual(
    resolveVoicePreset('asr', 'https://api.openai.com/v1', ''),
    { model: 'whisper-1', voice: '' })
  // 其他服务：填什么用什么，没填才用兼容旧默认
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://x.example/v1', 'my-model', 'my-voice'),
    { model: 'my-model', voice: 'my-voice' })
  assert.deepEqual(
    resolveVoicePreset('tts', 'https://x.example/v1', '', ''),
    { model: 'tts-1', voice: 'alloy' })
  assert.equal(VOICE_PRESET_DEFAULTS.siliconflow.asrModel, 'FunAudioLLM/SenseVoiceSmall')
})

test('siliconflow preset: saved cross-service config synthesizes with real defaults', async () => {
  const { srv, call } = await mount()
  const realFetch = globalThis.fetch
  const seen = []
  globalThis.fetch = async (url, opts) => {
    if (String(url).includes('api.siliconflow.cn')) {
      seen.push({ url: String(url), body: JSON.parse(opts.body) })
      return new Response(Buffer.alloc(400, 5), { status: 200, headers: { 'content-type': 'audio/mpeg' } })
    }
    return realFetch(url, opts)
  }
  try {
    // 旧版存法：硅基地址、模型音色串台；试听只带地址+钥匙也应真合成
    await call('POST', '/api/voice/save', {
      kind: 'tts', provider: 'openai', baseURL: 'https://api.siliconflow.cn/v1',
      model: 'tts-1', voice: 'alloy', apiKey: 'sk-sf',
    })
    const t = await call('POST', '/api/voice/test', {
      kind: 'tts', provider: 'openai', baseURL: 'https://api.siliconflow.cn/v1',
      model: '', voice: '', apiKey: '',
    })
    assert.equal(t.status, 200, JSON.stringify(t.j))
    assert.ok(t.j.attachment?.id, '试听回音频附件')
    const tts = await call('POST', '/api/tts', { text: '你好', mode: 'openai', voice: 'alloy' })
    assert.equal(tts.status, 200, JSON.stringify(tts.j))
    assert.equal(seen.length, 2)
    for (const hit of seen) {
      assert.equal(hit.url, 'https://api.siliconflow.cn/v1/audio/speech')
      assert.equal(hit.body.model, 'FunAudioLLM/CosyVoice2-0.5B')
      assert.equal(hit.body.voice, 'FunAudioLLM/CosyVoice2-0.5B:alex',
        '不再把 alloy 发给硅基流动')
    }
  } finally { globalThis.fetch = realFetch; srv.close() }
})
