import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

// 用户可见报错不甩英文术语：钥匙就说钥匙、地址就说服务地址。
// android assets 副本必须与引擎源文件逐字一致，不然真机跑旧文案。
test('引擎用户文案无 Key/API/Base URL 术语，assets 副本一致', async () => {
  const src = await readFile(new URL('../lib/routes.js', import.meta.url), 'utf8')
  const copy = await readFile(
    new URL('../../../android/app/src/main/assets/engine/xiaoxi-unify/lib/routes.js', import.meta.url),
    'utf8',
  )
  assert.equal(copy, src)
  for (const term of ['填 Key', 'API Key', 'Base URL', '需要 provider 和 model']) {
    assert.ok(!src.includes(term), `routes.js 仍含术语：${term}`)
  }
  // DeepSeek 声音缺插件时点名真因，不再误报「先登录或填钥匙」
  assert.ok(src.includes('不是你没填钥匙'))
  assert.ok(!src.includes('朗读还没启用（先登录'))
})
