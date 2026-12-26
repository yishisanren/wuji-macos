# 给 AI 助手的装机说明

> [!CAUTION]
> **安装前必须先核实这台平板的 Bootloader 已解锁。** 电脑只连目标平板，先在 Fastboot 模式下运行 `fastboot getvar unlocked`。只有明确返回 `unlocked: yes` 才能回到安卓开始安装。返回其他结果、读不到或无法确定是哪台设备，都要停止。
>
> 不要把 root 权限、安卓属性或「OEM 解锁」开关当作解锁证明。不要代用户解锁或回锁。解锁会清空全部数据，请先确认用户已备份。在系统仍有改动时回锁，平板可能变砖，无法恢复。

用户让你把 macOS 27.3 装到他的联想拯救者 Y700（型号 TB324ZC，代号 wuji，骁龙 SM8850-AC）上时，照这份做。一台电脑就够，Windows、macOS、Linux 都行，不用自己编内核。

macOS 不刷进平板。它的文件放在安卓数据分区里，每次开机由电脑用 `fastboot boot` 把启动镜像送进内存。从苹果菜单里点「重新启动」就能回安卓。

**注意：整套公开安装流程还没有在真机上从头完整走过；12 GB、24 GB 机型与 Windows 电脑均没有实机验过。**

## 不能做的事

1. 不运行 `fastboot flash`、`erase`、`format`、`oem`。启动镜像只用 `fastboot boot` 送进内存。脚本和内核会直接读写 `userdata` 内登记的物理区间。
2. 平板上 `/data/unixnu/` 里的文件不移动、不复制、不改名、不手动删。内核按它们在存储芯片上的物理位置直接读写，文件挪了位置再启动，会写坏安卓的数据。要删只用 `uninstall.py`。
3. 脚本拒绝继续时，先弄清原因。不改脚本绕过检查，尤其是 `EXTENT_*`、`RAM_*`、`FW_GPU_MISMATCH`、`REHEARSE_FAIL`、`WRITE_VERIFY` 这几类。
4. 不用别人的启动镜像，也不把用户的镜像发给别人。镜像里的位置表只对这一台平板有效，换一台会写坏数据，里面还有从平板序列号算出来的密钥。
5. 不把 `--work` 目录里的任何东西传到网上。
6. 不替用户输入密码，不打印密码、序列号和 `seed` 文件的内容。

## 开始前，逐条问用户

- 平板是不是 TB324ZC。只在 16 GB + 512 GB 版上跑通过；12 GB 和 24 GB 版按推算支持，没有实机验过，开机前脚本会核对内存布局，认不出就停。
- 用户是否已经自行解锁 Bootloader。安装前再用 Fastboot 核实解锁状态。
- 安卓有没有 root（KernelSU 或 Magisk），有没有给「Shell」root 权限。这份说明不教怎么取得 root。
- 重要数据备份了没有。没备份就先停下。
- 电脑空间够不够。首次预检至少要有 35 GiB 空闲，同盘回收下载文件还要约 16 GiB，建议预留 51 GiB。平板的可选容量由第 1 步按安卓实际剩余空间计算。

用户要知道的三件事，动手前说清楚：可能丢数据，也可能把平板弄坏；每次进 macOS 都要接电脑；在非苹果设备上运行 macOS 是否合规由他自己判断。

## 准备电脑

