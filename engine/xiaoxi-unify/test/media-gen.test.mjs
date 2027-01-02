import test from 'node:test'
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdtempSync, readFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRoutes } from '../lib/routes.js'
import { generateMedia } from '../lib/media-gen.js'

const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3])
const MP4 = Buffer.from([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 9, 9])

/** 本地假上游：按路径扮演各家协议，记录收到的鉴权头。 */
async function upstream() {
  const seen = []
  const srv = createServer((req, res) => {
    const url = new URL(req.url, 'http://x')
    const p = url.pathname
    seen.push({
      method: req.method, path: p, auth: req.headers.authorization || '',
      goog: req.headers['x-goog-api-key'] || '',
      apiKey: req.headers['api-key'] || '', trace: req.headers['ai-trace-id'] || '',
    })
    const json = (obj, status = 200) => {
      res.writeHead(status, { 'content-type': 'application/json' })
      res.end(JSON.stringify(obj))
    }
    let body = ''
    req.on('data', (c) => { body += c })
    req.on('end', () => {
      const self = `http://127.0.0.1:${srv.address().port}`
      if (p === '/v1/images/generations') {
        const j = JSON.parse(body || '{}')
        if (j.model === 'bad-key') return json({ error: { message: 'invalid key' } }, 401)
        if (j.model === 'sensenova-u1-fast') assert.equal(j.size, '2496x1664', '商汤尺寸映射到白名单')
        if (j.model === 'step-image-edit-2') assert.equal(j.size, '768x1360', '阶跃尺寸映射到白名单')
        return json({ data: [{ b64_json: PNG.toString('base64') }] })
      }
      if (p === '/api/v1/services/aigc/text2image/image-synthesis') {
        assert.equal(req.headers['x-dashscope-async'], 'enable')
        return json({ output: { task_id: 'img-task' } })
      }
      if (p === '/api/v1/services/aigc/video-generation/video-synthesis') {
        return json({ output: { task_id: 'vid-task' } })
      }
      if (p === '/api/v1/tasks/img-task') {
        return json({ output: { task_status: 'SUCCEEDED', results: [{ url: `${self}/file/pic.png` }] } })
      }
      if (p === '/api/v1/tasks/vid-task') {
        return json({ output: { task_status: 'SUCCEEDED', video_url: `${self}/file/clip.mp4` } })
      }
      if (p === '/v1beta/models/gem-img:generateContent') {
        return json({ candidates: [{ content: { parts: [{ inlineData: { mimeType: 'image/png', data: PNG.toString('base64') } }] } }] })
      }
      if (p === '/v1/videos' && req.method === 'POST') return json({ id: 'vid1', status: 'queued' })
      if (p === '/v1/videos/vid1') return json({ id: 'vid1', status: 'completed' })
      if (p === '/v1/videos/vid1/content') {
        res.writeHead(200, { 'content-type': 'video/mp4' })
        return res.end(MP4)
      }
      if (p === '/api/v3/contents/generations/tasks' && req.method === 'POST') return json({ id: 'ark1' })
      if (p === '/api/v3/contents/generations/tasks/ark1') {
        return json({ status: 'succeeded', content: { video_url: `${self}/file/clip.mp4` } })
      }
      if (p === '/v1/video/submit') return json({ requestId: 'sf1' })
      if (p === '/v1/video/status') {
        return json({ status: 'Succeed', results: { videos: [{ url: `${self}/file/clip.mp4` }] } })
      }
      if (p === '/v1beta/models/veo-x:predictLongRunning') return json({ name: 'operations/op1' })
      if (p === '/v1beta/operations/op1') {
        return json({
          done: true,
          response: { generateVideoResponse: { generatedSamples: [{ video: { uri: `${self}/file/clip.mp4` } }] } },
        })
      }
      // 国内服务
      if (p === '/image-generation/kling-4.0' || p === '/text-to-video/kling-4.0') {
        const j = JSON.parse(body || '{}')
        if (p.startsWith('/text-to-video')) assert.equal(j.settings.duration, 5, '可灵时长写死')
        return json({ code: 0, message: 'SUCCEED', data: { id: p.startsWith('/image') ? 'kimg' : 'kvid' } })
      }
      if (p === '/tasks') {
        const isImg = url.searchParams.get('task_ids') === 'kimg'
        return json({
          code: 0,
          data: [{
            status: 'succeeded',
            outputs: [{ type: isImg ? 'image' : 'video', url: `${self}/file/${isImg ? 'pic.png' : 'clip.mp4'}` }],
          }],
        })
      }
      if (p === '/v1/image_generation') {
        return json({ data: { image_urls: [`${self}/file/pic.png`] }, base_resp: { status_code: 0 } })
      }
      if (p === '/v1/video_generation') {
        const j = JSON.parse(body || '{}')
        assert.equal(j.duration, 6, '海螺 5 秒映射到 6 秒档')
        return json({ task_id: 'mm1', base_resp: { status_code: 0 } })
      }
      if (p === '/v1/query/video_generation') {
        return json({ status: 'Success', file_id: 'f1', base_resp: { status_code: 0 } })
      }
      if (p === '/v1/files/retrieve') {
        return json({ file: { download_url: `${self}/file/clip.mp4` }, base_resp: { status_code: 0 } })
      }
      if (p === '/ent/v2/reference2image' || p === '/ent/v2/text2video') {
        assert.match(req.headers.authorization || '', /^Token /, 'Vidu 用 Token 鉴权')
        return json({ task_id: p.includes('image') ? 'vimg' : 'vvid', state: 'created' })
      }
      if (p === '/ent/v2/tasks/vimg/creations' || p === '/ent/v2/tasks/vvid/creations') {
        const isImg = p.includes('vimg')
        return json({ state: 'success', creations: [{ url: `${self}/file/${isImg ? 'pic.png' : 'clip.mp4'}` }] })
      }
      if (p === '/openapi/v2/video/text/generate') {
        assert.ok(req.headers['api-key'], 'PixVerse API-KEY 头')
        assert.ok(req.headers['ai-trace-id'], 'PixVerse Ai-trace-id 头')
        return json({ ErrCode: 0, ErrMsg: 'success', Resp: { video_id: 123 } })
      }
      if (p === '/openapi/v2/video/result/123') {
        return json({ ErrCode: 0, Resp: { status: 1, url: `${self}/file/clip.mp4` } })
      }
      if (p === '/api/paas/v4/videos/generations') return json({ id: 'zp1', task_status: 'PROCESSING' })
      if (p === '/api/paas/v4/async-result/zp1') {
        return json({ task_status: 'SUCCESS', video_result: [{ url: `${self}/file/clip.mp4` }] })
      }
      if (p === '/v1/wand/hunyuan-image/v3-generation') {
        const j = JSON.parse(body || '{}')
        const [w, h] = String(j.size || '0x0').split('x').map(Number)
        assert.ok(w * h <= 1024 * 1024, '混元生图面积缩进上限')
        return json({ data: [{ url: `${self}/file/pic.png` }] })
      }
      if (p === '/v1/wand/hunyuan-video/generation') return json({ task_id: 'hy1' })
      if (p === '/v1/wand/hunyuan-video/tasks/hy1') {
        return json({ status: 'succeeded', videos: [{ url: `${self}/file/clip.mp4` }] })
      }
      if (p === '/file/pic.png') {
        res.writeHead(200, { 'content-type': 'image/png' })
        return res.end(PNG)
      }
      if (p === '/file/clip.mp4') {
        res.writeHead(200, { 'content-type': 'video/mp4' })
        return res.end(MP4)
      }
      return json({ error: { message: 'not found ' + p } }, 404)
    })
  })
  await new Promise((r) => srv.listen(0, '127.0.0.1', r))
  return { srv, seen, base: `http://127.0.0.1:${srv.address().port}` }
}

