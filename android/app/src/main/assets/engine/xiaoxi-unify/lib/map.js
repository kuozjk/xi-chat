/**
 * Map DSH Session events (SessionWireEvent) to the old WeChat shell's message/SSE shapes.
 * Event shapes verified against DSH 0.3.0-rc.2:
 *   user/message      -> UserMessage { id, content, source }
 *   assistant/message -> { turn, step, message: AssistantMessage, stream, usage?, interrupted? }
 *   tool/call         -> { turn, step, callId, name, arguments }
 *   turn/start|end    -> { turn } / { turn, reason }
 *   session/title     -> { title, messageSeqs, source }
 * Content blocks: { type:'text', text } | { type:'image', attachment } | { type:'file', attachment } | ...
 */

/**
 * Normalize a provider usage object (field names vary by provider/engine).
 * Returns {input, output, total?, cacheRead?, cacheWrite?} or null when the
 * event carries no usable numbers — callers must say "unknown", not invent.
 */
export function normalizeUsage(raw) {
  if (!raw || typeof raw !== 'object') return null
  const num = (...keys) => {
    for (const k of keys) {
      const v = Number(raw[k])
      if (Number.isFinite(v) && v >= 0) return Math.round(v)
    }
    return null
  }
  let input = num('inputTokens', 'promptTokens', 'input_tokens', 'prompt_tokens', 'input')
  const output = num('outputTokens', 'completionTokens', 'output_tokens', 'completion_tokens', 'output')
  // DeepSeek 官方字段：prompt_cache_hit_tokens + prompt_cache_miss_tokens
  // 才是全部输入，prompt_tokens 缺席时用两者之和，不能只算 miss。
  const dsHit = num('prompt_cache_hit_tokens')
  const dsMiss = num('prompt_cache_miss_tokens')
  if (input === null && (dsHit !== null || dsMiss !== null)) {
    input = (dsHit ?? 0) + (dsMiss ?? 0)
  }
  if (input === null && output === null) return null
  const out = { input: input ?? 0, output: output ?? 0 }
  const total = num('totalTokens', 'total_tokens', 'total')
  if (total !== null) out.total = total
  // 缓存口径分两家：Anthropic 的 cache_read/creation_input_tokens
  // 不含在 input_tokens 里，要加回去才是真上下文；OpenAI cached_tokens
  // 与 DeepSeek hit 都是输入的子集，加了就重复算。
  const anthropicRead = num('cache_read_input_tokens')
  const anthropicWrite = num('cache_creation_input_tokens')
  if (anthropicRead !== null || anthropicWrite !== null) {
    out.input += (anthropicRead ?? 0) + (anthropicWrite ?? 0)
    if (anthropicRead !== null) out.cacheRead = anthropicRead
    if (anthropicWrite !== null) out.cacheWrite = anthropicWrite
  } else {
    const cacheRead = num('cacheReadTokens', 'cachedTokens', 'cacheRead') ?? dsHit
    if (cacheRead !== null) out.cacheRead = cacheRead
    const cacheWrite = num('cacheWriteTokens', 'cacheWrite')
    if (cacheWrite !== null) out.cacheWrite = cacheWrite
  }
  // total 比 input+output 还大时以 total 为准（有的服务商把缓存/推理
  // token 只算进 total），界面报的当前上下文不能比真实总量小。
  if (out.total !== undefined && out.total < out.input + out.output) {
    out.total = out.input + out.output
  }
  return out
}

/** 隐藏时间标记 [[time:...]] 只喂模型，任何位置都不许露给用户
 *  （模型复述到回复中间、引用/排队预览里都一样）；流式残缺标记也藏。 */
export function stripTimeMarkers(text) {
  const t = String(text ?? '')
  if (!t.includes('[[time:')) return t
  return t.replace(/\[\[time:[^\]]*\]\]\s*/g, '').replace(/\[\[time:[^\]]*$/, '')
}

/** Real usage attached to an assistant/message event, or null. */
export function usageFromEvent(event) {
  if (!event || event.type !== 'assistant/message') return null
  return normalizeUsage(event.data?.usage) || normalizeUsage(event.data?.message?.usage)
}

function extractText(content) {
  if (!Array.isArray(content)) return ''
  let out = ''
  for (const block of content) {
    if (block && block.type === 'text' && typeof block.text === 'string') out += block.text
  }
  return out
}

