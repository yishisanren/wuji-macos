# 平板上的小程序和源码

左边是程序在插件包里的路径，装到平板上在 `/private/var/ngpu/` 下。怎么编、怎么放进插件包，见[安装说明](../install/README.md)的「从源码自编与制品可复现范围」。

| 程序 | 做什么 | 源码 |
|---|---|---|
| `Applications/WujiTouch.app` | 触摸手势、屏幕键盘、锁屏设置 | `userland/WujiTouch`、`userland/OPDInputMethod`、`userland/OPDUnlock` |
| `bin/opd-unlockd`、`Library/Security/SecurityAgentPlugins/OPDUnlockPlugin.bundle`、`bin/opd-unlock-guard.sh`、`bin/restore_authdb.sh` | 数字密码和手势锁屏，装上后默认不启用 | `userland/OPDUnlock` |
| `Applications/WujiCamera.systemextension`、`WujiCamCheck.app` | 把前置摄像头接进系统，检查画面 | `userland/WujiCamera` |
| `bin/wuji-alsd` | 自动亮度 | `userland/wuji-alsd` |
| `bin/wuji-rotated` | 自动旋转、电源键熄屏 | `userland/wuji-rotated` |
| `Applications/Rotate Screen.app`、`test/rotate.js` | 手动旋转屏幕 | `userland/rotate-screen`、`userland/diag/test` |
| `test/setup.sh`、`steps.sh`、`steps.plist`、`displaymode.js` | 每次开机关掉系统自己的睡眠、打开视频硬件解码，第一次开机设好横屏、分辨率和程序坞 | `userland/diag/test` |
| `bin/vkbd-test` | 测试虚拟键盘 | 驱动仓库的 `tools/wuji-touch` |
| `Library/Audio/Plug-Ins/HAL/ShengAudio.driver` | 声音输出和麦克风 | 驱动仓库的 `hal` |
| `bin/wuji-curtain` | 转屏时盖住画面，做出过渡 | `userland/wuji-rotated` |
| `bin/opd-colorspace`、`bin/opd-colorspace-boot.sh` | 把内屏的色彩配置设成 Display P3 | `userland/colorspace` |
| `bin/wuji-cell.sh`、`bin/wuji-cell-mark` | 开机自动连移动网络 | `userland/wuji-cell` |

`Library/` 下的东西装到平板的 `/Library`。各程序的启动项（`.plist`）在它自己的源码目录里，`wsetup` 的在 `userland/diag/jobs`。`wuji-touch`、`wuji-touch-login`、`wuji-rotated`、`wuji-camera` 放 `Library/LaunchAgents/`，`opd-colorspace`、`opd-unlockd`、`opd-unlock-guard`、`wuji-alsd`、`wuji-cell`、`wsetup` 放 `Library/LaunchDaemons/`。

驱动仓库是 [yishisanren/wuji](https://github.com/yishisanren/wuji)。

平板上还用到这些，要另外准备：

| 程序 | 源码 | 怎么得到 |
|---|---|---|
| `NativeAdrenoMetal.bundle`、`TurnipMetal.bundle` | yzddmr6/TurnipMetal v1.1.0 和 Adreno 840 适配补丁 | 两个插件要放在同一目录，见[编译说明](../framework/README.md#adreno-840) |
| `unixnu-wpa_supplicant` | UniXNU/Ath12kWifi | 用驱动仓库的 `scripts/build-wifi-userspace.py` 编，见[安装说明](../install/README.md)的「从源码自编与制品可复现范围」 |
| `Shader Cache.app`、`unixnu-absentd`、`unixnu-session-restorer`、`apfs_boot_util` | `UniXNU` 和 `AdrenoMetal` | 构建时会一起编出来 |
| `BlueTool`、`QcaBTType0.dylib` | UniXNU/QcaBluetooth | 用驱动仓库的 `scripts/build-bluetooth-userspace.py` 编，也在同一节，下一行的 `bluetoothd` 由它一起生成 |
| `bluetoothd` | 没有 | 脚本从你自己的系统镜像里取出苹果的程序，改好再签名 |
| 固件 | 没有 | 从自己的平板里取，清单在驱动仓库的 `proprietary-files.txt` |
