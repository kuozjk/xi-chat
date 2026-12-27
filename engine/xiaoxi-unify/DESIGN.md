# 小汐本体统一入口（xiaoxi-unify）设计

> DSH 0.3.0-rc.2 · web profile（引擎 127.0.0.1:3080，PID 29146）
> 本轮只产出设计 + 可加载骨架，**未安装、未改 web profile、未重启、未动记忆库/会话**。

## 0. 结论

- 做**运行在 web profile 引擎内的 Host-only Cordis 插件** `xiaoxi-unify`，不是第二个引擎/进程。
- 插件直接调本体自己的 `ctx.sessionController`（`dsh-api-session-controller` 服务）：读历史、发消息、取消、订阅事件；不导入、不复制任何会话/记忆存储。persona、`dsh-fish-memory`、工具集因此与 Web UI **天然同一份**。
- 插件把新微信外壳静态页挂在引擎 WebServer 的 `/xiaoxi/` 下；把旧 `/api/*` 契约挂成**精确路由**（`auth:'anonymous'` + 自己的 PIN）。前端现有 `api.js` 的 `base=''` 同源路径不用改。
- 会话策略：**绑同一个会话**。推荐在配置里显式钉住 Web 端主会话；留空则首次绑定“最近活跃的非空普通会话”并写入插件私有 `state.json`，之后不自动漂移。
- 骨架已通过离线 mock 冒烟：`cd /root/workspace/xiaoxi-unify && node test/mock.mjs` → `ALL MOCK TESTS PASSED`（不连真实引擎）。

## 1. 硬规则（用户定的）

- 手机上只能有一个完整的本体小汐：DSH Go web profile 引擎是母本（会话、记忆、人设、能力都在里面）；
  新微信外壳 App 只是另一个入口，必须共用同一个本体。
- 不允许：独立 sdk engine、第二份记忆、第二份会话存储。
- `/root/workspace/xiaoxi-gateway`（独立 sdk profile，7788，读 `/root/qq-bridge/memory`）只算过渡测试壳。
- 本轮不动真实记忆库、不动当前会话、不动 `/root/.dsh/profiles/web`。

## 2. 为什么是“引擎内插件”，不是“代理 3080”或“独立网关”

| 方案 | 结论 |
|---|---|
| 独立进程裸调 3080 | 不可行：引擎认证是启动 token→HttpOnly cookie，独立进程拿不到 token；且旧 `/api` 是引擎自己的 Typert 前缀。 |
| 独立 sdk profile（现状 7788） | 已明确只是过渡壳：会形成第二份会话/记忆，无法共用同一本体。 |
| **web profile 内插件（本方案）** | 同进程、同 `ctx`、同 `sessionController`/`agent`/`sessionStore`，persona/fish-memory/工具天然共享；新增的只是 HTTP 边缘。 |

## 3. 真实 API 证据（按安装版本 0.3.0-rc.2 核对）

基准目录：`/opt/dsh/node_modules/@deepseek-ai/`。

