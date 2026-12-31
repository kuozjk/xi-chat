/**
 * 生图 / 生视频模型能力适配层。
 *
 * 引擎本身不生成图片视频；这里把各家模型服务的协议接进来，
 * 用户填自己的钥匙（BYOK），生成结果存成本机附件，聊天/动态里直接用。
 *
 * 图片协议：
 *   openai-images   POST {base}/images/generations（OpenAI / 硅基流动 / xAI /
 *                   豆包 Ark Seedream / 各类 OpenAI 兼容中转）
 *   dashscope-image 阿里云百炼万相：异步任务 + 轮询
 *   gemini-image    Google Gemini generateContent 返回 inlineData
 * 视频协议：
 *   openai-videos      OpenAI Sora：POST /videos + 轮询 + /content 下载
 *   dashscope-video    阿里云百炼万相视频：异步任务 + 轮询
 *   ark-video          豆包 Ark Seedance：contents/generations/tasks
 *   siliconflow-video  硅基流动：/video/submit + /video/status
 *   gemini-video       Google Veo：predictLongRunning + operation 轮询
 */

export const MEDIA_PROTOCOLS = {
  image: ['openai-images', 'dashscope-image', 'gemini-image'],
  video: ['openai-videos', 'dashscope-video', 'ark-video', 'siliconflow-video', 'gemini-video'],
}

