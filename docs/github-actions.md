# G6618 云端构建与草稿发布

## 日常使用

- 本分支推送运行固件和两端上位机。合并到 main 后，普通 main 推送只做固件，文档更新跳过。没有 PR 写入令牌。
- 合并前：GitHub → Actions → G6618，选对应提交。可在 Artifacts 下载 firmware、Windows、Linux（保留 7 天）。已成功构建的历史运行可查看日志。
- 合并后：Actions → G6618 → Run workflow，选择含本工作流的分支。默认只构建，勾选 draft 会创建草稿。手动任务额外执行宿主测试。默认分支必须先包含本工作流，才有手动按钮。
- 版本发布：同步下述版本，推送同名 vX.Y.Z 标签也会构建草稿；推标签本身会使标签可见。只想要草稿用手动入口，不必先打标签。
- 在 codex/cicd-0.3.24 上首次部署不用修改 main：仅此分支允许提交标题以 `release(draft):` 开头触发草稿。普通推送不创建草稿。触发后等待所有检查，进入 Releases 查看带 Draft 标识的条目；不会自动发布。
- 同名草稿、已发布记录和指往其他提交的同名标签都不覆盖。失败先查 Actions 首个红色步骤；如已生成不完整草稿，先人工检查，不要直接发布。新版本改版本号；不要移动已有发布标签。

## 版本与构建源

- 软件版本是 Gui/Cargo.toml 的 workspace.package.version，同步 Gui/Cargo.lock 内的本地包、Gui/app/pubspec.yaml、Gui/app/windows/runner/Runner.rc 与 App/Comm/terminal/Inc/app_terminal.h。构建前执行 python3 scripts/ci/version.py（Python 3.11+）。历史 v1.0.0 在本地已指向旧提交，未来正式版本先决定如何保留历史，不要强推旧标签。
- OTA 的 IMAGE_VERSION 仍为完整 Git 历史计数，不是 0.3.24；跨分支计数可能相同，复现时还要核对提交 SHA 和清单。
- 由 .github/hpm/Dockerfile 固定 Linux 工具链（riscv-collab 2026.02.13，GCC 15.2.0）与 HPM SDK v1.12.1 的上游提交。包含本机 FreeRTOS PLIC 边界检查、trap 诊断、向量表末端三处补丁，逐文件核对 SHA-256。与 Windows 本机 GCC 13.2.0 不同，不能认定固件字节相同。
- 镜像只在 .github/hpm/ 或 toolchain.yml 改动或手动启动 HPM toolchain 时重新构建。审阅其 Summary 的两列内容，确认 SDK 变更及日志后复制到 .github/hpm.lock 提交；第一列为目录内容哈希，第二列为 GHCR 镜像 digest。常规工作流仅读取该摘要，不用 latest；不要删除正在使用的镜像。
- 两端使用 Flutter 3.47.9、Rust 1.99.1 和各自的锁文件。Linux 采用 Ubuntu 22.04 x64；本地已有相同工具链时可在根目录执行 `bash Gui/scripts/package_linux.sh "$(git rev-list --count HEAD)"`，此前应在 Gui/app 执行 flutter pub get --enforce-lockfile 并已生成 build/output。Windows 使用 Gui/scripts/package_windows.ps1。
- Windows 和 Linux 只下载同次运行的 firmware，不使用提交前的 build/ 或历史 releases/。草稿校验 ZIP、tar.gz、YAML、内置 OTA、A/B 槽和版本，附完整固件、独立 OTA、两端上位机和 SHA256SUMS.txt。说明模板见 scripts/ci/notes.md。工作流不接触硬件、不烧录。

## GitHub 权限及验收

- 使用仓库自带 GITHUB_TOKEN。普通固件任务 contents: read、packages: read；仅镜像构建 packages: write，草稿任务 contents: write。无需自建 PAT。
- 如 Actions 被禁用：Settings → Actions → General，允许本仓库运行 Actions 和官方 actions/*。若 GHCR 报 403：进入账户 Packages → g6618-hpm → Package settings → Manage Actions access，检查此仓库读取及写入权限。不要把 Token 写进工作流。
- Linux 可解压后运行 ./Alice_Dynamic --check。发布前分别启动两个平台的应用，检查 USB 识别、参数读取、固件升级与回退；确认板卡启动布局及兼容的 MIT 量程，再按 [验收清单](protection-minimal.md) 测试。构建通过不是上机验收结论。
