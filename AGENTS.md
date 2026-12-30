# 给 AI 助手的装机说明

> [!CAUTION]
> 安装前先提醒用户，平板必须已解锁 Bootloader（BL）。解锁会清空所有数据，请先备份。只刷说明里指定的槽位和分区，其他分区不要刷；平板上只要还有开机菜单、root 或其他改动，就不要回锁 Bootloader，哪怕启动分区（boot）已经刷回原厂。平板一旦变砖，可能无法恢复。
>
> 不要代用户解锁或回锁。无需为检查解锁状态提前重启平板，第 5 步会自动检查。

用户让你把 macOS 27.3 装到他的联想拯救者 Y700 无极（型号 TB324ZC，代号 wuji，骁龙 SM8850-AC）上时，照这份做。一台电脑就够，Windows、macOS、Linux 都行，不用自己编内核。

安卓和 macOS 共存。先用电脑通过 `fastboot boot` 临时启动。开机菜单单独选装，会改动启动分区（boot）。用户没有明确要装菜单时，完成日常镜像的临时启动验证就停。

**注意：维护者还没按这份说明在真机上从头到尾装过一遍。12 GB、24 GB 机型和 Windows 电脑都没试过，macOS 电脑也没连着平板完整装过一遍。维护者的平板装的是移植过来的 vivo 系统，固件都在上面核对过；联想原装系统把固件放在哪个目录没核过。**

下面几样在真机上也没走过，用户要做时先告诉他：导入移动网络固件；从 0.2.0、0.3.0 或 0.3.1 升级；更新安卓后重做菜单；确认删除的卸载；用公开的发布包做的菜单进 macOS；拿官方刷机包的 `boot.img` 和备份比对。视频、传感器和移动网络这三组固件从平板上取出来这一步，维护者在自己的平板上跑过，取到的内容和平板上的一致；第 1、3 步的其他部分最后一次改动后没在平板上跑过，只在电脑上用维护者这台平板的固件模拟过；全新安装也没在平板上走过。安卓保护的安装和移除、菜单的生成、临时启动、写进平板、恢复原厂启动分区（boot）都走过，菜单里进的是 Android。

安装脚本会从用户自己的平板取视频、传感器和移动网络固件。视频硬件解码、自动旋转和自动亮度在第一次进 macOS 时就该能用；移动网络要在 macOS 里运行一次导入脚本再重启。这三组固件从平板上取出来这一步，维护者在自己的平板上跑过，取到的内容和平板上的一致；导入移动网络固件、从旧版升级和全新安装还没在平板上走过。缺少哪组固件，第 1 步会提示对应功能不可用，但仍可继续安装。不要自己找固件往平板里拷。

## 不能做的事

1. 不运行 `fastboot flash`、`erase`、`format`、`oem`。启动镜像只用 `fastboot boot` 送进内存。脚本和内核会直接读写 `userdata` 内登记的物理区间。
2. 平板上 `/data/unixnu/` 里的文件不移动、不复制、不改名、不手动删。内核按它们在存储芯片上的物理位置直接读写，文件挪了位置再启动，会写坏安卓的数据。要删只用 `uninstall.py`。
3. 脚本拒绝继续时，先弄清原因。不改脚本绕过检查，尤其是 `EXTENT_*`、`RAM_*`、`FW_GPU_MISMATCH`、`REHEARSE_FAIL`、`WRITE_VERIFY` 这几类。
4. 不用别人的启动镜像，也不把用户的镜像发给别人。镜像里的位置表只对这一台平板有效，换一台会写坏数据，里面还有从平板序列号算出来的密钥。
5. 不把 `--work` 目录里的文件传到网上；提 issue 附日志时，只传 `WORK/logs/` 里的日志。报错全文和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。
6. 不替用户输入密码，不打印密码、序列号和 `seed` 文件的内容。

## 开始前，逐条问用户