| 用途 | 真实 API | 证据位置 |
|---|---|---|
| 注册 HTTP 路由 | `ctx.webServer.register({ kind:'exact'\|'prefix', path, handler(req,res,peer), auth })`，handler 自己持有响应（可写 SSE） | `dsh-host-webserver/src/index.ts:117-143, 520-527` |
| 路由匹配 | **先 exact，再最长 prefix** | `dsh-host-webserver/src/index.ts:797-806` |
| 鉴权 | 路由 `auth` 为 `anonymous`/`required`/策略函数；Connection 监听 `webserver/authorize`：先做 Host/Origin fence，`anonymous`→allow，`required`→校验 cookie/peer | `dsh-client-connection/src/rpc-host.ts:87-95` |
| 引擎自己占用的 `/api` | `/api` 是 **prefix** 路由且 `required` | `dsh-client-connection/src/index.ts:124-135` |
| 会话列表 | `ctx.sessionController.list({}, signal)` → `{items: SessionSummary[]}` | `dsh-api-session-controller/src/index.ts:213-217` |
| 历史分页（冷安全） | `events({address:{kind:'session',sessionId}, beforeSeq?, maxMessages}, signal)`，只按 `user/message`+`assistant/message` 计数切片 | `.../src/index.ts:357-359`；`types.ts:410`；`history.ts:24,132-167` |
| 发消息 | `prompt({requestId, sessionId, mode:'queue'\|'steer', content}, signal)`；`content` 为 `PromptContentPart[]`（text / image(base64) / file(receiptId)） | `.../src/index.ts:282-306`；`types.ts:71-80, 276` |
| 入队语义 | `mode==='steer'`→`agent.steer()`（下一步插话）；否则 `agent.followup()`（下一轮排队）；两者都唤醒 driver | `.../src/commands.ts:401-402`；`dsh-agent-loop/src/agent.ts:177-183` |
| 幂等 | `requestId` 记入用户消息 `source.rpcId`；重复 `prompt` 返回 accepted 不重复入队 | `.../src/index.ts:299-304`；`commands.ts:348-350, 419-441` |
| 取消 | `cancel({sessionId})` → `agent.cancel({kind:'user'},{keepInbox:true})`（保留队列） | `.../src/index.ts:334-335`；`commands.ts:556-568` |
| 订阅（含快照+增量） | `follow({address, activate:true, assistantStream:true, maxMessages}, signal)` → `snapshot` + `event` + `assistant-stream` 帧 | `.../src/index.ts:424-425`；`web/controller.ts:32-77` |
| 状态 | `state({sessionId}, signal)` → `{cursor, active, running, queue, pendingInput}` | `.../src/index.ts:390-391`；`types.ts:551` |
| 投影/标题 | `projections({sessionId}, signal)` → `values.title`（`sessionTitle` 的 host 投影） | `.../src/index.ts:435-436`；`dsh-session-title/src/types.ts:79-88` |
| 模型/思考档位 | `selectModel({sessionId, provider, model, reasoningEffort?})`，记录 `model/selection` 会话事件；`agent.model.select()`；在 step 准备时固定 | `.../src/index.ts:248`；`types.ts:231`；`dsh-agent/src/model-selection.ts:113`；`dsh-agent-loop/src/agent.ts:618-621` |
| 事件结构 | `user/message`、`assistant/message`（`data.message`）、`turn/start`、`turn/end`、`tool/call`、`session/title` | `dsh-session/src/types.ts:310, 344`；`dsh/docs/persistence-catalog.md`；`dsh-llm/src/types.ts:66-157` |
| 流式增量 | `assistant-stream` 的 `chunk.chunk` 是 `StreamChunk`；文本为 `{type:'text-delta', text}` | `dsh-llm/src/types.ts:500-502` |
| 图片附件 | 读：`attachments.readImage(ref)`；存：`attachments.saveImage(s)`；prompt 里 base64 image part | `dsh-attachment/src/types.ts:11-23`；`dsh-api-session-controller/src/types.ts:71-80` |
| 文件附件 | `ctx.fileUploads.uploadStream({sessionId, data, name})` → `{receiptId, file}`；prompt 里 `{type:'file', receiptId}` | `.../dsh-file-upload`（`ctx.fileUploads`） |
| 语音识别 | `speechController.transcribe({audioBase64}, signal)`；**要求 WAV**（`validateWave`），webm/m4a 需 ffmpeg 转码 | `dsh-experimental-api-speech-to-text/src/index.ts:89-104` |
| 语音合成 | `textToSpeech.resolve({text})` → spec；`synthesize(spec, signal)` 产出**裸 PCM s16le** | `dsh-text-to-speech/src/types.ts:6-14, 96-100` |
| 非 Remote 调用权限 | `remoteAccess.allows()` 在非 Remote 调用上下文直接返回 true（插件内调用 `list()` 不会被过滤） | `dsh-api-remote-access/src/index.ts:235-238` |

**为什么精确 `/api/*` 可用**：引擎的 `/api` 是 prefix 路由（本机当前无精确 `/api/login` 等，已验证未登录访问全部 401 来自 `/api` prefix）；插件注册的 exact 路由优先匹配，不冲突。若未来 DSH 把其中某路径升级成 exact 路由，插件注册会抛 duplicate 错误（只影响本插件加载，不影响引擎）。

**人设/记忆共用的实证**：`dsh --profile web --dump-config` 显示 web profile 加载了 `persona-dafeiyu`（行 1477 附近）与 `memory`（`dsh-fish-memory`，行 1483 附近）；`/root/.dsh/profiles/web/package.json` 的 dependencies/bundles 包含 `dsh-persona-dafeiyu`、`dsh-fish-memory`。插件只是取用同一引擎的会话/Agent，不重复注入记忆前缀（旧网关的 `memoryPrefix` 不搬，避免二重记忆）。

## 4. 路由与旧契约映射

