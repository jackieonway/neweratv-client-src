# 开发与构建

[项目首页](../README.md) · [测试指南](TESTING.md)

## 准备工程

使用 Flutter 3.47.9 stable 和 Dart 3.13.7。在项目根目录执行以下命令。

```sh
flutter doctor -v
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

`lib/core` 包含网络、平台、主题和导航基础设施。`lib/features` 按账号、发现、日历、搜索、点播、直播、本地空间、个人资料和后台管理组织。界面位于 `ui`，状态和业务规则位于 `domain`，接口与持久化位于 `data`。应用组装入口为 `lib/app.dart`。

版本名取自 `pubspec.yaml`。需要区分同一版本的候选包时，在构建命令中追加 `--build-number` 并指定递增整数。保留锁文件，勿将密钥、站点凭据、生成目录和安装包加入仓库。

## Android 与 Android TV

配置 JDK 21、Android SDK、平台 36 和项目指定的 NDK。使用与宿主系统匹配的工具链。手机与电视共用包名 `com.github.jackieonway.neweratv`。电视桌面通过 Leanback 入口启动。

```sh
flutter build apk --release --split-per-abi --no-pub
flutter build apk --release --no-pub
python3 tool/apk_manifest.py build/app/outputs/flutter-apk "$ANDROID_HOME/build-tools/36.0.0"
```

分架构输出为 `app-armeabi-v7a-release.apk`、`app-arm64-v8a-release.apk`、`app-x86_64-release.apk`，通用输出为 `app-release.apk`。校验脚本使用 Python 3.11 或更高版本，检查三个分架构包的架构、包名、版本、证书和摘要。按实际安装版本调整 Build Tools 目录。

本地构建和源码仓候选 APK 使用调试签名。正式发布由源码仓的标签工作流重新签名并检查证书，详见[构建与发布](RELEASING.md)。

## Windows x64

安装 Visual Studio 的「使用 C++ 的桌面开发」工作负载及 Windows SDK。启用插件符号链接支持。首次构建需要取得媒体插件指定的 libmpv 和 ANGLE 依赖。

```powershell
flutter build windows --release --no-pub
Compress-Archive -Path build/windows/x64/runner/Release/* -DestinationPath NewEraTV-windows-x64.zip
```

分发时保留可执行文件、所有运行库和 `data`。解压到新目录检查启动和媒体播放。

## Linux x64

Ubuntu 26.04 构建环境可按以下方式准备。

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

最低目标为 iOS 15 和 macOS 12。使用 macOS、Xcode 和对应 SDK 构建。可在[多平台构建工作流](../.github/workflows/build.yml)中生成站外分发包。

```sh
flutter build ios --release --no-codesign --no-pub
flutter build macos --release --no-pub
```

未签名的 iOS 应用仅用于构建检查。实机安装需要有效的开发团队和签名配置。分发 macOS 应用时还需核对签名、沙盒权限和公证要求。
