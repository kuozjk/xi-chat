import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { guessMimeFromName, kindFromMime, mapEvent } from '../lib/map.js'
import { attachRoleFiles } from '../lib/routes.js'

test('media extensions classify correctly', () => {
  assert.equal(guessMimeFromName('a.mov'), 'video/quicktime')
  assert.equal(guessMimeFromName('a.mkv'), 'video/x-matroska')
  assert.equal(guessMimeFromName('a.webm'), 'video/webm')
  assert.equal(guessMimeFromName('a.ogg'), 'audio/ogg')
  assert.equal(guessMimeFromName('a.flac'), 'audio/flac')
  assert.equal(kindFromMime('video/webm'), 'video')
  assert.equal(kindFromMime('audio/flac'), 'voice')
})

test('assistant file block gets real kind, not file card', () => {
  const out = mapEvent({
    type: 'assistant/message',
    time: 1,
    data: {
      message: {
        id: 'm1',
        content: [
          { type: 'text', text: '视频好了' },
          { type: 'file', attachment: { attachmentId: 'f1', name: 'clip.mkv', bytes: 10 } },
          { type: 'file', attachment: { attachmentId: 'f2', name: 'song.flac', bytes: 10 } },
        ],
      },
    },
  })
  assert.equal(out.message.attachments[0].kind, 'video')
  assert.equal(out.message.attachments[0].mime, 'video/x-matroska')
  assert.equal(out.message.attachments[1].kind, 'voice')
})

function fakePlugin(root) {
  return {
    config: {
      cwd: root,
      uploadDir: join(root, 'uploads'),
      maxUploadBytes: 64 * 1024 * 1024,
    },
    store: { state: { uploads: {} }, save() {} },
  }
}

test('role file marker becomes a downloadable attachment', () => {
  const root = mkdtempSync(join(tmpdir(), 'xi-role-file-'))
  const file = join(root, '讲义.pdf')
  writeFileSync(file, '%PDF-fake')
  const plugin = fakePlugin(root)
  const msg = { role: 'assistant', text: `整理好了\n[[xi-file:${file}]]` }
  assert.equal(attachRoleFiles(plugin, msg), true)
  assert.equal(msg.text, '整理好了')
  assert.equal(msg.attachments.length, 1)
  assert.equal(msg.attachments[0].name, '讲义.pdf')
  assert.equal(msg.attachments[0].mime, 'application/pdf')
  const stored = join(root, 'uploads', msg.attachments[0].id)
  assert.equal(readFileSync(stored, 'utf8'), '%PDF-fake')
  // 历史重放不重复登记
  const again = { role: 'assistant', text: `[[xi-file:${file}]]` }
  attachRoleFiles(plugin, again)
  assert.equal(again.attachments[0].id, msg.attachments[0].id)
  assert.equal(Object.keys(plugin.store.state.uploads).length, 1)
})

test('role file marker refuses secrets, hidden dirs and outside paths', () => {
  const root = mkdtempSync(join(tmpdir(), 'xi-role-file-'))
  mkdirSync(join(root, '.hidden'))
  writeFileSync(join(root, '.env'), 'x')
  writeFileSync(join(root, '.hidden', 'a.txt'), 'x')
  const plugin = fakePlugin(root)
  for (const p of [join(root, '.env'), join(root, '.hidden', 'a.txt'), '/etc/passwd', join(root, 'nope.pdf')]) {
    const msg = { role: 'assistant', text: `[[xi-file:${p}]]` }
    attachRoleFiles(plugin, msg)
    assert.match(msg.text, /文件没发成/, p)
    assert.equal(msg.attachments, undefined, p)
  }
})
