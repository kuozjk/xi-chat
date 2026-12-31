/** Small HTTP helpers for the plugin's node:http route handlers. No DSH imports. */

import { createHash, timingSafeEqual } from 'node:crypto'

export class HttpError extends Error {
  /** @param {number} status @param {string} message */
  constructor(status, message) {
    super(message)
    this.name = 'HttpError'
    this.status = status
  }
}

/** Compare two strings without leaking length/content through timing. */
export function safeEqual(a, b) {
  const ha = createHash('sha256').update(String(a ?? '')).digest()
  const hb = createHash('sha256').update(String(b ?? '')).digest()
  return timingSafeEqual(ha, hb)
}

export function sendJson(res, status, payload) {
  if (res.writableEnded) return
  const body = JSON.stringify(payload)
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'Content-Length': Buffer.byteLength(body),
  })
  res.end(body)
}

export function sendError(res, status, message) {
  sendJson(res, status, { ok: false, error: message })
}

/** @returns {Promise<Buffer>} */
export async function readBody(req, limit) {
  /** @type {Buffer[]} */
  const chunks = []
  let size = 0
  for await (const chunk of req) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)
    size += buf.length
    if (size > limit) {
      req.destroy()
      throw new HttpError(413, '请求内容太大')
    }
    chunks.push(buf)
  }
  return Buffer.concat(chunks)
}

/** @returns {Promise<Record<string, unknown>>} */
export async function readJson(req, limit) {
  const buf = await readBody(req, limit)
  if (buf.length === 0) return {}
  let value
  try {
    value = JSON.parse(buf.toString('utf8'))
  } catch {
    throw new HttpError(400, '请求内容不是合法 JSON')
  }
  if (value === null || typeof value !== 'object' || Array.isArray(value)) {
    throw new HttpError(400, '请求内容必须是 JSON 对象')
  }
  return value
}

/** Cookie header -> { name: value }. First value wins. */
export function parseCookies(req) {
  const header = req.headers?.cookie
  const out = Object.create(null)
  if (typeof header !== 'string') return out
  for (const part of header.split(';')) {
    const eq = part.indexOf('=')
    if (eq < 0) continue
    const name = part.slice(0, eq).trim()
    const value = part.slice(eq + 1).trim()
    if (name && !(name in out)) out[name] = value
  }
  return out
}

/**
 * Parse a `data:<mime>;base64,<payload>` URL.
 * @returns {{ mime: string, bytes: Buffer }}
 */
export function parseDataUrl(input) {
  const s = String(input ?? '')
  const comma = s.indexOf(',')
  if (!s.startsWith('data:') || comma < 0) throw new HttpError(400, '不是 dataURL')
  const meta = s.slice(5, comma)
  const payload = s.slice(comma + 1)
  const parts = meta.split(';')
  const mime = parts[0] || 'application/octet-stream'
  const isBase64 = parts.slice(1).some((p) => p.toLowerCase() === 'base64')
  try {
    const bytes = isBase64
      ? Buffer.from(payload, 'base64')
      : Buffer.from(decodeURIComponent(payload), 'utf8')
    if (bytes.length === 0) throw new Error('empty')
    return { mime, bytes }
  } catch {
    throw new HttpError(400, 'dataURL 内容无法解码')
  }
}

/** Map a thrown error to an HTTP status/message. DSH RemoteError carries a string `code`. */
export function toHttpFailure(error) {
  if (error instanceof HttpError) return { status: error.status, message: error.message }
  const code = typeof error?.code === 'string' ? error.code : ''
  const message = error instanceof Error ? error.message : String(error?.message ?? error ?? '出错了')
  if (code === 'gateway/bad-request' || code === 'session/invalid-time-zone' || code === 'session/attachment-invalid') {
    return { status: 400, message }
  }
  if (code.endsWith('not-found')) return { status: 404, message }
  if (code.includes('busy') || code.includes('conflict')) return { status: 409, message }
  if (typeof error?.status === 'number' && error.status >= 400 && error.status < 600) {
    return { status: error.status, message }
  }
  return { status: 500, message }
}

export function clampInt(raw, min, max, fallback) {
  const n = Number.parseInt(String(raw ?? ''), 10)
  if (!Number.isFinite(n)) return fallback
  return Math.min(max, Math.max(min, n))
}

export function escapeHtml(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
}
