# G6618 v1.0.0 发布说明

本版将 HPM53M1 固件、Alice Dynamic Windows 上位机和 A/B OTA 包放在同一个版本下维护。软件版本为 1.0.0，OTA 头中的整数是源码提交计数，二者不可互换。

## 合并范围

- 以 `main@622fc55` 为基线，纳入 `feat/host-tool@3dc0d1e`、`feat/foc-v1@47a98e5`。USB Bulk、A/B 引导及 RTOS 基础分支已在历史中，未重新引入旧 FreeRTOS 测试任务和备份分支。
- 保留 USB Bulk 遥测、CDC 终端、参数导入和双槽升级，合入热降额、堵转保持及再生限制。上位机和 RTT 补齐故障显示。CAN / USB 切换模式不能绕过已生效的 STALL HOLD；显式失能仍然有效。
- 统一编码器首错快照、短时无效样本处理、CAN 收包预算及超时丢弃。故障码 F 不只代表编码器；结合原始 D0..D7、角度有效位和故障位定位。无效位置优先保留最后可信角，无可信值时回报零附近的 0x7FFF。不要把故障帧作为新的位置样本。详见 [CAN 协议](can-protocol_v0.1.1.md)。

## 升级前必读

1. 核对板号、启动布局、当前固件和参数来源。停机备份原镜像、参数、逐台标定和补偿表。已有兼容 A/B 引导的设备用 `g6618_firmware.ota`，升级后核对 `dfu show` 的运行槽、确认状态及镜像版本。没有 A/B 引导的设备不能直接使用 OTA。独立应用、槽镜像、引导镜像地址不同，禁止互换；首次部署引导涉及整片擦除，不属于本次自动构建。
2. 配置入口是 `config/G6618_cfg.yaml`。合入 12 项 `motor.protection.*`；`software.storage: keep` 时旧 MPRM 按支持的记录长度读取已有前缀，新增字段采用出厂值。FENC 和 MOTN 独立，升级后分别核对，不能仅凭 YAML 认定标定有效。旧固件未必能读取新版保存的加长记录。
3. **出厂配置 `software.fault.actions_enable: false` 为告警模式**，不能据此认为 HOLD / TRIP 策略已启用。逐台核对 `fault policy show`。启用动作后，HOLD 不等于断电，清除后旧目标可能继续执行。先确认机械状态和给定，STOP / TRIP 按停机联锁处理。
4. 先执行[台架验收清单](g6618-v1.0.0-test.md)。自动测试不能确认实机偶发错误已经消失，也不代表完成了电机带载或 OTA 断电验收。回退时使用原启动布局下已验证的镜像和对应备份，不混用不同代的参数。

## 构建与核验

[本地归档](../releases/README.md)：本版 fw304 的发布文件位于 `releases/v1.0.0/firmware/` 和 `releases/v1.0.0/windows/`，验证日志位于 `verification/`。下文的 `build/output/` 仅为新构建的输出目录。

在 Alliance-HPM-Dev 工具链环境下使用干净工作区。沿用已验证的 -Og 优化档，Release 定义 NDEBUG；更换优化档须重跑 ILM 和时序检查。

```bash
version=$(git rev-list --count HEAD)
make CMAKE_BUILD_TYPE=Release OPT_LEVEL_REL=-Og artifacts ota-package IMAGE_VERSION="$version"
bash scripts/tests/all.sh
python3 scripts/verify_host_firmware.py build/output --version "$version"
for slot in active backup; do
  bash scripts/tests/layout/check_layout.sh "build/output/slot_${slot}.elf"
  bash scripts/tests/layout/check_ilm_calls.sh "build/output/slot_${slot}.elf"
done
```

Windows 侧使用 [打包脚本](../Gui/scripts/package_windows.ps1)。从项目根目录指定 `-FirmwareVersion (git rev-list --count HEAD)`，非默认固件目录另加 `-FirmwareDirectory`。分发前核对 ZIP 旁的 SHA-256、包内 VERSION.txt 和 OTA 文件。
