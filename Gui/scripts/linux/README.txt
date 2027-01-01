AliceDynamic_G6618 · Linux x86_64
解压整个目录，在桌面会话中运行 ./AliceDynamic_G6618，勿用 sudo 启动 GUI。
首次运行前用 ./AliceDynamic_G6618 --check 核对原始文件和动态库（修改 YAML 后会报告变化）。
构建基线：Ubuntu 22.04 x64；需要 GTK 3、libudev、libstdc++、图形驱动与中文字体。
请保留 lib/、config/ 和 firmware/ 的相对位置。USB 权限不足时检查设备访问策略。
固件：firmware/g6618_firmware.ota，仅适用于已有兼容 A/B 引导的板卡。
MIT 前馈为 ±200 N·m，不兼容 ±10 版本；默认通信失联只告警，不能替代急停。
