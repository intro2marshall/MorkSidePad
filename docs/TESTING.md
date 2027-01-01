# MorkSidePad 离线回归

在 macOS 上从仓库根目录运行。默认命令使用本地编译器和测试数据，不安装应用，不连接真机或模拟器，不启动屏幕采集、硬件编码器、系统权限提示或可见窗口。

## 标准开发环境

需要支持 macOS 27 SDK 的 Swift 工具链、Zsh、Python 3.9 或更新版本、JDK 17 或更新版本，以及 Android SDK Platform 35 和 Build Tools 35.0.1 或更新的稳定版本。Android 部分只用到 `android.jar` 和 `aapt2`。首次使用前请通过常规开发工具安装好这些依赖。测试入口不负责安装或更新 SDK。

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 17+)"
export ANDROID_HOME="$HOME/Library/Android/sdk"
zsh -f scripts/verify.zsh
```

设置 `ANDROID_SDK_ROOT` 也可以。若同时设置两个目录，优先使用 `ANDROID_HOME`。脚本分别选择最高的稳定版 Platform 和 Build Tools。要固定版本，或两者不在同一个 SDK 中，可以明确指定文件。

```sh
export ANDROID_JAR="$ANDROID_HOME/platforms/android-35/android.jar"
export AAPT2="$ANDROID_HOME/build-tools/35.0.1/aapt2"
zsh -f scripts/verify.zsh android gestures lock
```

脚本只从当前源码树复制测试所需文件，在 `build/verify.*` 中生成临时工作区。它把旧测试脚本预期的三个工具路径映射到指定的 JDK、`android.jar` 和 `aapt2`，无需准备仓库内的私有工具目录。测试使用独立的主目录、偏好设置和临时目录，退出后清理。测试失败时保留终端输出和失败退出码。

## 可选测试组

不指定组名时按下表依次运行。可以传入多个组名。组名以外只接受 `--ui` 和 `--help`，不会向子脚本转发硬件测试参数。

| 组名 | 核对内容 |
| --- | --- |
| `android` | 平板显示能力、触控、渲染统计、队列和投屏互斥 |
| `compatibility` | 主机和 Android 的显示协商、尺寸、版本兼容和状态解析 |
| `gestures` | 多指轨迹、手势设置、取消与冲突回退 |
| `native` | HID 描述符、手指事件、触摸验证协议与授权记录格式 |
| `tuning` | 帧队列、精度、菜单区域、模式和滚动切换 |
| `audio` | 模拟音频路由、缓冲和回执 |
| `keyboard` | 输入协议、候选词、键位与区域，绘制和 AppKit 集成只做类型检查 |
| `flick` | 模拟窗口和显示器布局、移窗与撤销 |
| `lock` | 锁屏、唤醒、取消和重连状态机 |
| `airplay` | 接收队列、待机、模拟界面、目标筛选和双端链路 |
| `pairing` | 配对、切换电脑和释放手势设置 |
| `identity` | 临时内存密钥、无线请求格式、错误调用方拒绝与无密钥自检 |
| `wireless` | 局域网协议、断开恢复、输入与画面限速策略 |

无线与配对测试会在本机回环地址创建临时服务，使用测试现场生成的身份。它们不需要局域网设备、现有配对记录、开发者证书或登录钥匙串。离线结果不能替代 USB、蓝牙、AirPlay、系统手势和物理刷新率的真机验收。

## 可选 Android 界面回归

`--ui` 追加 Robolectric 的 Android API 31–37 界面和生命周期回归。需要 JDK 21 或更新版本和 Maven 3.9 或更新版本。首次缓存依赖需要联网，单独运行下列准备步骤。此步骤也会执行一次界面测试。使用空的专用目录，不要指向个人 Maven 配置目录。

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 21+)"
export ANDROID_JAR="$ANDROID_HOME/platforms/android-35/android.jar"
export PATH="$ANDROID_HOME/build-tools/35.0.1:$PATH"
export MORK_ANDROID_TEST_CACHE="$PWD/build/tablet-ui-deps"
sh src/tests/Android/ui/check.sh
```

缓存准备完成后，保留这些变量并运行下列任意命令。此时 Maven 使用离线模式，Robolectric 只从缓存读取平台依赖。缺少依赖时测试失败，不会从外部仓库补齐。临时回归目录中的截图随测试清理，准备步骤生成的界面截图保存在 `build/tablet-ui`。

