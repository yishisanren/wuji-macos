# OPDRimeBridge 与九宫格词库配置（T478 第二步起内嵌于 WujiTouch）

自 T478 第二步起，独立系统输入法 `OPDInputMethod.app`、IPC 通道与 `ime-tool` 已移除；九宫格引擎（`librime` + 雾凇 `t9`）直接由 `../WujiTouch` 按数据盘绝对路径 `/Library/Application Support/WujiTouch/{engine,rime}` 按需加载，进出九宫格、密码框、锁屏均不切系统输入法。

本目录仅保留 `WujiTouch` 仍引用的桥接源码与雾凇 `t9` 词库配置源：
- `OPDRimeBridge.h`、`OPDRimeBridge.mm`：Objective-C++ `dlopen` 桥接，零 `@*`/`LC_RPATH`，免重复 `setup()`。
- `t9.custom.yaml`、`lua/nine_start.lua`、`lua/nine_preedit.lua`：九宫格 `t9` 方案补丁与 Lua 脚本。
- `LICENSE`：BSD-2-Clause-Patent 许可声明（源自 OPPO-latest `9658720`）。
