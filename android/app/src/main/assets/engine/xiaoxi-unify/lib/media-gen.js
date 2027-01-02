/**
 * 生图 / 生视频模型能力适配层。
 *
 * 引擎本身不生成图片视频；这里把各家模型服务的协议接进来，
 * 用户填自己的钥匙（BYOK），生成结果存成本机附件，聊天/动态里直接用。
 *
 * 图片协议：
 *   openai-images   POST {base}/images/generations（OpenAI / 硅基流动 / xAI /
 *                   豆包 Ark Seedream / 智谱 CogView / 各类 OpenAI 兼容中转）
 *   dashscope-image 阿里云百炼万相：异步任务 + 轮询
 *   gemini-image    Google Gemini generateContent 返回 inlineData
 *   kling-image     可灵新标准：POST /image-generation/{model} + /tasks 轮询
 *   minimax-image   MiniMax 海螺：POST /image_generation，data.image_urls
 *   vidu-image      Vidu：POST /ent/v2/reference2image（无参考图即文生图）
 *   sensenova-image 商汤 SenseNova U1：images/generations，尺寸白名单
 *   stepfun-image   阶跃星辰：images/generations，尺寸白名单
 *   hunyuan-image   腾讯混元 TokenHub：/v1/wand/hunyuan-image/v3-generation
 * 视频协议：
 *   openai-videos      OpenAI Sora：POST /videos + 轮询 + /content 下载
 *   dashscope-video    阿里云百炼万相视频：异步任务 + 轮询
 *   ark-video          豆包 Ark Seedance：contents/generations/tasks
 *   siliconflow-video  硅基流动：/video/submit + /video/status
 *   gemini-video       Google Veo：predictLongRunning + operation 轮询
 *   kling-video        可灵新标准：POST /text-to-video/{model} + /tasks 轮询
 *   minimax-video      MiniMax 海螺：/video_generation + 查询 + files/retrieve
 *   vidu-video         Vidu：POST /ent/v2/text2video + creations 轮询
 *   pixverse-video     PixVerse：/openapi/v2/video/text/generate + result 轮询
 *   zhipu-video        智谱 CogVideoX：/videos/generations + /async-result 轮询
 *   hunyuan-video      腾讯混元 TokenHub：/v1/wand/hunyuan-video/generation
 *                      + /tasks/{id} 轮询（固定 5 秒，不吃时长设置）
 */

export const MEDIA_PROTOCOLS = {
  image: [
    'openai-images', 'dashscope-image', 'gemini-image',
    'kling-image', 'minimax-image', 'vidu-image',
    'sensenova-image', 'stepfun-image', 'hunyuan-image',
  ],
  video: [
    'openai-videos', 'dashscope-video', 'ark-video', 'siliconflow-video', 'gemini-video',
    'kling-video', 'minimax-video', 'vidu-video',
    'pixverse-video', 'zhipu-video', 'hunyuan-video',
  ],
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
      j?.error?.message || j?.ErrMsg || j?.base_resp?.status_msg || j?.message || j?.code || t || '',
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

/* ------------------------------------------- 国内服务（各自协议） */

/** 界面尺寸（方/横/竖）→ 宽高比；没选尺寸返回空，交给服务默认。 */
function aspectOf(size) {
  const m = /^(\d+)x(\d+)$/.exec(String(size || ''))
  if (!m) return ''
  const w = Number(m[1])
  const h = Number(m[2])
  if (w === h) return '1:1'
  return w > h ? '3:2' : '2:3'
}

async function downloadMedia(fetchImpl, url, kind) {
  const got = await download(fetchImpl, String(url), {}, kind === 'video' ? '视频' : '图片')
  const mime = got.mime.startsWith(`${kind}/`) ? got.mime : (kind === 'video' ? 'video/mp4' : 'image/png')
  return { buf: got.buf, mime, ext: extOf(mime, kind === 'video' ? 'mp4' : 'png') }
}

/** 通用异步轮询：poll() 返回 {done,url} / {failed,detail} / {}（继续等）。 */
async function pollTask({ pollMs, timeoutMs, onStage, what, poll }) {
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (Date.now() > deadline) throw new MediaGenError(`${what}等太久了，先去服务商后台看看任务状态`)
    await sleep(pollMs)
    const r = await poll()
    if (r.done) return r.url
    if (r.failed) throw new MediaGenError(`${what}失败${r.detail ? `：${String(r.detail).slice(0, 200)}` : ''}`)
    onStage?.('生成中')
  }
}

