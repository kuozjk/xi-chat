/** PIN authentication compatible with the old 7788 gateway (same cookie name + value derivation). */

import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { parseCookies, safeEqual } from './http.js'

/**
 * @param {{ pin?: string, pinFile?: string, cookieName?: string }} config
 */
export function createAuth(config) {
  const cookieName = config.cookieName || 'xiaoxi_auth'
  const maxAgeDays = 30

  function pin() {
    if (typeof config.pin === 'string' && config.pin.trim()) return config.pin.trim()
    try {
      return readFileSync(config.pinFile, 'utf8').trim()
    } catch {
      return ''
    }
  }

  function authValue(realPin) {
    // Identical to the old gateway: sha256('xiaoxi:' + PIN). Keeps an existing
    // 7788 login cookie valid on the same hostname after switching to 3080.
    return createHash('sha256').update(`xiaoxi:${realPin}`).digest('hex')
  }

  return {
    cookieName,
    isConfigured() {
      return pin().length > 0
    },
    checkPin(candidate) {
      const real = pin()
      if (!real) return false
      return safeEqual(String(candidate ?? '').trim(), real)
    },
    cookieHeader() {
      const real = pin()
      if (!real) return ''
      return `${cookieName}=${authValue(real)}; Path=/; Max-Age=${maxAgeDays * 86400}; HttpOnly; SameSite=Strict`
    },
    /** @param {{ allowPinQuery?: boolean }} [options] */
    isAuthed(req, url, options = {}) {
      const real = pin()
      if (!real) return false
      const expected = authValue(real)
      const fromCookie = parseCookies(req)[cookieName]
      if (fromCookie && safeEqual(fromCookie, expected)) return true
      if (options.allowPinQuery === true) {
        const fromQuery = url?.searchParams?.get('pin')
        if (fromQuery && safeEqual(fromQuery, real)) return true
      }
      return false
    },
  }
}
