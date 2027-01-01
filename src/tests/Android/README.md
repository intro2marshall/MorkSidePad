# MorkSidePad 平板端测试

从仓库根目录运行。两组测试均不安装应用，不调用 ADB，不需要签名或个人账户。

## 协议与输入

需要 JDK 11 或更新版本。脚本优先使用 `JAVA_HOME`。

```sh
sh src/tests/Android/check.sh
```

覆盖画面尺寸、像素密度、刷新率协商、USB 和无线连接之间的限帧隔离、触点坐标、菜单栏校准、滚动与多指输入、拥塞队列和投屏互斥。渲染回调和手指事件使用合成时钟。

## 界面与操作

需要 JDK 21、Maven 3.9、Android SDK 的 `aapt2` 和 API 35 或更高版本的 `android.jar`。首次运行会下载 Robolectric、测试依赖和 Android API 31 至 37 的框架，建议预留 3 GB 空间。使用 Android SDK 标准目录时，可按本机安装的版本调整以下路径。

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 21)"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/build-tools/35.0.0:$PATH"
export ANDROID_JAR="$ANDROID_HOME/platforms/android-35/android.jar"
sh src/tests/Android/ui/check.sh
```

脚本用实际 Manifest 和资源编译包，检查桌面图标、设置开关、横竖屏布局、电脑管理、首次配对入口、单独接收 AirPlay、USB 换机确认与超时、显式断开。测试使用临时配对数据和未连接的本地套接字。默认在 `build/tablet-ui` 保存 API 35 的界面截图，依赖缓存在 `build/tablet-ui-deps`。可用 `MORK_ANDROID_SCREENSHOTS` 和 `MORK_ANDROID_TEST_CACHE` 自定义输出位置。

生命周期回归模拟了系统因导航方式或其他配置变更重建界面、重新交付最早的 USB 启动参数。用例核对 USB 切换到无线后只等待当前已选电脑，切回 USB 后即使还没收到首帧也只延续当前端口。还会检查连续重建的时限，以及手动断开、锁屏、退到后台、换电脑、进程重启和过期触摸验证不会重放旧的 USB 请求。测试仅在模拟框架中替换已经验证的传输层，实际握手和设备切换仍需双端联调。

## 判读

断言数量不代表设备数量或实测帧率。模拟框架无法验证平板的蓝牙 HID、系统手势抢占、Wi-Fi 抖动、硬件解码上限和实际显示刷新。真机验收需要分别记录平板型号、系统版本、分辨率、连接方式、发送与渲染帧率，并分开观察按住滑动和松手后的惯性滚动。