/* 可灵新标准：静态 API Key（Bearer），模型名在路径里，
 * 创建回 {code:0,data:{id}}，GET /tasks?task_ids= 查 data[0].status/outputs。
 * 旧 AK/SK 签 JWT 的 /v1 接口已被新模型弃用，不接。 */
function klingCheck(j, what) {
  if (j && typeof j.code === 'number' && j.code !== 0) {
    throw new MediaGenError(`${what}失败：${String(j.message || `code ${j.code}`).slice(0, 200)}`)
  }
  return j
}

async function klingTask(args, createPath, body, wantType) {
  const { cfg, key, fetchImpl } = args
  const what = wantType === 'video' ? '生视频' : '生图'
  const j = klingCheck(await postJson(fetchImpl, `${base(cfg)}${createPath}`, authHeaders(key), body, what), what)
  const id = String(j.data?.id || '')
  if (!id) throw new MediaGenError(`${what}服务没返回任务编号`)
  const url = await pollTask({
    ...args,
    what,
    poll: async () => {
      const s = klingCheck(
        await getJson(fetchImpl, `${base(cfg)}/tasks?task_ids=${encodeURIComponent(id)}`, authHeaders(key), what),
        what,
      )
      const task = Array.isArray(s.data) ? s.data[0] : null
      const status = String(task?.status || '').toLowerCase()
      if (status === 'succeeded') {
        const out = (task.outputs || []).find((o) => o?.url && (!o.type || o.type === wantType))
        return out?.url ? { done: true, url: out.url } : { failed: true, detail: '没返回结果地址' }
      }
      if (status === 'failed') return { failed: true, detail: task?.message || '' }
      return {}
    },
  })
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, wantType)
}

async function imageKling(args) {
  const { cfg, prompt, size } = args
  const aspect = aspectOf(size)
  return klingTask(args, `/image-generation/${encodeURIComponent(cfg.model)}`, {
    contents: [{ type: 'prompt', text: prompt }],
    settings: {
      result_type: 'single',
      n: 1,
      resolution: '2k',
      ...(aspect ? { aspect_ratio: aspect } : {}),
    },
  }, 'image')
}

async function videoKling(args) {
  const { cfg, prompt, duration } = args
  return klingTask(args, `/text-to-video/${encodeURIComponent(cfg.model)}`, {
    prompt,
    settings: {
      aspect_ratio: '16:9',
      resolution: '720p',
      // 不填时长可灵会按提示词/默认 10 秒计费，必须写死用户选的秒数
      duration: Math.min(30, Math.max(3, duration || 5)),
    },
  }, 'video')
}

/* MiniMax 海螺：业务错误也回 HTTP 200，看 base_resp.status_code。 */
function minimaxCheck(j, what) {
  const code = j?.base_resp?.status_code
  if (typeof code === 'number' && code !== 0) {
    const msg = String(j.base_resp.status_msg || '').slice(0, 200)
    const hint = code === 1004 || code === 2049
      ? '钥匙不对或没权限'
      : code === 1008
        ? '额度用完了'
        : code === 1002 || code === 1039
          ? '请求太频繁'
          : `${what}失败`
    throw new MediaGenError(`${hint}${msg ? `：${msg}` : ''}`)
  }
  return j
}