test('图片三协议：openai 兼容 / 万相任务 / Gemini inlineData', async () => {
  const up = await upstream()
  try {
    const a = await generateMedia({
      kind: 'image', key: 'k1', prompt: '一只猫', pollMs: 10,
      cfg: { protocol: 'openai-images', baseURL: `${up.base}/v1`, model: 'gpt-image-1' },
    })
    assert.deepEqual(a.buf, PNG)
    assert.equal(a.mime, 'image/png')

    const b = await generateMedia({
      kind: 'image', key: 'k2', prompt: '海', pollMs: 10,
      cfg: { protocol: 'dashscope-image', baseURL: up.base, model: 'wanx2.1-t2i-turbo' },
    })
    assert.deepEqual(b.buf, PNG)

    const c = await generateMedia({
      kind: 'image', key: 'k3', prompt: '山', pollMs: 10,
      cfg: { protocol: 'gemini-image', baseURL: up.base, model: 'gem-img' },
    })
    assert.deepEqual(c.buf, PNG)
    assert.ok(up.seen.some((s) => s.goog === 'k3'), 'Gemini 走 x-goog-api-key')
    assert.ok(up.seen.some((s) => s.auth === 'Bearer k1'))
  } finally { up.srv.close() }
})

test('视频五协议：Sora / 万相 / Seedance / 硅基流动 / Veo', async () => {
  const up = await upstream()
  try {
    const cases = [
      ['openai-videos', `${up.base}/v1`, 'sora-2'],
      ['dashscope-video', up.base, 'wan2.2-t2v-plus'],
      ['ark-video', `${up.base}/api/v3`, 'doubao-seedance'],
      ['siliconflow-video', `${up.base}/v1`, 'Wan-AI/Wan2.2-T2V-A14B'],
      ['gemini-video', up.base, 'veo-x'],
    ]
    for (const [protocol, baseURL, model] of cases) {
      const got = await generateMedia({
        kind: 'video', key: 'kv', prompt: '海浪', duration: 5, pollMs: 10,
        cfg: { protocol, baseURL, model },
      })
      assert.deepEqual(got.buf, MP4, protocol)
      assert.equal(got.mime, 'video/mp4', protocol)
    }
  } finally { up.srv.close() }
})

