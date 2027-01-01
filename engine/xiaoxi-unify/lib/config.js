/** Merge, validate, and normalize plugin config. */

import { resolve } from 'node:path'

const DEFAULTS = {
  prefix: '/xiaoxi',
  publicDir: '/root/workspace/xiaoxi-wechat',
  sessionId: '',
  cwd: '',
  pin: '',
  pinFile: '/root/workspace/xiaoxi-gateway/data/pin.txt',
  cookieName: 'xiaoxi_auth',
  stateFile: '/root/.dsh/xiaoxi-unify/state.json',
  uploadDir: '/root/.dsh/xiaoxi-unify/uploads',
  // 本体记忆插件（fish-memory）按工作区存 ws_*.json 的目录
  memoryDir: '/root/.dsh/fish-memory',
  maxBodyBytes: 80 * 1024 * 1024,
  maxUploadBytes: 64 * 1024 * 1024,
  streamAssistant: true,
  voiceTranscribe: true,
  ffmpegPath: 'ffmpeg',
  ttsUrl: '', // 通用版不预置个人语音渠道，用户在自定义里添加
  ttsTimeoutMs: 90000,
}

export function resolveConfig(raw = {}) {
  const input = raw && typeof raw === 'object' ? raw : {}
  const config = { ...DEFAULTS, ...Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined)) }

  let prefix = String(config.prefix || '/xiaoxi').trim()
  if (!prefix.startsWith('/')) prefix = `/${prefix}`
  prefix = prefix.replace(/\/+$/, '') || '/xiaoxi'
  if (prefix === '/') throw new Error('xiaoxi-unify: prefix 不能是 /')
  config.prefix = prefix

  config.publicDir = resolve(String(config.publicDir))
  config.stateFile = resolve(String(config.stateFile))
  config.uploadDir = resolve(String(config.uploadDir))
  config.memoryDir = resolve(String(config.memoryDir || DEFAULTS.memoryDir))
  config.sessionId = String(config.sessionId || '').trim()
  config.cwd = String(config.cwd || '').trim()
  config.cookieName = String(config.cookieName || 'xiaoxi_auth').trim() || 'xiaoxi_auth'
  for (const key of ['maxBodyBytes', 'maxUploadBytes']) {
    const n = Number(config[key])
    config[key] = Number.isFinite(n) && n > 0 ? Math.floor(n) : DEFAULTS[key]
  }
  config.streamAssistant = config.streamAssistant !== false
  config.voiceTranscribe = config.voiceTranscribe !== false
  return config
}
