# 在 Mac 上编 `scroll-probe`（第 1 版）

要一台 Apple 芯片的 Mac，装了 Xcode，SDK 是 macOS 26 或更新。不要签名证书、不要管理员密码，不改 Mac 上的任何设置。包里只有我们自己写的文件，没有苹果的文件。

```sh
mkdir t136-1 && tar -xzf scroll-probe-build-1.tgz -C t136-1 && cd t136-1
WINDOW=1 ./build.sh out
```

`out` 必须是还不存在的目录。`WINDOW=1` 会让屏幕灰两三秒，用来确认窗口那一半在 27 系统上不崩；通过 ssh 编、没有图形会话时去掉它，并在回报里写明没试。

脚本依次做：

1. 跑判断逻辑的测试，再把 11 条规则逐条改坏，每条都要被发现。最后一行是 `PASS: 11 broken rules, all noticed`。
2. 编译（完整命令在 `build.sh`）：`clang -arch arm64 -mmacosx-version-min=26.0 … -fobjc-arc -O2 -Wall -Wextra -Werror scroll-probe.m -framework AppKit -framework IOKit`，十个私有函数用 `-Wl,-U,` 放行。
3. 签名前空跑一次，不带参数，应该只打印用法、退出码 64。它不监听、不建设备。
4. 用 `scroll-probe.entitlements` 自签名，核对签名里正好两项权限，写哈希，打包。

权限文件里的两项：

- `com.apple.private.hid.client.event-monitor`：旁听触摸屏。
- `com.apple.hid.manager.user-access-device`：建虚拟滚轮。

## 回报

- 最后一行是 `PASS: …/scroll-probe-out.tgz` 时，把这个文件传回来（里面是 `scroll-probe` 和 `cdhashes.txt`），连同整段输出。
- 报错就原样贴回来，不要改源码。最可能的两种：我自己声明的 `IOHID…` 函数和 SDK 里的声明冲突；`-Wextra` 在新 SDK 上多报一条警告。

**签名后的程序不要在 Mac 上运行**：它带苹果私有权限，会被系统直接结束，这是正常的。
