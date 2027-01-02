import test from 'node:test'
import assert from 'node:assert/strict'
import { createApprovals, handleApprovalRequest } from '../lib/approvals.js'

function makePlugin(sessionId) {
  return { config: {}, store: { state: { sessionId } }, approvals: createApprovals() }
}
function makeReq(sessionId, toolName = 'bash') {
  return { agent: { session: { id: sessionId } }, toolName, reason: 'run', displayReason: '想跑命令' }
}

test('no listener -> still pending for app polling', async () => {
  const plugin = makePlugin('s1')
  let called = 0
  const p = handleApprovalRequest(plugin, makeReq('s1'), async () => {
    called++
    return 'rejected'
  })
  await new Promise((r) => setTimeout(r, 0))
  assert.equal(called, 0)
  assert.equal(plugin.approvals.pending.size, 1)
  ;[...plugin.approvals.pending.values()][0].settle('allowed-once')
  assert.equal(await p, 'allowed-once')
})

test('other session -> pending too (multi-character)', async () => {
  const plugin = makePlugin('s1')
  const p = handleApprovalRequest(plugin, makeReq('s2'), async () => 'rejected')
  await new Promise((r) => setTimeout(r, 0))
  assert.equal(plugin.approvals.pending.size, 1)
  const entry = [...plugin.approvals.pending.values()][0]
  assert.equal(entry.info.sessionId, 's2')
  entry.settle('rejected')
  assert.equal(await p, 'rejected')
})

test('broadcasts to listener and resolves with decision', async () => {
  const plugin = makePlugin('s1')
  const got = []
  plugin.approvals.listeners.add((p) => got.push(p))
  const p = handleApprovalRequest(plugin, makeReq('s1'), async () => 'rejected')
  await new Promise((r) => setTimeout(r, 0))
  assert.equal(got.length, 1)
  assert.equal(got[0].type, 'approval')
  assert.equal(got[0].approval.toolName, 'bash')
  assert.equal(plugin.approvals.pending.size, 1)
  const entry = [...plugin.approvals.pending.values()][0]
  entry.settle('allowed-once')
  assert.equal(await p, 'allowed-once')
  assert.equal(plugin.approvals.pending.size, 0)
  assert.equal(plugin.approvals.log.at(-1).decision, 'allowed-once')
})

test('autoAllow short-circuits and logs auto', async () => {
  const plugin = makePlugin('s1')
  plugin.approvals.autoAllow.set('s1',{toolName:'bash',expiresAt:Date.now()+60000})
  const out = await handleApprovalRequest(plugin, makeReq('s1'), async () => 'rejected')
  assert.equal(out, 'allowed-once')
  assert.equal(plugin.approvals.log.at(-1).auto, true)
  assert.equal(plugin.approvals.pending.size, 0)
})

test('signal abort settles cancelled', async () => {
  const plugin = makePlugin('s1')
  plugin.approvals.listeners.add(() => {})
  const ac = new AbortController()
  const req = { ...makeReq('s1'), signal: ac.signal }
  const p = handleApprovalRequest(plugin, req, async () => 'rejected')
  await new Promise((r) => setTimeout(r, 0))
  ac.abort()
  assert.equal(await p, 'cancelled')
  assert.equal(plugin.approvals.pending.size, 0)
})

test('autoAllow expired or other tool does not short-circuit', async () => {
  const plugin = makePlugin('s1')
  plugin.approvals.autoAllow.set('s1',{toolName:'bash',expiresAt:Date.now()-1})
  const p1 = handleApprovalRequest(plugin, makeReq('s1'), async () => 'allowed-once')
  await new Promise((r) => setTimeout(r, 0))
  assert.equal(plugin.approvals.pending.size, 1)
  ;[...plugin.approvals.pending.values()][0].settle('rejected')
  assert.equal(await p1, 'rejected')
  plugin.approvals.autoAllow.set('s1',{toolName:'other',expiresAt:Date.now()+60000})
  const p2 = handleApprovalRequest(plugin, makeReq('s1'), async () => 'allowed-once')
  await new Promise((r) => setTimeout(r, 0))
  assert.equal(plugin.approvals.pending.size, 1)
  ;[...plugin.approvals.pending.values()][0].settle('rejected')
  assert.equal(await p2, 'rejected')
})

test('settle broadcasts approval/resolved so app card can close', async () => {
  const plugin = makePlugin('s1')
  const got = []
  plugin.approvals.listeners.add((p) => got.push(p))
  const p = handleApprovalRequest(plugin, makeReq('s1'), async () => 'rejected')
  await new Promise((r) => setTimeout(r, 0))
  const entry = [...plugin.approvals.pending.values()][0]
  entry.settle('rejected')
  assert.equal(await p, 'rejected')
  const resolved = got.find((g) => g.type === 'approval/resolved')
  assert.ok(resolved)
  assert.equal(resolved.id, got[0].approval.id)
  assert.equal(resolved.sessionId, 's1')
  assert.equal(resolved.decision, 'rejected')
})
