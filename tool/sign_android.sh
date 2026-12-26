#!/usr/bin/env bash
# 仅对已构建的 APK 签名。密码通过环境变量传入。
set -euo pipefail
export LC_ALL=C
input=$1
out=$2
version=$3
tools="$ANDROID_HOME/build-tools/36.0.0"
: "${NEWERATV_KEYSTORE:?未配置签名文件}"
: "${NEWERATV_STORE_PASSWORD:?未配置签名密码}"
expected=7472acb4bf8784b49a1fa191171a58a47a175903cf1b54f006a3401956f166c3
mkdir -p "$out"
for abi in arm64-v8a armeabi-v7a x86_64 universal; do
  apk="$input/android-$abi.apk"
  output="$out/NewEraTV-v$version-android-$abi.apk"
  info=$("$tools/aapt" dump badging "$apk")
  [[ "$info" == "package: name='com.github.jackieonway.neweratv' "* ]]
  [[ "$info" == *" versionName='$version' "* ]]
  archs=$(unzip -Z1 "$apk" | awk -F/ '/^lib\/[^/]+\/.*\.so$/ {print $2}' | sort -u | paste -sd, -)
  if [[ "$abi" == universal ]]; then
    [[ "$archs" == arm64-v8a,armeabi-v7a,x86_64 ]]
  else
    [[ "$archs" == "$abi" ]]
  fi
  "$tools/apksigner" sign --ks "$NEWERATV_KEYSTORE" --ks-key-alias neweratv \
    --ks-pass env:NEWERATV_STORE_PASSWORD --v4-signing-enabled false --out "$output" "$apk"
  cert=$("$tools/apksigner" verify --print-certs "$output" |
    awk '/^Signer #[0-9]+ certificate SHA-256 digest:/ {print $NF}')
  [[ "$cert" == "$expected" ]] || { echo "签名不一致" >&2; exit 1; }
  echo "$abi 校验通过"
done
