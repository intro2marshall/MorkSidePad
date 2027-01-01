# 两台隔离模拟器上的无线配对测试

这组独立测试用未修改的 Android 接收端 APK 验证无线首次配对、拒绝、授权隔离、切换电脑和应用重启。它不计入日常离线回归。全程不需要实体平板、Mac 客户端、USB 配对或用户的开发证书。

## 离线检查

在仓库根目录运行。JDK 17 和 Android SDK 的目录可替换为自己的路径。示例使用 Android 35 和 Build Tools 35.0.1。

```sh
case_dir=src/tests/Compatibility/avd-lan
java_home="$PWD/build/sdk-standard/jdk/Contents/Home"
android_home="$PWD/build/sdk-standard"
python3 -I -B "$case_dir/check_offline.py"
python3 -I -B "$case_dir/pair_avd.py" --compile-only \
  --java-home "$java_home" --android-home "$android_home"
```

第一条检查禁止打开套接字和启动子进程，用合成界面验证控制器的判断。第二条用生产协议类编译测试客户端和 DEX，在 Java 内存管道里运行真实的签名和报文收发。比较内容不一致时，客户端必须在发送签名前中止。两条命令都不调用 ADB 或模拟器，内存管道不验证 TLS、系统存储和图形界面。

## 隔离设备回归

仅在空闲的 Apple 芯片 Mac 上单独运行。需要本机已经装好 Android Emulator 36.5 以上、Platform Tools 37 以上和 API 31 或 32、API 35 的 `default/arm64-v8a` 镜像。同一台 Mac 上的新版模拟器可以通过各自的虚拟 Wi-Fi 地址互通，见 [Android 模拟器互联说明](https://developer.android.com/studio/run/emulator-networking-interconnect)。测试不下载工具或系统镜像。

此测试用 Emulator 37.3.10 和 Platform Tools 37.0.3 验证。隔离运行时，两个模拟器可能分别回退到独立的网络，拿到相同的地址。为此，测试显式启动独立的 `netsimd`，通过 `--grpc-uds-path` 在本次私有目录创建 Unix 套接字，再用 `-packet-streamer-endpoint` 将两个来宾连到同一虚拟网络。缺少这些参数的旧版工具无法运行此用例。

沿用上文变量，额外设置 `ANDROID_EMULATOR_SDK` 指向包含 `emulator/`、`platform-tools/` 和 `system-images/` 的目录。先检查进程级回环限制，检查通过后再按需要运行第二条命令。

```sh
/usr/bin/sandbox-exec -f "$case_dir/loopback.sb" \
  /usr/bin/python3 -I -B "$case_dir/isolated_lab.py"
/usr/bin/sandbox-exec -f "$case_dir/loopback.sb" \
  /usr/bin/python3 -I -B "$case_dir/pair_avd.py" --run \
  --java-home "$java_home" --android-home "$android_home" \
  --emulator-sdk "${ANDROID_EMULATOR_SDK:?}" \
  --apk "$PWD/build/android/MorkSidePad-3.0.0-dev.apk"
```

- 测试只启动临时的 `MSP32LanA` 或 `MSP31LanA` 接收器和 `MSP35LanB` 客户端，控制端口分别为 5678、5680，各自还使用下一端口。隔离的 ADB 服务使用本机 55777。端口占用时测试退出。没有设备列表扫描、共享 ADB、端口转发或宿主机网络设置变更。
- 进程树的 macOS 沙盒限制 IP 通信仅走回环，拒绝默认的 5037 服务。每次创建独立 HOME、AVD 和 ADB 环境，关闭 USB 枚举、模拟器端口扫描及 ADB 网络发现。测试结束只停止本次启动的子进程并清理临时目录。
- ADB 用于限定模拟器的安装、前台界面控制和测试客户端的私有指令管道。接收器必须没有旧数据，安装后比对 APK 的 SHA-256。虚拟网络必须为两个不同的 `10.0.2.16–254/24` 地址，双向均直接走 `wlan0`。系统提示遮挡、无法读取配对界面、路由不符或不能隔离时立即停止，禁止改用真实网络、真机或关闭安全检查。
- 两个模拟 Mac 使用独立的一次性 P-256 身份。比较值只在进程内存和控制管道中传递，界面 XML、比较值和私钥都不输出或写入文件。模拟 Mac 与接收端间的配对和 PING 只走虚拟 Wi-Fi，使用 TLS 1.3、证书检查、首次双向确认和后续证书指纹固定。

## Android 12 及无线首帧

在上面的 `--run` 命令中增加 `--receiver-api 31` 可改测 Android 12。默认值为 32，对应 Android 12L。增加 `--video-card` 后，测试在最后一次重启后使用已选中的 B 建立一条新的认证视频连接。请只使用 `Pattern.swift` 生成的测试图。已有同目录的离线兼容性测试图时可直接复用，没有时可在仓库根目录生成。

```sh
api=31
fixture="$PWD/build/compatibility/api${api}-avc"
mkdir -p "$fixture"
if [ ! -e "$fixture/pattern.bin" ]; then
  src=src/host/Sources/MacExtend
  swiftc -parse-as-library -O src/tests/Compatibility/Pattern.swift \
    "$src/Config.swift" "$src/Log.swift" "$src/Encoder.swift" "$src/AnnexB.swift" \
    "$src/Protocol.swift" -o "$fixture/avd-pattern"
  "$fixture/avd-pattern" 1920 1200 60 h264 "$fixture/pattern.bin"
fi
/usr/bin/sandbox-exec -f "$case_dir/loopback.sb" \
  /usr/bin/python3 -I -B "$case_dir/pair_avd.py" --run --receiver-api "$api" --video-card \
  --java-home "$java_home" --android-home "$android_home" \
  --emulator-sdk "${ANDROID_EMULATOR_SDK:?}" \
  --apk "$PWD/build/android/MorkSidePad-3.0.0-dev.apk"
```

另加 `--airplay-start` 可以在上述测试结束后重新进入首页，打开 AirPlay 接收，等待原生服务报告就绪。此项只在隔离的模拟器内检查初始化，不会发起真实 Mac 投屏。

仅想检查本地测试图和协议时，用 `--compile-only` 替换 `--run`。这时不会启动 ADB 或模拟器，也不会解码和显示图像。

## 验收项目

1. 首次配对 A 后，A 通过认证，B 被拒绝。
2. 在平板取消 B 的配对，原有 A 保持可用，B 仍然无权限。
3. 接受 B 后保留 A，当前选中 B。每次验证都要求选中端成功、另一端被拒绝、选中端再次成功。应用刚重启时，测试端会在约 8 秒内重试未建立的 TCP 连接。服务失联、超时或 TLS 握手失败绝不算作拒绝。
4. 强制结束并重启接收端进程，核对两台电脑、当前选择和认证结果。依次手动切到 A、切回 B，再次重启确认。
5. 启用 `--video-card` 时，要求接收端回传无线 HELLO，再发送 H.264 合成动画。只有收到 MediaCodec 渲染回调对应的 `0x06` 首帧确认和有效的 `0x0B` 呈现统计才通过。发送成功、视频包回执和 TLS 连接成功都不足以通过。

这组测试不覆盖真实 Mac 应用、Bonjour 自动发现、真实局域网、真机高刷、触摸延迟或实体设备重启。模拟器的帧数只用于检查呈现是否持续，无法推断真机的刷新率。