export class MediaGenError extends Error {
  constructor(message, status = 503) {
    super(message)
    this.status = status
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function base(cfg) {
  return String(cfg?.baseURL || '').trim().replace(/\/+$/, '')
}

function authHeaders(key, extra = {}) {
  return {
    'content-type': 'application/json',
    ...(key ? { Authorization: `Bearer ${key}` } : {}),
    ...extra,
  }
}

async function readJsonResponse(r, what) {
  const t = await r.text().catch(() => '')
  let j = null
  try { j = JSON.parse(t) } catch { /* 非 JSON */ }
  if (!r.ok) {
    const detail = String(
      j?.error?.message || j?.message || j?.code || t || '',
    ).slice(0, 200)
    const hint = r.status === 401 || r.status === 403
      ? '钥匙不对或没权限'
      : r.status === 404
        ? '地址或模型名不对'
        : r.status === 429
          ? '额度用完了或请求太频繁'
          : `${what}服务出错`
    throw new MediaGenError(`${hint}（HTTP ${r.status}）${detail ? `：${detail}` : ''}`)
  }
  return j || {}
}

async function postJson(fetchImpl, url, headers, body, what, timeoutMs = 120000) {
  let r
  try {
    r = await fetchImpl(url, {
      method: 'POST',
      headers,
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(timeoutMs),
    })
  } catch (e) {
    throw new MediaGenError(`${what}服务连不上：${e?.message || '网络不通'}`)
  }
  return readJsonResponse(r, what)
}

async function getJson(fetchImpl, url, headers, what, timeoutMs = 60000) {
  let r
  try {
    r = await fetchImpl(url, { headers, signal: AbortSignal.timeout(timeoutMs) })
  } catch (e) {
    throw new MediaGenError(`${what}服务连不上：${e?.message || '网络不通'}`)
  }
  return readJsonResponse(r, what)
}

async function download(fetchImpl, url, headers, what) {
  let r
  try {
    r = await fetchImpl(url, { headers, signal: AbortSignal.timeout(300000) })
  } catch (e) {
    throw new MediaGenError(`${what}下载失败：${e?.message || '网络不通'}`)
  }
  if (!r.ok) throw new MediaGenError(`${what}下载失败（HTTP ${r.status}）`)
  const buf = Buffer.from(await r.arrayBuffer())
  if (!buf.length) throw new MediaGenError(`${what}服务没返回内容`)
  return { buf, mime: String(r.headers.get('content-type') || '').split(';')[0].trim() }
}

function extOf(mime, fallback) {
  const m = String(mime || '').toLowerCase()
  if (m.includes('png')) return 'png'
  if (m.includes('jpeg') || m.includes('jpg')) return 'jpg'
  if (m.includes('webp')) return 'webp'
  if (m.includes('gif')) return 'gif'
  if (m.includes('mp4')) return 'mp4'
  if (m.includes('webm')) return 'webm'
  if (m.includes('quicktime')) return 'mov'
  return fallback
}

/* ------------------------------------------------------------- 图片 */

async function imageOpenAi({ cfg, key, prompt, size, fetchImpl }) {
  const j = await postJson(fetchImpl, `${base(cfg)}/images/generations`, authHeaders(key), {
    model: cfg.model,
    prompt,
    n: 1,
    ...(size ? { size } : {}),
  }, '生图')
  const item = Array.isArray(j.data) ? j.data[0] : null
  if (item?.b64_json) {
    return { buf: Buffer.from(String(item.b64_json), 'base64'), mime: 'image/png', ext: 'png' }
  }
  if (item?.url) {
    const got = await download(fetchImpl, String(item.url), {}, '图片')
    const mime = got.mime.startsWith('image/') ? got.mime : 'image/png'
    return { buf: got.buf, mime, ext: extOf(mime, 'png') }
  }
  throw new MediaGenError('生图服务没返回图片')
}

async function dashscopeTask({ cfg, key, submitUrl, body, fetchImpl, pollMs, timeoutMs, onStage, what }) {
  const j = await postJson(fetchImpl, submitUrl, authHeaders(key, {
    'X-DashScope-Async': 'enable',
  }), body, what)
  const taskId = String(j.output?.task_id || '')
  if (!taskId) throw new MediaGenError(`${what}服务没返回任务编号`)
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (Date.now() > deadline) throw new MediaGenError(`${what}等太久了，先去服务商后台看看任务状态`)
    await sleep(pollMs)
    const s = await getJson(fetchImpl, `${base(cfg)}/api/v1/tasks/${encodeURIComponent(taskId)}`, authHeaders(key), what)
    const status = String(s.output?.task_status || '').toUpperCase()
    if (status === 'SUCCEEDED') return s.output
    if (status === 'FAILED' || status === 'CANCELED' || status === 'UNKNOWN') {
      const detail = String(s.output?.message || s.output?.code || '').slice(0, 200)
      throw new MediaGenError(`${what}失败${detail ? `：${detail}` : ''}`)
    }
    onStage?.('生成中')
  }
}

async function imageDashscope(args) {
  const { cfg, prompt, size } = args
  const output = await dashscopeTask({
    ...args,
    what: '生图',
    submitUrl: `${base(cfg)}/api/v1/services/aigc/text2image/image-synthesis`,
    body: {
      model: cfg.model,
      input: { prompt },
      parameters: { n: 1, ...(size ? { size: size.replace('x', '*') } : {}) },
    },
  })
  const url = output.results?.find((x) => x?.url)?.url
  if (!url) throw new MediaGenError('生图服务没返回图片')
  args.onStage?.('下载中')
  const got = await download(args.fetchImpl, String(url), {}, '图片')
  const mime = got.mime.startsWith('image/') ? got.mime : 'image/png'
  return { buf: got.buf, mime, ext: extOf(mime, 'png') }
}

async function imageGemini({ cfg, key, prompt, fetchImpl }) {
  const url = `${base(cfg)}/v1beta/models/${encodeURIComponent(cfg.model)}:generateContent`
  const j = await postJson(fetchImpl, url, {
    'content-type': 'application/json',
    ...(key ? { 'x-goog-api-key': key } : {}),
  }, {
    contents: [{ parts: [{ text: prompt }] }],
    generationConfig: { responseModalities: ['IMAGE'] },
  }, '生图')
  const parts = j.candidates?.[0]?.content?.parts || []
  const inline = parts.find((p) => p?.inlineData?.data || p?.inline_data?.data)
  const data = inline?.inlineData?.data || inline?.inline_data?.data
  if (!data) throw new MediaGenError('生图服务没返回图片（模型可能不支持生图）')
  const mime = String(inline.inlineData?.mimeType || inline.inline_data?.mime_type || 'image/png')
  return { buf: Buffer.from(String(data), 'base64'), mime, ext: extOf(mime, 'png') }
}

/* ------------------------------------------------------------- 视频 */

async function videoOpenAi({ cfg, key, prompt, size, duration, fetchImpl, pollMs, timeoutMs, onStage }) {
  const j = await postJson(fetchImpl, `${base(cfg)}/videos`, authHeaders(key), {
    model: cfg.model,
    prompt,
    ...(duration ? { seconds: String(duration) } : {}),
    ...(size ? { size } : {}),
  }, '生视频')
  const id = String(j.id || '')
  if (!id) throw new MediaGenError('生视频服务没返回任务编号')
  const deadline = Date.now() + timeoutMs
  for (;;) {
    const status = String(j.status || '').toLowerCase()
    if (status === 'completed' || status === 'succeeded') break
    if (status === 'failed' || status === 'cancelled' || status === 'canceled') {
      throw new MediaGenError(`生视频失败${j.error?.message ? `：${String(j.error.message).slice(0, 200)}` : ''}`)
    }
    if (Date.now() > deadline) throw new MediaGenError('生视频等太久了，先去服务商后台看看任务状态')
    await sleep(pollMs)
    Object.assign(j, await getJson(fetchImpl, `${base(cfg)}/videos/${encodeURIComponent(id)}`, authHeaders(key), '生视频'))
    onStage?.('生成中')
  }
  onStage?.('下载中')
  const got = await download(fetchImpl, `${base(cfg)}/videos/${encodeURIComponent(id)}/content`, authHeaders(key), '视频')
  const mime = got.mime.startsWith('video/') ? got.mime : 'video/mp4'
  return { buf: got.buf, mime, ext: extOf(mime, 'mp4') }
}

async function videoDashscope(args) {
  const { cfg, prompt, duration } = args
  const output = await dashscopeTask({
    ...args,
    what: '生视频',
    submitUrl: `${base(cfg)}/api/v1/services/aigc/video-generation/video-synthesis`,
    body: {
      model: cfg.model,
      input: { prompt },
      parameters: { ...(duration ? { duration } : {}) },
    },
  })
  const url = output.video_url
  if (!url) throw new MediaGenError('生视频服务没返回视频')
  args.onStage?.('下载中')
  const got = await download(args.fetchImpl, String(url), {}, '视频')
  const mime = got.mime.startsWith('video/') ? got.mime : 'video/mp4'
  return { buf: got.buf, mime, ext: extOf(mime, 'mp4') }
}

async function videoArk({ cfg, key, prompt, duration, fetchImpl, pollMs, timeoutMs, onStage }) {
  const text = duration ? `${prompt} --duration ${duration}` : prompt
  const j = await postJson(fetchImpl, `${base(cfg)}/contents/generations/tasks`, authHeaders(key), {
    model: cfg.model,
    content: [{ type: 'text', text }],
  }, '生视频')
  const id = String(j.id || '')
  if (!id) throw new MediaGenError('生视频服务没返回任务编号')
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (Date.now() > deadline) throw new MediaGenError('生视频等太久了，先去服务商后台看看任务状态')
    await sleep(pollMs)
    const s = await getJson(fetchImpl, `${base(cfg)}/contents/generations/tasks/${encodeURIComponent(id)}`, authHeaders(key), '生视频')
    const status = String(s.status || '').toLowerCase()
    if (status === 'succeeded') {
      const url = s.content?.video_url
      if (!url) throw new MediaGenError('生视频服务没返回视频')
      onStage?.('下载中')
      const got = await download(fetchImpl, String(url), {}, '视频')
      const mime = got.mime.startsWith('video/') ? got.mime : 'video/mp4'
      return { buf: got.buf, mime, ext: extOf(mime, 'mp4') }
    }
    if (status === 'failed' || status === 'cancelled' || status === 'canceled') {
      throw new MediaGenError(`生视频失败${s.error?.message ? `：${String(s.error.message).slice(0, 200)}` : ''}`)
    }
    onStage?.('生成中')
  }
}

