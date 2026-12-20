# TailSend

在自己的设备之间拖一下就传文件。兼容 [LocalSend](https://localsend.org) 协议（v2），额外支持走自建的 [Headscale](https://github.com/juanfont/headscale) / Tailscale 网络，并给每台设备一个可以自由拖动的悬浮球：把文件、图片、文字拖到哪个球上，就发给哪台设备。

*A LocalSend-compatible file sharing app for Android and macOS that also works over your own Headscale/Tailscale tailnet, with one draggable floating bubble per device — drop anything on a bubble to send it there.*

![悬浮球样式](docs/bubble-styles.png)

## 功能

- **每台设备一个悬浮球**：样式类似“隔空投送”，圆里是设备图标和名字；拖东西上去出现蓝色波纹，传输时外圈显示进度，完成打勾，失败摇一下。每个球可以单独打开、隐藏、改名、换图标。
- **两种网络都能用**：局域网里用 LocalSend 的组播发现，和官方 LocalSend 互相收发；不在一个网里时走 tailnet（Headscale 或 Tailscale）。
- **自己的设备自动收**：在 tailnet 上见过、证书核对过的设备记进信任名单，之后不管走哪种网络都不用点确认；陌生设备发来的要你点“接收”。
- **剪贴板同步**：自己设备发来的文字直接进剪贴板；收到的图片、文件也可以自动放进剪贴板（Mac 上超过 1 MB 的图片先压缩再放）。
- **面板**：点球（Mac 上鼠标停一下就行）展开面板，看最近收到的东西，能拖出去、复制、打开；“历史”就在面板里往下展开。
- 全程 mTLS（LocalSend v2 的 HTTPS），不经过任何第三方服务器。

## 平台

| | 要求 | 说明 |
|---|---|---|
| Android | Android 10（API 29）以上 | 华为 MatePad Pro（HarmonyOS 4.2）上开发和测试。自带 tsnet，不需要装 Tailscale 客户端；悬浮球需要“悬浮窗”权限。 |
| macOS | macOS 13 以上，Apple 芯片 | 菜单栏 App。tailnet 直接用系统里已经装好的 Tailscale 客户端。 |

## 目录

```
core/        Go 写的核心：LocalSend v2 协议、发现、收发、信任名单、tailnet（tsnet）
core/macbridge  给 Mac 用的 C 接口（cgo，编成静态库）
app/         Android（Kotlin），通过 gomobile 调 core
mac/         macOS（Swift / AppKit），不需要 Xcode，swiftc 直接编
docs/        悬浮球样式规格、交互规则
```

## 编译

需要 Go 1.27+。

**Android**：还需要 JDK 17、Android SDK 和 NDK（可以写在根目录的 `env.sh` 里，这个文件不进仓库，`build.sh` 会自动读）。

```sh
./build.sh            # 编 core.aar 和调试版 APK
./build.sh install    # 再用 adb 装到连着的设备
```

**macOS**：还需要 Xcode Command Line Tools（swiftc）。

```sh
cd mac
./build.sh            # 编出 mac/build/TailSend.app
./build.sh install    # 装到 ~/Applications 并打开
```

Mac 版是本机临时签名（ad-hoc），第一次打开如果被拦，在“系统设置 → 隐私与安全性”里点“仍要打开”。

**测试**：

```sh
cd core && go test ./...
```

## 用 Headscale

1. 在 Headscale 上给设备建一个预授权密钥：`headscale preauthkeys create --user <用户>`。
2. Android：App 里填你的 Headscale 地址和这个密钥登录（密钥只用一次，不保存）。节点名默认是“设备名-tailsend”，和同一台设备上的其他 Tailscale 节点区分开。
3. Mac：装好 Tailscale 客户端并登录到同一个 Headscale，TailSend 会直接用它。

## 说明

- 和 LocalSend 官方 App 互通，但这不是 LocalSend 官方项目。
- 这是个人项目，主要在作者自己的设备上用和测，欢迎提 issue。

## 许可

[MIT](LICENSE)