function extractAttachments(content, onRef) {
  const atts = []
  if (!Array.isArray(content)) return atts
  for (const block of content) {
    if (!block || !block.attachment) continue
    const ref = block.attachment
    const id = ref.attachmentId
    if (!id) continue
    if (block.type === 'image') {
      atts.push({
        id: String(id),
        name: ref.name || 'image',
        mime: ref.mediaType || 'image/png',
        size: Number(ref.bytes) || 0,
        kind: 'image',
      })
      onRef?.('image', ref)
    } else if (block.type === 'file') {
      const mime = guessMimeFromName(ref.name)
      atts.push({
        id: String(id),
        name: ref.name || 'file',
        mime,
        size: Number(ref.bytes) || 0,
        // 按真格式分类：.mov/.mkv/.webm 是视频、.ogg/.flac 是音频，
        // 不能一律当普通文件卡。
        kind: kindFromMime(mime),
      })
      onRef?.('file', ref)
    }
  }
  return atts
}

const MIME_BY_EXT = {
  '.txt': 'text/plain',
  '.md': 'text/markdown',
  '.json': 'application/json',
  '.csv': 'text/csv',
  '.pdf': 'application/pdf',
  '.apk': 'application/vnd.android.package-archive',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.zip': 'application/zip',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.ogg': 'audio/ogg',
  '.oga': 'audio/ogg',
  '.opus': 'audio/opus',
  '.flac': 'audio/flac',
  '.m4a': 'audio/mp4',
  '.aac': 'audio/aac',
  '.mp4': 'video/mp4',
  '.mov': 'video/quicktime',
  '.mkv': 'video/x-matroska',
  '.webm': 'video/webm',
  '.m4v': 'video/x-m4v',
  '.avi': 'video/x-msvideo',
  '.3gp': 'video/3gpp',
}

/** 按文件名扩展名猜 mime（与 App lib/chat/file_kind.dart 同一口径）。 */
export function guessMimeFromName(name) {
  const lower = String(name || '').toLowerCase()
  for (const [ext, mime] of Object.entries(MIME_BY_EXT)) {
    if (lower.endsWith(ext)) return mime
  }
  return 'application/octet-stream'
}

/** mime -> 附件 kind：音频走语音条、视频内嵌播、图片网格、其余文件卡。 */
export function kindFromMime(mime) {
  const m = String(mime || '').toLowerCase()
  if (m.startsWith('video/')) return 'video'
  if (m.startsWith('audio/')) return 'voice'
  if (m.startsWith('image/')) return 'image'
  return 'file'
}

/**
 * Map one durable session event to a WeChat shell event descriptor.
 * @param {{ hooks?: { onRef?: Function, takeStreamId?: (seq: number) => string | undefined } }} [options]
 * @returns {{ type: 'message', message: object } | { type: 'status', status: string } | { type: 'tool' } | { type: 'title', title: string } | null}
 */
export function mapEvent(event, options = {}) {
  const hooks = options.hooks || {}
  if (!event || typeof event !== 'object') return null
  const { type, data, time } = event
  switch (type) {
    case 'user/message': {
      const source = data?.source
      if (source && source.kind !== 'user' && source.kind !== 'retry') return null
      const text = extractText(data?.content)
      if (text.startsWith('[[xi-pat]]')) return null
      const atts = extractAttachments(data?.content, hooks.onRef)
      if (!text && atts.length === 0) return null
      const rpcId = source && typeof source.rpcId === 'string' && source.rpcId ? source.rpcId : undefined
      const id = rpcId || (data?.id ? String(data.id) : undefined)
      if (!id) return null
      const message = { id, role: 'user', text: stripTimeMarkers(text), time: Number(time) || Date.now() }
      if (atts.length) message.attachments = atts
      return { type: 'message', message }
    }
    case 'assistant/message': {
      const msg = data?.message
      if (!msg) return null
      const text = extractText(msg.content)
      const atts = extractAttachments(msg.content, hooks.onRef)
      if (!text && atts.length === 0) return null
      const streamId = hooks.takeStreamId?.(Number(event.seq))
      const id = streamId || (msg.id ? String(msg.id) : undefined)
      if (!id) return null
      const message = { id, role: 'assistant', text: stripTimeMarkers(text), time: Number(time) || Date.now() }
      if (atts.length) message.attachments = atts
      const usage = usageFromEvent(event)
      if (usage) message.usage = usage
      return { type: 'message', message }
    }
    case 'turn/start':
      return { type: 'status', status: 'thinking' }
    case 'turn/end': {
      const reason = data?.reason
      if (reason && reason.kind === 'error') {
        const message = String(reason?.error?.message || reason?.error?.code || '出错了').slice(0, 300)
        return { type: 'error', message }
      }
      return { type: 'status', status: 'idle' }
    }
    case 'tool/call': {
      const name = String(data?.name || 'tool')
      let arg = ''
      try {
        const raw = typeof data?.arguments === 'string' ? data.arguments : ''
        if (raw) {
          const obj = JSON.parse(raw)
          const parts = []
          if (obj && typeof obj === 'object') {
            for (const [k, v] of Object.entries(obj)) {
              if (/token|password|secret|api[_-]?key/i.test(k)) continue
              const sv = typeof v === 'string' ? v : JSON.stringify(v)
              parts.push(`${k}=${String(sv).replace(/\s+/g, ' ').slice(0, 40)}`)
              if (parts.join(' ').length > 80) break
            }
          }
          arg = parts.join(' ').slice(0, 100)
        }
      } catch { arg = '' }
      return { type: 'tool', name, callId: String(data?.callId || ''), arg }
    }
    case 'tool/result': {
      const msg = data?.message || {}
      const callId = String(msg.toolCallId || msg.callId || data?.callId || '')
      if (!callId) return null
      const text = extractText(msg.content)
      const error = Boolean(data?.error || msg?.isError || msg?.error)
      return { type: 'toolResult', callId, ok: !error, error, summary: text.slice(0, 500) }
    }
    case 'session/title': {
      const title = data?.title
      return typeof title === 'string' && title ? { type: 'title', title } : null
    }
    default:
      return null
  }
}

