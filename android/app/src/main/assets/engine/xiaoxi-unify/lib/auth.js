/** PIN authentication with brute-force lockout and HMAC cookie (not derivable from PIN alone). */

import { readFileSync, writeFileSync, existsSync } from 'node:fs'
import { createHmac, randomBytes } from 'node:crypto'
import { dirname, join } from 'node:path'
import { parseCookies, safeEqual } from './http.js'

export function createAuth(config) {
  const cookieName = config.cookieName || 'xiaoxi_auth'
  const maxAgeDays = 30
  let failures = 0
  let lockedUntil = 0
  let memSecret = ''

  function pin() {
    if (typeof config.pin === 'string' && config.pin.trim()) return config.pin.trim()
    try { return readFileSync(config.pinFile, 'utf8').trim() } catch { return '' }
  }
  function secret() {
    if (config.secret) return String(config.secret)
    if (config.pinFile) {
      const f = join(dirname(config.pinFile), '.auth-secret')
      try {
        if (existsSync(f)) { const s = readFileSync(f, 'utf8').trim(); if (s.length >= 32) return s }
        const s = randomBytes(32).toString('hex')
        writeFileSync(f, s, { mode: 0o600 })
        return s
      } catch { /* fall through to memory secret */ }
    }
    if (!memSecret) memSecret = randomBytes(32).toString('hex')
    return memSecret
  }
  function authValue(realPin) {
    return createHmac('sha256', secret()).update(`xiaoxi:${realPin}`).digest('hex')
  }
  return {
    cookieName,
    isConfigured() { return pin().length > 0 },
    checkPin(candidate) {
      const now = Date.now()
      if (now < lockedUntil) return false
      const real = pin()
      if (!real) return false
      if (safeEqual(String(candidate ?? '').trim(), real)) { failures = 0; lockedUntil = 0; return true }
      failures++
      if (failures >= 5) {
        const mins = Math.min(15, 2 ** (failures - 5))
        lockedUntil = now + mins * 60 * 1000
      }
      return false
    },
    cookieHeader() {
      const real = pin()
      if (!real) return ''
      return `${cookieName}=${authValue(real)}; Path=/; Max-Age=${maxAgeDays * 86400}; HttpOnly; SameSite=Strict`
    },
    isAuthed(req, url, options = {}) {
      const real = pin()
      if (!real) return false
      const fromCookie = parseCookies(req)[cookieName]
      return !!(fromCookie && safeEqual(fromCookie, authValue(real)))
      // PIN in query string no longer accepted (leaks via logs/history)
    },
  }
}
