# 安装说明

> [!CAUTION]
> **安装前必须先解锁 Bootloader（BL）。解锁会清空平板上的所有数据，请先备份。**
>
> **只刷说明里指定的槽位和分区，其他分区不要刷。平板上只要还有开机菜单、root 或其他改动，就不要回锁 Bootloader，哪怕启动分区（boot）已经刷回原厂。平板一旦变砖，可能无法恢复。**

这份说明讲怎么用一台 Windows、macOS 或 Linux 电脑，把 macOS 27.3（26C5035r）装到联想拯救者 Y700 无极（TB324ZC，代号 wuji，SM8850-AC）上。发布包里的内核已经编好，不用自己编。

开始之前先看 [README](../README.md) 的「动手之前」。如果让 AI 助手代操作，直接把 [AGENTS.md](../AGENTS.md) 交给它。

> 我还没按这份说明在真机上从头到尾装过一遍。我只在自己这台 **16 GB + 512 GB** 的平板上日常使用。**12 GB、24 GB 内存的平板和 Windows 电脑我都没试过**，macOS 电脑也没连着平板完整装过一遍。
>
> 视频、传感器和移动网络固件由安装脚本从你的平板提取。视频硬件解码、自动旋转和自动亮度第一次进 macOS 时就该能用，移动网络还要在 macOS 里运行一次导入脚本再重启。这三组固件从平板上取出来这一步，我在自己的平板上跑过，取到的内容和平板上的一致；导入移动网络固件、从旧版升级和全新安装还没在平板上走过。

## 一、准备工作

### 1. 平板前提

- 型号为 **TB324ZC**。启动前脚本会核对内存布局，认不出就拒绝启动。
- **安卓系统**：我这台装的是移植过来的 vivo 系统，要用的固件都在上面核对过。联想原装系统把固件放在哪个目录，我没核过。第 1 步会先查：缺开机要用的固件会停下；缺视频、传感器或移动网络固件只给提示，不影响继续安装。
- **Bootloader 已解锁**：进 Fastboot 运行 `fastboot getvar unlocked`，显示 `unlocked: yes` 才算。第 5 步也会自动检查。
- **USB 调试与 root**：在安卓里开启 USB 调试，解锁屏幕后允许这台电脑调试；取得 root（Magisk 或 KernelSU）并给 `Shell` 授予 root 权限。本仓库不提供 root 工具。想装开机菜单的，root 时只能改 `init_boot`，不能改启动分区（boot）；`init_boot` 的改动不影响菜单。
- **平板空间**：数据盘有 64、96、128、256 GiB 四种，能选哪几种看安卓还剩多少空间。除数据盘外，系统文件约占 18 GiB，安装临时用 64 MiB，另给安卓留 8 GiB，选最小的 64 GiB 建议先空出 91 GiB。
- **USB 接线**：数据线插平板**长边中间的 USB 口**，直接连电脑，不经过集线器。

### 2. 电脑软件与空间

电脑上放工作目录的那块盘，第一次安装至少要有 35 GiB 空闲。解密完系统文件后，脚本会自动把原始下载文件移进回收站；如果回收站在同一块盘上，还会多占约 16 GiB，建议留 **51 GiB**。

