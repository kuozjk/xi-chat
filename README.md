# 汐（xi-chat）

一个更像真人的聊天客户端：**Flutter 界面 + 原生桥接 + 自带的 DSH 引擎环境**（Android）。
不是微信官方应用；汐的回复由 AI 生成。

> 当前阶段：0.2.0 验证版（仓库私有）。功能和真机自测还在收尾，未正式发布。

## 功能一览
- 聊天：会话列表/新建/切换/改名/搜索、历史分页、发送、流式回复、停止、长回复分条逐条出现、「对方正在输入…」、失败恢复草稿、断线重连提示、失败原因提示 + 一键重试、复制/引用/编辑重发/朗读/保存图片、图片全屏、文件、代码块、表情
- 语音：按住或点按说话（默认转文字，可开「发语音条」直接发录音）、朗读（手机自带或 Breeze 温柔版A）、语音通话（按住说→识别→回复朗读、免提、静音）
- 权限与受阻：三档「只看看 / 先问我再动 / 放手干」、审批弹窗（允许这一次 / 这个聊天里都行 / 不许）、本聊天放行条可收回、审批记录、先出方案（计划模式）、最近失败可重试
- 像真人：动态情绪/精神/关系（只影响语气）、主动找你（早/中/晚）、拍一拍（汐会回）、朋友圈（汐发动态、点赞/评论、汐回评论）
- 人设与记忆：查看与编辑人设（覆盖设定）、查看与删除记忆
- 其他：外观（浅色/深色/跟随系统、字号、减少动画、回复节奏）、模型与思考档位、账号（DeepSeek 登录/余额/用量/充值/退出）、定时任务、插件与技能、工作区文件（浏览/上传）、备份 JSON / 导出 HTML、通知权限与后台提醒、后台保活入口、手机操控（无障碍服务）、关于页（版本/检查更新/AI 说明/隐私）
- 自带引擎：APK 内带基础运行环境 + 种子环境，首次自动解包；proot 启动 DSH web（默认 3083，开发包可连旧引擎 3082）；自动登录、健康检查、日志、进程自动重试；release 包默认连自带引擎并自动拉起

## 仓库结构
- `lib/` Flutter 代码（`pages/` 页面、`api/` 引擎客户端、`audio/` 原生音频与通知桥、`theme/` 外观、`chat/` 分条逻辑）
- `android/` 原生桥（录音/播放/选文件/通知/无障碍/引擎服务）、资源与种子
- `engine/xiaoxi-unify/` 网关插件（/api/* 兼容层：权限、审批、记忆、人设、朋友圈、计划、拍一拍、情绪等）+ node 单测
- `tools/watch_build.py` 等构建：等 CI 并下载 APK
- `docs/` 设计定稿、进度、真机自测清单、开源前清理清单

## 构建
云端：GitHub Actions 的 `Build APK` 手动触发编译并测试（省额度）：
- 开发包 `xi-chat-debug-apk`（`cn.xiaoxi.chat.dev`，默认连旧引擎 3082）
- 正式包 `xi-chat-release-apk`（`cn.xiaoxi.chat`，使用旧 App 同签名 `xiaoxi.keystore`，默认自带引擎）
- 构建时会从私有 Release 资产下载基础运行环境包（`env-base-v1`）与开发种子；签名口令从仓库 secrets 读取，均不进仓库
本地需要 Flutter SDK、Android SDK、JDK 17：`flutter pub get && flutter test && flutter build apk --debug`

等构建并下载：`GITHUB_TOKEN=<你的令牌> python3 tools/watch_build.py`（令牌只放环境变量，不要写进仓库）

## 已知限制
- 自带引擎首次准备较慢（解包基础环境 + 种子）；部分功能依赖较新插件，旧 3082 引擎需重启加载
- 发布前的清理、验收与公开流程见 [docs/release-checklist.md](docs/release-checklist.md)；真机自测见 [docs/test-checklist.md](docs/test-checklist.md)
- 未完成：朋友圈发图/定时、音色列表试听、通话后台保持、全局通知、首次模型配置界面等

## 文档
- [设计定稿](docs/spec.md) · [UI 设计](docs/ui-design.md) · [功能清单](docs/feature-plan.md) · [进度](docs/progress.md) · [自测清单](docs/test-checklist.md) · [发布前清单](docs/release-checklist.md)

## 开源协议
MIT（见 LICENSE）。第三方组件（DSH、插件、Ubuntu/Node 等）的许可与出处见后续 LICENSE/NOTICE 补全。
