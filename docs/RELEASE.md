# 发布前检查

3.0.0 的 Mac 内部版本和 Android versionCode 均为 300。Mac 和独立工具采用 MIT，Android 应用采用 GPL-3.0-only，第三方文件保留原许可。具体边界见[授权说明](../LICENSE)。本页供维护者在每次创建 GitHub Release 前核对。App Store 需要单独构建和审核。

## 两端使用同一份源码

1. 在空目录解压源码，按[构建说明](BUILD.md)和[发行配置](DISTRIBUTION.md)准备工具。开发版先运行 `zsh scripts/build.zsh --development`，确认 Android 接收端通过 [check-apk.py](../scripts/check-apk.py)，Mac 主程序和原生库输出相同的构建模式，并通过 [verify.zsh](../scripts/verify.zsh)。命令不会安装应用。
2. 开发版 Mac 使用独立包标识和钥匙串标签。Android 开发签名只用于空白测试设备。不能用开发 APK 覆盖已经由另一个签名安装的正式应用，不能为此清除用户数据。
3. 正式版构建需由维护者选定并保管稳定签名身份。环境变量 `MORK_MAC_IDENTITY` 指向本地签名身份的公开指纹，`MORK_ANDROID_KEYSTORE` 和 `MORK_ANDROID_ALIAS` 指向仓库外的签名库和别名。构建使用 `zsh scripts/build.zsh --release`。也可通过 `MORK_RECEIVER_APK` 指向已由维护者签名的接收端 APK。不要把密码填入命令行、配置库或提交历史。
4. 旧版本迁移保留 Mac 标识 `local.padside.xiaomi6pro` 与 Android 包名 `local.padside.touch`。升级前可通过 `MORK_PREVIOUS_APK` 校验旧安装包的签名。只有经维护者独立确认的旧 APK 摘要才能进入 `MORK_COMPAT_DIGESTS`，不从陌生设备导入。构建或安装前保留上一对签名包与摘要。
5. 核对安装包签名、标识、版本、三个 Android ABI、图标、蓝牙与 USB 声明、键盘、第三方声明、触屏描述与接收端摘要。关闭活动会话后才可在原位置更新。Mac 先更新，验证兼容旧接收端后再升级平板。平板用覆盖更新保留应用数据，禁止先卸载。
6. 正式版升级的回归应覆盖首次 USB、全无线首次配对、同名拒绝、重启重连、两台电脑互斥、横竖屏、锁屏、切走与恢复、小米导航还原、蓝牙目标验证、键盘和音频焦点。模拟器支持范围见[虚拟局域网验证](../src/tests/Compatibility/avd-lan/README.md)。

## 钥匙串与更新

旧实现由主程序直接访问无线配对身份。新实现由签名的 [MorkSidePad Wi-Fi](../scripts/pair-helper.zsh) 处理。密钥保留在本机钥匙串中。组件的签名、调用者、位置与协议受到检查。组件仅在有请求时短时运行，结束后立即退出。

更换调用组件后，首次访问旧配对项可能需要系统确认。核对应用名、动作和用途，由本人决定是否授权。组件的源码、签名身份、编译工具链或本机钥匙串访问条件变化时，仍可能再次提示。请勿禁用钥匙串保护或给所有应用开放访问。[Apple 钥匙串访问说明](https://support.apple.com/guide/keychain-access/if-youre-asked-for-access-to-your-keychain-kyca1243/mac)和[签名要求](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)说明了访问和身份的系统机制。

升版测试必须使用两份代码摘要不同的主程序。分别比较程序包内组件字节、验证签名、运行健康检查，再真实重连并核对有无弹窗。单纯看到旧权限开关保持开启，不能替代录屏、触控与局域网实测。

## 内屏和副屏

「与主屏一致」读取内屏点数与物理尺寸，按平板的尺寸计算副屏点数。构建虚拟显示器时和拓扑稳定后分别取样。直接设置显示模式前要检查目标只可能是已知的 MorkSidePad 扩展屏。测试先保存单屏和双屏两种状态下的内屏点数。若不同，停下反复插拔和重连，向用户说明系统保存了两种缩放。用户决定是否统一主屏设置。不要写入 WindowServer 偏好文件、替用户选择主屏缩放或用循环强行覆盖用户选择。

可在 macOS「系统设置 → 显示器」中选中需要调整的具体屏幕。参考[Apple 更改 Mac 显示器分辨率](https://support.apple.com/zh-cn/guide/mac-help/mchl86d72b76/mac)。匹配点数是以物理尺寸估算的目标，实测需记录文字、图标的毫米差值。

## 开源与商店状态

| 项目 | 放行条件 |
| --- | --- |
| GitHub 源码 | 两端、协议、构建、测试和 AirPlay 一起核对。只打包受控源码树，不含本机签名、配对记录、地址、开发机路径、设备日志、SDK 或构建缓存。检查许可范围、第三方声明和下载内容后再公开 |
| AirPlay | [AirPlayer v0.3.0](https://github.com/seancheung/airplayer/tree/v0.3.0) 与 [UxPlay](https://github.com/seancheung/UxPlay/tree/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31) 版本和修改说明见[第三方清单](THIRD_PARTY.md)。三个架构的本地适配器可独立重建。公开包中另九个库的构建方式与源码见[发行配置](DISTRIBUTION.md)。发布前核对适用的许可、对应源码、构建材料、修改说明及 [GPLv3 第 1、5、6 节](https://github.com/seancheung/airplayer/blob/v0.3.0/LICENSE)。文件摘要不同本身不判定许可证合规与否 |
| 安装包 | 单独核对 Android Platform Tools、词库、运行库、图标、Rust 和 npm 依赖的再分发范围、版权和许可文本。保留开发签名、正式签名和商店签名的区别 |
| Mac App Store | 当前使用私有虚拟显示器、触摸关联和触控板接口，并含外部工具。须评估公开 API、应用沙盒、后台行为、用户同意、安装与更新方式，再按[审核指南 2.4.5 和 2.5.1](https://developer.apple.com/app-store/review/guidelines/)做商店版本验收。当前本机包不可直接作为商店候选提交 |
| Windows | 可复用界面与协议。虚拟显示、采集、输入与权限层均需另行开发和测试 |

本清单记录工程证据与待核对项，不提供法律结论。