| 系统 | Python 3.12+ | `adb`、`fastboot` | [ipsw](https://github.com/blacktop/ipsw) `>= 3.1.530` |
|---|---|---|---|
| **macOS** | `brew install python@3.12` | `brew install android-platform-tools` | `brew install blacktop/tap/ipsw` |
| **Linux** | 发行版软件源 | `android-tools` 或 Google platform-tools | ipsw 发布页的 Linux 包 |
| **Windows** | python.org 或 `winget` | Google platform-tools 并加入 `PATH` | ipsw 发布页的 Windows 包或 `scoop` |

- **Linux**：若 `fastboot` 报权限不足，为安卓 USB 设备配置 `udev` 规则（如安装发行版的 `android-udev-rules` 或按发行版文档添加规则）。
- **Windows（我没试过）**：使用 PowerShell 运行命令。平板进 Fastboot 后通常需要装 Google USB Driver（或 Windows 可选更新里的「Android Bootloader Interface」）。如果运行脚本时被防护软件拦截，按提示放行后再重试；写入中断时保留工作目录，按报错提示恢复。

### 3. 下载发布包

从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载同一版本的 `wuji-macos-bundle-0.4.0.tar` 和 `SHA256SUMS`，在下载目录核对 SHA-256：

| 系统 | 计算 SHA-256 |
|---|---|
| Windows PowerShell | `Get-FileHash .\wuji-macos-bundle-0.4.0.tar -Algorithm SHA256` |
| macOS | `shasum -a 256 wuji-macos-bundle-0.4.0.tar` |
| Linux | `sha256sum wuji-macos-bundle-0.4.0.tar` |

与 `SHA256SUMS` 中同名文件那行的 64 位摘要逐位核对（忽略大小写），不同就停下。确认一致后，新建空目录 `REL`，运行 `tar -xf wuji-macos-bundle-0.4.0.tar -C REL`，再打开 `REL/install/README.md` 继续。

`REL` 是解压后的发布包目录。首次安装时，新建一个空目录作为 `WORK`。续装或从 0.2.0、0.3.0 或 0.3.1 升级时，沿用原来的 `WORK`。下面命令里的 `REL`、`WORK` 都换成你自己的完整路径。

- `REL` 和 `WORK` 放在简单路径下，**不能含英文逗号**，也不要含 `$` 等会被命令行展开的特殊字符；路径含空格时把完整参数用引号括起来。
- **`WORK` 要长期保留**，以后开机和卸载都要用到；不要把 `WORK` 里的文件传到网上。提 issue 要附日志时，只传 `WORK/logs/` 里的日志。报错全文和日志贴出去之前，都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。

## 二、五步安装

五步都用同一个 `WORK`，命令逐条运行，哪一步失败就停在哪一步。出错时脚本会打印 `FAILED 代码`、原因和 `NEXT:`（提示可能有多行），照完整 `NEXT` 处理。只有 `CONFIRM_REQUIRED` 除外，看到它要先停下核对清单。重跑第 3 步会刷新固件并核对位置；重跑第 4 步会重新生成镜像（带 `--first` 要重新输入用户名和密码）；重跑第 5 步会再次启动。

命令里的 `python3` 必须是 3.12 以上。按上表装的，Mac 换成 `python3.12`，Windows 换成 `py -3.12`；装的是别的版本，就换成它的命令，例如 `python3.13`、`py -3.13`。Linux 先运行 `python3 --version` 看版本。

电脑连着多台安卓设备时，Python 脚本加 `--serial 目标设备号`，`adb` 和 `fastboot` 在工具名后加 `-s 目标设备号`。

### 第 1 步：体检（只读）

确认平板在安卓桌面并接好长边中间的 USB 口数据线后运行：

```sh
python3 REL/install/1-check.py --release REL --work WORK
```

脚本会核对发布包、电脑工具、平板型号、root 权限和内存布局，再把开机要用的固件从平板上读一遍。缺了就列出文件名并停下；图形固件和清单不同也会停下，其他固件不同只列出名字，第 3 步照用平板上的原文件。同时会检查视频、传感器和基带固件，三组都在时显示「附加固件源 OK: 视频、传感器、基带都在」；缺哪组会提示对应功能用不了，不影响继续安装。如果打印「警告：安卓报告未解锁」，以 Fastboot 的 `unlocked` 为准，是 `yes` 就继续，后面几步出现这句也一样。初次安装时会列出能装下的数据盘容量及装完后安卓预计剩余空间（如安卓可用 150 GiB 时，选 64 GiB 约剩 68 GiB，选 96 GiB 约剩 36 GiB）。

输入容量数字按回车，或输入 `q` 退出。**建好后不能直接改大小。** 照脚本打印的下一条命令走，容量会自动带上；如果漏了 `--data-gib`，第 3 步会在终端里再问一次（非交互终端会报 `DATA_TIER` 停下），不会悄悄换大小。只想看可选容量可在末尾加 `--list-data-sizes`；已选好可用 `--data-gib N` 指定，第 1 到第 4 步保持同一个值。续装沿用原 `WORK`。

已经装好、这次只从 0.2.0、0.3.0 或 0.3.1 升级的，直接做[第四节](#四从旧版升级)，不用从第 1 步重来。

### 第 2 步：下载并合成 macOS 系统盘

```sh
python3 REL/install/2-fetch.py --release REL --work WORK
```

从苹果官网分段下载 `26C5035r` IPSW 里的系统镜像、KernelCache 和三份信任表（合计约 14 GB），校验后在本地解密并合成 `WORK/ipsw/macos-root.img`。如果 `WORK/ipsw/` 里已有同版本完整文件且校验通过，不联网也能重新合成。

### 第 3 步：提取平板固件并写入固定文件

确认平板在安卓桌面、已连接长边中间的 USB 口且前两步通过后运行：

```sh
python3 REL/install/3-tablet.py --release REL --work WORK
```

从你的平板提取图形、Wi-Fi、蓝牙、音频、视频和传感器固件（图形的四个固件文件哈希必须对上，其他固件对不上只给警告，照用平板上的原文件）。清单里写的位置读不到，脚本就到 `/odm/firmware` 和 `/vendor/firmware` 找同名文件，内容和清单一致才用。基带固件和配置会单独打成 `WORK/tablet/modem-firmware.tgz`，权限只给本人，不放进启动镜像；视频、传感器或基带哪项没找到会给警告并跳过。

提取完会显示文件数、字节数和核对结果。取完固件，脚本先在 `/data/unixnu/` 分配并固定盘文件，再用 64 MiB 试验文件演练一次按物理位置直接写入，前后最多抽查 40 个 APK 看有没有被写坏（抽查没问题也不能保证其他文件没受损）。演练通过后才写入系统内容并建好空的数据盘。原磁盘已经装好的，显示「磁盘已完成，未写盘」，不会重新分配或清空数据。

**建好后不要移动、复制、改名或手动删除平板 `/data/unixnu/` 下的文件。** 文件在存储芯片上的位置一变，macOS 再写数据就会写坏安卓数据；脚本在启动前会核对位置，对不上就拒绝启动。

### 第 4 步：打包首次开机镜像

```sh
python3 REL/install/4-pack.py --release REL --work WORK --first
```

在你的电脑上生成首次开机用的一次性启动镜像 `WORK/out/boot-first.img`，只能给这台平板用。

脚本会让你在终端里输入 macOS 管理员的用户名和密码。用户名 1–32 位，以小写英文字母开头，后面可用小写字母、数字、`_` 和 `-`，不能用 `root`、`daemon`、`nobody`、`shared`。密码只存哈希，不存明文。首次开机和日常开机都不会清空已建好的数据盘。

### 第 5 步：首次开机

确认平板在安卓桌面、已连接数据线且第 4 步通过后运行：

```sh
python3 REL/install/5-boot.py --release REL --work WORK --first
```

启动顺序：先在安卓核对固定文件位置、ROM 版本和内存布局，并写好归属标记（用来核对磁盘文件没被移动过），再进 Fastboot 核实型号是 `Wuji`（大小写不限）、Bootloader 已解锁，最后用 `fastboot boot` 把镜像送进内存（绝不执行 `flash`、`erase` 或 `format`）。macOS 内核挂盘前会再核对归属标记，对不上就停下，不碰数据。

**用首次启动镜像开机时，从内核启动算起，约 10 分钟后平板会自动重启。** 首次开机要等几分钟，屏幕上先滚动文字，然后出现登录画面。用 26 键键盘输入第 4 步设定的密码，进桌面确认能登录就行，别开始处理文件，尽快在苹果菜单里点「重新启动」回安卓，再制作日常启动镜像。

保持脚本运行并在回安卓时接好数据线，脚本才会自动把开机日志取回电脑的 `WORK/logs/` 目录；如果提前退出等待，回安卓后手动运行 `logs.py`（见[七、排错与取日志](#七排错与取日志)）。

## 三、切换到日常启动

回到安卓后，先在电脑上生成日常启动镜像：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
```

上一步通过、平板在安卓桌面且接好数据线后，运行日常启动：

```sh
python3 REL/install/5-boot.py --release REL --work WORK
```

以后用电脑临时启动，平板开着安卓、插上数据线，只跑上面这第二条命令即可。进到 macOS 后就可以拔线。`5-boot.py` 能读到有效时间时，会顺便给 macOS 对时。

### 移动网络固件导入

视频硬件解码、自动旋转和自动亮度不用另跑脚本。移动网络要多做一步：把 `WORK/tablet/modem-firmware.tgz` 和 `REL/install/modem-install.sh` 放进 macOS 的同一个目录，和九宫格数据包一样，用 U 盘（插短边尾部的 USB 口）或局域网传过去。解锁屏幕，在终端进入那个目录，运行：

```sh
sudo /bin/bash modem-install.sh install modem-firmware.tgz
```

成功会显示「已放好并回读一致」。同一包重复运行会显示「已经放好」，不改文件。然后重启 macOS，移动网络才会生效。可以这样复核：

```sh
sudo /bin/bash modem-install.sh status
```

平板 `/data/unixnu/` 里的磁盘文件始终不要移动、复制、改名或重建（装了开机菜单和安卓保护也一样）。如果动过磁盘文件、清空过数据或出现 `EXTENT_DRIFT`、`USERDATA_MISMATCH`，详见下方[什么时候不能直接从菜单进 macOS](#什么时候不能直接从菜单进-macos)。更新过安卓或换过槽位的，等系统更新完成、恢复 root，确认平板上的磁盘文件和原 `WORK` 都完整，再依次重跑第 3、4、5 步。以前进过 macOS 的，第 4、5 步都不加 `--first`。想继续用菜单的，再按[安卓更新、刷机或切槽之后](#安卓更新刷机或切槽之后)重建。

### 关机和重启

- 在 macOS 里点「关机」能正常关机，我在自己的平板上试过。
- 没插线开机，从开机菜单进了 macOS，之后再接 USB 设备都用不了：U 盘没反应；接显示器有画面，但接在显示器上的键盘、鼠标和有线网用不了；接电脑线只充电，电脑认不到平板。要用 USB，先插上电脑线，从苹果菜单点一次「重新启动」，再进 macOS。我只用电脑线试过，这样重启后电脑能认到平板。

### 登录后自动打开应用

macOS 里带了一个会话恢复程序，登录后会自动打开最近用过的应用，最多 6 个。它不看系统里「再次登录时重新打开窗口」有没有勾。不想要的话，在平板 macOS 的终端里运行这一条，不用 `sudo`，下次登录起不再自动打开。它只改 `Enabled` 这一项，已经有配置文件的，会先在同一个目录里备份一份：

```sh
f=~/"Library/Application Support/UniXNU/session-restore-config.plist"; if [ -e "$f" ]; then cp -p "$f" "$f.$(date +%s).bak" && plutil -replace Enabled -bool false "$f"; else mkdir -p "${f%/*}" && plutil -create xml1 "$f" && plutil -insert Enabled -bool false "$f"; fi
```

想恢复自动打开，运行下面这条，只把这一项改回来，下次登录起生效：

```sh
plutil -replace Enabled -bool true ~/"Library/Application Support/UniXNU/session-restore-config.plist"
```

<a id="四从-020-升级"></a>

## 四、从旧版升级

原来的磁盘已装好、安卓版本和槽位没变，就沿用原 `WORK`，不用重装，也不会清空 macOS 里的数据。从 0.2.0、0.3.0 和 0.3.1 升级的步骤相同。这套步骤我还没在真机上走过，动手前先备份 macOS 里的重要文件。下载并校验解压 0.4.0 发布包（下面记作 `新REL`）。

**已经进过 macOS 桌面的**，用新包依次重跑第 3、4、5 步，都不加 `--first`。第 3 步会重新提取三组固件，生成或更新 `原WORK/tablet/modem-firmware.tgz`；原磁盘完整时会显示「磁盘已完成，未写盘」：

```sh
python3 新REL/install/3-tablet.py --release 新REL --work 原WORK
```

第 4 步重新生成日常启动镜像，视频和传感器固件会随镜像装入并完成自检：

```sh
python3 新REL/install/4-pack.py --release 新REL --work 原WORK
```

上一步通过、平板在安卓桌面且接好数据线后，运行第 5 步启动 macOS，不会清空原有数据：

```sh
python3 新REL/install/5-boot.py --release 新REL --work 原WORK
```

进了 macOS 后，按[移动网络固件导入](#移动网络固件导入)把基带固件包和导入脚本传进去，运行一次导入命令再重启。装了常驻菜单的，还要按「开机菜单」第 5、6 步重新核对并生成菜单镜像，再按第 7 步试用和写入，别继续用旧菜单镜像。

**还没进过 macOS 的**，第 4、5 步都加上 `--first`，第 3 步不加。首次启动也会在内核启动约 10 分钟后自动重启，先按首次开机那节确认登录，别处理文件。首次进桌面后回到安卓，再按「三、切换到日常启动」做一遍不带 `--first` 的第 4、5 步。要装开机菜单的，回安卓后从菜单第 1 步开始。

- 所有步骤都用同一份 0.4.0 发布包里的脚本和目录。`5-boot.py` 和 `owner-guard.py` 会检查脚本是否混用（混用报 `RELEASE_MIXED`）；`dualboot-rebuild.py` 遇到不支持菜单的旧包会先报 `DUALBOOT_UNSUPPORTED`。其他步骤未必能发现混用，不要等报错才换脚本。
- 0.2.0 的旧启动镜像不核对归属标记，升级后不要再用。从 0.3.0 或 0.3.1 升级的，也请改用这次新生成的镜像。

## 五、开机菜单

原厂平板装不了常驻菜单，走完下面的步骤也只能从电脑临时启动菜单。平时接电脑启动，用 `5-boot.py` 更省事，这一节可以跳过。

**开始前先看两条限制：**

1. **想不接电脑、开机就出菜单，平板的引导程序（`abl` 和 `efisp`）必须和我这台完全一样。** 我这台的 `efisp` 另外装过 root 启动程序，原厂平板对不上，走完下面的步骤也只会得到临时启动包，断开电脑后不能自己进菜单。
2. **菜单只支持 16 GB 内存。** 其他内存版本会在生成时报 `DEVICE_LAYOUT`，请继续用电脑运行 `5-boot.py` 临时启动。

我在自己的平板上做过菜单的生成、临时启动、写进平板和恢复原厂启动分区（boot），菜单里选的都是 Android。用公开的发布包做的菜单进 macOS，我还没试过。

装常驻菜单会改动当前槽的启动分区（boot）。先确认 Bootloader 已解锁，备份好安卓数据，并确认平板能进原厂 Fastboot。下面的命令都在**电脑**上运行，数据线插平板长边中间的 USB 口。

### 生成和安装步骤

**菜单第 1 步**：先完成五步安装，用 `5-boot.py` 进过一次 macOS，再回安卓重跑 `4-pack.py`（不要加 `--first`），重新生成日常启动镜像，把 macOS 的对时信息写进去。后面如果报 `IMAGE_INVALID` 或 `CLOCK_MISSING`，按报错里的 `NEXT` 处理（区别见[七、排错与取日志](#七排错与取日志)）：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
```

**菜单第 2 步**：菜单有两种：写进平板、开机自动出现的叫常驻菜单；用电脑启动一次、关机或重启就没了的叫临时菜单。常驻菜单要先装安卓保护，它在安卓每次开机时核对 macOS 的磁盘文件没被移动过，再放行 macOS。只试临时菜单、启动分区没有菜单且从未装过安卓保护的，可跳过第 2 到第 4 步，直接做菜单第 5 步（仍须先用 `5-boot.py` 启动一次 macOS 写好归属标记）。

要装常驻菜单时，确认平板在安卓桌面且接好数据线，在电脑上安装安卓保护（只支持默认目录 `/data/unixnu`，且平板 root 命令行要有 `flock` 和 `pgrep`，否则报 `OWNER_DIR` 或 `OWNER_TOOLS`）：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK
```

**菜单第 3 步**：在平板上重启一次安卓，进入安卓桌面后等一分钟，让安卓保护跑完一遍。

**菜单第 4 步**：在电脑上只读核对安卓保护，看到「安卓保护正常，归属标记有效，可以使用常驻菜单。」再继续：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK --check
```

**菜单第 5 步**：确认平板在安卓桌面并接好数据线，当前槽必须还是原厂启动分区（boot）。在电脑上备份它：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK
```

- 记下屏幕打印的 64 位备份编号（ID）、槽位（A 或 B）以及当时的安卓版本。
- 如果提示已是菜单、被改过或无法识别，哪怕比对一致，这份备份也不能用于重建或恢复原厂。先查清改动和原厂镜像来源，认不出就停下，别试刷。

「内核未压缩，自带校验与内容一致」只说明镜像通过自校验，不能证明它出自官方固件，还要拿官方刷机包核对。下面四条都满足，这份备份才能用：

1. 官方刷机包来源可信，型号和当前槽的安卓版本都与平板完全相同。
2. 系统更新已完成，备份时没有打印「备份时系统更新还没完成，或无法确认更新状态」。
3. 备份时打印了「内核未压缩，自带校验与内容一致」。
4. 从刷机包里取出 `boot.img`，用下面的命令和备份比对，显示「一致」。

`boot-backup.py` 存的是整个启动分区（boot）。官方文件和备份一样大时，内容要完全相同。官方文件较小时，备份开头要和整个官方文件相同，最后 64 字节要和官方文件的最后 64 字节相同，中间全是零。两种情况都用下面这条命令比对。把 `官方boot.img` 换成从官方刷机包里取出的文件路径，把 `备份ID` 换成刚才记下的 64 位备份编号。显示「一致」才算通过。

```sh
python3 -c "import sys; a,b=[open(p,'rb').read() for p in sys.argv[1:]]; ok=bool(a) and (a==b or (64<=len(a)<=len(b)-64 and a[-64:-60]==b'AVBf' and b.startswith(a) and not b[len(a):-64].strip(b'\0') and b[-64:]==a[-64:])); print('一致' if ok else '不一致'); sys.exit(0 if ok else 1)" "官方boot.img" "WORK/boot-backups/备份ID/boot.img"
```

我手上没有官方刷机包，还没拿它实际比过。显示「不一致」，或者找不到同版官方刷机包，就停下，不要用这份备份，也不要为了让比对通过去刷机。

备份保存在 `WORK/boot-backups/备份ID/boot.img`（离线检查存档完好可运行 `python3 REL/install/boot-backup.py --release REL --work WORK --check 备份ID`）。备份时的安卓版本和 `boot.img` 的 SHA-256，看备份目录下 `manifest.json` 里的 `rom[0]` 和 `boot.sha256`。64 位备份编号不是镜像的 SHA-256。

**菜单第 6 步**：把 `备份ID` 换成菜单第 5 步打印的 64 位编号，生成菜单镜像（只想核对不生成时加 `--check`）：

```sh
python3 REL/install/dualboot-rebuild.py --release REL --work WORK --backup 备份ID
```

脚本只在电脑的 `WORK/out/dualboot/目录ID/` 里生成文件（同时含 `manifest.json`），**不会写平板的任何分区**。引导程序匹配且菜单第 4 步通过时，生成 `partition-AUTO_DAILY.img`（分区包）和 `temporary-AUTO_DAILY.img`（临时启动包）；否则只生成 `temporary-AUTO_DAILY.img`。

**菜单第 7 步**：每次临时启动和写入前，都要让平板重新进入 Fastboot，只连目标平板（或给每条 `adb`、`fastboot` 加 `-s 目标设备号`），并逐条核对设备和槽位：

```sh
adb reboot bootloader
```

进入 Fastboot 后逐条查询，确认分别是 `Wuji`（大小写不限）、`yes`，且当前槽与这次备份、重建的槽一致（A、`_a`、`a` 是同一个槽，B 同理）；任何一项不符或没读到都停下：

```sh
fastboot getvar product
fastboot getvar unlocked
fastboot getvar current-slot
```

下面这条命令要分两次运行，每次只能试一个系统。把示例里的镜像路径换成菜单第 6 步打印的临时启动包完整路径。第一次选 Android。装了安卓保护的，进桌面等一分钟，运行 `owner-guard.py --check` 确认正常。然后重新进 Fastboot，再运行上面三条 `getvar` 命令核对。核对通过后，再用同一个临时启动包运行一次下面的命令，这次选 macOS。

```sh
fastboot boot "WORK/out/dualboot/目录ID/temporary-AUTO_DAILY.img"
```

两个系统都试过后，回到安卓。装了安卓保护的，进桌面等一分钟，再运行菜单第 4 步，检查没通过就停下。没装保护的跳过这次检查。只有临时启动包就到这里结束，不写任何分区。要写分区包，必须先确认这次保护检查通过。

如果生成了 `partition-AUTO_DAILY.img`，写之前先在安卓桌面用同一个备份编号再核对一遍，因为试用期间安卓可能开始了更新：

```sh
python3 REL/install/dualboot-rebuild.py --release REL --work WORK --backup 备份ID --check
```

要同时看到「本次包含分区包和临时启动包。」和「核对通过，已有的镜像可用」，后面打印的目录也要和刚才试用的相同。少了一句、目录不同或者报错，都停下，不要写。

通过后马上重新进 Fastboot，并再次运行上面三条 `getvar` 核对（槽位或安卓版本变过就停下重建）。只用这次生成目录里的分区包，按 `current-slot` 只运行对应的那一段：

当前槽是 `a` 才运行这一段：

```sh
fastboot flash boot_a "WORK/out/dualboot/目录ID/partition-AUTO_DAILY.img"
```

当前槽是 `b` 才运行这一段：

```sh
fastboot flash boot_b "WORK/out/dualboot/目录ID/partition-AUTO_DAILY.img"
```

确认刷写成功后才运行重启。失败时留在 Fastboot，保留完整输出排查，不要改刷另一个槽：

```sh
fastboot reboot
```

### 只有临时启动包时

没有生成分区包时，目录里只有 `temporary-AUTO_DAILY.img` 和 `manifest.json`。它只能用 `fastboot boot` 临时启动，**不要写进任何分区**；关机或重启后就没有菜单了。临时启动包不改分区，用完不需要写回原厂启动分区（boot）。平时接电脑启动，用 `5-boot.py` 更省事。

生成临时启动包时也会检查归属标记，没有会报 `OWNER_STAMP`：装了安卓保护的重跑 `owner-guard.py`、重启安卓等一分钟再重试；没装保护的先用 `5-boot.py` 启动一次 macOS 写好标记，回安卓后再重试。

### 菜单用法

看见 Android 和 macOS 两行后，倒计时共 15 秒，短按音量加（＋）切换，倒计时不会重新开始，到点就进箭头指向的系统，不用按电源键。看到联想红标或原厂 Fastboot 页面时，不要按键；如果停在原厂 Fastboot 页面不动，连接电脑运行 `fastboot reboot` 重启，或按[七、排错与取日志](#七排错与取日志)强制关机后重开。

菜单默认选上次进的系统，还没有记录时选 Android；箭头指哪个就进哪个，进之前看一眼。macOS 的登录界面或桌面稳定运行约一分钟就会留下记录，用 `5-boot.py` 进过 macOS 也会留下记录，所以第一次用菜单或刚进桌面就重启时，箭头都可能在 macOS。要回安卓，看一眼箭头，指着 macOS 就短按音量加（＋）切到 Android，已经指着 Android 就不用按。正常进安卓后再重启，默认选 Android。

如果 macOS 启动失败又回到菜单，问题没处理好之前，箭头仍可能指着 macOS，同样先看箭头，再决定要不要切到 Android。回安卓后先运行 `logs.py` 取日志，装过安卓保护的再运行菜单第 4 步，没装保护的不用。

### 恢复原厂启动分区（boot）

**平板上只要还有开机菜单、root 或其他改动，就不要回锁 Bootloader，哪怕启动分区（boot）已经刷回原厂。**

只恢复确认装过本工具常驻菜单的那个槽，没改过的槽不要刷，不能拿一个槽的备份写另一个槽。升级过安卓后，不要照旧槽名把旧备份刷回去。恢复前先离线检查 `WORK/boot-backups/备份ID/boot.img` 存档完好（`--check` 不核对当前设备、版本或槽，须自己对照备份时记下的记录）：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK --check 备份ID
```

只用安装菜单前留存的原厂备份。除「备份完好」外，菜单第 5 步那四条也要全部满足，刷机包要和平板目标槽现在的安卓版本完全相同。提示是菜单、被改过或无法识别，备份时更新没完成，比对不一致，或者找不到同版官方刷机包，都不要刷，也不要为了让比对通过去刷机。

下面的恢复和核对步骤只适用于当前槽就是目标槽的情况。菜单在另一个槽、目标槽版本不清楚或重启后进了另一槽时，先停下并到 [GitHub Issues](https://github.com/yishisanren/wuji-macos/issues) 提 issue，附上报错全文、安卓版本、当前槽和两个槽的核对提示（报错和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址）。不要照当前槽猜要刷哪个分区，不要为了验证去切槽，也不要继续移除保护或卸载。

刷之前，在安卓桌面运行一次不带 `--check` 的 `boot-backup.py`，看现在的槽位和更新状态：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK
```

这时提示「当前 boot 已是双系统菜单」是正常的。槽位不是要恢复的那个、提示被改过或无法识别、提示更新没完成或无法确认、安卓版本和原厂备份时记下的不同，或者脚本报错，都停下，不要刷。这次存下的是菜单，不能拿来恢复，仍用上面核对过的原厂备份。

没有问题就马上让平板进入 Fastboot，逐条运行菜单第 7 步里的三条 `getvar` 命令。确认型号是 `Wuji`（大小写不限）、解锁状态是 `yes`、当前槽就是要恢复的槽，再只运行下面对应的那一段。任何一项不符或没读到都停下。

目标槽是 `a` 且备份属于该槽、该安卓版本才运行这一段：

```sh
fastboot flash boot_a "WORK/boot-backups/备份ID/boot.img"
```

目标槽是 `b` 且备份属于该槽、该安卓版本才运行这一段：

```sh
fastboot flash boot_b "WORK/boot-backups/备份ID/boot.img"
```

确认刷写成功后才运行重启。失败时留在 Fastboot，保留完整输出排查，不要改刷另一个槽：

```sh
fastboot reboot
```

重启进安卓后，先确认当前进的就是刚恢复的槽、不再出现开机菜单，再运行一次 `boot-backup.py`，核对新旧两份备份中 `boot.img` 的 SHA-256，确认两者一致。当前槽的检查结果不能证明另一槽已恢复。

### 什么时候不能直接从菜单进 macOS

遇到下面这些情况，不要直接从菜单进 macOS，有可能写坏安卓数据：

- 刚更新过安卓、刷机或切换槽位
- 丢了 root（root 失效），或进过 root 管理器的安全模式
- 开机中途异常重启
- `owner-guard.py --check` 不通过
- 在安卓里移动、重建过 `/data/unixnu/` 里的磁盘文件，或刷机清空过数据

装了安卓保护、且它在这次开机正常运行时，安卓会先清掉归属标记，核对磁盘位置后再写回。上面这些情况下，这一步可能没做成，旧标记还留在盘上，拦不住 macOS 启动。

- **只是 root 失效、进过安全模式、开机异常重启或 `--check` 不通过**：先选 Android，恢复 root，正常重启安卓进桌面等一分钟，再跑 `owner-guard.py --check`。检查通过且安卓版本、槽位和磁盘都没变，才能继续用原菜单；仍不通过就重跑 `owner-guard.py` 重启再查，或写回原厂启动分区（boot）。
- **刚更新安卓、刷机或切换槽位**：即使 `owner-guard.py --check` 通过，也不要从旧菜单进 macOS（它只核磁盘归属，不核菜单是否配得上新安卓），按下一节重建。
- **动过磁盘文件、刷机清空过数据，或出现 `EXTENT_DRIFT`、`USERDATA_MISMATCH`**：先停下，保留原 `WORK` 和现存文件，不启动旧镜像，不重建或覆盖磁盘。第 3 步只能核对原位置，不能找回丢失的数据。需要排查就到 [GitHub Issues](https://github.com/yishisanren/wuji-macos/issues) 提 issue，附上报错全文、安卓版本、当前槽、两个槽的核对提示和日志，报错和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。

只有平板已清空数据、`/data/unixnu/` 里已没有旧盘文件，而且你不再需要旧的 macOS 数据时，才按下面的办法重装。旧 `WORK` 里可能有原厂 `boot` 备份和日志，请保留。不要继续用它安装或卸载，旧盘文件丢失会让第 3 步和卸载都报错。装过常驻菜单的，先恢复原厂启动分区（boot）。然后新建一个空 `WORK`，从第 1 步重新安装。

### 安卓更新、刷机或切槽之后

我只试过恢复原厂启动分区（boot）后照这套步骤重做菜单，还没有在真的更新安卓之后做过。

- 更新安卓、刷机或切槽后，开机菜单会消失或失效，**不要把旧菜单镜像刷回去**。
- 菜单还在的话，先选 Android，等系统更新完成并按提示重启，重新取得 root 并给 `Shell` 授权。
- 确认原磁盘文件和原 `WORK` 完整后，依次重跑第 3、4 步（进过 macOS 的不加 `--first`），再用当前版本、当前槽的原厂启动分区（boot）重新完成菜单第 2 到第 7 步。
- 备份时仍报更新没完成，就重启安卓再备份一次，换用新编号。

## 六、可选：安装中文九宫格数据包

进桌面后 26 键软键盘直接可用。中文九宫格的引擎库（`librime`、`librime-lua`）和雾凇词库在独立数据包里。

1. **下载并核对**：从同一发布页同时下载 `wuji-macos-nine-data-5.tgz` 和 `NINE-SHA256SUMS`，用「下载发布包」里对应你电脑系统的命令，把命令中的文件名换成 `wuji-macos-nine-data-5.tgz`，再和 `NINE-SHA256SUMS` 里同名文件的 SHA-256 核对。不一致就停下。
2. **拷到平板**：用 U 盘（插短边尾部的 USB 口）或局域网，把 `wuji-macos-nine-data-5.tgz` 和 `REL/install/nine-install.sh` 拷到平板 macOS 的同一个目录。
3. **在终端运行**：解锁平板屏幕，在终端进入那个目录后运行（最后一个参数直接照抄 `NINE-SHA256SUMS` 里对应的 64 位小写摘要，区分大小写，不要把 PowerShell 的大写结果原样粘贴）：

```sh
sudo bash nine-install.sh install wuji-macos-nine-data-5.tgz 数据包的小写SHA256
```

检查运行状态：`sudo bash nine-install.sh status`

在平板 macOS 解锁屏幕，进入脚本所在目录。只想暂时撤出九宫格引擎和词库、保留安装记录和用户词时，单独运行这一条。

```sh
sudo bash nine-install.sh clean
```

要恢复原来的数据和输入法设置时，单独运行下面这条。新学的用户词会另存备份。它和上面的命令按需选用，不用连着跑。

```sh
sudo bash nine-install.sh rollback
```

## 七、排错与取日志

- 启动时黑屏或显示文字，先等几分钟。超过 10 分钟还没反应，再同时按住电源键和音量减键 8 秒以上强制关机，松开后正常开机（可能丢失未保存的数据）。
- 回安卓后拉取并解码开机日志（保存到 `WORK/logs/`）：

```sh
python3 REL/install/logs.py --release REL --work WORK
```

- 遇到 `FAILED` 报错按完整 `NEXT` 处理（`CONFIRM_REQUIRED` 除外，要先停下核对清单），**不要**删改脚本绕过 `EXTENT_*`、`RAM_*`、`BLOCK0_MISMATCH`、`FW_GPU_MISMATCH` 等安全检查。
- 常见错误代码：
  - `FW_MISSING`：平板上没读到列出的固件。检查连接和 root 权限，确认安卓系统完整，再重试一次；仍然缺就停下，不要从别处拷固件，带上屏幕上的清单和安卓版本提 issue。
  - `FW_GPU_MISMATCH`：平板上的图形固件和发布包里的内核不配套。停下，不要改脚本绕过。
  - `OWNER_TOOLS`：平板上还留着安卓保护文件时，root 命令行缺少 `flock` 或 `pgrep` 会报此错，什么都不改；先让 root 命令行能运行这两个命令再重试。若只是开机时 root 管理器缺 `flock`，按提示修复保护，或在确认两槽无菜单后运行 `owner-guard.py --remove`，再改用 `5-boot.py`（已装保护但启动失败时，`5-boot.py` 也可能被拦）。
  - `OWNER_READ`：读不到安卓保护文件、归属标记或安卓数据分区（`userdata`）开头的内容，检查连接和 root 权限后重试。
  - `OWNER_REBOOT`：安卓保护装好后还没在真实开机时清过一次标记。重启安卓等一分钟再查；仍报此错说明当前 root 方式开机不运行它，不能装常驻菜单。
  - `OWNER_STAMP`：缺少有效归属标记。装了保护的重跑 `owner-guard.py`、重启等一分钟再查；没装保护、只做临时包的，先用 `5-boot.py` 启动一次 macOS，回安卓后再重试。
  - `OWNER_MISSING`：安卓保护还没装，不能使用常驻菜单；启动分区里已经有菜单时，运行 `5-boot.py` 也会报。先运行 `owner-guard.py` 安装，重启安卓等一分钟，再运行 `owner-guard.py --check` 核对。
  - `OWNER_STALE`：平板上的安卓保护不完整，或不属于这次安装和这个版本。重跑 `owner-guard.py` 刷新，重启安卓等一分钟，再运行 `owner-guard.py --check` 核对。
  - `OWNER_FAILED`：安卓保护这次开机没有完成核对。刚开机就等一分钟再试；仍然这样就重跑 `owner-guard.py` 刷新，刷新时还报这个错就不要写入常驻菜单，按屏幕提示处理。
  - `OWNER_DIR`：安卓保护和常驻菜单只支持默认目录 `/data/unixnu`，其他目录继续用 `5-boot.py`（有标记时仍可生成临时包）。
  - `BOOT_MENU`、`BOOT_FORMAT`、`BOOT_UNKNOWN`：核对启动分区（boot）时发现仍有菜单、头部异常或读取不完整。先停止操作、别试刷。只恢复确认装过本工具常驻菜单的槽，它是当前槽时，按[恢复原厂启动分区（boot）](#恢复原厂启动分区boot)恢复后再试；认不出，或者不是当前槽，就停下。
  - `BOOT_CHANGED`：核对启动分区（boot）期间内容有变化。确认卸载或移除保护时，脚本还会再核对一次；若报 `BOOT_CHANGED` 或提示核对后分区有变化，这次不会继续删除磁盘文件，安卓保护可能已经移走，归属标记也可能已清除。留在安卓，保留原工作目录，查清槽位和保护状态前不要从旧菜单启动。
  - `RELEASE_MIXED` / `DUALBOOT_UNSUPPORTED`：脚本和 `--release` 版本不匹配，统一改用 0.4.0 发布包里的脚本和目录。
  - `DEVICE_LAYOUT`：设备布局与菜单不符（菜单只支持 16 GB 内存），继续用 `5-boot.py` 启动。
  - `IMAGE_INVALID`：日常启动镜像还没生成，或已经过期。重跑第 4 步。
  - `CLOCK_MISSING`：日常启动镜像里只缺对时信息。`WORK` 里已有对时记录的，重跑第 4 步；没有记录的，先用 `5-boot.py` 启动一次 macOS，回安卓后再重跑第 4 步。
- 提 issue 前，报错全文和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。`NEXT` 里的命令带着你电脑上的完整路径，也要遮。

## 八、卸载

卸载或移除安卓保护前，脚本会核对 A、B 两槽。**只恢复确认装过本工具常驻菜单的槽**，用这台平板该槽、该安卓版本对应的原厂启动分区（boot）（见[恢复原厂启动分区（boot）](#恢复原厂启动分区boot)）；没改过的槽不要刷，不能拿一个槽的备份写另一个槽。只用过临时菜单的不用刷回。遇到无法识别的槽，或者装了菜单的不是当前槽，就停下，别试刷。

只想去掉常驻菜单、留着 macOS 的，先恢复装过菜单的槽，确认两个槽都没有菜单、平板在安卓桌面并接好数据线后，在电脑上运行：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK --remove
```

这会移走安卓保护并清掉归属标记，macOS 数据保留，以后用 `5-boot.py` 启动。

要彻底卸载 macOS，确认平板在安卓桌面并接好数据线后，先只运行这一条，查看准备删除的文件：

```sh
python3 REL/install/uninstall.py --release REL --work WORK
```

看到 `FAILED CONFIRM_REQUIRED` 先停下。这不是出错，这次只列清单，没有删除东西。逐项核对清单，备份好要保留的数据。上次卸载中断过的，会先打印「上次卸载中断，下面是剩余清单。」，这时有些文件可能已经删了，清单里是还没删完的。确认要永久删除这套 macOS 后，才单独运行下一条；出现其他错误先处理，不要加 `--yes`。我在真机上只试到列出清单，没有确认删除过：

```sh
python3 REL/install/uninstall.py --release REL --work WORK --yes
```

- `uninstall.py` 会一起移走安卓保护并清掉归属标记，不需要另跑 `owner-guard.py --remove`。
- 移走的安卓保护留在平板的 `/data/adb/.Trash-wuji-*` 里，不会自动清理。留着不影响后续使用，不用手动删。
- 没装过安卓保护、或已经用 `owner-guard.py --remove` 完整移走保护的，缺 `flock` 或 `pgrep` 也能正常卸载；平板上还留着保护文件时，须先让 root 命令行能运行这两个命令再重试。

卸载后，macOS 里的数据无法恢复。平板上的工具，以及电脑 `WORK` 里的旧安装记录（`tablet-uninstalled-*`）、`boot` 备份、镜像和日志都会保留。**卸载后不要再启动旧镜像，否则可能写坏安卓数据。** 0.2.0 的旧镜像不会核对归属标记，卸载后也不会靠这个标记阻止启动。

## 九、想自己编译

普通装机用不到这一节。

- 上游源码、补丁和重编方法：[framework/README.md](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/framework/README.md)
- 驱动、XNU 补丁和内核编译脚本 `scripts/build-wuji-base.sh`：驱动仓库 [yishisanren/wuji](https://github.com/yishisanren/wuji)
- 小程序源码和编译说明：[docs/USERLAND.md](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/docs/USERLAND.md)
