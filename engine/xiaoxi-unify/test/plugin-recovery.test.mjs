import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createSnapshot, restoreSnapshot, readPending, clearPending } from '../lib/plugin-recovery.js'

test('snapshot restores config and removes newly created files', () => {
  const home = mkdtempSync(join(tmpdir(), 'xi-recovery-'))
  const profile = join(home, 'profiles', 'web')
  mkdirSync(profile, { recursive: true })
  writeFileSync(join(profile, 'package.json'), '{"deps":"before"}')
  const snap = createSnapshot('demo@1.0', [{ name: 'core', installed: true }], home)
  assert.equal(readPending(home).spec, 'demo@1.0')
  writeFileSync(join(profile, 'package.json'), '{"deps":"after"}')
  writeFileSync(join(profile, 'cordis.patch.yml'), '- demo')
  restoreSnapshot(snap, home)
  assert.equal(readFileSync(join(profile, 'package.json'), 'utf8'), '{"deps":"before"}')
  assert.equal(existsSync(join(profile, 'cordis.patch.yml')), false)
  clearPending('rolled-back', home)
  assert.equal(readPending(home), null)
})
