# 安装说明

> [!CAUTION]
> **必须先解锁 Bootloader（BL）才能安装。解锁会清空平板上的所有数据，请先备份。**
>
> 在 Fastboot 模式下运行 `fastboot getvar unlocked`，只有看到 `unlocked: yes` 才能继续。未解锁、查不到结果或不确定时，请立即停止。
>
> **不要强行刷写，也不要在系统仍有改动时回锁。平板一旦变砖，可能无法恢复。**

照这份步骤，用一台 Windows、macOS 或 Linux 电脑就能把 macOS 27.3（26C5035r）装到联想拯救者 Y700（TB324ZC，代号 wuji，SM8850-AC）上。发布包已经带了编好的通用内核底座、GPL 内核组件和配套程序，不需要自己编内核。

开始之前先看 [README](../README.md) 的「动手之前」。如果让 AI 助手代操作，直接把 [AGENTS.md](../AGENTS.md) 交给它。

> **状态提示**：整套公开安装流程还没有在真机上从头完整走过。只在 **16 GB + 512 GB** 实机上日常运行过；**12 GB、24 GB 内存版本和 Windows 电脑没有实机验过**，macOS 电脑端也没有连真机从头完整装过一遍。

## 一、准备工作

### 1. 平板前提

- 型号为 **TB324ZC**（16 GB + 512 GB 已实机验证；12 GB / 24 GB 按推算支持、未实测，脚本会在启动前按内存布局核对，认不出即拒绝）。
- **先核实 Bootloader 已解锁。** 电脑只连这台平板。装好下文的 platform-tools 后，先在 Fastboot 模式下检查解锁状态，确认后回到安卓再运行第 1 步。打开「OEM 解锁」或取得 root 都不能代替检查。0.2.0 要到第 5 步才会用 Fastboot 复查，第 3 步就会向平板写入文件。
- **已在安卓取得 root**（Magisk 或 KernelSU），并授予 `Shell` root 权限。本仓库不提供 root 工具。
- **平板空间**。12 GB + 256 GB、16 GB + 512 GB、24 GB + 1 TB 这几种配置，都根据安卓当前的可用空间来选数据盘。数据盘可选 64、96、128 或 256 GiB。预检时系统文件按 18 GiB 估算，安装时另需 64 MiB 临时空间，给安卓至少留 8 GiB。最小的 64 GiB 数据盘建议准备 91 GiB 空闲空间。
- **USB 接线**：数据线插平板**长边左侧**的 USB 口，直接连电脑，不经过集线器。

### 2. 电脑软件与空间

首次安装预检要求电脑工作目录所在盘至少有 35 GiB 空闲。如果下载文件也移到同一块盘的回收站，还要留约 16 GiB，建议预留 **51 GiB**。电脑需要以下工具。

