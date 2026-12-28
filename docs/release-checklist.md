# 开源/发布前必须做的事（自查）

## 绝不能进公开仓库 / 历史的东西
- [ ] **dev 种子** `android/app/src/main/assets/seed/xi-seed.tar.xz` 含本人 secrets / 人设 / 设置 —— 公开前必须从当前代码移除，并且**重写 git 历史**（它已经进过历史：建议用 orphan 分支重新提交干净的树，然后强制推送，或换新仓库）。只删当前文件不够。
- [ ] release 种子 `xi-seed-clean.tar.xz` 再核一遍：不含密钥、账号、记忆、私人角色、个人路径、任务、聊天
- [ ] 自测清单/文档里的暗号、手机号、api 余额、截图等
- [ ] 签名密钥 `xiaoxi.keystore`、`key.properties`（已在 .gitignore，确认历史里没有）
- [ ] `tools/watch_build.py` 用到本地 `~/.dsh/secrets/github.token` 仅路径名，无 token；确认
- [ ] 检查 `android/app/src/main/assets/engine/xiaoxi-unify/cordis.patch.yml` 与 engine 副本是否含个人配置
- [ ] 检查 `android/app/src/main/assets/engine/` 与 engine/xiaoxi-unify 的 pin 路径/默认值（发布版是否能接受）
- [ ] LICENSE 与第三方许可：DSH（MIT）、Ubuntu/Node 等基础系统的许可与出处、各处插件许可
- [ ] 隐私说明、AI 标识、非微信官方说明（关于页已放，再核）

## 发布物流
- [ ] GitHub Release 上传全量 APK（release 签名、包名 cn.xiaoxi.chat）+ 校验值 + 更新说明 + 许可证
- [ ] 关于页「检查更新」指向的 GitHub Releases 生效（公开后无需 token）
- [ ] release 资产 env-base-v1 的基础环境包可公开下载（或随 APK 内嵌，当前已内嵌进 APK）
- [ ] 清理 GitHub Actions secrets 只在私有仓库保留（公开仓库也会带 secrets，但别把值贴出来）

## 功能验收（真机）
- [ ] 按 docs/test-checklist.md 走一遍
- [ ] release 包全新安装：自带引擎自动启动 → 首次解包 → 登录 DeepSeek 账号 → 能聊天
- [ ] 自带引擎下权限/审批/记忆/人设/情绪/拍一拍/朋友圈/语音都试
- [ ] 多机型、24 小时稳定与耗电、崩溃恢复