静态：`GET /xiaoxi/*` → `/root/workspace/xiaoxi-wechat`（只读；index.html no-store，其余 60s；防路径穿越）。

| 旧接口 | 插件内实现 | 字段/说明 |
|---|---|---|
| `POST /api/login` | `checkPin` + `Set-Cookie` | `{pin}`→`{ok:true}`；cookie `xiaoxi_auth=sha256('xiaoxi:'+PIN)`，与旧 7788 **同名同值**（同 host 的 cookie 共享；但新页面源 localStorage 独立，首次仍要输一次旧 PIN） |
| `GET /api/history?limit=&before=` | `sessionController.events()` → `mapHistoryRecords` | `{ok,messages,hasMore,total,title,status}`；`before` 按 seq 数字解析，非数字忽略 |
| `GET /api/events` | `sessionController.follow({activate:true, assistantStream:true, maxMessages:100})` | SSE：`retry: 2000`；`hello`、`status`、`message`、`update`(live 增量)、`tool`、`title`；每 15s `: ping`；断开 abort |
| `POST /api/send` | `sessionController.prompt()` | body `{text,attachments,quote,async,steer?}`；`running` 或 `steer:true`→`mode:'steer'`，否则 `'queue'`；立即返回 `{ok:true,queued:true,steer,id}`；`id` 即 `requestId` |
| `POST /api/cancel` | 先查 `state.running`；否则 409；再 `cancel({sessionId})` | `{ok:true}`；引擎取消保留 inbox（queue 不清） |
| `POST /api/upload` | dataURL→插件 `uploadDir` | 返回 `{ok,attachment:{id,name,mime,size,kind,dur?}}`；kind ∈ image/voice/text/video/file |
| `GET /api/att?id=` | 插件自己的 uploads；其次历史里见过的引擎 attachment ref | cookie 或 `?pin=`（兼容 WebView 图片请求）；引擎 ref 用 `attachments.readImage/readFileStream` |
| `POST /api/asr` | ffmpeg→16k wav → `speechController.transcribe` | `{data:dataURL}`→`{ok,text}`；服务缺失 503 |
| `POST /api/tts` | `textToSpeech.resolve/synthesize`，PCM 包 WAV | 返回 voice 附件；**当前 web profile 未加载 TTS 插件 → 503**（前端自动朗读用浏览器 speechSynthesis，不受影响） |
| `POST /api/recall`、`POST /api/delete` | 明确 501 | 本体会话日志只追加，不伪造成功；建议后续在前端隐藏这两个按钮 |
| `GET/POST /api/proactive` | 仅插件私有开关 | 无真实“主动发消息”实现（与旧网关的差异，前端只展示开关） |
| `GET /api/export?format=json\|html` | 分页拉全量并映射 | JSON：`{ok,version,exportedAt,title,count,messages}`；HTML 为简版 |
| `POST /api/import` | 501 | 不把外部消息塞进本体会话 |
| 新增 `GET /api/sessions` | `sessionController.list()` | `{ok,bound,items:[{sessionId,title,updatedAt,running,blank,cwd}]}` |
| 新增 `GET/POST /api/session` | 查看/切换绑定会话 | 配置 `sessionId` 固定时 POST 返回 409 |
| 新增 `GET/POST /api/model` | 读 `agent.model.current()` / 调 `selectModel()` | 会话级共享模型/思考档位；WeChat 后续选择器接这里 |

### 消息字段映射

DSH `SessionWireEvent` → 微信外壳消息对象 `{id, role, text, time, attachments?, quote?, recalled?, voice?, live?, readAt?}`：

| 旧字段 | 来源 |
|---|---|
| `id`（用户） | `user/message.data.source.rpcId`（由我们的 `requestId` 写入）优先，否则 `data.id` |
| `id`（助手） | `assistant/message.data.message.id`；正在流式时为 `live:<attemptId>`，该 attempt 的 `assistant/message` 落到同 seq 时复用这个 id（之后刷新历史变回 `message.id`） |
| `role` | `user/message`→user（只保留 `source.kind==='user'|'retry'`，agent 注入上下文不显示）；`assistant/message`→assistant |
| `text` | `content` 里 `type:'text'` 的块拼接（忽略 reasoning / tool-call 块） |
| `time` | 事件 `time` |
| `attachments` | `image`/`file` 内容块 → `{id: attachmentId, name, mime, size, kind}` |
| `quote` | 旧的引用仅在**发送时**按旧网关格式写成文本前缀 `[哥引用了…：「…」]`；历史/SSE 不再还原成结构化 quote（限制） |
| `recalled` / `readAt` / `voice` | 约定字段保留但暂不产出（引擎无对应事件；旧网关的“已读”是私有状态） |

