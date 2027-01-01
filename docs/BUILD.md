# 从源码构建 MorkSidePad

下文是日常开发的快捷构建。如果希望从原始源码编译 AirPlay 依赖或核对 v3.0.0 发行包，请先阅读[发行构建](DISTRIBUTION.md)，分别使用干净的工作目录。

使用装有完整 Xcode 和 macOS 27 SDK 的 Mac，选好 Command Line Tools。准备 Node.js 22.14 或以上、npm、Rust stable 与 Cargo、Go、Python 3.13、JDK 17 或以上、Android SDK Platform 35、Build Tools 35.0.1、Platform Tools（含 NOTICE.txt）和 NDK r29。首次构建会获取锁定的 npm、Cargo 与 [AirPlay 输入](../docs/AIRPLAY_UPSTREAM.md)。在干净的工作目录中运行。

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 17+)"
export ANDROID_SDK_ROOT="$HOME/Library/Android/sdk"
export ANDROID_NDK_HOME="$ANDROID_SDK_ROOT/ndk/29.0.14206865"
zsh scripts/build.zsh --development
zsh -f scripts/verify.zsh
python3.13 scripts/dependencies.py --check
```

产物为 `build/development/MorkSidePad.app` 和 `build/android/MorkSidePad-3.0.0-dev.apk`。脚本不自动启动或安装应用。Mac 开发版使用独立标识，Android 开发版使用本地生成的测试签名。Android 包名与正式版相同，请在干净的测试平板或模拟器安装，保留正式平板的应用数据和签名。

```sh
"$ANDROID_SDK_ROOT/platform-tools/adb" -d install build/android/MorkSidePad-3.0.0-dev.apk
open build/development/MorkSidePad.app
```

以上安装命令仅适用于唯一连接、已授权且未安装同包名应用的 USB 测试平板。使用纯无线首次配对时，可自行把开发 APK 传到测试平板完成安装。开发签名的 macOS 组件和隐私授权独立于正式版。

## 源码地图

| 路径 | 职责 |
| --- | --- |
| [desktop](../desktop) | Tauri 2、Rust、React、TypeScript、Vite。管理窗口、设备命令和快照 |
| [src/Desktop](../src/Desktop) · [src/host](../src/host) | Swift 桥接、虚拟显示器、画面采集、编码和输入 |
| [src/PairService](../src/PairService) · [src/Wireless](../src/Wireless) | 无线身份、发现、配对与传输 |
| [src/tablet](../src/tablet) · [src/transport](../src/transport) | Android 首页、接收、触摸、蓝牙、内置 AirPlay 和 USB 中继 |
| [docs/PROTOCOL.md](../docs/PROTOCOL.md) · [docs/TESTING.md](../docs/TESTING.md) | 协议、复测与验收边界 |
| [docs/THIRD_PARTY.md](../docs/THIRD_PARTY.md) · [docs/AIRPLAY_SOURCE_BUILD.md](../docs/AIRPLAY_SOURCE_BUILD.md) | 第三方清单、上游原生库源码构建和剩余核对项 |
