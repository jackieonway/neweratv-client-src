# 开发与构建

[项目首页](../README.md) · [测试指南](TESTING.md) · [构建与发布](RELEASING.md)

## 准备工程

使用 Flutter 3.47.9 stable 和 Dart 3.13.7。工具脚本使用 Python 3.11 或更高版本。在源码仓根目录执行以下命令。

```sh
flutter doctor -v
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub -j 2
```

`lib/core` 包含网络、平台、主题和导航基础设施。`lib/features` 按账号、发现、日历、搜索、点播、直播、个人资料和后台管理组织。界面位于 `ui`，状态和业务规则位于 `domain`，接口与持久化位于 `data`。应用组装入口为 `lib/app.dart`。

`pubspec.yaml` 的 `version` 采用「版本名+构建号」。本地构建默认使用这两个值，`--build-number` 可覆盖构建号。GitHub Actions 通过 [打包脚本](../tool/package.sh)传入工作流计算的构建号。版本更新时按[发布前核对清单](RELEASING.md#准备版本)同步界面和文档。

保留依赖锁文件。个人 SDK 路径、密钥、站点凭据、生成目录和安装包留在仓库外或忽略目录中。

## Android 与 Android TV

与流水线一致，配置 JDK 21、Android SDK Platform 36、Build Tools 36.0.0 和 NDK 28.2.13676358。使用与宿主系统匹配的工具链。手机与电视共用包名 `com.github.jackieonway.neweratv`。电视桌面通过 Leanback 入口启动。

```sh
flutter build apk --release --split-per-abi --no-pub
flutter build apk --release --no-pub
python3 tool/apk_manifest.py build/app/outputs/flutter-apk "$ANDROID_HOME/build-tools/36.0.0"
```

分架构输出为 `app-armeabi-v7a-release.apk`、`app-arm64-v8a-release.apk`、`app-x86_64-release.apk`，通用输出为 `app-release.apk`。校验脚本检查三个分架构包的架构、包名、版本与证书并输出摘要。正式签名步骤额外核对通用包。按实际安装版本调整 Build Tools 目录。

本地构建和源码仓候选 APK 使用调试签名。正式发布由源码仓的标签工作流重新签名并检查证书，详见[构建与发布](RELEASING.md)。

## Windows x64

安装 Visual Studio 的「使用 C++ 的桌面开发」工作负载及 Windows SDK。启用插件符号链接支持。首次构建需要取得媒体插件指定的 libmpv 和 ANGLE 依赖。

```powershell
flutter build windows --release --no-pub
Compress-Archive -Path build/windows/x64/runner/Release/* -DestinationPath NewEraTV-windows-x64.zip
```

分发时保留可执行文件、所有运行库和 `data`。解压到新目录检查启动和媒体播放。

## Linux x64

流水线使用 Ubuntu 24.04。本地 Ubuntu 26.04 构建环境可按以下方式准备。

```sh
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libepoxy-dev libsecret-1-dev
flutter build linux --release --no-pub
tar -C build/linux/x64/release --transform='s/^bundle/NewEraTV/' -czf NewEraTV-linux-x64.tar.gz bundle
```

运行环境需要 D-Bus、Secret Service 和可用的桌面密钥环。Ubuntu 26.04 可安装以下运行依赖。

```sh
sudo apt install libgtk-3-0t64 libmpv2 libepoxy0 libsecret-1-0 gnome-keyring fonts-noto-cjk fonts-noto-color-emoji
tar xzf NewEraTV-linux-x64.tar.gz
ldd NewEraTV/neweratv
./NewEraTV/neweratv
```

打包前检查程序与插件的动态依赖。主程序从 `$ORIGIN/lib` 加载运行库，插件从 `$ORIGIN` 加载同目录依赖。避免将构建机专用 JDK 或临时路径写入发行包。

## iOS 与 macOS

最低目标为 iOS 15 和 macOS 12。流水线在 Intel Mac 上使用 Xcode 26.3 和对应 SDK 构建。可在[多平台构建工作流](../.github/workflows/build.yml)中生成站外分发包。

```sh
flutter build ios --release --no-codesign --no-pub
flutter build macos --release --no-pub
```

iOS 构建生成未签名的 `Runner.app`，流水线将其打包为含 `Payload/Runner.app` 的 IPA。实机安装需要有效的签名证书和描述文件。macOS 构建生成 `NewEraTV.app`，流水线将其压缩为 ZIP，未进行 Developer ID 公证。
