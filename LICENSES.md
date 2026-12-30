# 来源和许可

仓库里的代码来自很多地方。文件头里写了许可的，以文件头为准；没写的看下面的表。我自己写的部分用 [BSD-2-Clause-Patent](LICENSE)。第三方常见许可全文放在 [`licenses/`](licenses/) 目录（`Apache-2.0.txt`、`BSD-2-Clause.txt`、`BSD-3-Clause.txt`、`BSD-3-Clause-Clear.txt`、`BSL-1.0.txt`、`GPL-3.0-only.txt`、`ISC.txt`、`MIT.txt`），并随发布包一同提供。

## 这个仓库里的

| 部分 | 来源 | 许可 |
|---|---|---|
| `framework/patches/UniXNU`、`UniXNU-adreno`、`XnuPrelink` | 对 [UniXNU](https://github.com/UniXNU/UniXNU)（`46e73313`）的改动（含 b0 固件 `0008-b0-UniXNULib.patch`） | BSD-2-Clause-Patent |
| `framework/patches/DarwinBoot` | 对 [UniXNU/DarwinBoot](https://github.com/UniXNU/DarwinBoot)（`59fcf5d493a579d1a8a81b758a06686ff23f3910`，`UniXNU` 子模块）的 b0 固件改动（`0001-b0.patch`） | BSD-2-Clause-Patent（见上游根目录 `LICENSE`） |
| `framework/patches/GopFramebuffer` | 对 [GopFramebuffer](https://github.com/UniXNU/GopFramebuffer)（`f39d82b`）的改动 | BSD-2-Clause-Patent |
| `framework/patches/AdrenoMetal` | 对 [AdrenoMetal](https://github.com/UniXNU/AdrenoMetal)（`bfb49d4`）的改动 | MIT（见 [`licenses/MIT.txt`](licenses/MIT.txt)） |
| `framework/patches/uefi-wuji` | 对 [ixame/wuji](https://github.com/ixame/wuji) 的 `uefi-wuji` 分支（`acca9386f8ca6a9c3e485483a154439b5398ba30`）的 b0 内存布局改动（`0001-b0.patch` → `088f43e`），保留原有声明 | BSD-2-Clause（见上游根目录 `LICENSE` 及 [`licenses/BSD-2-Clause.txt`](licenses/BSD-2-Clause.txt)） |
| `framework/auto-menu/` 的三个补丁 | 对 UniXNU、DarwinBoot 和 `uefi-wuji` 的开机菜单改动，用来编 `uefi/menu.fd` | 前两个 BSD-2-Clause-Patent，`uefi-wuji-auto-menu.patch` 为 BSD-2-Clause，跟随各自上游 |
| `framework/auto-menu/shim.S` | 我写的，编出 `kernel/auto-daily.bin` | BSD-2-Clause-Patent |
| `framework/patches/qcom_iris` | 对 QcomIris（OPPO Pad Mini 移植 `c009c93`）的改动 | GPL-2.0-only |
| `userland/WujiTouch`、`OPDUnlock`、`WujiCamera` | 改自 [OPPO Pad Mini 的移植](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release) | BSD-2-Clause-Patent |
| `userland/OPDInputMethod` | `OPDRimeBridge.{h,mm}` 与 `LICENSE` 改自 [OPPO Pad Mini 的移植](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release)（`9658720`）；`t9.custom.yaml`、`lua/nine_preedit.lua`、`lua/nine_start.lua` 为基于 [iDvel/rime-ice](https://github.com/iDvel/rime-ice)（`1b6b7d8f02889df9a7fb17e6597bcb4b3835c8f9`，GPL-3.0-only）的 `t9` 方案与 `t9_preedit.lua` 编写的九宫格配置与 Lua 适配脚本 | `OPDRimeBridge` 与目录 `LICENSE` 为 BSD-2-Clause-Patent；随 `rime-ice` 词库与配置一起分发时遵循 GPL-3.0-only（[`licenses/GPL-3.0-only.txt`](licenses/GPL-3.0-only.txt)） |
| `userland/` 其余部分（不含上述四项）、`scripts/`、`install/`、`docs/` | 我写的 | BSD-2-Clause-Patent |

`media/` 里的收款码不在许可范围内，请不要用在别处。`rotate.webp` 里打开的网页和照片来自 [NASA](https://www.nasa.gov/image-of-the-day/)，和 NASA 没有合作关系。

## Adreno 840 显卡驱动和睡眠组件

| 组件 | 来源 | 许可 |
|---|---|---|
| `NativeAdrenoMetal.bundle` 和 `TurnipMetal.bundle` | [yzddmr6/TurnipMetal v1.1.0](https://github.com/yzddmr6/TurnipMetal/tree/39d81f482b9b9487c342f113470ca6cd59a47a90)，适配补丁在 `framework/patches/TurnipMetal` | 原始代码采用 [BSD-2-Clause-Patent](licenses/TurnipMetal.txt)，NativeAdreno 接口和沿用的插件信息文件采用 [MIT](licenses/NativeAdreno.txt) |
| 图形后端和着色器编译器中的 Mesa 代码 | [Mesa](https://gitlab.freedesktop.org/mesa/mesa/-/tree/410402205e4a54f6b596f30afbfa48903b2a574b)，补丁见 TurnipMetal 的 `mesa/series` | [MIT](licenses/Mesa.txt) |
| `libAdrenoCompiler.dylib` 中静态链接的位码读取器 | [LLVM 21.1.8](https://github.com/llvm/llvm-project/tree/llvmorg-21.1.8) | [Apache-2.0 WITH LLVM-exception](licenses/LLVM.txt) |
| `libvulkan_freedreno.dylib` | 兼容旧路径的占位库，源码在 `framework/libvulkan_freedreno_stub.c`，不含旧版 Vulkan 驱动 | [BSD-2-Clause-Patent](LICENSE) |
| `kernel/WujiSleep.a` | [yishisanren/wuji](https://github.com/yishisanren/wuji) 的 `components/sleep/` 和 `package/WujiDeep*` | [BSD-2-Clause-Patent](LICENSE) |

## 驱动仓库里的

[yishisanren/wuji](https://github.com/yishisanren/wuji) 从 [ixame/wuji](https://github.com/ixame/wuji) 复刻而来，保留上游提交历史与原有版权/许可声明，在其基础上继续开发。

| 部分 | 来源 | 许可 |
|---|---|---|
| `a265cd9` 及之前的 137 个提交 | 来自 [ixame/wuji](https://github.com/ixame/wuji)（公开仓库，无根目录 `LICENSE`，保留原有声明与出处） | 见原仓库及各文件头 |
| 我新加的文件 | 我写的，或移植自 UniXNU 各机型仓库、OPPO Pad Mini 的移植、Ath12kWifi、Linux，出处写在文件头或提交说明里 | 没有另外写的是 BSD-2-Clause-Patent |
| `package/WujiUsbCold.h`（平板自己开机进 macOS 时给 USB 上电） | 步骤、次序、等待时间和 USB 2.0 PHY 初始化表来自联想拯救者 Y700 五代的移植 [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos)（`13738e0a`）里 `src/UniXNU-baldur/package/BaldurUsb/` 的 `BaldurUsbCore.h` 和 `BaldurUsbRails.h`。那份代码又参考了 [UniXNU-sheng](https://github.com/UniXNU/UniXNU-sheng)、UniXNU-iceland（[zhangxucheng018](https://github.com/zhangxucheng018/UniXNU-iceland)、[mzakamin-hub](https://github.com/mzakamin-hub/UniXNU-iceland)）和 [tb322fc-unixnu-macos](https://github.com/5aaee9/tb322fc-unixnu-macos) | BSD-2-Clause-Patent，条款同 [LICENSE](LICENSE)。Copyright (c) 2026, the authors named in UPSTREAM and the authors of UniXNU-baldur |
| `package/WujiWifi.c` | [UniXNU-pudding](https://github.com/daisukiKaffuChino/UniXNU-pudding) | GPL-2.0-only |
| `package/WujiVideoDecode.c`、`WujiVideoMedia.c` | 我写的，用到 QcomIris | GPL-2.0-only |
| `patches/xnu`、`patches/xnu-12377` | 我写的，或移植自上面各仓库 | XNU 是 APSL-2.0，补丁跟随它；补丁里新增的文件看各自文件头 |
| `patches/Ath12kWifi`、`patches/QcaBluetooth` | 对 [Ath12kWifi](https://github.com/UniXNU/Ath12kWifi)、[QcaBluetooth](https://github.com/UniXNU/QcaBluetooth) 的改动 | GPL-2.0，跟随上游 |
| `patches/ArmCpu`、`patches/AppleKeyStoreState`、`patches/ShengUfs` | 对 UniXNU 里同名驱动的改动 | BSD-2-Clause-Patent |

`patches/` 里的文件大多没有自己的许可行，以上面三行为准。

## 构建时下载和提取的

| 部分 | 说明与许可 |
|---|---|
| UniXNU 和它的子模块、GopFramebuffer、XnuPrelink | BSD-2-Clause-Patent、BSD-2-Clause 或 MIT，各自带 `LICENSE` |
| `uefi-wuji` 与 b0 固件（`SILICIUM_UEFI.fd`） | 由 [ixame/wuji](https://github.com/ixame/wuji) `uefi-wuji` 分支（`acca9386f8ca6a9c3e485483a154439b5398ba30` + `0001-b0.patch` → `088f43e`，BSD-2-Clause，见 [`licenses/BSD-2-Clause.txt`](licenses/BSD-2-Clause.txt)）、[UniXNU/UniXNU](https://github.com/UniXNU/UniXNU) `UniXNULib`（`46e73313` + `0008-b0-UniXNULib.patch`，BSD-2-Clause-Patent）与 [UniXNU/DarwinBoot](https://github.com/UniXNU/DarwinBoot) `DarwinBootPkg`（`59fcf5d493a579d1a8a81b758a06686ff23f3910` + `0001-b0.patch`，BSD-2-Clause-Patent）合编而成；另含 EDK II / Mu_Basecore（BSD-2-Clause-Patent）与 Qualcomm 头文件（BSD-3-Clause-Clear，见 [`licenses/BSD-3-Clause-Clear.txt`](licenses/BSD-3-Clause-Clear.txt)） |
| Wi-Fi 协议栈（[Ath12kWifi](https://github.com/UniXNU/Ath12kWifi) `1846d2d`） | 包含 Linux 内核 `mac80211`、`cfg80211`（GPL-2.0 / ISC）与 `ath12k`（其中 88 个文件为 BSD-3-Clause-Clear，见 [`licenses/BSD-3-Clause-Clear.txt`](licenses/BSD-3-Clause-Clear.txt)）；`wpa_supplicant`（BSD-3-Clause）；部分通用头含 ISC（见 [`licenses/ISC.txt`](licenses/ISC.txt)）。仓库根目录无 `LICENSE`，整体随 GPL-2.0 独立组件源码包 `wuji-gpl-source.tar.xz` 一并分发，未标许可的文件见下节 |
| `qcom_iris`（来自 OPPO Pad Mini 的移植） | GPL-2.0-only |
| [QcaBluetooth](https://github.com/UniXNU/QcaBluetooth)（`745fa87`） | GPL-2.0 / BSD-2-Clause-Patent / BSD-3-Clause，见它的 `LICENSES/` |
| [data-a-live](https://github.com/ShueiTsuki/data-a-live) 的 `pinfile` | MIT（见 [`licenses/MIT.txt`](licenses/MIT.txt)） |
| [UniXNU-sm8850-common](https://github.com/Sunshineix/UniXNU-sm8850-common) | BSD |
| XNU 源码自带的少量加密代码（`osfmk/corecrypto`） | 苹果随 XNU 一起公开，编好的内核里有这部分。多数文件写明 APSL-2.0，少数文件只写了苹果的内部使用许可 |
| 苹果源码版加密库（corecrypto） | 仅限内部评估、禁止再分发；不进入发布包，启动时使用用户系统镜像自带的加密组件 |
| 高通与联想图形固件（`gen80200_sqe.fw`、`gen80200_gmu.bin`、`gen80200_aqe.fw`、`gen80200_zap.mbn`）及 Wi-Fi、蓝牙、音频固件 | 归高通和联想所有，均不进入仓库和发布包，安装时从用户自己的平板提取 |

## 随九宫格输入法一起分发的引擎、静态依赖与词库

以下清单对应 `nine-data-5.tgz`（`engine/` 与 `rime/`）的运行库、静态链接依赖与词库数据。经逐件核查二进制动态链接段与符号表，`librime.1.dylib` 仅动态链接系统 `/usr/lib/libSystem.B.dylib` 与 `/usr/lib/libc++.1.dylib`（1.19.0 启用内置日志门面，未静态链接 `glog`），`librime-lua.dylib` 额外动态链接 `librime.1.dylib`；其余第三方库均静态编入。

| 组件 / 交付文件 | 上游仓库与提交 | 许可 | 再分发条件与说明 |
|---|---|---|---|
| `librime`（`engine/librime.1.dylib`，1.19.0 官方 macOS arm64 构建） | [rime/librime](https://github.com/rime/librime) tag `1.19.0`（`49c36d6d1b637962900ac0be4e9fc78b5c09ef33`） | BSD-3-Clause（[`licenses/BSD-3-Clause.txt`](licenses/BSD-3-Clause.txt)） | 二进制再分发须附带版权声明、许可条件与免责条款 |
| `Boost`（静态链接入 `librime.1.dylib`，`1.92.0`，见 `rime/librime` `action-versions.sh`） | [boostorg/boost](https://github.com/boostorg/boost) 官方源码包 `boost_1_92_0.tar.gz`（Git 提交号没查到） | BSL-1.0（[`licenses/BSL-1.0.txt`](licenses/BSL-1.0.txt)） | 仅以机器可执行目标码分发时免附声明；已附全文以备查 |
| `LevelDB`（静态链接入 `librime.1.dylib`） | [google/leveldb](https://github.com/google/leveldb)（`bb74ef739973a70ca9f0d90788a1da89b788c0ad`，`librime` 子模块） | BSD-3-Clause（[`licenses/BSD-3-Clause.txt`](licenses/BSD-3-Clause.txt)） | 二进制再分发须附带版权声明、许可条件与免责条款 |
| `yaml-cpp`（静态链接入 `librime.1.dylib`） | [jbeder/yaml-cpp](https://github.com/jbeder/yaml-cpp)（`56e3bb550c91fd7005566f19c079cb7a503223cf`，`librime` 子模块） | MIT（[`licenses/MIT.txt`](licenses/MIT.txt)） | 再分发须保留版权声明与许可声明 |
| `marisa-trie`（静态链接入 `librime.1.dylib` 及 OpenCC `deps/marisa-0.3.1`） | [s-yata/marisa-trie](https://github.com/s-yata/marisa-trie)（`3e87d53b78e15f2f43783d5e376561a8c9722051`，`librime` 子模块） | BSD-2-Clause OR LGPL-2.1-or-later；本包按 BSD-2-Clause（[`licenses/BSD-2-Clause.txt`](licenses/BSD-2-Clause.txt)） | 按 BSD-2-Clause 分发须附带版权声明、许可条件与免责条款 |
| `OpenCC`（静态链接入 `librime.1.dylib`） | [BYVoid/OpenCC](https://github.com/BYVoid/OpenCC)（`025f371dc76b598d77384fbdab90c937471844d8`，`librime` 子模块） | Apache-2.0（[`licenses/Apache-2.0.txt`](licenses/Apache-2.0.txt)） | 再分发须附带 Apache-2.0 全文；上游仓库无 `NOTICE` 文件；未修改上游代码 |
| `darts-clone`（静态编入 `librime.1.dylib`，`librime/include/darts.h` v0.32 与 OpenCC `deps/darts-clone-0.32h`） | [s-yata/darts-clone](https://github.com/s-yata/darts-clone)（随 `rime/librime@49c36d6d` 及 `BYVoid/OpenCC@025f371d` 携带，独立提交号没查到） | BSD-2-Clause（[`licenses/BSD-2-Clause.txt`](licenses/BSD-2-Clause.txt)） | 二进制再分发须附带版权声明、许可条件与免责条款 |
| `RapidJSON`（静态编入 `librime.1.dylib`，OpenCC `deps/rapidjson-1.1.0` 头文件，不含 `bin/jsonchecker/`） | [Tencent/rapidjson](https://github.com/Tencent/rapidjson) v1.1.0（随 `BYVoid/OpenCC@025f371d` 携带，独立提交号没查到） | MIT（[`licenses/MIT.txt`](licenses/MIT.txt)） | 再分发须保留版权声明与许可声明（未包含原仓库 `bin/jsonchecker/` 的 JSON License 部分） |
| `UTF8-CPP`（头文件编入 `librime.1.dylib`，`librime/include/utf8.h`） | [nemtrif/utfcpp](https://github.com/nemtrif/utfcpp)（随 `rime/librime@49c36d6d` 携带，独立提交号没查到） | BSL-1.0（[`licenses/BSL-1.0.txt`](licenses/BSL-1.0.txt)） | 仅以机器可执行目标码分发时免附声明；已附全文以备查 |
| `librime-lua`（`engine/rime-plugins/librime-lua.dylib`） | [hchunhui/librime-lua](https://github.com/hchunhui/librime-lua)（由 `rime/librime` 1.19.0 CI 于 2026-12-19 拉取默认分支构建；**产物未保留 `version-info.txt`，确切构建提交号没查到**，同期最新提交 `fdff60e7f5806848c889cd650f4c57a2b2b2723d`） | BSD-3-Clause（[`licenses/BSD-3-Clause.txt`](licenses/BSD-3-Clause.txt)） | 二进制再分发须附带版权声明、许可条件与免责条款 |
| `Lua 5.4.9`（静态链接入 `librime-lua.dylib`，二进制内含 `$LuaVersion: Lua 5.4.9`） | [lua/lua](https://github.com/lua/lua) tag `v5.4.9`（经 `hchunhui/librime-lua` `thirdparty` 分支 `9e5bb71db1544913f8005dadc3df8439c00d08b7` 编译） | MIT（[`licenses/MIT.txt`](licenses/MIT.txt)） | 再分发须保留版权声明与许可声明 |
| 雾凇拼音词库、方案、Lua 和 OpenCC 数据 | [iDvel/rime-ice](https://github.com/iDvel/rime-ice/tree/1b6b7d8f02889df9a7fb17e6597bcb4b3835c8f9) 与九宫格定制配置 | GPL-3.0-only（[全文](licenses/GPL-3.0-only.txt)） | 分发时随附 `rime-ice-1b6b7d8-source.tar.xz`。归档保留上游快照，`wuji-nine/` 包含两份配置、两份九宫格 Lua 和编译脚本。`syllables.txt` 由 `syllables.sh` 从 `cn_dicts/8105.dict.yaml` 按音节汇总权重生成 |

### 雾凇拼音转引的脚本和历表

以下文件在九宫格包的 `rime/lua/` 下。许可文件路径以九宫格包为准。保留原作者声明，修改记录见对应源码。

| 文件 | 作者与出处 | 许可和随包声明 |
|---|---|---|
| `search.lua` | Copyright (C) Mirtle，[rime-radical-pinyin](https://github.com/mirtlecn/rime-radical-pinyin/blob/master/lua/search.lua) | GPL-3.0，见 `licenses/GPL-3.0-only.txt` |
| `unicode.lua` | Copyright (C) 2021 Shewer Lu，[librime-lua-script](https://github.com/shewer/librime-lua-script/blob/main/lua/component/unicode.lua)，雾凇拼音调整了编码范围和判断条件 | MIT，见 `licenses/unicode-MIT.txt` |
| `select_character.lua` | 原作 [BlindingDark](https://github.com/BlindingDark/rime-lua-select-character)，雾凇拼音重写了取字逻辑 | 原作 LGPL-3.0，见 `licenses/LGPL-3.0.txt` 和 `licenses/GPL-3.0-only.txt` |
| `number_translator.lua` | Dvel 引自 [yanhuacuo 的 98 五笔资源库](https://github.com/yanhuacuo/98wubi-tables)指向的网盘 | 仓库采用 Unlicense，见 `licenses/Unlicense.txt`。未核实网盘原脚本是否同样适用。雾凇版作者未单列许可，随 rime-ice 以 GPL-3.0 发布 |
| `convert_ar_num_to_zh.lua` | Karlbaey 引用 [lp12345678910 的文章](https://blog.csdn.net/lp12345678910/article/details/121396243) | 未能核实文章原代码的许可。雾凇版作者未单列许可，随 rime-ice 以 GPL-3.0 发布 |
| `calc_translator.lua` | [ChaosAlphard](https://github.com/iDvel/rime-ice/pull/904) 编写，[DeepChirp](https://github.com/iDvel/rime-ice/pull/1298) 补充 | 作者未单列许可，随 rime-ice 以 GPL-3.0 发布 |
| `long_word_filter.lua` | Dvel 编写，参考 [tumuyan 的 rime-melt](https://github.com/tumuyan/rime-melt/blob/master/lua/melt_longword.lua) | 作者未单列许可，随 rime-ice 以 GPL-3.0 发布。参考仓库仅对明确署名的自制文件采用 Apache-2.0，见 `licenses/Apache-2.0.txt` |
| `lunar.db` | [Mirtle](https://github.com/iDvel/rime-ice/pull/1526) 根据香港天文台[公历与农历日期对照表](https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm)制表并修正年份和星期偏移 | 数据库作者未单列许可，随 rime-ice 以 GPL-3.0 发布。原始资料的知识产权归香港特别行政区政府或其授权方，另见[天文台公告](https://www.hko.gov.hk/tc/readme/readme.htm)及 `licenses/HKO.txt`。数据库许可不代替原始资料的使用条件 |

## Ath12kWifi（`1846d2d`）未单文件标注许可的清单

[UniXNU/Ath12kWifi](https://github.com/UniXNU/Ath12kWifi) 提交 `1846d2db2bc0adba9ce5a3de7283a958544ef94c` 根目录没有 `LICENSE` 文件；仓库 288 个自持文件中，66 个带文件头许可，其余 **222 个文件**（含 206 个源码/头/脚本文件及 16 个补丁/配置文件）未在文件头标注许可。按仓库整体归属与用法（Linux `mac80211`/`cfg80211`/`ath12k` 适配层与 GPL-2.0 独立组件），随 `sources/wuji-gpl-source.tar.xz` 按 GPL-2.0（`COPYING`）及上游出处一并公开：

- **根目录（2）**：`.gitignore`、`AGENTS.md`
- **`include/`（1）**：`include/nw_abi.h`
- **`shim/`（141）**：`shim/crypto/{common.h,includes.h}`、`shim/include/asm/byteorder.h`、`shim/include/crypto/{aead.h,hash.h,utils.h}`、`shim/include/generated/autoconf.h`、`shim/include/linux/{acpi,atomic,average,bitfield,bitmap,bitops,bits,bug,cleanup,clk,compiler,completion,container_of,crc32,crypto,ctype,debugfs,delay,devcoredump,device,dma-direction,dma-mapping,dmi,elf,err,errno,etherdevice,ethtool,export,firmware,gcd,gfp,idr,if,if_ether,if_vlan,inetdevice,init,interrupt,io,ioport,irq,jiffies,kcov,kernel,ktime,leds,list,lockdep,log2,mm,mod_devicetable,module,moduleparam,msi,mutex,net,netdevice,netlink,nospec,notifier,of,of_address,of_device,of_graph,of_reserved_mem,panic_notifier,pci,platform_device,pm_runtime,pm_wakeirq,qrtr,random,rcupdate,remoteproc,rfkill,rhashtable,rtnetlink,scatterlist,sched,skbuff,slab,socket,spinlock,stddef,string,time,timer,tracepoint,types,u64_stats_sync,uaccess,unaligned,uuid,verification,vmalloc,wait,wireless,workqueue}.h`、`shim/include/linux/random.h.new`、`shim/include/linux/byteorder/generic.h`、`shim/include/linux/firmware/qcom/qcom_scm.h`、`shim/include/linux/remoteproc/qcom_rproc.h`、`shim/include/linux/soc/qcom/{mdt_loader.h,smem_state.h}`、`shim/include/{lx_ath.h,lx_pci.h,lx_plat.h,uapi_qrtr.h}`、`shim/include/net/{addrconf,arp,dsfield,genetlink,gso,if_inet6,inet_ecn,ip,ipv6,iw_handler,mac80211,net_namespace,netlink,pkt_sched,rtnetlink,sock}.h`、`shim/include/trace/{define_trace.h,events/sock.h}`、`shim/include/uapi/linux/rfkill.h`、`shim/libc/{stdio.h,stdlib.h,string.h}`、`shim/mhi/trace.h`、`shim/src/{lx_rt.c,mhi_hook.c}`
- **`src/`（22）**：`src/{nw_board.h,nw_cfg80211_control.c,nw_cfg80211_control.h,nw_cfg80211_encoding.c,nw_cfg80211_native.c,nw_cfg80211_os.c,nw_control_wire.c,nw_crc32.c,nw_crypto.c,nw_crypto_mac80211.c,nw_device.c,nw_drop_reasons.c,nw_events.c,nw_events.h,nw_fils.c,nw_mac80211.c,nw_mac80211.h,nw_mainline.h,nw_pci.c,nw_rfkill.c,nw_wifi.c,nw_wifi.h}`
- **`tests/`（17）**：`tests/{buffer_test,cfg80211_control_test,control_client_test,control_endpoint_test,control_wire_test,crypto_test,eapol_tx_test,locks_test,mac80211_crypto_test,mainline_runtime_test,mhi_host_test,runtime_test,rx_rate_test,sta_sim,stack_sim,stack_smoke,wireless_event_test}.c`
- **`tools/`（31）**：`tools/{apply-ath12k-patches.py,apply-os-patches.py,build-ath12k.sh,build-supplicant.py,check-mainline-link.py,check-mhi.sh,check-rt.sh,fetch-sources.sh,link-check.sh,prepare-crypto.py,prepare-supplicant.py,prepare.sh,sim.sh,smoke.sh,source_fragments.py,sources.txt,sta-sim.sh,test-control.py,test-mhi.sh,test-supplicant.py}`、`tools/patches/{ath12k-awdl-mgmt-rx-hook,ath12k-awdl-monitor-vdev,ath12k-awdl-offchan-data-compl,ath12k-awdl-reinject-dedup-and-mon-drain,ath12k-awdl-roc-nonblocking,ath12k-dp-peer-id-zero,ath12k-he-rx-tx-mcs-clamp,ath12k-vht-rx-mcs,linux-completion-workqueues,mac80211-awdl-p2p-device-data,mac80211-awdl-p2p-device-macaddr}.patch`
- **`userspace/`（8）**：`userspace/{driver_sheng.c,l2_packet_sheng.c,nw_control_client.c,nw_control_client.h,nw_supplicant_frontend.h,nw_wireless_event.c,supplicant.config}`、`userspace/linux/types.h`

## 哪些东西不能放进发布包

- 苹果的闭源系统组件、源码版加密库和改过的苹果程序（如 `bluetoothd`）都不分发，由用户在自己电脑上从官方系统镜像获取或合成。
- 高通和联想的图形、Wi-Fi、蓝牙、音频固件与硬件设备树都不分发，由用户从自己的平板提取。
- GPL-2.0 的 Wi-Fi 协议栈、视频解码和蓝牙驱动不能和 APSL-2.0 的 XNU 或苹果闭源组件合在同一个文件里分发；发布时拆成单独组件并附带完整对应源码，在用户自己电脑上合并。
