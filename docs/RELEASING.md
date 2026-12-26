# 客户端构建与发布

[开发与构建](DEV_SETUP.md) · [分支与合并](../AGENTS.md) · [发布仓](https://github.com/jackieonway/neweratv-client)

## 验证变更

[客户端验证](../.github/workflows/ci.yml)会在推送开发分支、修复分支、`dev`、`main` 以及向 `dev`、`main` 提交 PR 时运行。静态分析、Flutter 测试、Python 测试、接口清单和 C++ 测试须全部通过。在 `dev`、`main` 的推送和目标为 `main` 的 PR 上还会构建全平台候选包。可从 Actions 手动运行[多平台构建](../.github/workflows/build.yml)，下载的候选包保留 7 天。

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
4. 首次建立稳定基线时，从已验证的 `dev` 创建 `main`，随后将默认分支设为 `main`。在 GitHub 分支规则中要求 `main` 必须通过 PR、通过「合并检查」，禁止强推和删除。工作流本身不能阻止直接推送。

## 推送标签发布

仅从源码仓已通过验证的 `main` 创建版本标签，推荐带注释的标签。推送标签会立即启动[标签发布工作流](../.github/workflows/release.yml)。准备工作如下。

- 确认发布仓已有 `main` 和安装说明。限制源码仓的 `v*` 标签仅由授权维护者创建，禁止移动或删除。在源码仓创建 `release` 环境，仅允许受保护的版本标签使用。
- 在源码仓 `release` 环境配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_STORE_PASSWORD` 和 `PUBLIC_RELEASE_TOKEN`。前两项对应正式 PKCS#12 密钥库的单行 Base64 和密码。密钥别名为 `neweratv`，证书指纹由 [签名脚本](../tool/sign_android.sh)核验。第三项使用仅有发布仓 Contents 读写权限的细粒度令牌。严禁把凭据放进源码、日志或构建产物。
- 对照 `pubspec.yaml`、设置页版本和更新日志，核实当前 `main` 提交的推送检查成功。确认具备本次发布授权，再执行以下命令，替换示例版本。

```bash
set -euo pipefail
git fetch origin --prune --tags
git switch main
git merge --ff-only origin/main
test -z "$(git status --porcelain)"
test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)"
tag=v1.0.0
git tag -a "$tag" main -m "NewEraTV $tag"
git push origin "refs/tags/$tag"
```

工作流会核对标签指向、版本和检查结果，按同一源码提交构建所有平台。构建号由标签发布工作流的运行编号递增生成。正式签名和发布只在全部平台成功后执行。发布仓的同名标签指向安装说明所在的 `main`，Release 正文链接到源码仓的对应标签。

发布后核对 8 份安装包和 `SHA256SUMS`。如上传中断，检查同版本草稿并处理残留后在原工作流重试，保留源码标签及已公开版本。构建期间若 `main` 已变更，停止发布并重新核对版本。
