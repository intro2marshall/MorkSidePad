<p align="center">
  <img src="src/assets/PadSide-White.png" alt="" width="108">
</p>
<h1 align="center">MorkSidePad</h1>
<p align="center"><strong>把 Android 平板变成 Mac 的独立扩展屏</strong><br>
Extend your Mac desktop to an Android tablet over USB, Wi-Fi or AirPlay.</p>
<p align="center">
  <a href="https://github.com/intro2marshall/MorkSidePad/releases/latest">下载最新版</a> ·
  <a href="docs/SETUP.md">首次连接</a> ·
  <a href="docs/BUILD.md">从源码构建</a> ·
  <a href="README.en.md">English</a>
</p>

![MorkSidePad 的设备总览，显示当前连接、显示设置、触控和声音](docs/images/desktop-overview.png)

把聊天窗口、文档或工具面板拖到平板上，主屏继续工作。菜单栏可以切换连接、调亮度和界面大小。关掉设置窗口，扩展屏继续运行。

## 下载与安装

| 设备 | 运行要求 | v3.0.0 |
| --- | --- | --- |
| MacBook、Mac mini 等 | Apple 芯片，macOS 14 及以上 | [下载 Mac 版 ZIP](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-macOS-arm64.zip) |
| Android 平板 | Android 12 及以上，支持 ARM64、ARMv7、x86_64 | [下载平板端 APK](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Android.apk) |

Mac 版使用项目自己的签名，未获 Apple 公证。先核对[发布页的文件校验值](https://github.com/intro2marshall/MorkSidePad/releases/tag/v3.0.0)。[安装与权限说明](docs/SETUP.md)列出了首次启动时可能看到的提示。

### 第一次用 USB 连接

1. 在 Mac 上解压 ZIP，把 **MorkSidePad** 拖进「应用程序」并打开。按系统提示允许录屏。
2. 在平板上安装并打开 MorkSidePad。已有匹配版本可以直接使用。打开开发者选项中的「USB 调试」。
3. 用支持数据传输的线连接两台设备，解锁平板并确认信任当前 Mac。
4. 在 Mac 的「设备总览」点 **使用 USB**。平板若提示「切换到 USB？」请在 45 秒内确认。

要从 MacBook 换到 Mac mini，先在旧电脑断开，再把线接到新电脑。无需清掉平板已有配对。[换电脑、蓝牙直触与常见问题](docs/SETUP.md)

## 哪种连接适合我

| 方式 | Mac 端 | 平板端 | 触摸与刷新率 |
| --- | --- | --- | --- |
| USB | MorkSidePad | 打开接收端并允许 USB 调试 | 兼容触控，符合条件时可验证蓝牙直触。最高可选 144 Hz |
| 局域网 | MorkSidePad | 点「添加电脑」，核对两端校验字符 | 兼容触控。支持纯无线首次配对，可选标准或高刷 |
| AirPlay | macOS 自带的「屏幕镜像」 | 点「接收 AirPlay」 | 模式由 macOS 提供。免装 Mac 客户端时不保证自动直触 |

- **显示**　选择「与主屏一致」按实际屏幕尺寸匹配文字与图标大小。可保留平板原生输出分辨率。
- **触控**　macOS 27 及以上可在匹配的横向 USB 扩展屏上验证蓝牙直触。普通模式支持点按、滚动、拖放、长按右键及屏幕键盘。
- **多台电脑**　平板可记住多台电脑，由你手动切换。每次只有一台电脑可以接收触摸。
- **多指手势**　在平板上选择 Mac 或 iPad 操作习惯。Mac 触控板的四指移窗可独立设置。部分 Android 系统会优先处理多指手势。

<p>
  <img src="docs/images/desktop-expanded.png" width="28%" alt="Mac 菜单栏的更多控制">
  <img src="docs/images/tablet-home.png" width="69%" alt="Android 设备首页，可以选择电脑或接收 AirPlay">
</p>

上图来自测试界面，设备和统计数据仅作示例。

## 兼容性和实测

主要实测设备为 Apple 芯片 MacBook Air 和小米 Pad 6 Pro。其他平板会根据显示器、硬件解码和连接能力协商模式。实测中，持续滚动与直接拖动物体的更新速度不同。144 Hz 是可选刷新率，实际帧率受应用、网络和负载影响。[测试条件与数据](docs/PERFORMANCE.md)

普通 Type-C 线需要配合 Mac 客户端使用。Mac mini 首次安装时需要已有显示器或可用的远程桌面。Intel Mac、Windows 主机及所有非小米机型的实际兼容性尚未验证。本次 Mac 二进制只包含 arm64。

## 开发与贡献

[完整源码包](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Source.zip)包含本仓库的标签快照和六份 AirPlay 相关上游源码。从 v3.0.0 源码包或标签复编时，请按[发行构建说明](docs/DISTRIBUTION.md)先应用构建补丁。直接克隆 `main` 已含修复。

桌面控制界面使用 Tauri 2、Rust、React、TypeScript 和 Vite。Swift 原生模块处理虚拟显示器、画面、声音及输入，Android 负责硬件解码和触控采集。

[构建与源码地图](docs/BUILD.md) · [通信协议](docs/PROTOCOL.md) · [回归测试](docs/TESTING.md) · [更新记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md)

## 许可

Mac 应用和独立工具采用 [MIT](LICENSES/MIT.txt)。Android 应用及 AirPlay 适配器采用 [GPL-3.0-only](LICENSES/GPL-3.0-only.txt)。第三方部分保留原作者许可。详见[许可范围](LICENSE)、[第三方清单](docs/THIRD_PARTY.md)和[发行构建](docs/DISTRIBUTION.md)。

MorkSidePad 为独立项目，与 Apple、小米及其他设备厂商无隶属关系。
