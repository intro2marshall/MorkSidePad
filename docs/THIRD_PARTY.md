# MorkSidePad 3.0.0 第三方依赖与发布核对

这份清单按两端的锁文件、本地包元数据、公开许可文件和打包规则整理。范围包括开发工具、其他平台的可选依赖、手动集成的源码和二进制。项目本身的[许可范围](../LICENSE)区分 Mac 与独立工具（MIT）以及 Android（GPL-3.0-only）。第三方作者保留各自的许可和版权。本文用于核对来源，完整声明见各发行附件及下列文件。

## 3.0.0 的公开附件

| 发布对象 | 构建和声明 |
| --- | --- |
| Android 版 | [完整源码与复编步骤](DISTRIBUTION.md)包含六份上游原始源码的获取方式、构建工具版本、修改说明和每个 ABI 的摘要。APK 的开源许可入口可阅读随附文本。 |
| Mac 版 | [桌面端第三方声明](dependencies/NOTICE.desktop.txt)列出本次构建涉及的 210 个 Rust 依赖及 5 个前端运行时包。应用的 Resources 还包含 ADB、Go、MacExtend、拼音数据和项目许可。 |
| 源码仓库 | 含两端代码、协议、测试、构建脚本、锁文件及发布文档。开发缓存和 SDK 不随源码提交。GitHub 的源码快照和额外提供的源码包的区别见[发行构建](DISTRIBUTION.md)。 |

## 可复核的物料清单

| 文件 | 记录范围 |
| --- | --- |
| [cargo.csv](dependencies/cargo.csv) | 373 个 crates.io 外部包。包含构建依赖及其他平台分支。版本来自 [Cargo.lock](../desktop/src-tauri/Cargo.lock)，许可取匹配版本的 Cargo.toml。 |
| [npm.csv](dependencies/npm.csv) | 75 个 npm 包，含 50 个 dev + optional 条目。版本、许可和标记来自 [package-lock.json](../desktop/package-lock.json)。 |
| [airplay.csv](dependencies/airplay.csv) | 日常快捷构建的输入和库摘要。公开 APK 另用[发行清单](../src/tablet/airplay/distribution.json)，3 种 ABI 下共 12 个库。 |
| [inputs.sha256](dependencies/inputs.sha256) | 两套桌面清单与锁文件、Swift 包清单及项目内已有的主要第三方许可文件摘要。每包的原始 checksum 或 integrity 仍保存在锁文件中。 |

`direct_group` 对应根清单中的直接依赖组，`-` 为间接依赖。`flags` 保留 npm 的 dev、optional、devOptional 和 peer 标记，无标记写作 `-`。锁定的包未必进入某个特定平台的最终程序。例如 `@types/react` 在根清单里是开发依赖，锁文件标为 devOptional。

`declared_license` 原样保留包声明，包括 AND、OR、WITH 和早期使用的斜杠写法。`root_notices` 索引包根目录中许可、声明和版权文件的名称，多项以 `|` 分隔。`-` 表示没有匹配文件，例如 36 个 Rust 包需要进一步查阅相应版本的上游材料。`optional` 表示 npm 可选包按平台装入，统一略去本机的文件名。该列不检查文件全文、子目录或最终是否一同发布。

### 离线复核

在项目根目录使用 Python 3.11 或更新版本。准备与锁文件匹配的 crates.io 源缓存和桌面 npm 依赖，包括开发依赖。若 Cargo 缓存不在默认位置，设置 `CARGO_HOME` 或传入 `--cargo-home`，目录下应含 `registry/src`。

```sh
python3 scripts/dependencies.py --check
```

[脚本](../scripts/dependencies.py) 只读本地元数据，不联网、不运行依赖或打包脚本。它检查根清单、缓存中的 Rust 包名和版本、已安装 npm 包的元数据，再逐字节比对四个清单文件。缺少必需元数据会报错。去掉 `--check` 可重新生成表格和摘要。依赖变更后还需更新本页数字，复核下列手动集成部分。

## Android 与 AirPlay

[Android 清单](../src/tablet/AndroidManifest.xml) 标明最低 API 31、目标 API 35。[平板构建](../src/tablet/build.sh) 使用 Android SDK、JDK、AAPT2 和 D8。Java 依赖来自系统 API 和本地源码，当前未见单独引入的 JAR 或 AAR。AirPlay 的原生依赖通过另一条构建路径引入。