- 压缩/替换（`surfaceOp:{op:'replace',startSeq,endSeq}`）的旧节点会被过滤，避免历史里重复显示。
- `system` 角色不映射；`tool/call`→SSE `tool` 事件（前端显示“小汐在忙…”）；`turn/start`→`status:thinking`，`turn/end`→`status:idle`；`session/title`→`title` 事件。
- `assistant-stream` 帧→`update`（`live:true` 累积 text）；end 时登记 `seq→live id`；放弃/失败帧以 `live:false` 收尾。
- 历史里的消息 id 稳定（用户=rpcId、助手=message.id）；WeChat 与 Web UI 各自消息 id 体系不同但共用同一日志，刷新后一致。

## 5. 会话 id 选择

- **推荐**：插件配置 `sessionId` 显式钉住 Web 端当前主会话，保证两端看同一段对话。
  - 采样时（2026-12-26 16:09–16:19）`/root/.dsh/sessions/--root-workspace--/` 最新目录是 `a75292de-367c-4690-b40a-2a47b9d849ed`（与本轮开始时间一致，推测是当前主会话）。**安装后以 `GET /api/sessions` 的返回为准**，不写死。
- **留空回退**：首次绑定 `sessionController.list()` 中最新的非空普通会话（过滤 `parentSessionId` 与 `origin==='subagent'`；可配 `cwd` 偏好），写入 `/root/.dsh/xiaoxi-unify/state.json`，以后不自动换。
- **切换**：`POST /api/session {sessionId}`（先 `list()` 校验存在）；`GET /api/sessions` 列出可选会话。配置 `sessionId` 非空时以配置优先，POST 返回 409。
- **不自动新建会话**：避免出现“微信专用会话”或两份会话；如以后需要，可在配置/接口里显式调用 `sessionController.create()`，同样是本体里的普通会话（Web 列表可见），不是独立存储。
- 旧 7788 的会话 id（`xiaoxi-…`）不存在于 DSH 0.3.0 本体；旧聊天记录在旧网关自己的 `messages.json`，本轮不迁移（另案只读导入）。

## 6. “Web UI 和微信外壳同时开”的并发

- **消息不丢**：两个入口都走同一个 `agent` 的 inbox（`followup`/`steer`），入队即 `accepted`；HTTP 的 `/api/send` 只等到入队，不等整轮回复；回复经各自 SSE `follow` 推送。
- **不乱序**：消息真正进入会话日志的顺序由 inbox claim 顺序决定，事件 `seq` 单调；两端 SSE 读同一事件源，看到的顺序一致。乐观消息用 `requestId` 对齐服务端 `rpcId`，避免“临时消息 + 服务端消息”重复。
- **不互相卡死**：每个 SSE 连接独立 `AbortController`；某端断开只 abort 自己的 `follow`，不影响 Agent、不影响另一端。取消只 abort 当前活动，`keepInbox:true` 保留队列。
- **忙时插话**：`running` 时默认 `steer`（下一步生效）；空闲或刚排队尚未启动时 `queue`（下一轮），同一端连发按到达顺序处理。
- **重复提交**：`requestId` 幂等；前端未显式传时插件生成 `wx-<uuid>`。
- **已知边界**：若 Web 端切到另一个会话、微信仍绑原 `sessionId`，两边会各自和不同会话说话（本体仍是同一个）。这是“绑同一会话”策略要钉死 `sessionId` 的原因。
- 两端同时触发标题生成时，`session/title` 最新胜，事件流一致。

## 7. 模型 / 思考档位是否共用

- **是，会话级共享**。`model/selection` 是会话事件，`selectModel` 改的就是这一会话；两端读同一 `agent.model.current()`。WeChat 目前 UI 没有模型选择器，就沿用 Web 端设置即可。
- 以后 WeChat 加选择器**必须**调 `/api/model`（插件内 `sessionController.selectModel`，携带 provider/model/`reasoningEffort`，省略=Auto/适配器默认），不能自存一份配置。
- 生效边界：选择在“下一个尚未开始准备的 step”生效；循环在 step 准备时固定 route/effort，之后拒绝修改（`agent-loop/src/agent.ts:618-621`）。
- profile 里加载了 `token-thrift` 的自适应 effort 策略，可能按步调节实际 reasoning；**记录的选择是共享的，但每一步实际 effort 还受该策略影响**。
- 模型可用性校验由 `sessionController.selectModel` 内部做（不可用会抛错）。

