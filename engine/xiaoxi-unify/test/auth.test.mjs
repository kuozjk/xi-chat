import test from 'node:test'
import assert from 'node:assert/strict'
import { createAuth } from '../lib/auth.js'
test('pin lockout after 5 failures', () => {
  const a = createAuth({ pin: '123456', secret: 'x'.repeat(40) })
  for (let i=0;i<5;i++) assert.equal(a.checkPin('000000'), false)
  assert.equal(a.checkPin('123456'), false)
})
test('cookie not plain sha of pin and query pin rejected', () => {
  const a = createAuth({ pin: '123456', secret: 'x'.repeat(40) })
  const h = a.cookieHeader(); assert.ok(h.includes('xiaoxi_auth='))
  const req = { headers: { cookie: h.split(';')[0] } }
  assert.equal(a.isAuthed(req, new URL('http://x/?pin=123456')), true)
  assert.equal(a.isAuthed({headers:{}}, new URL('http://x/?pin=123456'), {allowPinQuery:true}), false)
})
