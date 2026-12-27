# xiaoxi-unify · 小汐微信外壳的本体统一入口

跑在 DSH Go **web profile 引擎内**的 Host-only Cordis 插件：不另起引擎、不建第二份会话/记忆。
它把新微信外壳静态页挂到引擎的 `http://127.0.0.1:3080/xiaoxi/`，并用旧 `/api/*` 契约操作**本体自己的会话**
（`ctx.sessionController`：读历史、发消息、取消、订阅事件、切换模型）。人设、`dsh-fish-memory`、工具集全部沿用 web profile。

完整设计与 API 证据见 [DESIGN.md](./DESIGN.md)。

## 当前状态

- 骨架可加载（纯 Node 内置模块，无外部依赖）；已通过离线 mock：`node test/mock.mjs`。
- **尚未安装**到 `/root/.dsh/profiles/web`，未重启 3080，未动记忆库/当前会话。
- 依赖 DSH `0.3.0-rc.2`（`engines.dsh: ^0.3.0-rc.2`）。

## 安装（需用户确认）

插件管理里选本目录：Plugins → Add plugin → `/root/workspace/xiaoxi-unify`，
或主代理调用 `plugin_manager install_bundle` 传这个绝对路径。安装后 profile 会重组；
若需重启引擎，会中断当前会话，先确认。

## 默认配置（`cordis.patch.yml`）

| 键 | 默认 | 说明 |
|---|---|---|
| `prefix` | `/xiaoxi` | 静态页与同源前缀 |
| `publicDir` | `/root/workspace/xiaoxi-wechat` | 静态页目录（只读） |
| `sessionId` | 空 | 要绑定的本体会话；空=首次绑定最近活跃非空普通会话并记住。**建议显式填 Web 端主会话 id** |
| `cwd` | 空 | 自动绑定时优先的 cwd |
| `pin` / `pinFile` | 空 / 旧网关 `data/pin.txt` | 沿用旧 PIN |
| `cookieName` | `xiaoxi_auth` | 与旧网关同名同值（新源首次仍需输一次旧 PIN） |
| `stateFile` | `/root/.dsh/xiaoxi-unify/state.json` | 插件私有状态（绑定会话/开关/上传元数据） |
| `uploadDir` | `/root/.dsh/xiaoxi-unify/uploads` | 插件上传目录 |
| `streamAssistant` | true | SSE 是否转发 live 流式增量 |
| `voiceTranscribe` | true | 语音附件先 ffmpeg→16k wav 再走本体 `speechController` |
| `ffmpegPath` | `ffmpeg` | 转码命令 |

## 安装后的验证（只读优先）

```bash
# 静态页
node -e "fetch('http://127.0.0.1:3080/xiaoxi/').then(r=>console.log(r.status))"
# 登录（PIN 取旧网关 data/pin.txt）
node -e "fetch('http://127.0.0.1:3080/api/login',{method:'POST',body:JSON.stringify({pin:require('fs').readFileSync('/root/workspace/xiaoxi-gateway/data/pin.txt','utf8').trim()})}).then(async r=>console.log(r.status,await r.text()))"
```

拿到 Cookie 后：`GET /api/sessions` 确认 `bound`，`GET /api/history` 核对与 Web UI 当前会话一致。

## 回滚

在 Plugin Manager 禁用/移除 `xiaoxi-unify`（或还原 profile 补丁）；路由随之注销，`/api/*` 回到引擎自己的 Typert 接口，`/xiaoxi/` 404。
插件只写 `/root/.dsh/xiaoxi-unify/`，不写本体会话/记忆。旧 7788 网关一直保留可回退，直到 unified 验收后由用户确认再停。