## 8. 附件 / 语音 / 图片接口复用

- **图片**：`/api/upload` 存到插件目录；`/api/send` 把图片作为 `{type:'image', mediaType, data:base64, name}` 交给 `prompt`，引擎准入时转持久 `ImageAttachmentRef`（不依赖模型能力校验由引擎做，模型不支持会 400）。历史里 `image` 块映射成附件元数据，`/api/att` 通过插件内存索引 + `attachments.readImage(ref)` 取回；Web 端发的图片也能被映射。索引重启后靠再次拉历史重建。
- **文件/文本/视频**：优先 `ctx.fileUploads.uploadStream({sessionId, data, name})` → `{receiptId}` → prompt 的 `{type:'file', receiptId}`；失败退化为文本注释本地路径（不丢消息）。**视频不抽帧**（旧网关的 `videoFrames` 私有逻辑未搬；需要时再加或让 Agent 用工具处理）。
- **语音（录进微信）**：旧前端 MediaRecorder 产出 webm/m4a 附件（`kind:voice`，text 为空）。插件用 ffmpeg 转 16k 单声道 WAV → `speechController.transcribe`（本体 SenseVoice/DeepSeek，取决于 profile）→ 文本以 `[语音消息 …]` 注入；转写失败仍存档语音并在文本中说明。`/api/asr` 同理。
- **TTS（`/api/tts`）**：`textToSpeech.resolve/synthesize` 输出裸 PCM s16le，插件包 WAV 后作为 voice 附件返回。**当前 web profile 的 dump-config 里没有 text-to-speech provider 行**，所以现在会返回 503；前端“自动读”用浏览器 `speechSynthesis`，不受影响。
- 旧网关私有逻辑不搬：记忆前缀注入、OCR、视频抽帧、语气/风格随机、学习轮、主动消息。其中记忆由 `dsh-fish-memory` 本体负责。

## 9. 鉴权

- **沿用旧 PIN**：`pinFile` 默认 `/root/workspace/xiaoxi-gateway/data/pin.txt`（或 `config.pin`）。Cookie 名 `xiaoxi_auth`，值 `sha256('xiaoxi:'+PIN)`，与旧网关一致。cookie 本身同 host 共享，但 3080/7788 是不同 origin，前端 localStorage 不共享，所以首次打开新页面仍会弹登录框——输旧 PIN 即可。
- `/api/att` 额外接受 `?pin=`（兼容 WebView 的 `<img>` 可能不带 cookie）。
- **不采用**引擎 launch token→cookie：微信外壳拿不到启动 token；插件路由 `auth:'anonymous'` 但仍受 Connection 的 Host/Origin fence（只接受 loopback/trustedHost 且同源；`rpc-host.ts:87-95`）。
- 安全注意：PIN 派生 cookie 是静态值；建议后续加随机 HMAC secret（可并行不破坏旧 cookie 名/值兼容）。服务只监听 127.0.0.1。
- 登录态失败统一 401 `{ok:false,error:'需要登录'}`（前端据此回登录页）。

## 10. 旧独立 sdk 网关（7788）如何降级 / 移除

1. **先并存**：unified 装好并验证前，7788 保持运行，是回退路径。
2. **切入口**：微信外壳 WebView 地址从 `http://127.0.0.1:7788/` 改为 `http://127.0.0.1:3080/xiaoxi/`（同 host，PIN/cookie 不变；旧设置里如存过 `settings.server=...:7788` 要清掉）。前端代码原则上不用改。
3. **验证**：Web UI 与微信同时在线收发一轮、上传图片/语音、取消、切换会话不变。
4. **停旧网关**（需用户确认）：停 7788 进程、从开机自启/看护脚本移除；旧目录与 `/root/qq-bridge/memory` **只读归档，不删**。
5. **记忆**：旧 QQ 82 条在 qq-bridge 记忆文件，本体 fish-memory 151 条在 `/root/.dsh/fish-memory/ws_--root-workspace--.json`；unified 只用后者。旧记录合并是单独、不可覆盖的迁移任务，本轮不碰。
6. **旧聊天记录**：`xiaoxi-gateway/data/messages.json` 不自动导入；如需保留可后续做只读导出/展示，不要写进本体会话日志来伪造历史。

