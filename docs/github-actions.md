# G6618 云端构建与草稿发布

## 日常使用

- 普通 main 代码推送只构建固件，文档更新跳过。试包：Actions → G6618 → Run workflow，选择 main；默认只构建，勾选 draft 才创建未发布的预发布草稿。手动任务额外执行宿主测试。
- 在对应运行的 Artifacts 下载 firmware、Windows、Linux（保留 7 天）。Actions 附件独立于草稿，公开仓库的附件并非私密。
- 也可以推送与提交计数匹配的 v0.X.Y 测试标签触发草稿；标签本身会公开。只想要草稿时请用手动入口，不需要先打标签。
- 同名草稿、已发布记录和指往其他提交的同名标签都不覆盖。失败先查 Actions 首个红色步骤；如已生成不完整草稿，先人工检查，不要直接发布。新版本改版本号；不要移动已有发布标签。

## 版本与构建源

- 测试版只有一个版本来源：完整历史的 `git rev-list --count HEAD`。整数 N 用于 OTA，软件版本为 `0.(N // 100).(N % 100)`；fw349 → v0.3.49，fw350 → v0.3.50，fw400 → v0.4.0。不使用浅克隆，跨分支复现还要核对提交 SHA。
- 运行 `python scripts/ci/version.py` 只读查看。CI 在临时检出中加 `--stamp` 同步终端、Rust 工作区和锁文件、Flutter（+N）、Windows 版本资源。源文件中的数值仅为离线回退。手工在本地发布时请在全历史的临时副本先执行 `python scripts/ci/version.py --stamp`，不要把临时版本变更提交回来。
- 从此版本开始使用新规则，旧归档不改写。v1.0.0 保留给正式版；正式发布前需显式切换版本策略，当前工作流不会发布正式版。
- 由 .github/hpm/Dockerfile 固定 Linux 工具链（riscv-collab 2026.02.13，GCC 15.2.0）与 HPM SDK v1.12.1 的上游提交。包含本机 FreeRTOS PLIC 边界检查、trap 诊断、向量表末端三处补丁，逐文件核对 SHA-256。与 Windows 本机 GCC 13.2.0 不同，不能认定固件字节相同。
- 镜像只在 .github/hpm/ 或 toolchain.yml 改动或手动启动 HPM toolchain 时重新构建。审阅其 Summary 的两列内容，确认 SDK 变更及日志后复制到 .github/hpm.lock 提交；第一列为目录内容哈希，第二列为 GHCR 镜像 digest。常规工作流仅读取该摘要，不用 latest；不要删除正在使用的镜像。
- 两端使用 Flutter 3.47.9、Rust 1.99.1 和各自的锁文件。Linux 采用 Ubuntu 22.04 x64；本地已有相同工具链时可在根目录执行 `bash Gui/scripts/package_linux.sh "$(git rev-list --count HEAD)"`，此前应在 Gui/app 执行 flutter pub get --enforce-lockfile 并已生成 build/output。Windows 使用 Gui/scripts/package_windows.ps1。
- Windows 和 Linux 只下载同次运行的 firmware，不使用提交前的 build/ 或历史 releases/。草稿校验 ZIP、tar.gz、YAML、内置 OTA、A/B 槽和版本，直接附版本化 CAN 协议、Bootloader BIN 和带符号的 ELF、单文件 OTA、独立调试 ELF、两端上位机和 SHA256SUMS.txt，共 8 项，不再附固件 ZIP。说明模板见 scripts/ci/notes.md。工作流不接触硬件、不烧录。

## GitHub 权限及验收

- 使用仓库自带 GITHUB_TOKEN。普通固件任务 contents: read、packages: read；仅镜像构建 packages: write，草稿任务 contents: write。无需自建 PAT。
- 如 Actions 被禁用：Settings → Actions → General，允许本仓库运行 Actions 和官方 actions/*。若 GHCR 报 403：进入账户 Packages → g6618-hpm → Package settings → Manage Actions access，检查此仓库读取及写入权限。不要把 Token 写进工作流。
- Linux 可解压后运行 ./AliceDynamic_G6618 --check。发布前分别启动两个平台的应用，检查 USB 识别、参数读取、固件升级与回退；确认板卡启动布局及兼容的 MIT 量程，再按 [验收清单](protection-minimal.md) 测试。构建通过不是上机验收结论。