async function imageMinimax({ cfg, key, prompt, size, fetchImpl, onStage }) {
  const aspect = aspectOf(size)
  const j = minimaxCheck(await postJson(fetchImpl, `${base(cfg)}/image_generation`, authHeaders(key), {
    model: cfg.model,
    prompt,
    n: 1,
    response_format: 'url',
    ...(aspect ? { aspect_ratio: aspect } : {}),
  }, '生图'), '生图')
  const url = j.data?.image_urls?.[0]
  if (url) {
    onStage?.('下载中')
    return downloadMedia(fetchImpl, url, 'image')
  }
  const b64 = j.data?.image_base64?.[0]
  if (b64) return { buf: Buffer.from(String(b64), 'base64'), mime: 'image/png', ext: 'png' }
  throw new MediaGenError('生图服务没返回图片')
}

async function videoMinimax(args) {
  const { cfg, key, prompt, duration, fetchImpl } = args
  // 海螺 2.3/02 只出 6 或 10 秒：界面选 5 秒按 6 秒生成（最接近的一档）
  const secs = duration >= 10 ? 10 : 6
  const j = minimaxCheck(await postJson(fetchImpl, `${base(cfg)}/video_generation`, authHeaders(key), {
    model: cfg.model,
    prompt,
    duration: secs,
    resolution: '768P',
  }, '生视频'), '生视频')
  const taskId = String(j.task_id || '')
  if (!taskId) throw new MediaGenError('生视频服务没返回任务编号')
  const fileId = await pollTask({
    ...args,
    what: '生视频',
    poll: async () => {
      const s = minimaxCheck(
        await getJson(fetchImpl, `${base(cfg)}/query/video_generation?task_id=${encodeURIComponent(taskId)}`, authHeaders(key), '生视频'),
        '生视频',
      )
      const status = String(s.status || '')
      if (status === 'Success') {
        return s.file_id ? { done: true, url: String(s.file_id) } : { failed: true, detail: '没返回文件编号' }
      }
      if (status === 'Fail') return { failed: true, detail: s.base_resp?.status_msg || '' }
      return {}
    },
  })
  const f = minimaxCheck(
    await getJson(fetchImpl, `${base(cfg)}/files/retrieve?file_id=${encodeURIComponent(fileId)}`, authHeaders(key), '生视频'),
    '生视频',
  )
  const url = f.file?.download_url
  if (!url) throw new MediaGenError('生视频服务没返回视频')
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, 'video')
}

/* Vidu：Authorization: Token <key>，创建回 task_id，查 creations。 */
async function viduTask(args, createPath, body, kind) {
  const { cfg, key, fetchImpl } = args
  const what = kind === 'video' ? '生视频' : '生图'
  const headers = { 'content-type': 'application/json', ...(key ? { Authorization: `Token ${key}` } : {}) }
  const j = await postJson(fetchImpl, `${base(cfg)}${createPath}`, headers, body, what)
  const id = String(j.task_id || j.id || '')
  if (!id) throw new MediaGenError(`${what}服务没返回任务编号`)
  const url = await pollTask({
    ...args,
    what,
    poll: async () => {
      const s = await getJson(fetchImpl, `${base(cfg)}/ent/v2/tasks/${encodeURIComponent(id)}/creations`, headers, what)
      const state = String(s.state || '').toLowerCase()
      if (state === 'success') {
        const out = (s.creations || []).find((c) => c?.url)
        return out?.url ? { done: true, url: out.url } : { failed: true, detail: '没返回结果地址' }
      }
      if (state === 'failed') return { failed: true, detail: s.err_code || '' }
      return {}
    },
  })
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, kind)
}

async function imageVidu(args) {
  const { cfg, prompt, size } = args
  const aspect = aspectOf(size)
  // reference2image 不传参考图就是纯文生图（viduq2）
  return viduTask(args, '/ent/v2/reference2image', {
    model: cfg.model,
    prompt,
    ...(aspect ? { aspect_ratio: aspect } : {}),
  }, 'image')
}

async function videoVidu(args) {
  const { cfg, prompt, duration } = args
  return viduTask(args, '/ent/v2/text2video', {
    model: cfg.model,
    prompt,
    duration: Math.min(10, Math.max(1, duration || 5)),
    resolution: '720p',
  }, 'video')
}

/* PixVerse：API-KEY + 每请求唯一的 Ai-trace-id，{ErrCode,ErrMsg,Resp} 信封，
 * Resp.status 1 成功 / 5 生成中 / 6 已删除 / 7 审核没过 / 8 失败。 */
