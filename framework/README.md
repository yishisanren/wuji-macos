# 框架和组件的改动

这里只有补丁和取源码的脚本，上游代码要从公开仓库下载。

```sh
export WUJI_ROOT=/一个/新目录
framework/fetch-sources.sh
```

跑完后 `$WUJI_ROOT/build/src` 里有这几份源码，补丁都已经打上：

| 目录 | 来源 | 我的补丁 |
|---|---|---|
| `UniXNU` | UniXNU/UniXNU `46e7331` | `patches/UniXNU`，里面的 `kits/XnuPrelink` 另有一个补丁 |
| `UniXNU-adreno` | 同上，`drivers/AdrenoMetal` 停在 `bfb49d4` | `patches/UniXNU-adreno`、`patches/AdrenoMetal`，保留旧版图形插件源码 |
| `TurnipMetal` | yzddmr6/TurnipMetal v1.1.0 | `patches/TurnipMetal`，适配 Adreno 840 |
| `GopFramebuffer` | UniXNU/GopFramebuffer `f39d82b` | `patches/GopFramebuffer`，内屏的显示驱动，编内核时代替 `UniXNU` 自带的那一份 |
| `uefi-wuji` | ixame/wuji `acca938` | `patches/uefi-wuji` |
| `UniXNU-wuji` | [yishisanren/wuji](https://github.com/yishisanren/wuji) | 已经在代码里 |
| `UniXNU-wuji/package/qcom_iris` | OPPO-Pad-Mini-macOS-Release `c009c93` | `patches/qcom_iris`，视频解码用 |

完整的提交号在 `sources.lock` 里。已经有的目录不会重复下载，想重来就先把那个目录移走。

`qcom_iris` 是 GPL-2.0-only，所以没有放进仓库，由脚本下载。

## Adreno 840

图形后端和着色器编译器使用同一份 Mesa。源码版本见 `TurnipMetal/pins/mesa.lock.toml` 和 `TurnipMetal/pins/metal-compiler.lock.toml`。编译适配版时定义 `WUJI_4147`，系统加载的插件还要给 `Plugin.mm` 和 `Compiler.mm` 定义 `WUJI_268_DEFAULT`，把 `TurnipMetalDevice` 映射为 `NativeAdrenoMetalDevice`。

两个插件放在同一目录。系统加载 `NativeAdrenoMetal.bundle` 后，会从 `TurnipMetal.bundle/Contents/Resources` 读取 `compiler.identity` 并加载 `libAdrenoCompiler.dylib`。旧路径下的 `libvulkan_freedreno.dylib` 只用来覆盖旧文件，源码见 [libvulkan_freedreno_stub.c](libvulkan_freedreno_stub.c)。

## 要自己生成的文件

`UniXNU-wuji/scripts/policies/` 里没有 macOS 的 `.bin`，它们来自苹果签名的清单。系统镜像准备好以后，用 `UniXNU/scripts/make-root-policies.py` 生成。

`UniXNU-wuji/patches/xnu-12377/` 里的两个块表补丁是空的，要用你自己平板的数据生成，见[安装说明](../install/README.md)。

## 复现 b0 固件

请在新目录执行上面的取源码命令。UEFI 补丁从 `acca938` 到 `088f43e`，对应 Git 树 `4031c9a6d1afd21ba77442e9017534797ae8ef76`。编译时还用到了 UniXNU 的 `e8cc712` 和 `6099f62`。只取这两个提交中的 UniXNULib 和 DarwinBootPkg，其中 DarwinBoot 子模块从 `59fcf5d` 改到 `7b38aab`。保留子模块工作区的修改，UniXNU 构建时会跳过重置它。

在已备好 UniXNU 编译环境、工具链和依赖的 Linux 上，从本仓库根目录执行。单独复制板级目录，避免改动日常编译配置。旧预检只接受固定内存范围，b0 从设备树读取内存，因此用配套预检。

```sh
src="$WUJI_ROOT/build/src"
board="$src/wuji-b0"
mkdir "$board" && cp -a "$src/UniXNU-wuji/." "$board/"
cp framework/b0/wuji-firmware-check.py "$board/scripts/"
sed -i '/^\[os_overrides\."macos-27\.3-26C5035r"\.firmware\.defines\]/a WUJI_MORE_RAM = "2"\nWUJI_RAM_TRY = "0"' "$board/board.toml"
cd "$src/UniXNU"
export SOURCE_DATE_EPOCH=1798208961 PYTHONHASHSEED=0
./unixnu build firmware -D "$board" --os macos-27.3-26C5035r --uefi ../uefi-wuji -j 4
sha256sum ../uefi-wuji/Build/wujiPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd
```

保留板级配置中的 `WUJI_RAM16 = "1"`。时间戳取自 `088f43e`，与下载补丁的时间无关。FD 的 SHA-256 为 `b87d84674228d54c636128f9bfa6c83fe3acbc870177624a0ee394c87f4f1755`。

## 编译开机菜单

`uefi/SILICIUM_UEFI.fd` 用于电脑临时启动，`uefi/menu.fd` 用于开机菜单。两份固件的大小相同，用途不同。保留上一步的 b0 成品，在同一套源码上各应用一次下面的补丁。先回到本仓库的根目录，接着运行。

```sh
menu="$PWD/framework/auto-menu"
git -C "$src/UniXNU" apply "$menu/UniXNU-auto-menu.patch"
git -C "$src/UniXNU/drivers/DarwinBoot" apply "$menu/DarwinBoot-auto-menu.patch"
git -C "$src/uefi-wuji" apply "$menu/uefi-wuji-auto-menu.patch"
(
  cd "$src/UniXNU" || exit 1
  ./unixnu build firmware -D "$board" --os macos-27.3-26C5035r --uefi ../uefi-wuji -j 4
)
sha256sum "$src/uefi-wuji/Build/wujiPkg/DEBUG_CLANGPDB/FV/SILICIUM_UEFI.fd"
clang --target=aarch64-none-elf -x assembler-with-cpp -DAUTO_MENU=1 -DAUTO_DAILY=1 -c "$menu/shim.S" -o auto-daily.o
llvm-objcopy -O binary auto-daily.o auto-daily.bin
sha256sum auto-daily.bin
```

| 文件 | SHA-256 |
|---|---|
| `uefi/menu.fd` | `bc9f5fd0e851db003783c8c9f24bf968ef0373d688d36bb7d7508ea9601714f0` |
| `kernel/auto-daily.bin` | `37e3f756a66dbfa685f2d9e22e93522da16db4edd1eae5910e8e015ef23a9646` |

这两个文件都不能直接刷进平板。安卓内核和分区校验信息要从你自己的原厂 boot 提取。

## 发布包里各成品的可复现范围

发布包里的成品按可复现程度分为三类（完整清单和校验值见发布包内 `MANIFEST.json`）：

| 类别 | 包含哪些文件 | 说明 |
|---|---|---|
| **能逐字节重编** | `uefi/SILICIUM_UEFI.fd`（b0）、`uefi/menu.fd`、`kernel/auto-daily.bin`、`kernel/bootshim.bin`、`kernel/hardware.dtb`、`tools/pinfile`、`tools/wuji-unpin`，以及脚本、配置与许可文本 | 已按公开源码与文档步骤重编并核对逐字节一致。`kernel/root-policies.bin` 的组装逻辑已逐字节复核，但它依赖的 6 份签名策略输入来自苹果系统镜像、不随仓库公开，自编时须按本文从官方系统镜像生成 |
| **只有构建回执** | `kernel/kernel-base.macho`（`54f6b3ed4a`）、`kernel/WujiSleep.a`、`kernel/Wuji{Wifi,Video,Bluetooth}.a` 及随包 `sources/wuji-gpl-source.tar.xz`、`WujiTouch`（`ee0d3c5`，与 `userland/WujiTouch`、`userland/OPDInputMethod` 产品源码一致，仅主机测试 `hid_send_test.swift` 改测试变量名）、`apfs_boot_util`、`bluetoothd.diff`、四份 `skeleton/*.dbr`、`NativeAdrenoMetal.bundle`、`TurnipMetal.bundle`、`unixnu-wpa_supplicant`、`opd-colorspace`、`opd-unlockd`、`OPDUnlockPlugin`、`ShengAudio`、`wuji-alsd`、`wuji-cell-mark`、`wuji-curtain`、`wuji-rotated`、`BlueTool`、`QcaBTType0.dylib` | 有对应公开源码与构建记录，尚未在独立环境做同字节重编验证；GPL 源码归档内的 `SHA256SUMS` 与三个 `.a` 摘要一致。九宫格引擎与词库由独立数据包按清单单独装载，不在 `gpuaddon.bin` 内 |
| **只存制品（8 件）** | `Rotate Screen.app` 的 `rotate.icns`（仅有 SVG），以及 `ShaderCache`、`ShaderCacheRegister`、`ShaderCacheWorker`、`camcheck`、`WujiCamera`、`unixnu-absentd`、`unixnu-session-restorer` | 有候选源码或图标素材，但缺少原始构建回执与对应 macOS SDK / 签名环境，未做重编复核 |