/** Collect seq ranges replaced by compaction so replaced surface messages are not shown twice. */
function replacedSeqs(events) {
  const skip = new Set()
  for (const event of events) {
    const op = event?.surfaceOp
    if (op && op.op === 'replace' && Number.isFinite(op.startSeq) && Number.isFinite(op.endSeq)) {
      for (let seq = op.startSeq; seq <= op.endSeq; seq++) skip.add(seq)
    }
  }
  return skip
}

/** Map tool/call + tool/result events into compact work steps for native clients. */
export function mapToolRecords(records) {
  const entries = Array.isArray(records) ? records : []
  const events = entries.map((entry) => entry?.event).filter(Boolean)
  const calls = new Map()
  const out = []
  for (const event of events) {
    if (event.type === 'tool/call') {
      const data = event.data || {}
      const id = String(data.callId || event.seq || '')
      const item = {
        id,
        name: String(data.name || ''),
        time: Number(event.time) || 0,
        turn: Number(data.turn) || 0,
        done: false,
        error: false,
        result: '',
      }
      if (id) calls.set(id, item)
      out.push(item)
    } else if (event.type === 'tool/result') {
      const data = event.data || {}
      const msg = data.message || {}
      const id = String(msg.toolCallId || msg.callId || data.callId || '')
      let item = calls.get(id)
      if (!item) {
        item = { id, name: '', time: Number(event.time) || 0, done: false, error: false, result: '' }
        out.push(item)
      }
      item.done = true
      item.error = Boolean(data.error || msg.isError || msg.error)
      item.result = extractText(msg.content).slice(0, 1500)
      if (!item.turn && Number(data.turn)) item.turn = Number(data.turn)
    }
  }
  const maxTurn = out.reduce((m, item) => Math.max(m, Number(item.turn) || 0), 0)
  return out
    .filter((item) => item.id || item.name)
    .filter((item) => !maxTurn || (Number(item.turn) || 0) === maxTurn)
}

/**
 * Map a history page (SessionEventEntry[]) into old-shell messages in log order.
 * @param {readonly object[]} records
 * @param {{ onRef?: Function }} [hooks]
 */
export function mapHistoryRecords(records, hooks = {}) {
  const entries = Array.isArray(records) ? records : []
  const events = entries.map((entry) => entry?.event).filter(Boolean)
  const skip = replacedSeqs(events)
  const messages = []
  const mapHooks = { onRef: hooks.onRef, takeStreamId: undefined }
  for (const event of events) {
    if (skip.has(event.seq)) continue
    const mapped = mapEvent(event, { hooks: mapHooks })
    if (mapped && mapped.type === 'message') messages.push(mapped.message)
  }
  return messages
}

/** Text from AssistantStreamRecord[] (snapshot baseline: packed runs or raw chunks). */
export function textFromStreamRecords(records) {
  let out = ''
  if (!Array.isArray(records)) return out
  for (const record of records) {
    if (!record) continue
    if ((record.type === 'text-chunks') && Array.isArray(record.texts)) out += record.texts.join('')
    else if (record.type === 'chunk' && record.chunk?.type === 'text-delta') out += String(record.chunk.text || '')
  }
  return out
}

/** Extract a text delta from an assistant-stream chunk frame. */
export function streamDeltaText(chunk) {
  if (chunk && chunk.type === 'text-delta' && typeof chunk.text === 'string') return chunk.text
  return ''
}

export function streamMessageId(attemptId) {
  return `live:${attemptId}`
}