function pixverseHeaders(key) {
  return {
    'content-type': 'application/json',
    ...(key ? { 'API-KEY': key } : {}),
    'Ai-trace-id': globalThis.crypto.randomUUID(),
  }
}

function pixverseCheck(j, what) {
  if (j && typeof j.ErrCode === 'number' && j.ErrCode !== 0) {
    throw new MediaGenError(`${what}失败：${String(j.ErrMsg || `ErrCode ${j.ErrCode}`).slice(0, 200)}`)
  }
  return j?.Resp || {}
}

async function videoPixverse(args) {
  const { cfg, key, prompt, duration, fetchImpl } = args
  const resp = pixverseCheck(await postJson(fetchImpl, `${base(cfg)}/openapi/v2/video/text/generate`, pixverseHeaders(key), {
    model: cfg.model,
    prompt,
    duration: duration || 5,
    quality: '720p',
    aspect_ratio: '16:9',
  }, '生视频'), '生视频')
  const id = String(resp.video_id ?? '')
  if (!id) throw new MediaGenError('生视频服务没返回任务编号')
  const url = await pollTask({
    ...args,
    what: '生视频',
    poll: async () => {
      const r = pixverseCheck(
        await getJson(fetchImpl, `${base(cfg)}/openapi/v2/video/result/${encodeURIComponent(id)}`, pixverseHeaders(key), '生视频'),
        '生视频',
      )
      if (r.status === 1) return r.url ? { done: true, url: r.url } : { failed: true, detail: '没返回视频地址' }
      if (r.status === 7) return { failed: true, detail: '内容审核没过，换个描述试试' }
      if (r.status === 6 || r.status === 8) return { failed: true, detail: r.status === 6 ? '任务被删除了' : '' }
      return {}
    },
  })
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, 'video')
}

/* 智谱 CogVideoX：POST /videos/generations 回 id，
 * GET /async-result/{id} 看 task_status，成功取 video_result[0].url。 */
async function videoZhipu(args) {
  const { cfg, key, prompt, duration, fetchImpl } = args
  const j = await postJson(fetchImpl, `${base(cfg)}/videos/generations`, authHeaders(key), {
    model: cfg.model,
    prompt,
    quality: 'speed',
    ...(duration ? { duration: duration >= 10 ? 10 : 5 } : {}),
  }, '生视频')
  const id = String(j.id || '')
  if (!id) throw new MediaGenError('生视频服务没返回任务编号')
  const url = await pollTask({
    ...args,
    what: '生视频',
    poll: async () => {
      const s = await getJson(fetchImpl, `${base(cfg)}/async-result/${encodeURIComponent(id)}`, authHeaders(key), '生视频')
      const status = String(s.task_status || '').toUpperCase()
      if (status === 'SUCCESS') {
        const out = (s.video_result || []).find((v) => v?.url)
        return out?.url ? { done: true, url: out.url } : { failed: true, detail: '没返回视频地址' }
      }
      if (status === 'FAIL') return { failed: true, detail: s.error?.message || '' }
      return {}
    },
  })
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, 'video')
}

/* 腾讯混元 TokenHub：生图同步回 data[0].url（hy-image-v3，面积 ≤1024²，
 * 界面横/竖图按比例缩进上限）；生视频异步，固定 5 秒 720p。 */
async function imageHunyuan({ cfg, key, prompt, size, fetchImpl, onStage }) {
  let scaled = ''
  const m = /^(\d+)x(\d+)$/.exec(String(size || ''))
  if (m) {
    let w = Number(m[1])
    let h = Number(m[2])
    const cap = 1024 * 1024
    if (w * h > cap) {
      const k = Math.sqrt(cap / (w * h))
      w = Math.max(512, Math.round(w * k / 16) * 16)
      h = Math.max(512, Math.round(h * k / 16) * 16)
    }
    scaled = `${w}x${h}`
  }
  const j = await postJson(fetchImpl, `${base(cfg)}/v1/wand/hunyuan-image/v3-generation`, authHeaders(key), {
    model: cfg.model,
    prompt,
    ...(scaled ? { size: scaled } : {}),
  }, '生图')
  const url = (Array.isArray(j.data) ? j.data : []).find((d) => d?.url)?.url
  if (!url) throw new MediaGenError(`生图服务没返回图片${j.error?.message ? `：${String(j.error.message).slice(0, 200)}` : ''}`)
  onStage?.('下载中')
  return downloadMedia(fetchImpl, url, 'image')
}

