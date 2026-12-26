# 在联想拯救者 Y700 无极上跑 macOS 27.3

> [!CAUTION]
> **必须先解锁 Bootloader（BL）才能安装。解锁会清空平板上的所有数据，请先备份。**
>
> 在 Fastboot 模式下运行 `fastboot getvar unlocked`，只有看到 `unlocked: yes` 才能继续。未解锁、查不到结果或不确定时，请立即停止。
>
> **不要强行刷写，也不要在系统仍有改动时回锁。平板一旦变砖，可能无法恢复。**

[![平板上的 macOS：滚动网页、调度中心、屏幕键盘打字](https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/demo.webp)](https://github.com/yishisanren/wuji-macos/raw/main/media/demo.mp4)

[看完整视频（59 秒）](https://github.com/yishisanren/wuji-macos/raw/main/media/demo.mp4)

| 中文九宫格 | 在系统设置里换刷新率 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/nine-key.webp" width="400" alt="点输入框弹出九宫格键盘，打出“你好，今天用九宫格打字”"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/refresh-rate.webp" width="400" alt="在系统设置里把刷新率从 165 赫兹换成 120 赫兹，再换回来"> |

| 转动平板，画面跟着转 | 在菜单栏里选实体卡或 eSIM |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/rotate.webp" width="360" alt="平板从横拿转成竖拿，网页重新排版，再转回来"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/mobile-network.webp" width="360" alt="打开菜单栏里的移动网络菜单，里面有关闭、自动、实体卡和 eSIM"> |

转动那段里的平板外框是画上去的，屏幕内容是实录。

我把 macOS 27.3（26C5035r）移植到了联想拯救者 Y700 无极上，型号 TB324ZC，代号 wuji，骁龙 SM8850-AC。我自己这台是 16 GB 内存、512 GB 存储，日常就跑它。

macOS 不刷进平板。电脑用数据线把启动镜像送进内存，macOS 的系统文件和数据放在安卓数据分区里的几个大文件里。想回安卓，在苹果菜单里点「重新启动」即可。

内核是重新编译的 XNU，底子是 [UniXNU](https://github.com/UniXNU/UniXNU) 和 [ixame/wuji](https://github.com/ixame/wuji)，驱动大多参考或移植自其他机型的公开移植和 Linux。每一部分从哪来，写在 [LICENSES.md](LICENSES.md)。

## 苹果自带的功能

这几段画面都来自我的 Y700。用手指点一下左侧的缩略图，台前调度就会把对应的窗口切到前面。

| 台前调度 | 控制中心 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/stage-manager.webp" width="400" alt="点屏幕左边的缩略图，在天气、时钟和计算器之间切换"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/control-center.webp" width="400" alt="控制中心里有 Wi-Fi、蓝牙、专注模式、亮度和音量"> |
| 在天气、时钟和计算器之间切换 | 亮度、音量、Wi-Fi 和蓝牙都在这里调 |

| App Store | 应用程序 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/app-store.webp" width="400" alt="App Store 的探索页"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/apps.webp" width="400" alt="应用程序窗口，按类别列出系统自带的应用"> |
| 登录 Apple 账户就能下载应用 | 按类别找应用 |

| 天气 | 国际象棋 |
|:---:|:---:|
| <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/weather.webp" width="400" alt="天气里显示纽约、洛杉矶和芝加哥"> | <img src="https://raw.githubusercontent.com/yishisanren/wuji-macos/main/media/chess.webp" width="400" alt="国际象棋的立体棋盘"> |
| 查看不同城市的天气 | 在三维棋盘上走棋 |

## 怎么装

准备一台电脑和一根能传数据的 USB 线。安装包里有编好的通用内核底座、GPL 组件和配套程序。Windows 和 macOS 电脑上都还没跑完整套真机安装流程。

1. 备份安卓里的重要数据。
2. 确认 Bootloader 已解锁，再在安卓里取得 root，给 `Shell` 授权。
3. 从 [Releases](https://github.com/yishisanren/wuji-macos/releases) 下载 `wuji-macos-bundle-0.2.0.tar` 和 `SHA256SUMS`，按[安装说明](install/README.md)核对 SHA-256 后解压。
4. 把 [AGENTS.md](AGENTS.md) 交给你用的 AI 助手照着走，或者自己按 [安装说明](install/README.md) 跑 `install/1-check.py` 到 `install/5-boot.py` 五条命令。

第一次安装时，脚本或 AI 助手会问你想给 macOS 留多少空间。数据盘有 64、96、128、256 GiB 四种大小。你会看到这台平板能装下哪几种，每种装完后安卓还剩多少空间。选好再装，已有的数据盘沿用原来的大小。

macOS 的系统文件由脚本从苹果官网下载，硬件固件从你自己的平板提取，再在你的电脑上合并成只属于这台平板的启动镜像。装完以后，每次进 macOS 都要连电脑跑一次 `install/5-boot.py`。

想卸载时先用 `install/uninstall.py` 预览。确认卸载后，脚本会清掉那几个大文件、腾出空间，保留工具、电脑上的归档和日志。卸载后不要再启动旧镜像。想自己改代码或从源码编译，见 [框架和组件说明](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/framework/README.md)。

## 动手之前

**照着做可能丢数据，也可能把平板弄坏，后果要自己承担。**

- **整套公开安装流程还没有在真机上从头完整走过。**
- 我只在自己这一台 **16 GB + 512 GB** 的 TB324ZC 上日常使用。**12 GB 和 24 GB 内存版本、Windows 电脑**都没有实机验过（macOS 电脑端也没有走完真机连线安装）。开机前脚本会核对内存布局，认不出就拒绝启动。
- 打开「OEM 解锁」开关或取得 root，都不能证明 Bootloader 已解锁。解锁还可能影响保修。
- 动手前务必备份安卓数据。内核按存储芯片上的物理位置直接读写固定文件，位置对不上就会写坏安卓数据。
- 装好以后，不要移动、复制、改名或手动删平板上 `/data/unixnu/` 里的文件，也不要拿别人的启动镜像来用。每次启动前 `5-boot.py` 都会核对位置和块 0，不符就直接拒绝启动。

## 能用什么

| 功能 | 情况 |
|---|---|
| 屏幕 | 系统设置里能选 60、120、144、165 Hz 和分辨率，重启后保留。我平时用 165 Hz、1280×800。支持自动亮度、电源键熄亮屏和双击亮屏 |
| 图形 | 桌面和 Metal 软件走图形芯片，自动调频，最高 1050 MHz |
| 触摸 | 单指、双指滚动、长按右键、捏合、多指手势 |
| 屏幕键盘 | 26 键开箱可用：点输入框弹出、离开收起、按键有震动、左下角有 FN 键，锁屏界面也能用。装完独立的九宫格数据包（`install/nine-install.sh`）后支持中文九宫格 |
| 旋转 | 拿在手里按方向自动转，有过渡画面，转完后窗口按比例重排（从「系统设置」里手动改方向时窗口会变矮，已知小毛病） |
| 网络 | Wi-Fi 自动重连。移动网络开机自动连，在菜单栏里选实体卡或 eSIM（实体卡和 eSIM 均已跑通；异常断电或未正常关基带切镜像后偶发连不上，重启恢复） |
| 蓝牙、声音 | 蓝牙耳机、扬声器、麦克风正常 |
| 摄像头 | 前置摄像头能用 |
| 视频 | H.264、HEVC 走硬件解码，最高 4K，能同时解两路 4K，或一路 4K 加三路 1080p，再多就改用处理器解码 |
| 外接显示器 | 直插 4K 60 Hz，经扩展坞 2560×1440 |
| USB | 扩展坞上的键盘、鼠标、U 盘和有线网卡都能用，坞同时给平板供电。U 盘也能直接插平板短边尾部的 USB 口 |
| 系统功能 | 台前调度、调度中心、控制中心、桌面小组件和聚焦搜索都能用 |
| Apple 账户 | 能登录。App Store 能下载应用，Safari 的 iCloud 标签页能同步 |
| 软件 | `.pkg` 安装包、Tailscale 这类带系统扩展的软件、Electron 应用都能装能跑 |
| 数据 | 文件、设置和打开的窗口重启后都在 |

在我这台 16 GB 的平板上，公开版的「关于本机」显示 13.77 GB 内存。

## 还不能用什么

- **不能脱离电脑开机**：每次启动都要连电脑用 `fastboot boot` 送镜像。
- **整机睡眠默认关闭**：10 秒短睡已实测可睡可醒，但时钟驱动醒来会有 1–2 秒误差；整夜睡眠和隔空投送还没有一起默认开启。熄屏未睡时耗电约比安卓熄屏多一倍。
- **隔空投送和连续互通**：隔空投送能互相看见，传文件很慢且常中断；接力、跨设备剪贴板、iMessage 和 FaceTime 用不了，因为苹果的服务器不接受这台平板注册。
- **Siri**：没打开试过。
- **后置摄像头、手电筒、指纹**：后置摄像头和手电筒没有在真机验过，指纹用不了。
- **外接显示器高规格与双显**：超过 4K 60 Hz 的模式用不了（5K 60 Hz 只试过静止画面，桌面没试过）；扩展坞接两台显示器只亮一台。
- **长边 USB 口直插 U 盘**：认不出来，直插 U 盘只支持短边尾部口或经带供电扩展坞。
- **地图**：测试时遇到过隐藏窗口后应用卡住的情况。
- **部分 OpenGL 软件**：没有图形加速。
- **密码框锁屏后偶发不自动弹键盘**：光标停在密码框时锁屏，解锁后 26 键有时不会自动弹回，再点一次密码框或普通输入框即可弹出。
- **12 GB / 24 GB 机型与 Windows 主机**：没试过。

## 为什么没有现成的启动镜像

启动镜像里有苹果的系统组件、联想和高通的固件、从你这台平板序列号算出来的密钥，以及这台平板存储芯片上的物理块表。这些内容不能公开，启动镜像也不能换到别的平板上用，否则会写坏数据。所以发布包只放能公开的部分，剩下的由安装脚本在你的电脑上从苹果官网和你的平板补齐。

发布包里哪些文件能自己重编、怎么重编，见 [framework/README.md](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/framework/README.md)。

## 源码仓库目录

| 目录 | 内容 |
|---|---|
| `install/` | 三平台装机脚本（`1-check.py` 到 `5-boot.py`、`logs.py`、`uninstall.py`）、九宫格数据安装脚本与[安装说明](install/README.md) |
| `config/` | 发布包配置模板、公开板级配置和固件校验清单 |
| `framework/` | 对 UniXNU、图形驱动、GopFramebuffer、UEFI、qcom_iris 的补丁，以及[取源码与复现说明](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/framework/README.md) |
| `userland/` | 在 macOS 里跑的小程序源码：触摸和屏幕键盘、九宫格桥接、旋转、自动亮度、移动网络、内屏色彩、前置摄像头、数字密码锁屏 |
| `scripts/` | 镜像处理、下载解密、块表与开发辅助脚本 |
| `docs/` | [版本表](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/docs/VERSIONING.md)、[小程序说明](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/docs/USERLAND.md)、[整机睡眠说明](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/docs/SLEEP.md) |

驱动、XNU 补丁、设备树和构建配置在驱动仓库 [yishisanren/wuji](https://github.com/yishisanren/wuji)（由 [ixame/wuji](https://github.com/ixame/wuji) 复刻而来）。更新内容见 [CHANGELOG.md](https://github.com/yishisanren/wuji-macos/blob/v0.2.0/CHANGELOG.md)。

`userland/diag/jobs/org.unixnu.wsh.plist` 会在 USB 串口上开一个 root 终端，任何接上数据线的电脑都能进。它是调试用的，发布包里已经剔除，不要装进日常系统。

## 致谢

没有这些项目就没有这个移植：

- [UniXNU](https://github.com/UniXNU/UniXNU)：在非苹果设备上跑 XNU 的框架，以及图形、蓝牙和显示驱动。
- [ixame/wuji](https://github.com/ixame/wuji)：这台平板最早的移植，内核能启动是从它开始的。
- [OPPO Pad Mini 的移植](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release)：触摸、屏幕键盘、锁屏、摄像头和视频解码都搬自或参考了它。
- [UniXNU-pudding](https://github.com/daisukiKaffuChino/UniXNU-pudding)、[Ath12kWifi](https://github.com/UniXNU/Ath12kWifi)、[K1ym/UniXNU-wuji](https://github.com/K1ym/UniXNU-wuji) 和其他机型的移植：Wi-Fi、USB、传感器等驱动。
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