| 系统 | Python 3.12+ | `adb`、`fastboot` | [ipsw](https://github.com/blacktop/ipsw) `>= 3.1.530` |
|---|---|---|---|
| **macOS** | `brew install python@3.12` | `brew install android-platform-tools` | `brew install blacktop/tap/ipsw` |
| **Linux** | 发行版软件源 | `android-tools` 或 Google platform-tools | 发布页 Linux 包 |
| **Windows** | python.org 或 `winget` | Google platform-tools 并加入 `PATH` | 发布页 Windows 包或 `scoop` |

- **Linux**：若 `fastboot` 报权限不足，需给 USB 设备配置 `udev` 规则。
- **Windows（未实机验过）**：平板进 fastboot 后通常需要装 Google USB Driver（或 Windows 可选更新里的「Android Bootloader Interface」）。工作目录用短的英文路径（如 `C:\wuji`），建议加进杀毒软件排除列表。写入中断时先看脚本提示，保留工作目录。

### 3. 下载发布包

从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载同一版本的 `wuji-macos-bundle-0.2.0.tar` 和 `SHA256SUMS`。在下载目录按系统运行对应命令。

| 系统 | 计算 SHA-256 |
|---|---|
| Windows PowerShell | `Get-FileHash .\wuji-macos-bundle-0.2.0.tar -Algorithm SHA256` |
| macOS | `shasum -a 256 wuji-macos-bundle-0.2.0.tar` |
| Linux | `sha256sum wuji-macos-bundle-0.2.0.tar` |

把结果和 `SHA256SUMS` 中同名文件那行的 64 位摘要逐位核对，忽略字母大小写。不同就停下。确认相同后，新建空目录 `REL`，运行 `tar -xf wuji-macos-bundle-0.2.0.tar -C REL`。解压后打开 `REL/install/README.md` 继续。

下文用 `REL` 表示解压后的发布包目录，用 `WORK` 表示你新建的空工作目录。**`WORK` 要长期保留**，以后每次开机和卸载都要用到它；不要把 `WORK` 里的任何文件传到网上。

## 二、五步安装

保留同一个 `WORK`，按报错提示恢复。重跑第 3 步会重新提取固件并核对盘的位置。第 4 步会重新生成启动镜像，带 `--first` 时还要重新输入账户。第 5 步会再次启动平板。出错时脚本会打印三行：`FAILED 代码`、原因、`NEXT: 下一步`，并退出非 0。

Windows 上把下面命令里的 `python3` 换成 `py -3.12`。如果电脑同时连着多台安卓设备，每条命令加上 `--serial 序列号`。

### 第 1 步：体检（只读）

```sh
python3 REL/install/1-check.py --release REL --work WORK
```

脚本会核对发布包、电脑工具、平板型号、root 权限和内存布局。初次安装时，它会列出当前能装下的数据盘容量，以及每种容量装完后安卓预计还剩多少空间。比如安卓当前可用 150 GiB，估计系统文件占 18 GiB，选 64 GiB 后约剩 68 GiB，选 96 GiB 后约剩 36 GiB。表里的剩余空间已包含留给安卓的 8 GiB。

输入你想要的容量数字，按回车。输入 `q` 可退出。**建好后不能直接更改大小。** 接下来请复制每一步打印的下一条命令，它会带上你选的容量。单独运行第 3 步时，如果没带容量，脚本会再问一次。写入前会按系统文件的实际大小重新检查，空间不足就停。

只想看可选容量，在第 1 步命令末尾加 `--list-data-sizes`。已选好可以用 `--data-gib` 指定数字，第 1 到第 4 步用同一个值。续装时请使用原来的 `WORK`，脚本会沿用原来的容量。

### 第 2 步：下载并合成 macOS 系统盘

```sh
python3 REL/install/2-fetch.py --release REL --work WORK
```

直接从苹果官网分段下载 `26C5035r` IPSW 里的 `OS`、`SystemOS`、`App`、KernelCache 和三份信任表（合计约 14 GB），校验哈希后在本地解密并合成 `WORK/ipsw/macos-root.img`。如果 `WORK/ipsw/` 已有这个版本的完整缓存且校验通过，可以离线重算。

### 第 3 步：提取平板固件并写入固定文件

```sh
python3 REL/install/3-tablet.py --release REL --work WORK
```

从你自己的平板提取图形、Wi-Fi、蓝牙和音频固件（图形四件强制核对哈希，其余不符仅警告）。脚本先在 `/data/unixnu/` 分配并固定盘文件，再用 64 MiB 试验文件演练物理块直写，前后最多抽查 40 个 APK。抽查无法排除其他文件受损。演练通过后才写入系统内容并初始化数据盘头。

**建好后严禁移动、复制、改名或手动删除平板 `/data/unixnu/` 下的文件。** 物理位置一旦变动，内核直写会损坏安卓数据；脚本在启动前会核对位置，对不上就拒绝启动。

### 第 4 步：打包首次开机镜像

```sh
python3 REL/install/4-pack.py --release REL --work WORK --first
```

在本地把发布包的通用内核底座、三个 GPL 组件和苹果 KernelCache 合并，填入你这台平板的块表和图形固件，重建插件包与信任表，生成一次性的 `WORK/out/boot-first.img`。

脚本会在交互终端里让你输入 macOS 管理员用户名（小写字母开头，可含数字、`-`、`_`）和密码；只写入哈希，不保存明文。首次开机和日常开机都不会清空已建好的数据盘。

### 第 5 步：首次开机

```sh
python3 REL/install/5-boot.py --release REL --work WORK --first
```

启动前会重新核对平板上所有固定文件的物理位置、块 0、ROM 版本、内存规则，并进 fastboot 核实 `product == wuji` 且 `unlocked == yes`，再只用 `fastboot boot` 把镜像送进内存（绝不执行 `flash`/`erase`/`format`）。

脚本和内核会直接读写 `userdata` 内为本次安装登记的物理区间。默认会自动取日志，回到安卓后归档。

首次开机约需几分钟，屏幕上先滚动文字，随后出现登录画面。用屏幕上的 26 键键盘输入第 4 步设定的密码。进入桌面确认正常后，在苹果菜单里点「重新启动」回到安卓。

## 三、切换到日常启动

回到安卓后，生成日常启动镜像并开机：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
python3 REL/install/5-boot.py --release REL --work WORK
```

以后每次进 macOS，只要平板开着安卓、插上数据线，跑这一条命令即可：

```sh
python3 REL/install/5-boot.py --release REL --work WORK
```

进到 macOS 后就可以拔掉数据线。日常使用时，macOS 不会每隔 24 小时自动重启。每次开机前 `5-boot.py` 会按平板当前时钟对时。

## 四、可选：安装中文九宫格数据包

进桌面后 26 键软键盘直接可用。中文九宫格的引擎库（`librime`、`librime-lua`）和雾凇词库在独立的数据包里，要另行下载安装。

从同一发布页下载 `NINE-SHA256SUMS`，按「下载发布包」中的方法换成数据包文件名，核对数据包 SHA-256。把 `wuji-macos-nine-data-5.tgz` 和 `REL/install/nine-install.sh` 拷到平板 macOS 同目录，解锁屏幕后在终端运行：

```sh
sudo bash nine-install.sh install wuji-macos-nine-data-5.tgz 数据包的SHA256
```

- 检查运行状态：`sudo bash nine-install.sh status`
- 撤出数据包（保留用户词）：`sudo bash nine-install.sh clean`
- 回退并恢复原状：`sudo bash nine-install.sh rollback`

## 五、排错与取日志

- 启动时黑屏或显示文字，先等几分钟。如果平板一直没有反应，确认没有在写入数据，再同时按住电源键和音量减键 8 秒以上强制关机，松开后再正常开机。强制关机可能丢失未保存的数据。
- 回安卓后拉取并解码本次开机日志（保存到 `WORK/logs/`）：

```sh
python3 REL/install/logs.py --release REL --work WORK
```

- 遇到 `FAILED` 报错请按 `NEXT` 提示处理，**不要**删改脚本绕过 `EXTENT_*`、`RAM_*`、`BLOCK0_MISMATCH`、`FW_GPU_MISMATCH` 等安全检查。
- 提 issue 前请先删除日志中的序列号、网络名和内网地址。

## 六、卸载

```sh
python3 REL/install/uninstall.py --release REL --work WORK          # 先预览会删哪些文件
python3 REL/install/uninstall.py --release REL --work WORK --yes    # 确认删除
```

预览列出文件后会提示 `CONFIRM_REQUIRED`，退出码为 1。核对清单并备份要保留的文件后，再加 `--yes` 确认。

卸载后盘内数据无法恢复。平板上的工具、电脑上的归档和日志会保留。**卸载后不要再启动旧镜像，否则可能写坏安卓数据。**

## 七、从源码自编与制品可复现范围

普通装机不需要自编。如果你想修改内核、驱动或小程序源码：

- 上游源码固定提交、补丁和 UEFI b0 逐字节复现命令见 [framework/README.md](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/framework/README.md)。
- 驱动、XNU 补丁和通用内核底座编译脚本 `scripts/build-wuji-base.sh` 在驱动仓库 [yishisanren/wuji](https://github.com/yishisanren/wuji)；`build-wuji-base.sh` 会自动基于 `GopFramebuffer` `f39d82b` 应用 `framework/patches/GopFramebuffer/` 下的 28 个补丁（对应 `34eeda5`）并去掉源码编译路径。
- 小程序源码位置和编译说明见 [docs/USERLAND.md](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/docs/USERLAND.md)。
- 关于发布包各成品属于「能逐字节重编」「只有构建回执」还是「只存制品」，以及 `root-policies.bin` 须从苹果官方系统镜像另行生成输入，见 [framework/README.md](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/framework/README.md) 最后一节。
