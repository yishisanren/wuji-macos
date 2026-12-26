# T91 前置摄像头扩展

从内核服务 `WujiCamera`（接口 `../include/WujiCameraProto.h`）取 RAW10，转成 1280×720 420v，登记成系统摄像头「前置摄像头」。由 `wuji-camera-bars` 改来，标识符、安装路径、签名方式不变，装上去就是升级。

## 编译（Mac）

整个 `t91` 目录一起拷过去（要用 `../include`），运行 `ext/build.sh`。它先跑 `test/convert.c`：NEON 和标量逐字节比对，加曝光模拟；不过就停。产物：

- `out/wuji-camera.tar.gz`：安装包，包内路径就是安装位置
- `out/cdhashes.txt`：两个哈希，都要登记进信任包（重编译后必须换新）
- `out/convert.txt`：测试结果和 Mac 上的转换耗时

## 上机

控制台用 root 执行，`501` 和 `<用户名>` 换成当前登录的用户。内核要带 `wuji-cam=1`。

1. `E=/Applications/WujiCamera.systemextension/Contents/MacOS/WujiCamera; $E --selftest`：11 行画面加 `selftest PASS`，每行末尾是平板上的转换耗时。`Killed: 9` 是哈希没登记。
2. `$E --kerneltest /var/tmp/first.ppm`：直接连内核取 30 帧，要求 `kerneltest PASS`（不低于 24 帧）。第一帧在自动曝光之前，暗是正常的。
3. `launchctl asuser 501 sudo -u <用户名> /Applications/WujiCamCheck.app/Contents/MacOS/camcheck org.unixnu.wuji-camera /tmp/cam.png`：经系统收 5 秒，存最后一帧。
4. 打开照相或 Photo Booth 看画面；关掉后 1 秒内内核日志应有停流。

第 2 步通过、第 3 步是灰图：看扩展日志。沙盒拦截时会写 `the service does not open`，先核对 `WujiCamera.entitlements` 里的类名和内核 `IOUserClient` 子类名是否一致（现在填的是 `WujiCameraUserClient`）。

```
log show --last 5m --info --style compact --predicate 'subsystem == "org.unixnu.wuji-camera"'
```

## 文件

| 文件 | 内容 |
|---|---|
| `WujiCameraConvert.h` | 转换和测光统计，纯 C |
| `WujiCameraTune.h` | 自动曝光、自动白平衡，纯 C |
| `WujiCameraClient.h` | 连内核、取帧循环、重试 |
| `WujiCameraNotice.h` | 「摄像头没有就绪」灰图 |
| `WujiCameraPpm.h` | 存 PPM，测试用 |
| `WujiCameraExtension.mm` | 系统摄像头、`--selftest`、`--kerneltest`；按 `kern.wuji_orientation` 转 0、90、180、270°；竖拿时左右留黑边，横拿时取景偏向屏幕中间 |
| `test/convert.c` | 转换、曝光、白平衡测试；带一个 RAW 文件参数时转成 PPM |
| `test/client.cpp`、`test/stub/` | 取帧循环对假内核的测试；帧数判据按不优化加 ASan 的速度放宽过 |

## 在 Linux 上测

```
R="systemd-run --user --scope -q -p MemoryMax=6G -p MemorySwapMax=0"
clang -O2 -I../include test/convert.c -lm -o /tmp/convert && $R /tmp/convert
clang++ -std=c++20 -O2 -Itest/stub -I../include test/client.cpp -lpthread -o /tmp/client && $R /tmp/client
```