```sh
zsh -f scripts/verify.zsh android --ui
zsh -f scripts/verify.zsh --ui
```

## 内屏缩放检查

在 MacBook 上保留原来的内屏缩放。先启动观察器，再在这段时间中进行计划内的连接操作。示例观察 60 秒。

```sh
swift src/tests/Compatibility/WatchBuiltIn.swift 60
```

它只查询正在工作的内屏点数与渲染像素，约每 50 毫秒采样一次，不采集画面，不访问用户内容，也不会改分辨率。记录到任何变化或无法取样时返回 1，回到原模式也不会抹去先前记录。观察期间没有单一内屏时不能作为稳定性通过。使用 `--self-test` 可以在不访问显示器时验证判断逻辑。

接入平板后可执行 `swift src/tests/CheckLive.swift --compact --144 --profiles --match`。其中 `--144`、`--profiles` 和 `--match` 是已知小米 Pad 6 Pro 的尺寸与档位核对，不适用于所有通用平板。程序核查实际模式与菜单栏位置，不验证每秒送达帧数。

## 隔离的无线首配和视频

[双模拟器测试](../src/tests/Compatibility/avd-lan/README.md)使用虚拟 Wi-Fi、两个独立测试身份与未修改的开发 APK。需单独安装兼容的模拟器工具和清单所列系统镜像。它可以覆盖无需 USB 配对、拒绝、重启后手动切换和 TLS 首帧。ADB 仅用于搭建、控制和取证。该测试不能证明真实局域网的 Bonjour 可用性、非小米硬件的输入能力或物理刷新率。

## 小米 Pad 6 Pro 真机测量

以下是开发者主动运行的真机测试，与离线回归分开。测试要求本地正式版已连接、平板为 2880 × 1800 横屏、有且仅有一台获准 USB 调试的设备。设置好 README 中的 JDK 和 Android SDK。先保存工作，测试时不要操作平板。脚本会在副屏创建独立测试窗口，向它发送有限的模拟触摸。前台窗口、分辨率、显示器或触控路径不匹配时应停止。不关闭保护检查，不在业务窗口上直接试点。

已验证 USB 蓝牙直触、启用菜单栏精确定位和快速滚动后，逐条执行。

```sh
zsh -f src/tests/Latency/build.sh
python3 src/tests/Latency/measure.py --direct --grid
python3 src/tests/Latency/measure.py --direct --menu
python3 src/tests/Latency/measure.py --scroll --sustained --watch-pointer
python3 src/tests/Latency/measure.py --motion
python3 src/tests/Latency/measure.py --drag
python3 src/tests/Wireless/sample.py usb
```

菜单栏用当前副屏的实际高度和可见区域计算中心线，测试覆盖的是自有窗口内的模拟图标。坐标误差在平板输出像素上按轴统计。九点网格和六个模拟图标都需要逐个收到点按，每轴误差不超过一个像素。手指自然落点、实际 App 点击区域和不同图标的可辨识度须另测。

切到客户端局域网高刷、等待成功呈现后再测。USB 线仅保留作取样和模拟输入。确认输出包含一个局域网视频流且没有 USB 视频隧道。两种传输方式分别在设置窗口打开和关闭时测滚动。

```sh
python3 src/tests/Latency/measure.py --scroll --sustained --watch-pointer --wheel
python3 src/tests/Wireless/sample.py wifi --tap
```

- 报告 Android 视频图层的实际呈现时间。六次滚动各持续 1.2 秒，每次统计接触期第 150 至 1100 毫秒，共 5.7 秒。用总呈现次数除以总时间，同时保留帧间隔、最大停顿和超过 28 毫秒的次数。松手阶段单列。统计值受工作负载、网络和测试窗口内容影响。
- `--motion` 将 AppKit 收到的直触事件与并行动画分开统计。`--drag` 只让实际位置事件改变画面。两项分别做十次，未收到正常抬起不能算通过。首帧延迟从 Mac 收到事件开始计算，缺少手指接触到 Mac 收到事件、面板扫描和像素响应时间。
- `--watch-pointer` 仅记录位置变化次数及指针落在副屏的采样数，不能证明每一帧都没有光标。实际键盘焦点还需另行验证。不得以动画、送帧上限或短峰值代替拖动测试。