test('国内图片协议：可灵 / 海螺 / Vidu / 商汤 / 阶跃 / 混元', async () => {
  const up = await upstream()
  try {
    const cases = [
      ['kling-image', up.base, 'kling-4.0', '1536x1024'],
      ['minimax-image', `${up.base}/v1`, 'image-01', '1024x1024'],
      ['vidu-image', up.base, 'viduq2', '1024x1536'],
      ['sensenova-image', `${up.base}/v1`, 'sensenova-u1-fast', '1536x1024'],
      ['stepfun-image', `${up.base}/v1`, 'step-image-edit-2', '1024x1536'],
      ['hunyuan-image', up.base, 'hy-image-v3', '1536x1024'],
    ]
    for (const [protocol, baseURL, model, size] of cases) {
      const got = await generateMedia({
        kind: 'image', key: 'kc', prompt: '鲸鱼', size, pollMs: 10,
        cfg: { protocol, baseURL, model },
      })
      assert.deepEqual(got.buf, PNG, protocol)
      assert.equal(got.mime, 'image/png', protocol)
    }
  } finally { up.srv.close() }
})

test('国内视频协议：可灵 / 海螺 / Vidu / PixVerse / 智谱 / 混元', async () => {
  const up = await upstream()
  try {
    const cases = [
      ['kling-video', up.base, 'kling-4.0'],
      ['minimax-video', `${up.base}/v1`, 'MiniMax-Hailuo-2.3'],
      ['vidu-video', up.base, 'viduq2'],
      ['pixverse-video', up.base, 'v6'],
      ['zhipu-video', `${up.base}/api/paas/v4`, 'cogvideox-3'],
      ['hunyuan-video', up.base, 'hy-video-v1.5'],
    ]
    for (const [protocol, baseURL, model] of cases) {
      const got = await generateMedia({
        kind: 'video', key: 'kc', prompt: '海浪', duration: 5, pollMs: 10,
        cfg: { protocol, baseURL, model },
      })
      assert.deepEqual(got.buf, MP4, protocol)
      assert.equal(got.mime, 'video/mp4', protocol)
    }
    // PixVerse 每次请求 Ai-trace-id 必须不同，复用会拿不到新任务
    const traces = up.seen.filter((s) => s.trace).map((s) => s.trace)
    assert.ok(traces.length >= 2 && new Set(traces).size === traces.length)
  } finally { up.srv.close() }
})

