# 在联想拯救者 Y700 无极上跑 macOS 27.3

> [!CAUTION]
> **安装前必须先解锁 Bootloader（BL）。解锁会清空平板上的所有数据，请先备份。**
>
> **只刷说明里指定的槽位和分区，其他分区不要刷。平板上只要还有开机菜单、root 或其他改动，就不要回锁 Bootloader，哪怕启动分区（boot）已经刷回原厂。平板一旦变砖，可能无法恢复。**

[![平板上的 macOS：滚动网页、调度中心、屏幕键盘打字](https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/demo.webp)](https://github.com/yishisanren/wuji-macos/raw/main/media/demo.mp4)

[看完整视频（59 秒）](https://github.com/yishisanren/wuji-macos/raw/main/media/demo.mp4)

| 中文九宫格 | 在系统设置里换刷新率 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/nine-key.webp" width="400" alt="点输入框弹出九宫格键盘，打出“你好，今天用九宫格打字”"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/refresh-rate.webp" width="400" alt="在系统设置里把刷新率从 165 赫兹换成 120 赫兹，再换回来"> |

| 转动平板，画面跟着转 | 在菜单栏里选实体卡或 eSIM |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/rotate.webp" width="360" alt="平板从横拿转成竖拿，网页重新排版，再转回来"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/mobile-network.webp" width="360" alt="打开菜单栏里的移动网络菜单，里面有关闭、自动、实体卡和 eSIM"> |

转动那段里的平板外框是画上去的，屏幕内容是实录。移动网络装好后还要在 macOS 里导入一次固件才能用，做法见[安装说明](install/README.md#移动网络固件导入)。

我把 macOS 27.3（26C5035r）移植到了联想拯救者 Y700 无极上，型号 TB324ZC，代号 wuji，骁龙 SM8850-AC。我自己这台是 16 GB 内存、512 GB 存储，日常就跑它。

安卓和 macOS 可以装在同一台平板上。安卓照常保留，macOS 的系统和数据放在安卓数据分区里的几个大文件中。

开机菜单只支持 16 GB 内存的平板。装好菜单后，开机时可以选 Android 或 macOS。原厂平板目前只能从电脑临时启动这个菜单。想不接电脑、开机就出菜单，平板的引导程序要和我这台完全一样；我这台另外装过 root 启动程序，原厂平板对不上。

开机或重启出现 Android 和 macOS 两行后，倒计时共 15 秒，短按音量加（＋）切换，倒计时不会重新开始，到点就进箭头指向的系统，不用按电源键。菜单默认选上次进的系统，还没有记录时选 Android。macOS 的登录界面或桌面稳定运行约一分钟就会留下记录，用 `install/5-boot.py` 进过 macOS 也会留下记录，所以第一次用菜单，或刚进桌面就重启时，先看一眼箭头指向哪个系统。

内核是重新编译的 XNU，底子是 [UniXNU](https://github.com/UniXNU/UniXNU) 和 [ixame/wuji](https://github.com/ixame/wuji)，驱动大多参考或移植自其他机型的公开移植和 Linux。每一部分从哪来，写在 [LICENSES.md](LICENSES.md)。

## 苹果自带的功能

| 台前调度 | 控制中心 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/stage-manager.webp" width="400" alt="点屏幕左边的缩略图，在天气、时钟和计算器之间切换"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/control-center.webp" width="400" alt="控制中心里有 Wi-Fi、蓝牙、专注模式、亮度和音量"> |
| 点左侧的缩略图，在天气、时钟和计算器之间切换 | |

| App Store | 应用程序 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/app-store.webp" width="400" alt="App Store 的探索页"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/apps.webp" width="400" alt="应用程序窗口，按类别列出系统自带的应用"> |
| 登录 Apple 账户就能下载应用 | |

| 天气 | 国际象棋 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/weather.webp" width="400" alt="天气里显示纽约、洛杉矶和芝加哥"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/chess.webp" width="400" alt="国际象棋的立体棋盘"> |

## 动手之前

**照着做可能丢数据，也可能把平板弄坏，后果要自己承担。**

- **我还没有照[安装说明](install/README.md)在真机上从头到尾装过一遍。**
- 我只在自己这一台 **16 GB + 512 GB** 的 TB324ZC 上日常使用。**12 GB 和 24 GB 内存的平板、Windows 电脑**我都没试过，macOS 电脑也没连着平板完整装过一遍。开机前脚本会核对内存布局，认不出就拒绝启动。
- 我这台平板的安卓是移植过来的 vivo 系统，安装要用的固件都在上面核对过。联想原装系统把固件放在哪个目录，我没核过，第 1 步体检缺哪个会列出来。
- 打开了「OEM 解锁」开关或有 root，不等于 Bootloader 已解锁。进 Fastboot 运行 `fastboot getvar unlocked`，显示 `unlocked: yes` 才算。解锁还可能影响保修。
- 动手前务必备份安卓数据。内核按存储芯片上的物理位置直接读写固定文件，位置对不上就会写坏安卓数据。
- 装好以后，不要移动、复制、改名或手动删平板上 `/data/unixnu/` 里的文件，也不要拿别人的启动镜像来用。刷过安卓或更新系统后，不能直接刷回以前的双系统镜像，要按[安装说明](install/README.md#安卓更新刷机或切槽之后)重新生成。

## 怎么装

准备一台 Windows、macOS 或 Linux 电脑和一根能传数据的 USB 线。电脑建议留 51 GiB 空闲，平板至少空出 91 GiB。安装包里的内核已经编好，不用自己编译。

1. 备份安卓里的重要数据。
2. 解锁平板的 Bootloader，在安卓里开启 USB 调试并允许这台电脑调试，取得 root 后给 `Shell` 授权。
3. 从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载 `wuji-macos-bundle-0.4.0.tar` 和 `SHA256SUMS`，按[安装说明](install/README.md)核对 SHA-256 后解压。
4. 把 [AGENTS.md](AGENTS.md) 交给你用的 AI 助手照着走，或者自己按 [安装说明](install/README.md) 跑 `install/1-check.py` 到 `install/5-boot.py` 五条命令。首次开机确认能登录后，回到安卓，按安装说明的「三、切换到日常启动」再跑第 4、5 步，两条命令都不加 `--first`。

已经装好 0.2.0、0.3.0 或 0.3.1、这次只升级的，直接看[从 0.2.0、0.3.0 或 0.3.1 升级](install/README.md#四从旧版升级)，不用从第 1 步重来。升级不会清空 macOS 里的数据。

第一次安装时，脚本或 AI 助手会问你想给 macOS 留多少空间。数据盘有 64、96、128、256 GiB 四种大小。你会看到这台平板能装下哪几种，每种装完后安卓还剩多少空间。建好后不能直接改大小，想好再选。已有的数据盘沿用原来的大小。

macOS 的系统文件由脚本从苹果官网下载，硬件固件从你自己的平板提取，再在你的电脑上合并成只属于这台平板的启动镜像。默认用电脑运行 `install/5-boot.py` 临时启动，保留原来的启动分区（boot）。想不接电脑启动 macOS，先看[开机菜单](install/README.md#五开机菜单)里的两条限制；原厂引导程序目前不能脱离电脑启动 macOS，安卓仍能正常开机。把菜单写进平板、开机自动出现，叫常驻菜单，会改动当前槽的启动分区（boot）。

装过常驻菜单的，卸载前先把装菜单的那个槽刷回原厂启动分区（boot），镜像必须出自这台平板、和这个槽里的安卓版本一致；没改过的槽不要刷。只用过临时菜单的不用刷。然后运行 `install/uninstall.py`，先看要删哪些文件，再确认删除。卸载后不要再启动旧镜像，否则可能写坏安卓数据。步骤见[安装说明的「卸载」](install/README.md#八卸载)。

## 能用什么

| 功能 | 情况 |
|---|---|
| 屏幕 | 系统设置里能选 60、120、144、165 Hz 和分辨率，重启后保留。我平时用 165 Hz、1280×800。按电源键熄屏、亮屏，双击亮屏。支持自动亮度 |
| 图形 | 桌面和 Metal 应用使用 Adreno 840。驱动基于 [yzddmr6/TurnipMetal v1.1.0](https://github.com/yzddmr6/TurnipMetal/tree/v1.1.0) |
| 触摸 | 单指、双指滚动、长按右键、捏合、多指手势 |
| 屏幕键盘 | 26 键开箱可用：点输入框弹出、离开收起、按键有震动、左下角有 FN 键，锁屏界面也能用。装完独立的九宫格数据包（`install/nine-install.sh`）后支持中文九宫格 |
| 旋转 | 拿在手里按方向自动转，有过渡画面，转完后窗口按比例重排（从「系统设置」里手动改方向时，窗口会变矮） |
| 网络 | Wi-Fi 自动重连。移动网络开机自动连，在菜单栏里选实体卡或 eSIM，两种卡都能用。异常断电或长按电源键强制关机后，偶尔会连不上，重启就好（菜单显示「已停用」时，先选「关闭」，再重新选卡并重启）。首次使用要先在 macOS 里导入一次固件并重启，见[安装说明](install/README.md#移动网络固件导入) |
| 蓝牙、声音 | 蓝牙耳机、扬声器、麦克风正常 |
| 摄像头 | 前置摄像头能用 |
| 视频 | H.264、HEVC 走硬件解码，最高 4K，能同时解两路 4K，或一路 4K 加三路 1080p，再多就改用处理器解码 |
| 外接显示器 | 插上会自动点亮。从电脑临时启动时，直插 4K 60 Hz、经扩展坞 2560×1440 都有画面。从开机菜单进 macOS 时，直插 3440×1440 的显示器有画面，扩展坞还没试过 |
| USB | 从电脑临时启动时，扩展坞上的键盘、鼠标、U 盘和有线网卡都能用，坞同时给平板供电，U 盘也能直接插平板短边尾部的 USB 口。从开机菜单进 macOS、开机时插着线的，接在显示器 USB 口上的键盘和鼠标能用，U 盘插短边尾部的口读写 1 GB 正常，电脑线反复插拔 3 次都能连上。没插线开机的用不了，见[使用限制和已知问题](#使用限制和已知问题) |
| 系统功能 | 台前调度、调度中心、控制中心、桌面小组件和聚焦搜索都能用。在 macOS 里点「关机」能正常关机，我在自己的平板上试过 |
| Apple 账户 | 能登录。App Store 能下载应用，Safari 的 iCloud 标签页能同步 |
| 软件 | `.pkg` 安装包、Tailscale 这类带系统扩展的软件、Electron 应用都能装能跑 |
| 数据 | 文件、设置和打开的窗口重启后都在 |

从开机菜单进 macOS 后的显示器和 USB，是 2026-12-27 在我平时用的版本上试的，它的内核和 0.3.0 相同。只试了我这一台：16 GB 内存，装的是移植过来的 vivo 系统，开机菜单写在平板里。

在我这台 16 GB 的平板上，「关于本机」显示的可用内存，从开机菜单启动约 13.61 GB，从电脑临时启动约 13.77 GB。

## 使用限制和未测试的功能

### 使用限制和已知问题

- **固件提取和导入**：第 1 步会检查平板上有没有视频、传感器和移动网络固件，第 3 步从你的平板提取。视频硬件解码、自动旋转和自动亮度第一次进 macOS 时就该能用；移动网络要在 macOS 里运行一次导入脚本再重启。平板上缺传感器固件时，自动旋转、自动亮度和手动睡眠用不了。这三组固件从平板上取出来这一步，我在自己的平板上跑过，取到的内容和平板上的一致；导入移动网络固件、从旧版升级和全新安装还没在平板上走过。
- 新内核配上新显卡驱动后，我只试过用 `sysctl` 命令让平板睡眠 10 秒，平板能正常唤醒。启动参数设为 `wuji-sleep=2` 时，唤醒后桌面显示正常。只熄屏、不睡眠时，耗电约比安卓熄屏多一倍。设置方法见[整机睡眠说明](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/docs/SLEEP.md)。
- **隔空投送和连续互通**：为支持整机睡眠，这版默认关闭隔空投送。接力、跨设备剪贴板、iMessage 和 FaceTime 用不了，因为苹果的服务器不接受这台平板注册。
- **指纹**：用不了。
- **没插线开机后的 USB**：没插线开机，从开机菜单进了 macOS，之后再接 USB 设备都用不了：U 盘没反应；接显示器有画面，但接在显示器上的键盘、鼠标和有线网用不了；接电脑线只充电，电脑认不到平板。要用 USB，先插上电脑线，从苹果菜单点一次「重新启动」，再进 macOS。我只用电脑线试过，这样重启后电脑能认到平板。
- **登录后自动打开应用**：登录后会自动打开最近用过的应用，不看系统里的开关。想关掉，见[安装说明](install/README.md#登录后自动打开应用)。
- **外接显示器**：超过 4K 60 Hz 的模式用不了（5K 60 Hz 只试过静止画面，桌面没试过）；扩展坞接两台显示器只亮一台。
- **长边中间的 USB 口直插 U 盘**：认不出来。U 盘要插短边尾部的 USB 口，或者接带供电的扩展坞。
- **地图**：隐藏窗口后，应用卡住过。
- **部分 OpenGL 软件**：没有图形加速。
- **屏幕键盘**：光标停在密码框时锁屏，解锁后 26 键有时不会自动弹回，再点一次密码框或普通输入框就出来了。

### 还没试过

- 按电源键休眠、熄屏后自动睡眠、长时间睡眠和整夜待机，我在这版上都还没试过。
- **安装**：照安装说明从头到尾新装一遍。联想原装系统把固件放在哪个目录，也没核过。视频、传感器和移动网络这三组固件从平板上取出来这一步，我在自己的平板上跑过，取到的内容和平板上的一致；第 1、3 步的其他部分最后一次改动后没在平板上跑过，只在电脑上用我这台平板的固件模拟过；导入移动网络固件和全新安装还没在平板上走过。
- **升级**：从 0.2.0、0.3.0 或 0.3.1 升级。动手前先备份 macOS 里的重要文件。
- **从 0.3.0 的开机菜单进 macOS**：用公开的发布包做出来的菜单，我只试过进 Android。
- **关机后再开机**：我平时用的版本试过一次，从安卓关机，不插线开机，能从菜单进 macOS。它的菜单程序和 0.3.0 的不同，0.3.0 的菜单没这样试过。
- **更新安卓**：真的更新一次安卓，再重做开机菜单。只试过刷回原厂启动分区（boot）后照步骤重做。
- **卸载**：`install/uninstall.py` 只试到列出要删的文件，没有确认删除。
- **官方刷机包**：我手上没有，还没拿里面的 `boot.img` 和备份比对过。
- **从开机菜单进 macOS 后的扩展坞**
- **Siri**
- **后置摄像头、手电筒**

## 为什么没有现成的启动镜像

启动镜像里有苹果的系统组件、联想和高通的固件、从你这台平板序列号算出来的密钥，以及这台平板存储芯片上的物理块表。这些内容不能公开，启动镜像也不能换到别的平板上用，否则会写坏数据。所以发布包只放能公开的部分，剩下的由安装脚本在你的电脑上从苹果官网和你的平板补齐。

发布包里哪些文件能自己重编、怎么重编，见 [framework/README.md](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/framework/README.md)。

## 源码仓库目录（安装时可以跳过）

| 目录 | 内容 |
|---|---|
| `install/` | 三平台装机脚本（`1-check.py` 到 `5-boot.py`、`owner-guard.py`、`boot-backup.py`、`dualboot-rebuild.py`、`logs.py`、`uninstall.py`）、九宫格数据安装脚本与[安装说明](install/README.md) |
| `config/` | 发布包配置模板、公开板级配置和固件校验清单 |
| `framework/` | 对 UniXNU、图形驱动、GopFramebuffer、UEFI、qcom_iris 的补丁，以及[取源码与复现说明](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/framework/README.md) |
| `userland/` | 在 macOS 里跑的小程序源码：触摸和屏幕键盘、九宫格桥接、旋转、自动亮度、移动网络、内屏色彩、前置摄像头、数字密码锁屏 |
| `scripts/` | 镜像处理、下载解密、块表与开发辅助脚本 |
| `docs/` | [版本表](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/docs/VERSIONING.md)、[小程序说明](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/docs/USERLAND.md)、[整机睡眠说明](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/docs/SLEEP.md) |

驱动、XNU 补丁、设备树和构建配置在驱动仓库 [yishisanren/wuji](https://github.com/yishisanren/wuji)（由 [ixame/wuji](https://github.com/ixame/wuji) 复刻而来）。更新内容见 [CHANGELOG.md](https://github.com/yishisanren/wuji-macos/blob/v0.4.0/CHANGELOG.md)。

`userland/diag/jobs/org.unixnu.wsh.plist` 会在 USB 串口上开一个 root 终端，任何接上数据线的电脑都能进。它是调试用的，发布包里已经剔除，不要装进日常系统。

## 致谢

没有这些项目就没有这个移植：

- [UniXNU](https://github.com/UniXNU/UniXNU)：在非苹果设备上跑 XNU 的框架，以及图形、蓝牙和显示驱动。
- [ixame/wuji](https://github.com/ixame/wuji)：这台平板最早的移植，内核能启动是从它开始的。
- [OPPO Pad Mini 的移植](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release)：触摸、屏幕键盘、锁屏、摄像头和视频解码都搬自或参考了它。
- [UniXNU-pudding](https://github.com/daisukiKaffuChino/UniXNU-pudding)、[Ath12kWifi](https://github.com/UniXNU/Ath12kWifi)、[K1ym/UniXNU-wuji](https://github.com/K1ym/UniXNU-wuji)、[juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos) 和其他机型的移植：Wi-Fi、USB、传感器等驱动。
- [ipsw](https://github.com/blacktop/ipsw)、[data-a-live](https://github.com/ShueiTsuki/data-a-live)：解开苹果的系统镜像，在安卓里固定文件位置。
- [librime](https://github.com/rime/librime) 与 [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice)：屏幕键盘中文九宫格引擎和词库。

## 许可

我自己写的部分用 [BSD-2-Clause-Patent](LICENSE)，移植和引用的部分遵循原作者的许可，详细表见 [LICENSES.md](LICENSES.md)。

这是个人项目，和苹果、联想、高通都没有关系。

## 捐赠

觉得有用、想支持一下的话，可以扫码捐赠，多少随意。

| 支付宝 | 微信 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/alipay.png" width="220" alt="支付宝收款码"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/wechat.png" width="220" alt="微信收款码"> |