async function videoSiliconflow({ cfg, key, prompt, fetchImpl, pollMs, timeoutMs, onStage }) {
  const j = await postJson(fetchImpl, `${base(cfg)}/video/submit`, authHeaders(key), {
    model: cfg.model,
    prompt,
  }, '生视频')
  const requestId = String(j.requestId || j.request_id || '')
  if (!requestId) throw new MediaGenError('生视频服务没返回任务编号')
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (Date.now() > deadline) throw new MediaGenError('生视频等太久了，先去服务商后台看看任务状态')
    await sleep(pollMs)
    const s = await getJson(
      fetchImpl,
      `${base(cfg)}/video/status?requestId=${encodeURIComponent(requestId)}`,
      authHeaders(key),
      '生视频',
    )
    const status = String(s.status || '')
    if (status === 'Succeed' || status === 'succeeded') {
      const url = s.results?.videos?.[0]?.url
      if (!url) throw new MediaGenError('生视频服务没返回视频')
      onStage?.('下载中')
      const got = await download(fetchImpl, String(url), {}, '视频')
      const mime = got.mime.startsWith('video/') ? got.mime : 'video/mp4'
      return { buf: got.buf, mime, ext: extOf(mime, 'mp4') }
    }
    if (status === 'Failed' || status === 'failed') {
      throw new MediaGenError(`生视频失败${s.reason ? `：${String(s.reason).slice(0, 200)}` : ''}`)
    }
    onStage?.('生成中')
  }
}

