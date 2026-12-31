import {
  copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync,
  renameSync, rmSync, statSync, writeFileSync,
} from 'node:fs'
import { dirname, join } from 'node:path'
import { randomUUID } from 'node:crypto'

export const PROFILE_FILES = [
  'package.json',
  'pnpm-lock.yaml',
  'pnpm-workspace.yaml',
  'cordis.yml',
  'cordis.patch.yml',
  '.npmrc',
]

export function dshHome() {
  return process.env.DSH_HOME || '/root/.dsh'
}

export function recoveryRoot(home = dshHome()) {
  return join(home, 'plugin-recovery')
}

function readJson(path) {
  try {
    return JSON.parse(readFileSync(path, 'utf8'))
  } catch {
    return null
  }
}

function writeJson(path, value) {
  mkdirSync(dirname(path), { recursive: true })
  const tmp = `${path}.tmp`
  writeFileSync(tmp, JSON.stringify(value, null, 2))
  renameSync(tmp, path)
}

export function pendingPath(home = dshHome()) {
  return join(recoveryRoot(home), 'pending.json')
}

export function readPending(home = dshHome()) {
  return readJson(pendingPath(home))
}

function prune(home, keep = 5) {
  const root = recoveryRoot(home)
  try {
    const dirs = readdirSync(root)
      .filter((name) => name.startsWith('snap-'))
      .map((name) => ({ name, mtime: statSync(join(root, name)).mtimeMs }))
      .sort((a, b) => b.mtime - a.mtime)
    for (const dir of dirs.slice(keep)) {
      rmSync(join(root, dir.name), { recursive: true, force: true })
    }
  } catch {}
}

/// 装前快照：只备份插件配置（package/lock/cordis），不碰人设记忆密钥。
export function createSnapshot(spec, beforeBundles = [], home = dshHome()) {
  const id = `snap-${Date.now()}-${randomUUID().slice(0, 8)}`
  const dir = join(recoveryRoot(home), id)
  const profile = join(home, 'profiles', 'web')
  mkdirSync(dir, { recursive: true })
  const files = {}
  for (const rel of PROFILE_FILES) {
    const src = join(profile, rel)
    files[rel] = existsSync(src)
    if (files[rel]) copyFileSync(src, join(dir, rel))
  }
  const manifest = {
    id,
    spec: String(spec || ''),
    status: 'installing',
    createdAt: new Date().toISOString(),
    files,
    before: beforeBundles.map((b) => ({
      name: String(b.name || ''),
      installed: b.installed === true,
      enabled: b.enabled === true,
      version: String(b.version || ''),
    })),
    newNames: [],
  }
  writeJson(join(dir, 'manifest.json'), manifest)
  writeJson(pendingPath(home), manifest)
  prune(home)
  return manifest
}

export function updatePending(patch, home = dshHome()) {
  const current = readPending(home)
  if (!current) return null
  const next = { ...current, ...patch }
  writeJson(pendingPath(home), next)
  writeJson(join(recoveryRoot(home), next.id, 'manifest.json'), next)
  return next
}

export function clearPending(status, home = dshHome()) {
  const current = readPending(home)
  if (current) {
    writeJson(join(recoveryRoot(home), current.id, 'manifest.json'), {
      ...current,
      status,
      finishedAt: new Date().toISOString(),
    })
  }
  try {
    rmSync(pendingPath(home), { force: true })
  } catch {}
  return current
}

/// 恢复装前配置：快照里有的覆盖回去，装前没有的删掉（隔离新插件）。
export function restoreSnapshot(manifest, home = dshHome()) {
  if (!manifest?.id) throw new Error('没有可回滚的插件备份')
  const dir = join(recoveryRoot(home), manifest.id)
  const profile = join(home, 'profiles', 'web')
  mkdirSync(profile, { recursive: true })
  for (const rel of PROFILE_FILES) {
    const dest = join(profile, rel)
    const src = join(dir, rel)
    if (manifest.files?.[rel] && existsSync(src)) {
      copyFileSync(src, dest)
    } else if (manifest.files?.[rel] === false) {
      rmSync(dest, { force: true })
    }
  }
  return manifest
}

export function latestSnapshot(home = dshHome()) {
  const root = recoveryRoot(home)
  try {
    const dirs = readdirSync(root)
      .filter((name) => name.startsWith('snap-'))
      .map((name) => ({ name, mtime: statSync(join(root, name)).mtimeMs }))
      .sort((a, b) => b.mtime - a.mtime)
    for (const dir of dirs) {
      const manifest = readJson(join(root, dir.name, 'manifest.json'))
      if (manifest) return manifest
    }
  } catch {}
  return null
}