test('没配置/协议不对/钥匙不对都如实报错，不假装成功', async () => {
  const up = await upstream()
  try {
    await assert.rejects(
      generateMedia({ kind: 'image', cfg: {}, key: '', prompt: 'x' }),
      /还没配置生图服务/,
    )
    await assert.rejects(
      generateMedia({
        kind: 'video', key: 'k', prompt: 'x',
        cfg: { protocol: 'openai-images', baseURL: up.base, model: 'm' },
      }),
      /不支持的生视频协议/,
    )
    await assert.rejects(
      generateMedia({
        kind: 'image', key: 'wrong', prompt: 'x',
        cfg: { protocol: 'openai-images', baseURL: `${up.base}/v1`, model: 'bad-key' },
      }),
      /钥匙不对或没权限/,
    )
  } finally { up.srv.close() }
})

test('接口全流程：保存配置（钥匙进凭据）→生成任务→附件落盘', async () => {
  const up = await upstream()
  const dir = mkdtempSync(join(tmpdir(), 'xicore-mediagen-'))
  const creds = new Map()
  const plugin = {
    config: { prefix: '/xiaoxi', uploadDir: dir, cwd: dir, mediaPollMs: 10 },
    store: { state: { uploads: {} }, save() {} },
    auth: { isAuthed: () => true },
    ctx: {
      get(name) {
        if (name === 'credentials') {
          return {
            async set(ref, value) { creds.set(ref, value) },
            async resolve(ref) { return creds.has(ref) ? { value: creds.get(ref) } : null },
            async describe(ref) {
              return creds.has(ref)
                ? { configured: true, masked: 'sk-…cret' }
                : { configured: false, masked: '' }
            },
          }
        }
        return null
      },
      sessionController: {
        async list() { return { items: [] } },
        async create() { return { sessionId: 's' } },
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
  try {
    // 没配置就生成：如实报错
    const early = await post('/api/media-gen/generate', { kind: 'image', prompt: '猫' })
    assert.equal(early.status, 400)
    assert.match(early.json.error, /还没配置生图服务/)

    const saved = await post('/api/media-gen/save', {
      kind: 'image', provider: 'openai', protocol: 'openai-images',
      baseURL: `${up.base}/v1`, model: 'gpt-image-1', apiKey: 'sk-secret',
    })
    assert.equal(saved.status, 200)
    assert.equal(creds.get('XIAOXI_MEDIA_IMAGE_KEY'), 'sk-secret')
    assert.ok(!JSON.stringify(plugin.store.state).includes('sk-secret'), '钥匙不进状态文件')

    const cfgRes = await fetch(`${base}/api/media-gen`)
    const cfg = await cfgRes.json()
    assert.equal(cfg.image.configured, true)
    assert.equal(cfg.image.keyConfigured, true)
    assert.equal(cfg.image.keyMasked, 'sk-…cret')
    assert.equal(cfg.video.configured, false)

    const gen = await post('/api/media-gen/generate', { kind: 'image', prompt: '一只猫' })
    assert.equal(gen.status, 200)
    let job = null
    for (let i = 0; i < 100; i++) {
      const r = await fetch(`${base}/api/media-gen/job?id=${gen.json.jobId}`)
      job = (await r.json()).job
      if (job.status !== 'running') break
      await new Promise((r2) => setTimeout(r2, 20))
    }
    assert.equal(job.status, 'done')
    assert.equal(job.attachment.kind, 'image')
    assert.ok(existsSync(join(dir, job.attachment.id)))
    assert.deepEqual(readFileSync(join(dir, job.attachment.id)), PNG)
    assert.equal(plugin.store.state.uploads[job.attachment.id].generated, true)
  } finally {
    srv.close()
    up.srv.close()
  }
})