| | Python 3.12 以上 | adb、fastboot | [ipsw](https://github.com/blacktop/ipsw) 3.1.530 以上 |
|---|---|---|---|
| macOS | `brew install python@3.12` | `brew install android-platform-tools` | `brew install blacktop/tap/ipsw` |
| Linux | 发行版的软件源 | 发行版的 `android-tools` 或谷歌的 platform-tools | 发布页的 Linux 包 |
| Windows | python.org 或 `winget` | 谷歌的 platform-tools，加进 `PATH` | 发布页的 Windows 包，或 `scoop` |

- Linux：`fastboot` 报没有权限时，给 USB 设备加 udev 规则。
- macOS：没有连真机从头完整装过一遍；不需要 Xcode 或 `hdiutil`。
- Windows：没有实机验过。平板进 fastboot 后多半要装一次谷歌 USB 驱动（设备管理器里选「Android Bootloader Interface」）。工作目录用短的英文路径，例如 `C:\wuji`，并加进杀毒软件的排除列表。写入中断时按报错提示恢复。
- 数据线插平板**长边左侧**的 USB 口，直接插电脑，不经过集线器。

从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载 `wuji-macos-bundle-0.2.0.tar` 和 `SHA256SUMS`，按[安装说明](install/README.md)核对 SHA-256，一致后再解压。下面用 `REL` 表示解压出来的目录，`WORK` 表示一个空的工作目录。`WORK` 要一直留着，以后每次开机都用它。

## 安装

出错后保留同一份 `WORK`。重跑第 3 步会刷新固件、核对位置。第 4 步会重新生成启动镜像，带 `--first` 时要重新输入账户。第 5 步会再次启动平板。出错时打印三行：`FAILED 代码`、原因、`NEXT: 下一步`。Windows 上把 `python3` 换成 `py -3.12`。电脑连着几台安卓设备时，每条都加 `--serial 序列号`。

```sh
python3 REL/install/1-check.py --release REL --work WORK --list-data-sizes
```

首次安装先把这台平板能装下的每种容量和对应的安卓预计剩余空间列成表，问用户想给 macOS 多少 GiB。有选项弹窗就用弹窗。即使只有一种容量，也要等用户明确选定。不要按机型替用户选，没选就不下载系统或写盘。告诉用户建好后不能直接改大小。若都放不下，先让用户腾出空间，重跑体检。

如果有安装记录，沿用原容量，不再询问。平板有旧盘文件但找不到对应记录时，先找回原来的 `WORK`，不要重新建盘。以下 `N` 换成用户选定或原安装记录里的数字。

```sh
python3 REL/install/1-check.py  --release REL --work WORK --data-gib N          # 体检，只读
python3 REL/install/2-fetch.py  --release REL --work WORK --data-gib N          # 从苹果下载约 14 GB，解密，拼成系统盘
python3 REL/install/3-tablet.py --release REL --work WORK --data-gib N          # 从平板取固件，把系统盘和数据盘写进平板
python3 REL/install/4-pack.py   --release REL --work WORK --data-gib N --first  # 做首次开机镜像，会问用户名和密码（不清空数据）
python3 REL/install/5-boot.py   --release REL --work WORK --first  # 首次开机
```

- 第 1 到第 4 步都用同一个 `--data-gib`。如果写入前可用空间变少，先停下来重新列出可选容量，请用户重新选，不能自行换成小盘。
- 第 4 条要在终端里输入 macOS 的用户名和密码，让用户自己输。用户名只能用小写字母、数字、`-` 和 `_`，小写字母开头。
- 第 2 步有同版本完整缓存时可以离线重算。
- 第 3 步先分配固定文件，再用 64 MiB 文件演练直写，前后最多抽查 40 个 APK。通过后才写系统内容并初始化数据盘头。
- 第 5 步默认自动取日志，回安卓归档后清零这套安装的日志和控制台文件中非零的首块。

第一次开机要几分钟，屏幕上先滚文字，再出现登录画面。让用户在 26 键屏幕键盘上输入刚才设的密码。能进桌面，就重启平板回安卓，做日常用的镜像：

```sh
python3 REL/install/4-pack.py --release REL --work WORK
python3 REL/install/5-boot.py --release REL --work WORK
```

## 可选：装中文九宫格数据包

进桌面后 26 键默认可用。需要中文九宫格时，把独立发布的九宫格数据包（`wuji-macos-nine-data-*.tgz`）和发布包里的 `REL/install/nine-install.sh` 拷到平板 macOS 里，解锁屏幕后在终端用 root 运行：

```sh
sudo bash nine-install.sh install wuji-macos-nine-data-5.tgz NINE-SHA256SUMS里对应的SHA256
```

查看状态用 `sudo bash nine-install.sh status`，撤出或回退用 `clean` / `rollback`。数据包不进 `gpuaddon.bin`，信任表已经在 `4-pack.py` 打包时包含两份引擎库的签名摘要。

## 以后每次开机

平板开着安卓、插上数据线，运行：

```sh
python3 REL/install/5-boot.py --release REL --work WORK
```

它会重新核对平板上文件的位置再启动。进了 macOS 就可以拔线。想回安卓，在苹果菜单里点「重新启动」。

## 出了问题

1. 如果平板一直没有反应，确认没有在写入数据，再同时按住电源键和音量减键 8 秒以上强制关机，松开后再正常开机。强制关机可能丢失未保存的数据。
2. 回到安卓后取日志：`python3 REL/install/logs.py --release REL --work WORK`，日志在 `WORK/logs/`。
3. `FAILED` 开头的错误按 `NEXT` 做。同一步连着失败两次，把三行原文和日志拿给用户看，不要继续试。
4. 提 issue 前先去掉日志里的序列号、网络名和地址。

## 卸载

```sh
python3 REL/install/uninstall.py --release REL --work WORK          # 只列出要删什么
python3 REL/install/uninstall.py --release REL --work WORK --yes    # 真的删，macOS 里的文件全部没了
```

预览完成会提示 `CONFIRM_REQUIRED`，退出码 1。让用户确认清单并备份后再加 `--yes`。脚本解除已登记盘文件的固定标记，把文件截为零字节并移到本次安装目录下的 `.Trash-*`。保留工具、电脑归档和日志。卸载后禁止再启动旧镜像，避免写坏安卓数据。
