# `scroll-probe` 上机

放进插件包、重启一次；之后先跑不用人的部分，再请用户花两分钟。它不装任何东西，也不改设置：监听、虚拟滚轮、测试窗口都随进程一起消失。

## 1. 打包
以当前在用的插件包目录为底（下面的 `IN`，只读），做一份新的 `OUT`：

```sh
S=build/src/UniXNU/scripts; mkdir -p OUT files/bin && tar -xzf scroll-probe-out.tgz -C files && mv files/scroll-probe files/bin/ && chmod 755 files/bin/scroll-probe
python3 -IB $S/addon-add-dir.py IN/gpuaddon.bin OUT/gpuaddon.bin bin files/bin
python3 -IB $S/trust-append-module.py IN/owner-trust.bundle OUT/owner-trust.bundle $(awk '{print $1}' files/cdhashes.txt)
```

启动后程序在 `/private/var/ngpu/bin/scroll-probe`。把 `probe.sh` 拷到平板任意目录，用 root 运行，结果同时写进它旁边的 `scroll-probe.log`。前提：已登录、已解锁、没接外接显示器，启动参数 `wuji-f` 含 `0x10000000`（模拟点按要用）。

## 2. 不用人的部分

| 顺序 | 命令 | 时长 | 通过 |
|---|---|---|---|
| 1 | 打开某第三方输入法设置页后 `probe.sh who` | 1 秒 | 列出设置页归哪个程序、是不是 Flutter。这一步只为查清，没有对错 |
| 2 | `probe.sh auto` | 约 35 秒 | `RESULT map PASS, B PASS, C without fingers PASS`，末尾 `left behind: nothing` |
| 3 | `rotate.js 90`，再 `probe.sh auto`，再转回来 | 约 45 秒 | 同上。`way` 的数字和横屏不同是正常的，两个都要记 |

`auto` 里逐项看：

- `map`：模拟点五下，每下都是一根手指按下再归零，位置和系统收到的点击对得上（误差 6 点以内），八种方向里只有一种符合。
- `wheel …`：八种发法的行数都在应得值的 5% 以内，`precise` 和 `with a phase` 都是 0。先看有没有出现 `not our curve`：出现说明曲线写在设备上无效，它会改在服务上再设一次，并给出换算后的增益。
- `raw …`：不加速的备用做法，1 格应为 1 行。
- `before / with / after the wheel`：点按都是一次点击，滚动条样式三次相同。
- `C`：不移光标时滚轮去了窗外；移进去后行数对、窗外为 0、没有点击和拖动、光标没跳回。`visible` 前后不同要记下来，说明光标会显出来。

## 3. 要用户手指的部分（一次做完，约 100 秒）
`probe.sh touch`，屏幕上方有大字提示，做对一步自动进下一步，每步最多等 12 到 25 秒，做错了抬起手重来。先告诉用户：平板横放在桌上，屏幕变灰是正常的。

| 步 | 用户做什么 | 验什么 |
|---|---|---|
| 1 | 左手食指按住，再放右手食指；先抬左，再抬右 | A：1、2、1、0，编号不变 |
| 2 | 同上，先抬右，再抬左 | A：换抬指顺序 |
| 3 | 两指按住：左边不动右边划一段，再反过来 | A：两指互不牵连 |
| 4 | 三指上滑，出来所有窗口后点灰色窗口回来 | A：到 3 再归 0，第三指最晚晚多少毫秒 |
| 5–7 | 长按文字；横拖选字；双拇指轮流快打 f、j 二十下 | B：没有虚拟滚轮时的样子 |
| 8–10 | 同 5–7 | B：有虚拟滚轮时一样，不漏字、不重字 |
| 11 | 再三指上滑一次，点灰色窗口回来 | B：三指手势还在 |
| 12 | 两指在文字上滑，滑动中松手，等停；共三次 | C：跟手，松手有惯性，光标不乱跳 |

通过：`RESULT A PASS, B next to normal use PASS, C with fingers PASS`。请用户顺带说两件事：第 4、11 步所有窗口有没有出来；第 12 步有没有看到光标、有没有多选中文字。

A 通过后再做一次真实页面：打开某第三方输入法设置页，`probe.sh follow <第 1 步查到的 bundle id>`，60 秒内用两指上下滑几次，看页面滚不滚、距离跟不跟手。它只滚这个程序的窗口。

## 4. 没过怎么办
- A 不过：停，按 `decide.md` 不写成品。`touch screens: 0` 或 `no HID client` 是权限或信任包的问题，不算 A 不过。
- `STOPPED: the session is locked, away or unknown`：锁屏了，解锁重来。解锁状态下还报这句，说明 27.3 的会话信息缺项，原样报回，不要绕过。
- B 只有曲线不行而 `raw` 行：能继续，但滚动一顿一顿，由主管定。
- C 移不动光标：它什么都不发，原样报回。

## 5. 收尾
进程结束就全部还原。万一有残留：`pkill -x scroll-probe`，再看 `hidutil list | grep 'Wuji Scroll Probe'` 是否为空。要彻底去掉，用原来的插件包启动。
日志里只有次数、行数合计和是否通过，没有坐标、窗口标题和打的字；`who` 会列出当时开着的程序名。
