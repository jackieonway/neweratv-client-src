#!/usr/bin/env bash
# 在对应平台的运行器上构建一个目标。Windows 使用 Git Bash。
set -euo pipefail
target=$1
number=$2
[[ "$number" =~ ^[1-9][0-9]*$ ]] || exit 2
mkdir -p dist
build() {
  flutter build "$@" --release --no-pub --build-number="$number"
}
case "$target" in
  android)
    build apk --split-per-abi
    apk=build/app/outputs/flutter-apk
    for abi in arm64-v8a armeabi-v7a x86_64; do
      cp "$apk/app-$abi-release.apk" "dist/android-$abi.apk"
    done
    build apk
    cp "$apk/app-release.apk" dist/android-universal.apk
    ;;
  linux)
    build linux
    bundle=build/linux/x64/release/bundle
    test -x "$bundle/neweratv"
    ldd "$bundle/neweratv" > build/ldd.txt
    if grep -F 'not found' build/ldd.txt; then exit 1; fi
    tar -C "$bundle" --transform='s,^\.,NewEraTV,' -czf dist/linux-x64.tar.gz .
    ;;
  windows)
    build windows
    runner=build/windows/x64/runner/Release
    test -f "$runner/neweratv.exe"
    test -f "$runner/flutter_windows.dll"
    (cd "$runner" && 7z a -tzip "$OLDPWD/dist/windows-x64.zip" .)
    ;;
  ios)
    build ios --no-codesign
    stage=$(mktemp -d)
    mkdir "$stage/Payload"
    ditto build/ios/iphoneos/Runner.app "$stage/Payload/Runner.app"
    ditto -c -k --keepParent --norsrc "$stage/Payload" dist/ios-unsigned.ipa
    unzip -tq dist/ios-unsigned.ipa 'Payload/Runner.app/Info.plist'
    ;;
  macos)
    build macos
    app=build/macos/Build/Products/Release/NewEraTV.app
    test -x "$app/Contents/MacOS/NewEraTV"
    ditto -c -k --keepParent --sequesterRsrc "$app" dist/macos.zip
    ;;
  *) echo "未知构建目标 $target" >&2; exit 2 ;;
esac
