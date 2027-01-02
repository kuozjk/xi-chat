import test from 'node:test'
import assert from 'node:assert/strict'
import { mapEvent } from '../lib/map.js'

test('steer user message (source.kind user) is kept', () => {
  const ev = {
    type: 'user/message',
    time: 1000,
    data: {
      source: { kind: 'user', rpcId: 'r1' },
      content: [{ type: 'text', text: '插话一下' }],
    },
  }
  const out = mapEvent(ev)
  assert.equal(out?.type, 'message')
  assert.equal(out.message.role, 'user')
  assert.equal(out.message.text, '插话一下')
  assert.equal(out.message.id, 'r1')
})

test('internal user message source is filtered', () => {
  const ev = {
    type: 'user/message',
    data: { source: { kind: 'tool' }, content: [{ type: 'text', text: 'x' }] },
  }
  assert.equal(mapEvent(ev), null)
})

test('tool/result maps to toolResult with callId and summary', () => {
  const ev = {
    type: 'tool/result',
    time: 2000,
    data: {
      error: false,
      message: { toolCallId: 'c1', content: [{ type: 'text', text: 'done ok' }] },
    },
  }
  const out = mapEvent(ev)
  assert.equal(out?.type, 'toolResult')
  assert.equal(out.callId, 'c1')
  assert.equal(out.ok, true)
  assert.equal(out.summary, 'done ok')
})

test('tool/result error flag is preserved', () => {
  const ev = {
    type: 'tool/result',
    data: { error: true, message: { toolCallId: 'c2', content: [{ type: 'text', text: 'boom' }] } },
  }
  const out = mapEvent(ev)
  assert.equal(out?.error, true)
  assert.equal(out.ok, false)
})

test('tool/call maps to tool with sanitized arg', () => {
  const ev = {
    type: 'tool/call',
    data: {
      name: 'bash',
      callId: 'c3',
      arguments: JSON.stringify({ command: 'ls', apiKey: 'secret' }),
    },
  }
  const out = mapEvent(ev)
  assert.equal(out?.type, 'tool')
  assert.equal(out.callId, 'c3')
  assert.ok(!String(out.arg).includes('secret'))
})

test('hidden time markers never leak in mapped messages', () => {
  const user = mapEvent({
    type: 'user/message',
    time: 1000,
    data: {
      source: { kind: 'user', rpcId: 'r2' },
      content: [{ type: 'text', text: '[[time:2027-01-02]]\n你好' }],
    },
  })
  assert.equal(user.message.text, '你好')
  const asst = mapEvent({
    type: 'assistant/message',
    time: 1000,
    data: {
      message: {
        id: 'a1',
        content: [{ type: 'text', text: '回你 [[time:x]] 了' }],
      },
    },
  })
  assert.equal(asst.message.text, '回你 了')
})