async function videoGemini({ cfg, key, prompt, duration, fetchImpl, pollMs, timeoutMs, onStage }) {
  const headers = {
    'content-type': 'application/json',
    ...(key ? { 'x-goog-api-key': key } : {}),
  }
  const j = await postJson(
    fetchImpl,
    `${base(cfg)}/v1beta/models/${encodeURIComponent(cfg.model)}:predictLongRunning`,
    headers,
    {
      instances: [{ prompt }],
      ...(duration ? { parameters: { durationSeconds: duration } } : {}),
    },
    '生视频',
  )
  const op = String(j.name || '')
  if (!op) throw new MediaGenError('生视频服务没返回任务编号')
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (Date.now() > deadline) throw new MediaGenError('生视频等太久了，先去服务商后台看看任务状态')
    await sleep(pollMs)
    const s = await getJson(fetchImpl, `${base(cfg)}/v1beta/${op}`, headers, '生视频')
    if (s.error) {
      throw new MediaGenError(`生视频失败：${String(s.error.message || '').slice(0, 200)}`)
    }
    if (s.done) {
      const uri = s.response?.generateVideoResponse?.generatedSamples?.[0]?.video?.uri
      if (!uri) throw new MediaGenError('生视频服务没返回视频')
      onStage?.('下载中')
      const got = await download(fetchImpl, String(uri), headers, '视频')
      const mime = got.mime.startsWith('video/') ? got.mime : 'video/mp4'
      return { buf: got.buf, mime, ext: extOf(mime, 'mp4') }
    }
    onStage?.('生成中')
  }
}

const ADAPTERS = {
  'openai-images': imageOpenAi,
  'dashscope-image': imageDashscope,
  'gemini-image': imageGemini,
  'openai-videos': videoOpenAi,
  'dashscope-video': videoDashscope,
  'ark-video': videoArk,
  'siliconflow-video': videoSiliconflow,
  'gemini-video': videoGemini,
}

/**
 * 生成一张图片或一段视频。
 * @returns {Promise<{buf: Buffer, mime: string, ext: string}>}
 */
export async function generateMedia({
  kind,
  cfg,
  key,
  prompt,
  size = '',
  duration = 0,
  fetchImpl = fetch,
  pollMs = 5000,
  timeoutMs = 15 * 60 * 1000,
  onStage = null,
}) {
  const what = kind === 'video' ? '生视频' : '生图'
  if (!cfg || !base(cfg)) throw new MediaGenError(`还没配置${what}服务，去设置里填一下`, 400)
  if (!String(cfg.model || '').trim()) throw new MediaGenError(`还没填${what}模型名`, 400)
  const adapter = ADAPTERS[cfg.protocol]
  if (!adapter || !MEDIA_PROTOCOLS[kind]?.includes(cfg.protocol)) {
    throw new MediaGenError(`不支持的${what}协议：${cfg.protocol || '没选'}`, 400)
  }
  onStage?.('生成中')
  return adapter({
    cfg: { ...cfg, model: String(cfg.model).trim() },
    key: String(key || ''),
    prompt: String(prompt || '').trim(),
    size: String(size || '').trim(),
    duration: Number(duration) || 0,
    fetchImpl,
    pollMs: Math.max(10, Number(pollMs) || 5000),
    timeoutMs,
    onStage,
  })
}
