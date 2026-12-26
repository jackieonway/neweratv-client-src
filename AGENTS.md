# NewEraTV 客户端协作指南

本文件适用于客户端源码仓库。使用中文沟通、编写说明和提交信息。源码仓为 [neweratv-client-src](https://github.com/jackieonway/neweratv-client-src)，安装指南与正式下载由[发布仓](https://github.com/jackieonway/neweratv-client)维护。保持应用标识 `com.github.jackieonway.neweratv`。

## 分支与合并

`main` 是稳定发布分支，禁止直接开发或提交。`dev` 用于日常开发和集成。开始工作前检查 `git status -sb` 和 `git branch -vv`。创建分支前执行 `git fetch origin --prune`，核对基线与远端是否同步。遇到分叉时先确认差异，保留本地改动。

| 场景 | 起点与合并路径 |
| --- | --- |
| 日常开发 | 小改动可直接在 `dev` 完成。独立功能和常规修复从最新 `dev` 创建 `feature/<名称>` 或 `fix/<名称>`，相关测试通过后合入 `dev`。 |
| 稳定版 Bug 修复 | 从最新 `main` 创建 `fix/<名称>`。先在修复分支验证，再将同一修复合入 `dev` 做集成验证。**两处均通过后，可将修复分支直接合入 `main`**，无需等待 `dev` 整体发版。 |
| 常规发版 | 在 `dev` 汇总版本变更和更新日志，测试及部署验证通过后再合入 `main`，优先通过 `dev → main` PR。 |

- 稳定版修复禁止将 `dev` 的其他未发布改动带回修复分支。保留修复提交的 SHA，合入 `dev` 时使用合并提交，保留修复分支直到两处验证和合并完成。
- 修复内容变动后，重新验证修复分支和 `dev`。提交 PR 前确认验证对应最新提交，写明测试范围、结果和未覆盖的平台。
- 测试失败或尚未验证的改动不得进入 `main`。合并与发布分开执行。

## 验证

- 工程使用 Flutter 3.47.9。首次运行 `flutter pub get --enforce-lockfile`。按影响范围运行 `flutter test --no-pub test/<模块>`，合并前运行静态分析和完整测试。
- 运行 `flutter analyze --no-pub`、`flutter test --no-pub`、`python3 -B -m unittest discover -s test -p '*_test.py'` 和 `python3 -B tool/audit_api.py`。原生直播缓冲测试使用 C++17。详见[测试指南](docs/TESTING.md)。
- 发布前对目标版本执行安装、启动与核心流程验证，记录平台、提交 SHA 和结果。模拟测试不能代替真实设备验证。

## 提交与发布

- 提交前检查 `git diff --cached --stat` 和 `git diff --cached --check`，只暂存任务相关文件。禁止将已删除的原型文件、截图、验收记录、个人配置、密钥或安装包写入提交历史。首次公开只使用清理后的文件，旧历史仅在仓库外备份，不得推送旧分支、标签或备份引用。
- 在 `dev` 核对 `pubspec.yaml`、设置页版本、[更新日志](RELEASE_NOTES.md)和安装说明。稳定版修复在修复分支完成对应版本变更，并同步验证到 `dev`。
- 流水线覆盖 Android 手机与电视、Windows、Linux、macOS 和 iOS。Android 正式包沿用同一签名。苹果平台使用站外分发包，明确签名和安装要求。
- 合并与发布分开执行。合入 `main` 后只运行检查与候选构建。禁止从 `dev`、功能分支、修复分支或未验证的提交发版。
- 发布前先取得发版授权，执行 `git fetch origin --prune --tags`，确认源码仓本地 `main` 与 `origin/main` 的提交一致、工作区干净，且该提交的测试、全平台构建和对应的部署验证已通过。
- 只从该 `main` 提交创建版本标签 `vX.Y.Z`，推荐使用带注释标签。标签须与 `pubspec.yaml` 的版本名和更新日志一致。只推送本次标签，禁止批量推送、移动或覆盖已发布标签。
- **推送源码仓版本标签是正式发布的唯一入口。** GitHub Actions 自动核对标签和稳定分支、构建全部平台、签名并校验安装包、生成校验和，在发布仓创建并公开同版本的 GitHub Release。源码仓的 `release` 环境负责签名和跨仓写入，发布仓只维护安装说明和下载。
- 任一平台构建、签名或校验失败均不得公开不完整的版本。发布后核对源码标签、发布仓版本、下载文件与 SHA-256。流程见[构建与发布](docs/RELEASING.md)。