- 平板是不是 TB324ZC。只在 16 GB + 512 GB 版上跑通过；12 GB 和 24 GB 版没试过，开机前脚本会核对内存布局，认不出就停。
- 用户是否已自行解锁 Bootloader。
- 安卓有没有开启 USB 调试并允许这台电脑调试，有没有 root（KernelSU 或 Magisk），有没有给「Shell」root 权限。这份说明不教怎么取得 root。想装开机菜单的，root 时只能改 `init_boot`，不能改启动分区（boot）；`init_boot` 的改动不影响菜单。
- 重要数据备份了没有。没备份就先停下。
- 电脑空间够不够。首次预检至少要有 35 GiB 空闲，同盘回收下载文件还要约 16 GiB，建议预留 51 GiB。平板的可选容量由第 1 步按安卓实际剩余空间计算。

用户要知道的四件事，动手前说清楚：可能丢数据，也可能把平板弄坏；视频、传感器和移动网络固件还没在全新安装的平板上验过，移动网络要在 macOS 里导入一次再重启；默认每次进 macOS 要接电脑，原厂引导程序目前不能脱离电脑启动 macOS（安卓仍能正常开机）；在非苹果设备上运行 macOS 是否合规由他自己判断。

## 准备电脑

| | Python 3.12 以上 | adb、fastboot | [ipsw](https://github.com/blacktop/ipsw) 3.1.530 以上 |
|---|---|---|---|
| macOS | `brew install python@3.12` | `brew install android-platform-tools` | `brew install blacktop/tap/ipsw` |
| Linux | 发行版的软件源 | 发行版的 `android-tools` 或谷歌的 platform-tools | ipsw 发布页的 Linux 包 |
| Windows | python.org 或 `winget` | 谷歌的 platform-tools，加进 `PATH` | ipsw 发布页的 Windows 包，或 `scoop` |

- Linux：`fastboot` 报没有权限时，为安卓 USB 设备配置 `udev` 规则（如安装发行版的 `android-udev-rules` 或按发行版文档添加规则）。
- macOS：没连着平板完整装过一遍；不需要 Xcode 或 `hdiutil`。
- Windows：没试过。用 PowerShell 运行命令；平板进 Fastboot 后多半要装一次谷歌 USB 驱动（设备管理器里选「Android Bootloader Interface」）。脚本被防护软件拦截时按提示放行再重试；写入中断时保留工作目录按报错恢复。
- 数据线插平板**长边中间的 USB 口**，直接插电脑，不经过集线器。

从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载 `wuji-macos-bundle-0.4.0.tar` 和 `SHA256SUMS`，按[安装说明](install/README.md)核对 SHA-256，一致后再解压。`REL` 是解压后的发布包目录。首次安装时，新建一个空目录作为 `WORK`；续装或从 0.2.0、0.3.0 或 0.3.1 升级时，沿用原来的 `WORK`。路径尽量简单，不能含英文逗号或 `$` 等特殊字符；含空格要把完整参数括起来。`WORK` 要一直留着。

## 安装

命令逐条运行，上一步失败先停，保留同一份 `WORK`。出错时按 `FAILED 代码` 和完整 `NEXT:`（可能有多行）处理。只有 `CONFIRM_REQUIRED` 除外，看到它要先停下，把清单给用户核对。命令里的 `python3` 必须是 3.12 以上：按上表装的，Mac 换成 `python3.12`，Windows 换成 `py -3.12`；装的是别的版本，就换成它的命令；Linux 先用 `python3 --version` 看版本。多台安卓设备时，Python 脚本加 `--serial 目标设备号`，`adb` 和 `fastboot` 在工具名后加 `-s 目标设备号`。

已经装好、这次只从 0.2.0、0.3.0 或 0.3.1 升级的，直接做「从 0.2.0、0.3.0 或 0.3.1 升级」一节，不用从第 1 步重来。

```sh
python3 REL/install/1-check.py --release REL --work WORK --list-data-sizes
```

首次安装先把这台平板能装下的每种容量和对应的安卓预计剩余空间列成表，问用户想给 macOS 多少 GiB。有选项弹窗就用弹窗。即使只有一种容量，也要等用户明确选定。不要按机型替用户选，没选就不下载系统或写盘。告诉用户建好后不能直接改大小。若都放不下，先让用户腾出空间，重跑体检。

如果有安装记录，沿用原容量，不再询问。平板有旧盘文件但找不到对应记录时，先找回原来的 `WORK`，不要重新建盘。以下 `N` 换成用户选定或原安装记录里的数字。

第 1 步体检（只读，会把开机必需的固件从平板上读一遍，并检查视频、传感器和基带固件；开机必需的固件报 `FW_MISSING` 就先检查连接和 root 权限，再重试一次，仍然缺就停下，把缺的文件列给用户看，不要从别处拷固件；视频、传感器或基带缺了只提示对应功能不可用，仍可继续；列出非图形固件和清单不同，属于提醒，第 3 步照用平板上的原文件；打印「警告：安卓报告未解锁」时，以 Fastboot 的 `unlocked` 为准，是 `yes` 就继续）：

```sh
python3 REL/install/1-check.py --release REL --work WORK --data-gib N
```

第 2 步下载并合成系统盘（有同版本完整缓存可不联网重算）：

```sh
python3 REL/install/2-fetch.py --release REL --work WORK --data-gib N
```

第 3 步提取固件并写入平板（确认平板在安卓桌面、前两步通过后运行；视频和传感器随其他固件一起提取，基带单独打包到 `WORK/tablet/modem-firmware.tgz`，权限只给本人；这三组哪项没找到只给警告并跳过，不影响继续安装；先做 64 MiB 演练并抽查最多 40 个 APK，通过才写盘；原磁盘完整时显示「磁盘已完成，未写盘」）：

```sh
python3 REL/install/3-tablet.py --release REL --work WORK --data-gib N
```

第 4 步打包首次开机镜像（终端里让用户自己输用户名和密码；用户名 1–32 位，小写字母开头，可含小写字母、数字、`_`、`-`，不能用 `root`、`daemon`、`nobody`、`shared`；不清空数据）：

```sh
python3 REL/install/4-pack.py --release REL --work WORK --data-gib N --first
```

第 5 步首次开机（确认平板在安卓桌面、第 4 步通过后运行；写好归属标记再进 Fastboot 临时启动）：

```sh
python3 REL/install/5-boot.py --release REL --work WORK --first
```

- 第 1 到第 4 步用同一个 `--data-gib`；写入前可用空间变少时停下请用户重选，不能自行换小盘。
- **用首次启动镜像开机时，从内核启动算起，约 10 分钟后平板会自动重启。** 提醒用户进桌面确认能登录就行，别处理文件，尽快点苹果菜单「重新启动」回安卓。保持脚本运行且回安卓时接好线，脚本才会自动取日志到 `WORK/logs/` 并清零旧日志首块；提前退出则回安卓运行 `logs.py`。

回到安卓后，先制作日常启动镜像：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
```

上一步通过、平板在安卓桌面且接好线后，启动日常镜像：

```sh
python3 REL/install/5-boot.py --release REL --work WORK
```

## 移动网络固件导入

视频硬件解码、自动旋转和自动亮度不用另跑脚本。移动网络要把 `WORK/tablet/modem-firmware.tgz` 和 `REL/install/modem-install.sh` 放进 macOS 的同一个目录，传法和九宫格数据包一样，用 U 盘或局域网。让用户解锁屏幕，在终端进入那个目录运行：

```sh
sudo /bin/bash modem-install.sh install modem-firmware.tgz
```

成功显示「已放好并回读一致」；同一包重复运行显示「已经放好」，不改文件。然后让用户重启 macOS。复核用：

```sh
sudo /bin/bash modem-install.sh status
```

## 可选：装中文九宫格数据包

进桌面后 26 键默认可用。同时下载 `wuji-macos-nine-data-5.tgz` 和 `NINE-SHA256SUMS`。先在电脑上算出数据包的 SHA-256，和 `NINE-SHA256SUMS` 里同名文件的核对，不一致就停下。再把数据包和 `REL/install/nine-install.sh` 拷到平板 macOS 同目录，解锁屏幕后在终端进入该目录运行（最后一个参数照抄 `NINE-SHA256SUMS` 里对应的 64 位小写摘要，区分大小写）：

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

## 用电脑临时启动

平板开着安卓、插上数据线，运行：

```sh
python3 REL/install/5-boot.py --release REL --work WORK
```

它会核对位置、写好归属标记，能读到有效时间时顺便给 macOS 对时，再启动。进了 macOS 就可以拔线。提醒用户：平板 `/data/unixnu/` 里的磁盘文件始终不要移动、复制、改名或重建；动过文件或出现 `EXTENT_DRIFT`、`USERDATA_MISMATCH` 时先停下保留原 `WORK`，不要启动旧镜像或覆盖磁盘。更新过安卓或换过槽位的，等系统更新完成、恢复 root，确认平板上的磁盘文件和原 `WORK` 都完整，再依次重跑第 3、4、5 步（以前进过 macOS 的，第 4、5 步都不加 `--first`）。想继续用菜单的，再按下文重建。

## 从 0.2.0、0.3.0 或 0.3.1 升级

原磁盘已装好、安卓版本和槽位没变，沿用原 `WORK`，不用重装，也不会清空 macOS 数据。两个旧版本的步骤相同。这套步骤还没在真机上走过，先让用户备份 macOS 里的重要文件。

已经进过 macOS 桌面的，用 0.4.0 新包依次重跑第 3、4、5 步，都不加 `--first`。第 3 步重新提取三组固件，原磁盘完整时显示「磁盘已完成，未写盘」：

```sh
python3 新REL/install/3-tablet.py --release 新REL --work 原WORK
```

第 4 步重新生成日常启动镜像，把视频和传感器固件装进镜像并自检：

```sh
python3 新REL/install/4-pack.py --release 新REL --work 原WORK
```

上一步通过、平板在安卓桌面且接好线后，运行第 5 步启动，不清空数据：

```sh
python3 新REL/install/5-boot.py --release 新REL --work 原WORK
```

进了 macOS 后，按「移动网络固件导入」运行一次导入命令再重启。装了常驻菜单的，还要按菜单第 5、6 步重新核对并生成菜单镜像，再按第 7 步试用和写入，别继续用旧菜单镜像。

还没进过 macOS 的，第 4、5 步都加 `--first`，第 3 步不加。首次启动也会在内核启动约 10 分钟后自动重启，先按「安装」第 5 步首次开机确认登录，别处理文件。首次进桌面回安卓后，再按「安装」末尾做一遍不带 `--first` 的第 4、5 步。要装菜单的，回安卓后从菜单第 1 步开始。

- 所有步骤统一用 0.4.0 新包里的脚本和目录。`5-boot.py` 和 `owner-guard.py` 会检查混用（报 `RELEASE_MIXED`），`dualboot-rebuild.py` 对旧包报 `DUALBOOT_UNSUPPORTED`，其他步骤未必拦得住。
- 0.2.0 的旧启动镜像不核对归属标记，提醒用户升级后不要再用。从 0.3.0 或 0.3.1 升级的，也改用这次新生成的镜像。

## 开机菜单

不要把菜单当成默认安装步骤，只在用户明确要求时才做。原厂平板装不了常驻菜单，走完下面的步骤也只能从电脑临时启动菜单；平时接电脑启动用 `5-boot.py` 更省事。开始前先向用户说清两条限制：

1. 想不接电脑、开机就出菜单，平板的引导程序（`abl` 和 `efisp`）必须和维护者这台平板完全一样。这台的 `efisp` 另外装过 root 启动程序，原厂平板对不上，走完步骤也只会得到临时启动包，断开电脑后不能自己进菜单。
2. 菜单只支持 16 GB 内存。其他内存版本会报 `DEVICE_LAYOUT`，继续用电脑运行 `5-boot.py` 临时启动。

### 菜单安装步骤（脚本在电脑运行，刷写由用户自己执行）

**菜单第 1 步**：完成五步安装、用 `5-boot.py` 进过一次 macOS 后，回安卓重跑 `4-pack.py`（不加 `--first`）。以后报 `CLOCK_MISSING` 时按它的 `NEXT` 做：`WORK` 里已有对时记录的，重跑这一步就行；没有记录的，先用 `5-boot.py` 启动一次 macOS，回安卓再重跑：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
```

**菜单第 2 步**：常驻菜单需要安卓保护。只试临时菜单、启动分区没有菜单且从未装过保护的，可跳到菜单第 5 步（须先用 `5-boot.py` 启动一次写好归属标记）。装常驻菜单时，确认平板在安卓桌面并安装安卓保护（默认目录 `/data/unixnu`，且 root 命令行要有 `flock`、`pgrep`）：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK
```

**菜单第 3 步**：让用户重启一次安卓，进入桌面后等一分钟，让安卓保护跑完一遍。

**菜单第 4 步**：只读核对安卓保护，确认打印通过再继续：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK --check
```

**菜单第 5 步**：当前槽必须是同版官方原厂启动分区（boot），备份并记下 64 位编号、槽位（A/B）和安卓版本：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK
```

「内核未压缩，自带校验与内容一致」只说明自校验通过，不证明官方来源。下面四条都满足，这份备份才能用：

1. 官方刷机包来源可信，型号和当前槽的安卓版本都与平板完全相同。
2. 系统更新已完成，备份时没有打印「备份时系统更新还没完成，或无法确认更新状态」。
3. 备份时打印了「内核未压缩，自带校验与内容一致」。
4. 从刷机包里取出 `boot.img`，用[安装说明](install/README.md#生成和安装步骤)菜单第 5 步的比对命令和备份比对，显示「一致」。命令只在一致时退出码为 0。

备份时的安卓版本和 `boot.img` 的 SHA-256，看 `WORK/boot-backups/备份ID/manifest.json` 里的 `rom[0]` 和 `boot.sha256`。64 位备份编号不是镜像的 SHA-256。

`boot-backup.py` 存的是整个分区。两个文件一样大时，内容要完全相同。官方文件较小时，备份开头要和整个官方文件相同，最后 64 字节要和官方文件的最后 64 字节相同，中间全是零。这套比对还没拿官方包实际试过。显示「不一致」，或者找不到同版官方刷机包，就停下，不要自己放宽条件，也不要让用户为了比对通过去刷机。

如果提示已是菜单、被改过或无法识别，哪怕比对一致，这份备份也不能用于重建或恢复原厂。先查清改动和原厂镜像来源，认不出就停下，别试刷。

**菜单第 6 步**：生成菜单镜像（只写到电脑 `WORK/out/dualboot/目录ID/`，含 `manifest.json`，不写平板；只核对加 `--check`）：

```sh
python3 REL/install/dualboot-rebuild.py --release REL --work WORK --backup 备份ID
```

**菜单第 7 步**：每次临时启动和写入前，都要重新进 Fastboot（多设备时 `adb`、`fastboot` 加 `-s 目标设备号`）并逐条核对三项参数（`Wuji`（大小写不限）、`yes`、当前槽与备份和重建一致，A/`_a`/`a` 同槽，B 同理）：

```sh
adb reboot bootloader
```

```sh
fastboot getvar product
fastboot getvar unlocked
fastboot getvar current-slot
```

下面这条命令分两次运行，每次只试一个系统，路径换成菜单第 6 步打印的临时启动包完整路径。第一次选 Android，装了保护的，回安卓等一分钟跑 `owner-guard.py --check`。然后重新进 Fastboot，重跑上面三条 `getvar` 核对，再用同一个临时包运行第二次，选 macOS：

```sh
fastboot boot "WORK/out/dualboot/目录ID/temporary-AUTO_DAILY.img"
```

两个系统都试过后，回到安卓。装了安卓保护的，进桌面等一分钟，再运行菜单第 4 步，检查没通过就停下。没装保护的跳过这次检查。只有临时启动包就到这里结束，不写任何分区。要写分区包，必须先确认这次保护检查通过。

如果生成了 `partition-AUTO_DAILY.img`，写之前先在安卓桌面用同一个备份编号再核对一遍，因为试用期间安卓可能开始了更新：

```sh
python3 REL/install/dualboot-rebuild.py --release REL --work WORK --backup 备份ID --check
```

要同时看到「本次包含分区包和临时启动包。」和「核对通过，已有的镜像可用」，后面打印的目录也要和刚才试用的相同。少了一句、目录不同或者报错，都停下，不要写。退出码是 0 不代表能写，要看这两句。

通过后马上让用户重新进 Fastboot、再跑上面三条 `getvar` 核对（槽位或安卓版本变过就停下重建）。**不要代用户执行 `fastboot flash`**，按 `current-slot` 只把对应那一段交给用户自己执行：

当前槽是 `a` 才给用户运行这一段：

```sh
fastboot flash boot_a "WORK/out/dualboot/目录ID/partition-AUTO_DAILY.img"
```

当前槽是 `b` 才给用户运行这一段：

```sh
fastboot flash boot_b "WORK/out/dualboot/目录ID/partition-AUTO_DAILY.img"
```

确认刷写成功后才让用户运行重启；失败时留在 Fastboot 排查，不要改刷另一个槽：

```sh
fastboot reboot
```

### 只有临时启动包时

只有 `temporary-AUTO_DAILY.img` 时，只用 `fastboot boot` 临时启动，不要写进任何分区，用完不需写回原厂启动分区（boot）；日常接电脑用 `5-boot.py` 更省事。报 `OWNER_STAMP` 时，装了保护的重跑 `owner-guard.py` 并重启等一分钟，没装保护的先用 `5-boot.py` 启动一次 macOS 写好标记，回安卓后再重试。

### 菜单默认项、失败回菜单与恢复原厂启动分区（boot）

- 倒计时共 15 秒，短按音量加切换，倒计时不重新开始。菜单默认选上次进的系统，还没有记录时选 Android。macOS 的登录界面或桌面稳定约一分钟会留下记录，用 `5-boot.py` 进过 macOS 也会留下记录，第一次用菜单，或刚进桌面就重启时，提醒用户先看一眼箭头指向哪个系统。
- macOS 启动失败回菜单时，箭头仍可能指着 macOS。要回安卓，让用户先看箭头：指向 macOS 时，短按音量加（＋）切到 Android；已经指向 Android 就不用按。回安卓后先运行 `logs.py` 取日志，装过安卓保护的再运行菜单第 4 步。没装保护的不用运行这一步。
- 平板上只要还有开机菜单、root 或其他改动，就不要回锁 Bootloader，哪怕启动分区（boot）已经刷回原厂。只恢复确认装过本工具常驻菜单的目标槽，不刷没改过的槽，不拿一个槽的备份写另一个槽。升级过安卓后，不要照旧槽名把旧备份刷回去。先离线检查存档完好（须另对照设备、安卓版本和原槽）：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK --check 备份ID
```

只用安装菜单前留存的原厂备份。除「备份完好」外，菜单第 5 步那四条也要全部满足，刷机包要和平板目标槽现在的安卓版本完全相同。提示是菜单、被改过或无法识别，备份时更新没完成，比对不一致，或者找不到同版官方刷机包，都不要刷，也不要让用户为了比对通过去刷机。

下面的恢复和核对步骤只适用于当前槽就是目标槽的情况。菜单在另一个槽、目标槽版本不清楚或重启后进了另一槽时，先停下并引导用户到 GitHub Issues 提 issue，附上报错全文、安卓版本、当前槽和两个槽的核对提示（报错和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址）。不要照当前槽猜要刷哪个分区，不要为了验证去切槽，也不要继续移除保护或卸载。

刷之前，在安卓桌面运行一次不带 `--check` 的 `boot-backup.py`，看现在的槽位和更新状态：

```sh
python3 REL/install/boot-backup.py --release REL --work WORK
```

这时提示「当前 boot 已是双系统菜单」是正常的。槽位不是要恢复的那个、提示被改过或无法识别、提示更新没完成或无法确认、安卓版本和原厂备份时记下的不同，或者脚本报错，都停下，不要刷。这次存下的是菜单，不能拿来恢复，仍用上面核对过的原厂备份。

没有问题就马上让用户进 Fastboot，逐条运行菜单第 7 步里的三条 `getvar` 命令，确认型号是 `Wuji`（大小写不限）、解锁状态是 `yes`、当前槽就是要恢复的槽。任何一项不符或没读到都停下。**刷写仍由用户自己执行**，只把对应槽位的那一段交给他：

目标槽是 `a` 且备份匹配才给用户运行这一段：

```sh
fastboot flash boot_a "WORK/boot-backups/备份ID/boot.img"
```

目标槽是 `b` 且备份匹配才给用户运行这一段：

```sh
fastboot flash boot_b "WORK/boot-backups/备份ID/boot.img"
```

确认刷写成功后才重启；失败留在 Fastboot，不要改刷另一槽：

```sh
fastboot reboot
```

重启进安卓后，确认进的是刚恢复的槽、不再出现菜单，再跑一次 `boot-backup.py`，核对新旧两份备份中 `boot.img` 的 SHA-256，确认两者一致（当前槽通过不能证明另一槽已恢复）。

### 什么时候不能直接从菜单进 macOS、刷机后重建

- 遇到以下情况不要直接从菜单进 macOS，可能写坏安卓数据：刚更新过安卓/刷机/切换槽位、丢了 root 或进过安全模式、开机中途异常重启、`owner-guard.py --check` 不通过、在安卓里移动或重建过 `/data/unixnu/` 里的磁盘文件或刷机清空过数据。
- **只是 root 失效、安全模式、开机异常重启或 `--check` 不通过**：恢复 root，正常重启安卓等一分钟跑 `--check`；通过且版本、槽位和磁盘未变才可继续用原菜单。
- **更新安卓、刷机或切槽后**：即使 `--check` 通过也不能用旧菜单，也绝不能把旧菜单镜像刷回去。等系统更新完成并按提示重启、重取 root 后，原磁盘和原 `WORK` 完整时重跑第 3、4 步（进过 macOS 不加 `--first`），再用当前版本、当前槽的原厂启动分区重做菜单第 2 到第 7 步；备份时仍报更新没完成，就重启安卓再备份一次，换用新编号。
- **动过磁盘文件、刷机清空过数据或报 `EXTENT_DRIFT`/`USERDATA_MISMATCH`**：先停下保留原 `WORK` 和现存文件，不启动旧镜像，不重建或覆盖磁盘。需要排查就引导用户到 GitHub Issues 提 issue，附报错全文、安卓版本、当前槽、两槽核对提示和日志，报错和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。
- **只有平板已清空数据、`/data/unixnu/` 里已没有旧盘文件，而且用户不再需要旧的 macOS 数据时**，才能重装。旧 `WORK` 可能有原厂 `boot` 备份和日志，要保留，但不要继续用它安装或卸载，旧盘文件丢失会让第 3 步和卸载都报错。装过常驻菜单的，先恢复原厂启动分区（boot）。然后新建一个空 `WORK`，从第 1 步重新安装。

## 出了问题

1. 如果平板超过 10 分钟一直没有反应，再同时按住电源键和音量减键 8 秒以上强制关机，松开后再正常开机。强制关机可能丢失未保存的数据。
2. 回到安卓后取日志：`python3 REL/install/logs.py --release REL --work WORK`，日志在 `WORK/logs/`。
3. `FAILED` 开头的错误按完整 `NEXT` 做（可能有多行）；`CONFIRM_REQUIRED` 除外，要先停下，把清单给用户核对。核对启动分区时头部异常可能报 `BOOT_FORMAT`，读取异常或变化报 `BOOT_CHANGED`，遇此先停下、别试刷。同一步连着失败两次，把原文和日志拿给用户看，不要继续试。
4. 在 macOS 里点「关机」能正常关机（维护者在自己的平板上试过）。没插线开机后接 USB 设备用不了是已知问题：从菜单进了 macOS 后，U 盘没反应；接显示器有画面，但接在显示器上的键盘、鼠标和有线网用不了；接电脑线只充电，电脑认不到平板。要用 USB，先插上电脑线，从苹果菜单点一次「重新启动」，再进 macOS。维护者只用电脑线试过，这样重启后电脑能认到平板。
5. 登录后会自动打开最近用过的应用，不看系统里的开关。用户想关掉，按[安装说明](install/README.md#登录后自动打开应用)做。
6. 提 issue 前，报错全文和日志都先遮掉用户名、个人目录、设备号、序列号、网络名和内网地址。`NEXT` 里的命令带着用户电脑上的完整路径，也要遮。

## 卸载

卸载或移除保护前，脚本会核对 A、B 两槽。只让用户恢复装过常驻菜单的槽（用该槽同版原厂启动分区），没改过的槽不要刷，只用过临时菜单的不用刷回。两槽首次核对没通过，先停下，不试刷。认不出的槽，或者装了菜单的不是当前槽，都不要刷。确认卸载或移除保护时，脚本还会再核对一次。若报 `BOOT_CHANGED` 或提示核对后分区有变化，这次不会继续删除磁盘文件，安卓保护可能已经移走，归属标记也可能已清除。留在安卓，保留原工作目录，查清槽位和保护状态前不要从旧菜单启动。

如果用户只想去掉常驻菜单、留着 macOS，先确认两槽无菜单、平板在安卓桌面并接好线，再运行：

```sh
python3 REL/install/owner-guard.py --release REL --work WORK --remove
```

完整卸载分两步。先只运行预览，查看要删什么：

```sh
python3 REL/install/uninstall.py --release REL --work WORK
```

看到 `FAILED CONFIRM_REQUIRED` 后停下。这不是出错，这次只列清单，没有删除东西。上次卸载中断过的，会先打印「上次卸载中断，下面是剩余清单。」，这时有些文件可能已经删了，清单里是还没删完的。把清单展示给用户核对并提醒备份。**等用户明确答复确认永久删除这套 macOS 后**，才单独运行下一条；出现其他错误先处理，不要加 `--yes`：

```sh
python3 REL/install/uninstall.py --release REL --work WORK --yes
```

脚本会一起移走安卓保护（留在 `/data/adb/.Trash-wuji-*`，不自动清理，留着不影响使用、不用手动删）并清掉归属标记，解除固定并回收盘文件，保留工具，以及电脑 `WORK` 里的旧安装记录（`tablet-uninstalled-*`）、`boot` 备份、镜像和日志。没装过保护或已完整移除保护的，缺 `flock`/`pgrep` 也能卸载；平板上仍有保护文件时缺这两个命令会报 `OWNER_TOOLS` 停下，须先补齐再重试。用 `--tablet-dir` 装的第二份不支持安卓保护和常驻菜单（有标记时仍可生成临时包），只要平板任一槽有菜单或核对异常也会停下。

卸载后禁止再启动旧镜像，否则可能写坏安卓数据。0.2.0 的旧镜像不会核对归属标记，卸载后也不会靠这个标记阻止启动。
