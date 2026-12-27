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

## 开源协议
MIT（见 LICENSE）。
