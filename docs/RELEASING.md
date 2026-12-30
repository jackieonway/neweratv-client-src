# 客户端构建与发布

[开发与构建](DEV_SETUP.md) · [分支与合并](../AGENTS.md) · [发布仓](https://github.com/jackieonway/neweratv-client)

## v1.1.0 兼容性核对

发布前核对[版本组合](../README.md#客户端-v110-与站点版本)和公开安装指南。用 v1.3.0 站点验证新版可写、旧版写入返回 428、双设备冲突返回 409 且旧进度不会被自动重放。回退到 v1.0.1 后无法向 v1.3.0 保存记录或收藏，回退前保留本机未同步数据。

## 准备版本

常规版本在 `dev` 汇总，稳定版修复在对应 `fix/*` 分支准备。合并和正式发布分别授权。

1. 从上次正式标签核对变更。更新 [pubspec.yaml](../pubspec.yaml) 的版本名和默认构建号。正式包的构建号由工作流传入，当前为 `GITHUB_RUN_NUMBER + 24`。核对上次正式包，确保同一架构可升级。
2. 同步[关于页](../lib/features/settings/settings_page.dart)、[站点管理](../lib/features/admin/ui/admin_shell_page.dart)和 [Windows 版本资源](../windows/runner/Runner.rc)的备用值。运行[账号](../test/ui/account_test.dart)和[管理](../test/ui/admin_test.dart)界面测试。
3. 将新版写在[更新日志](../RELEASE_NOTES.md)最上方，使用独占一行的 `## vX.Y.Z`。正文使用三级标题。发布脚本只提取匹配的二级标题到下一个二级标题之间的内容。
4. 核对[发布仓安装说明](https://github.com/jackieonway/neweratv-client#安装)中的平台、包名、签名和升级条件。若安装方式有变化，先将说明同步到发布仓的 `main`。

## 验证变更

[客户端验证](../.github/workflows/ci.yml)会在推送 `feature/**`、`fix/**`、`dev`、`main` 以及向 `dev`、`main` 提交 PR 时运行。静态分析、Flutter 测试、Python 测试、接口清单和 C++ 测试须全部通过。在 `dev`、`main` 的推送和目标为 `main` 的 PR 上还会构建全平台候选包。可从 Actions 手动运行[多平台构建](../.github/workflows/build.yml)，下载的候选包保留 7 天。

| 目标 | 候选包 |
| --- | --- |
| Android 手机与电视 | `arm64-v8a`、`armeabi-v7a`、`x86_64` 和通用 APK |
| Windows x64 | 含运行库和 data 的 ZIP |
| Linux x64 | 含 NewEraTV 目录的 tar.gz |
| macOS | 应用目录的 ZIP，未做 Developer ID 公证 |
| iOS | 含 Payload/Runner.app 的未签名 IPA，安装前需自行签名 |

## 合入稳定分支

1. 常规发版先核对 `dev` 推送检查结果。对同一提交的候选包完成部署验证，在 Actions 选择「客户端验证」，选择 `dev` 并填写已验证提交的完整 SHA。此操作记录人工确认并重新运行检查。未实际验证前不得确认。
2. 提交 `dev → main` PR。工作流对比 PR 头提交与推送检查、人工确认的 SHA。后续变更需要重新验证。
3. 稳定版修复按 [AGENTS.md](../AGENTS.md) 的双重验证路径执行。保留修复提交合入 `dev`，确认 `fix/*` 与 `dev` 的推送检查均通过，再提交 `fix/* → main`。不要把 `dev` 合回修复分支。若先前的检查因验证尚未完成而失败，完成验证后重新运行。
4. 合并后检查 `main` 的实际提交，确认「合并检查」、各平台候选构建和[部署验证](TESTING.md#安装与真机验证)全部通过。分支保护应要求 PR 和「合并检查」，禁止强推和删除。

## 推送标签发布

只有推送源码仓的新版标签会触发[正式发布](../.github/workflows/release.yml)。合并到 `main` 或手动构建仅生成候选包。

- 确认发布仓已有 `main` 和安装说明。限制源码仓的 `v*` 标签仅由授权维护者创建，禁止移动或删除。在源码仓创建 `release` 环境，仅允许受保护的版本标签使用。
- 在源码仓 `release` 环境配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_STORE_PASSWORD` 和 `PUBLIC_RELEASE_TOKEN`。前两项对应正式 PKCS#12 密钥库的单行 Base64 和密码。密钥别名为 `neweratv`，证书指纹由 [签名脚本](../tool/sign_android.sh)核验。第三项使用仅有发布仓 Contents 读写权限的细粒度令牌。严禁把凭据放进源码、日志或构建产物。
- 核对本次授权的版本和已验证的完整提交 SHA，确认两仓没有同名标签、草稿或已发布版本。在干净的源码仓 `main` 上设置 `VERIFIED_SHA` 后执行以下命令。

```bash
set -euo pipefail
git fetch origin --prune --tags
test "$(git branch --show-current)" = main
test -z "$(git status --porcelain)"
test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)"
test "$(git rev-parse HEAD)" = "${VERIFIED_SHA:?请提供已验证的 main 完整 SHA}"
tag=$(awk '/^version:/ {split($2,a,"[+]");print "v" a[1]}' pubspec.yaml)
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
rg -Fx "## $tag" RELEASE_NOTES.md
git tag -a "$tag" main -m "NewEraTV $tag"
test "$(git rev-parse "refs/tags/$tag^{commit}")" = "$VERIFIED_SHA"
git push origin "refs/tags/$tag"
```

## 核验与恢复

工作流核对源码标签、版本和检查结果，按同一提交构建所有平台，校验归档结构，重新签名 Android 包并生成 `SHA256SUMS`。发布仓的同名标签指向安装说明所在的 `main`，Release 正文链接到源码仓的对应标签。

- 等待工作流结束，核对发布仓的 8 份安装包和 `SHA256SUMS`。从公开下载页实测下载、校验、安装与启动，验证核心播放流程和同架构 Android 升级。
- 上传中断时，先核对同版本草稿、标签和已上传文件。工作流使用 `gh release create`，已有同名草稿时直接重跑可能失败。只恢复未完成的步骤，保留已公开版本和原标签。
- 已发布版本需要修复时，从稳定分支走修复流程并递增版本。需要回退时先确认数据兼容性和平台降级限制，保留上一个可用版本的下载入口。