async function videoHunyuan(args) {
  const { cfg, key, prompt, fetchImpl } = args
  const j = await postJson(fetchImpl, `${base(cfg)}/v1/wand/hunyuan-video/generation`, authHeaders(key), {
    model: cfg.model,
    prompt,
    aspect_ratio: '16:9',
  }, '生视频')
  if (String(j.status || '') === 'failed' || !j.task_id) {
    throw new MediaGenError(`生视频失败${j.error?.message ? `：${String(j.error.message).slice(0, 200)}` : '：服务没返回任务编号'}`)
  }
  const url = await pollTask({
    ...args,
    what: '生视频',
    poll: async () => {
      const s = await getJson(
        fetchImpl,
        `${base(cfg)}/v1/wand/hunyuan-video/tasks/${encodeURIComponent(String(j.task_id))}`,
        authHeaders(key),
        '生视频',
      )
      const status = String(s.status || '').toLowerCase()
      if (status === 'succeeded') {
        const out = (s.videos || []).find((v) => v?.url)
        return out?.url ? { done: true, url: out.url } : { failed: true, detail: '没返回视频地址' }
      }
      if (status === 'failed') return { failed: true, detail: s.error?.message || '' }
      return {}
    },
  })
  args.onStage?.('下载中')
  return downloadMedia(fetchImpl, url, 'video')
}

/* 商汤 / 阶跃：都是 OpenAI 形 images/generations，但尺寸是白名单，
 * 界面尺寸必须映射到白名单里最接近的一档，原样传会被拒。 */
const SENSENOVA_SIZES = { '1:1': '2048x2048', '3:2': '2496x1664', '2:3': '1664x2496' }
const STEPFUN_SIZES = { '1:1': '1024x1024', '3:2': '1360x768', '2:3': '768x1360' }

function imageWhitelist(sizes) {
  return async ({ cfg, key, prompt, size, fetchImpl, onStage }) => {
    const mapped = sizes[aspectOf(size)] || ''
    const j = await postJson(fetchImpl, `${base(cfg)}/images/generations`, authHeaders(key), {
      model: cfg.model,
      prompt,
      n: 1,
      ...(mapped ? { size: mapped } : {}),
    }, '生图')
    const item = Array.isArray(j.data) ? j.data[0] : null
    if (item?.b64_json) {
      return { buf: Buffer.from(String(item.b64_json), 'base64'), mime: 'image/png', ext: 'png' }
    }
    if (item?.url) {
      onStage?.('下载中')
      return downloadMedia(fetchImpl, item.url, 'image')
    }
    throw new MediaGenError('生图服务没返回图片')
  }
}

const ADAPTERS = {
  'openai-images': imageOpenAi,
  'dashscope-image': imageDashscope,
  'gemini-image': imageGemini,
  'kling-image': imageKling,
  'minimax-image': imageMinimax,
  'vidu-image': imageVidu,
  'sensenova-image': imageWhitelist(SENSENOVA_SIZES),
  'stepfun-image': imageWhitelist(STEPFUN_SIZES),
  'hunyuan-image': imageHunyuan,
  'openai-videos': videoOpenAi,
  'dashscope-video': videoDashscope,
  'ark-video': videoArk,
  'siliconflow-video': videoSiliconflow,
  'gemini-video': videoGemini,
  'kling-video': videoKling,
  'minimax-video': videoMinimax,
  'vidu-video': videoVidu,
  'pixverse-video': videoPixverse,
  'zhipu-video': videoZhipu,
  'hunyuan-video': videoHunyuan,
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
