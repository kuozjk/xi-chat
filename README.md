# 汐（xi-chat）

更像真人的聊天客户端：Flutter 界面 + 自带的 DSH 引擎环境（Android）。

> 当前阶段：技术验证（0.1.0）。界面和功能还在做，未发布。

## 文档
- [设计定稿](docs/spec.md)
- [UI 设计](docs/ui-design.md)
- [功能清单](docs/feature-plan.md)

## 构建
云端：GitHub Actions（`.github/workflows/build-apk.yml`）自动打 debug APK，产物在 Actions 里下载。
本地需要 Flutter SDK、Android SDK 和 JDK 17，然后 `flutter pub get && flutter build apk --debug`。


## 现在做到哪了
见 [docs/progress.md](docs/progress.md)。体验版（dev 包 `cn.xiaoxi.chat.dev`）能连旧汐 App 的引擎（3082），也能试着启动自带引擎（3083，首次要选 `xiaoxi-rootfs-arm64-v8a.tar.xz` 解包）。

## 云端构建产物
Actions 的 `Build APK` 成功后，可用 `tools/watch_build.py` 等构建并下载 APK：

```bash
GITHUB_TOKEN=xxx python3 tools/watch_build.py [提交前缀] [输出路径]
```

## 开源协议
MIT（见 LICENSE）。