| 组件 | 来源与本地证据 | 核对重点 |
| --- | --- | --- |
| AirPlayer v0.3.0、UxPlay | [上游版本](https://github.com/seancheung/airplayer/tree/v0.3.0)、[固定的 UxPlay 修订](https://github.com/seancheung/UxPlay/tree/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31)。[本地声明](../src/tablet/airplay/NOTICES.txt) 记作 GPL v3，附 [COPYING](../src/tablet/airplay/COPYING)。 | Java 回调接口有改写。区分上游项目、固定分支及实际 APK 的源码修订，核明各文件的具体许可版本。 |
| `libairplay_native.so` | AirPlayer v0.3.0、UxPlay、libplist、ALAC 与相关源码。 | 公开包使用源码构建。日常开发也可使用上游 APK 中的已验证文件。 |
| `libcrypto.so` 和 `libc++_shared.so` | [OpenSSL 3.4.4](https://github.com/openssl/openssl/releases/tag/openssl-3.4.4) 和 NDK r27 的 [LLVM libc++](https://github.com/llvm/llvm-project/blob/main/libcxx/LICENSE.TXT)。 | 三个 ABI 均用明确的 OpenSSL 平台版本，64 位支持 16 KB 对齐。 |
| `libpadside_air.so` | [Receiver.cpp](../src/tablet/airplay/native/Receiver.cpp) 标有 GPL-3.0-only。 | [重建脚本](../src/tablet/airplay/native/rebuild.py)使用 NDK r29 和固定版本的上游头文件。 |

[准备脚本](../scripts/prepare-airplay.py)与[嵌入脚本](../src/tablet/airplay/embed.py)覆盖 arm64-v8a、armeabi-v7a、x86_64。[APK 检查](../scripts/check-apk.py)核对原生库和 `assets/airplay/` 里的 NOTICES.txt、COPYING 及 [THIRD_PARTY.txt](../src/tablet/airplay/THIRD_PARTY.txt)。[对照实验](AIRPLAY_SOURCE_BUILD.md)保留早期与上游二进制文件的差异记录。

## Mac、USB 与打包资源

以下按 [Mac 组装脚本](../scripts/assemble.zsh) 的拷贝规则记录。当前脚本把配套 APK 的摘要放进 Mac 应用，APK 本体另行构建。

| 组件 | 引入方式与声明 | 待核对 |
| --- | --- | --- |
| MacExtend 显示服务 | [Swift 包](../src/host/Package.swift) 依赖 Apple SDK 和本地的 CGVirtualDisplayPrivate 声明，构建为 `padhost`。附 [MIT 许可](../src/LICENSE.MacExtend)。 | 补齐基线修订和修改记录。私有显示接口与后续商店审核另列评估。 |
| Swift 控制模块及系统框架 | [原生构建](../scripts/native.zsh) 使用系统 AppKit、CoreGraphics、WebKit 等框架，另有系统 SQLite 和网络接口。 | 系统提供的框架与随应用复制的库分开清点，核对发布构建中实际携带的运行库。 |
| PadStream | [Go 构建](../src/transport/build.sh) 使用 Go 标准库，为 Android 生成 USB 中继工具。ARMv7 和 x86_64 构建还使用 NDK。Mac 资源附 [Go 许可](../src/transport/LICENSE.Go)。 | 记录实际 Go 版本、编译目标及链接的运行库，核对各目标的第三方声明。 |
| ADB | Mac 应用实际复制 Platform-Tools 的 `adb` 到 Helpers，同时复制同目录的 NOTICE.txt 为 `NOTICE.adb.txt`。本次本地工具元数据为 37.0.3，构建可另选目录。 | 区分 AOSP 的 ADB 源码、SDK 提供的预编译工具和本机自行构建的版本。工具包 NOTICE 收录多种组件，不能据此推定所选二进制的具体再分发范围。记录实际版本、来源和对应条款。 |
| 拼音词库 | [AOSP PinyinIME 固定数据](https://android.googlesource.com/platform/packages/inputmethods/PinyinIME/+/49aebad1c1cfbbcaa9288ffed5161e79e57c3679/jni/data/rawdict_utf16_65105_freq.txt) 与本地补词生成 SQLite。附 [Apache 2.0 与 NOTICE](../src/Keyboard/Lexicon/NOTICE)，装入应用时命名为 `NOTICE.Pinyin.txt`。 | 原数据修订和摘要见[词库说明](../src/Keyboard/README.md)。单独核对补词来源，保留修改说明。 |
| 触控描述符 | [生成器](../src/Native/descriptor.py) 校验平板资源 `padside_touch.bin`。同一描述符在 Mac 资源中命名为 `PadTouch.hid`。 | 保留生成规则和来源记录。 |

## 桌面软件与图标

- [Rust 根清单](../desktop/src-tauri/Cargo.toml) 直接引入 Tauri 2.13.1、serde 1.0.230、serde_json 1.0.158，构建依赖 tauri-build 2.8.1。重点核对 `brotli`、`dpi`、`unicode-ident` 的组合许可，`target-lexicon` 的例外条款，MPL-2.0、Unicode-3.0 条目，以及 `atomic-waker`、`crossbeam-channel`、`parking` 附加的 LICENSE-THIRD-PARTY。
- [前端根清单](../desktop/package.json) 直接引入 React 与 React DOM 19.3.1、Tauri API 2.13.0 及 lucide-react 1.98.0。Vite、TypeScript、类型包和平台工具也在 npm 表中。发行时应与实际前端打包结果核对，包括间接引入的 scheduler。
- **界面图标**来自 lucide-react。包声明为 ISC，安装包内的 `lucide-react/LICENSE` 另列沿用 Feather 的 MIT 图标，其中包括本项目引用的 Airplay、Monitor、Tablet。整理声明时应覆盖两个部分。
- **应用与菜单栏图标**有各自来源。[图标说明](../src/assets/ICON.md) 记录白底设备图，[构建脚本](../src/assets/build-icon.sh) 用它生成 Assets.car、icns 和 Tauri 图标。菜单栏由 [StatusGlyph.swift](../src/StatusGlyph.swift) 绘制。Android 的 [自适应图标](../src/tablet/res/mipmap-anydpi-v26/mork_launcher.xml) 使用 [设备矢量图](../src/tablet/res/drawable/mork_devices.xml)，另有回退 PNG。发布前单独核对图形来源、品牌使用范围与授权说明，勿直接套用界面图标的许可。
