# 整机睡眠怎么用

镜像的启动参数里要有 `wuji-sleep=2 armcpu-edge=1 wuji-autoreset=86400`。每次开机进桌面后，在终端运行一次：

```sh
sudo pmset -a sleep 1
```

这个值是 0 时，平板只熄屏、不睡。装了 `setup.sh` 的话，每次开机都会把它改回 0。

## 平时

- 短按电源键：马上黑屏，约 12 秒后真正睡下。睡着后再短按一下就亮。
- 放着不动：系统自己熄屏后，再闲 1 分钟就睡，插着充电器也一样。
- 黑屏后的 5 秒内再按一下电源键，或者碰一下屏幕，就不睡了。
- 音量键不会叫醒平板。
- 每睡 1 小时，平板会自己醒一次看电量，屏幕亮几秒，没人碰就接着睡。
- 醒来后 Wi-Fi 自动重连。

## 什么时候不睡

| 情况 | `why=` 显示的词 |
|---|---|
| 有程序申请了「别睡」，比如播放器、备份、`caffeinate`、正在输出的终端 | `no-idle-sleep`、`assertion` |
| 在放音、录音、用摄像头、用移动网络传数据、编解码视频 | `audio`、`camera`、`modem`、`video` |
| 联网流量超过约 3 KB/秒 | `traffic` |
| 接着 U 盘、扩展坞或外接显示器 | `usbhost`、`typec`、`dpout`、`screen2` |
| 刚插拔过 USB | `typec` |
| 电量低于 20%、电压低、温度高于 45 ℃，或者读不到电量 | `battery` |
| 电脑开着平板的 USB 串口，短按电源键不受影响 | `serial` |
| 离 `wuji-autoreset` 设的自动重启太近 | `time` |

电量在 20% 到 40% 之间，一次最多睡 10 分钟。上面这些情况结束后，重新计 1 分钟再睡。`why=` 怎么看，见[平板一直不睡时怎么查](#平板一直不睡时怎么查)。

`wuji-autoreset` 不超过 7200 时，每次开机最多自动睡两轮，之后不再睡。

## 跑长任务

没有输出的长任务要自己声明，否则闲 1 分钟就会睡，网络连接也会断：

```sh
caffeinate -i 你的命令
caffeinate -i -w 进程号      # 已经在跑的任务
```

只开着 SSH 窗口不算在用。想让它一直连着，在里面运行 `caffeinate -i`，用完按 Ctrl-C。

## 临时关掉

```sh
sudo sysctl 'kern.wuji_sleep=key 0'       # 不睡，短按只熄屏，重启后恢复
sudo sysctl 'kern.wuji_sleep=key 2'       # 恢复自动
sudo sysctl 'kern.wuji_sleep=key 2 600'   # 自动，一次最多 600 秒
```

## 平板一直不睡时怎么查

```sh
sysctl -n kern.wuji_sleep | grep '^dark '
```

`why=` 后面是现在的原因，`-` 表示没有东西拦着，还在计时。

```sh
sysctl -n kern.wuji_sleep | grep '^key '
```

`off=` 后面如果不是 `-`，说明之前某次醒来有部件没恢复，比如 `off=wifi`。平板照常能用，但要重启后才会再睡。

## 不能和整机睡眠一起用的参数

隔空投送（`awdl=1`）和把内存用满的 `wuji-outside=adopt`，都不能和整机睡眠一起用：镜像里带着它们就一律不睡，或者打包时就会被拦下。