## 11. 风险

- **路径冲突未来风险**：DSH 未来若把 `/api/login` 等变成 exact 路由，插件注册 duplicate 会加载失败（只影响本插件）；升级后先跑 mock 再上引擎。
- **内部 API 变动**：依赖 `sessionController` 方法名与事件结构（0.3.0-rc.2）；升级需复核第 3 节。
- **SSE 在后台冻结**：Android WebView 后台可能断流；前端已有重连+重拉历史逻辑，插件 snapshot 也会推历史消息去重兜底。
- **语音**：SenseVoice 首次加载慢/不可用、ffmpeg 转码失败 → 降级存档，不丢消息；TTS provider 缺失 → 503。
- **角色一致性**：WeChat 与 Web 使用同一会话、同一 profile，人设/记忆/工具一致；但旧网关的“语气随机/老事浮现”等额外前缀不会有了（这些本是旧壳逻辑）。
- **撤回/删除/导入不可用**：日志只追加；前端按钮仍会显示，调用返回 501。上线前建议在前端隐藏。
- **消息映射限制**：`readAt`/`voice`/结构化 `quote` 不产生；`recalled` 无。

## 12. 下一步顺序（★=需要用户/主代理确认）

0. 已做：骨架 + 离线 mock（`ALL MOCK TESTS PASSED`）。
1. ★ 安装 bundle：`/root/workspace/xiaoxi-unify` 目录（Plugins → Add plugin，或 `plugin_manager install_bundle` 传绝对路径）。此操作会改 web profile 的依赖/patch → 需要 profile 重组/重载（可能自动，不需要重启进程；若必须重启 3080 会中断当前会话，先确认）。
2. 安装后只读验证：
   - `GET http://127.0.0.1:3080/xiaoxi/` → 200 静态页
   - `POST /api/login`（旧 PIN）→ 200 + Set-Cookie；`GET /api/sessions` 看 `bound`
   - `GET /api/history`（刷新看字段）与 Web UI 当前会话一致
   - （可选）真实发一条测试消息，用户确认会进真实会话历史
3. 把 `config.sessionId` 设为 Web 当前主会话 id，重载插件配置。
4. 真实并发验收：两端同时发、忙时插话、取消、上传图片/语音、切会话。
5. 确认后外壳改地址到 `3080/xiaoxi/`，停 7788。
6. 后续改进：前端隐藏撤回/删除；持久化 att 索引；会话选择 UI；记忆迁移另案。

**重启要求**：安装前零重启；安装/重载插件需要 profile recomposition（由 `install_bundle`/`set_plugin` 的结果决定，可能无需重启 3080）；只有插件加载失败需要重启 3080 时，先停再起会中断当前会话——用户确认再做。

**回滚**：Plugin Manager disable/remove 本 bundle（或删 profile 里对应行 + 重装依赖）；插件自带路由随即注销，`/api/*` 回到引擎自己的 Typert `/api` 路由，`/xiaoxi/` 404；旧 7788 保持可回退。插件只写 `/root/.dsh/xiaoxi-unify/`（state.json 与 uploads），不写本体记忆/会话库。

## 13. 骨架文件

```
/root/workspace/xiaoxi-unify/
├── package.json        # bundle manifest（dsh.bundle.patch，engines.dsh ^0.3.0-rc.2）
├── cordis.patch.yml    # 插入 id=xiaoxi-unify 的 Host 行与默认配置
├── index.js            # Cordis 入口：ctx.inject(['webServer','sessionController']) 注册路由
├── lib/config.js       # 配置默认值/校验
├── lib/http.js         # HTTP 小工具（JSON/body/dataURL/错误映射/安全比较）
├── lib/auth.js         # PIN + xiaoxi_auth cookie（与旧网关一致）
├── lib/store.js        # 插件私有 state.json（绑定会话、proactive 开关、上传元数据）
├── lib/map.js          # 事件→旧消息/SSE 映射、压缩替换过滤、live 流文本
├── lib/routes.js       # 全部 /api/* 与 /xiaoxi 静态路由实现
├── test/mock.mjs       # 假 ctx + 假 sessionController 的离线冒烟
├── README.md           # 快速说明/验证/回滚
└── DESIGN.md           # 本文件
```

## 14. 验证命令（不触碰线上）

```bash
cd /root/workspace/xiaoxi-unify && node test/mock.mjs   # ALL MOCK TESTS PASSED
```
