# AirPlayer v0.3.0 原生库的独立构建验证

> 本页记录早期与 AirPlayer 发布 APK 的对照实验。MorkSidePad 3.0.0 公开发行包使用独立源码构建，具体配置和校验方法见[发行构建](DISTRIBUTION.md)。

**三个 ABI 均构建成功。九个库中，三个 C++ 运行库与上游发布 APK 摘要完全一致，另六个从源码编译的库摘要不同。**

本页记录 MorkSidePad 3.0.0 的可选实验，补充[上游输入来源](AIRPLAY_UPSTREAM.md)。验证范围限 Android 的三个上游原生库。实验在 macOS 的本地目录中完成，不改 [正式输入](dependencies/airplay.csv)、打包脚本或 APK，也不安装任何应用。

## 验证口径

| 文件 | 输入与操作 | 如何解读 |
| --- | --- | --- |
| `libairplay_native.so` | 从 AirPlayer 源码及四个固定子模块构建 | 编译成功说明这组源码和工具能产出库。只有处理后的 SHA-256 一致，才标记为与发布包匹配。 |
| `libcrypto.so` | 使用 OpenSSL 3.4.4 官方源码归档，经上游的 CMake 集成编译 | 此归档的官方摘要已核对。原发布任务所用镜像当次返回的文件仍未知。 |
| `libc++_shared.so` | 使用 NDK r27 随附的 C++ 运行库，按 Android Gradle 插件的做法处理 | 三种 ABI 的摘要都与上游 APK 一致。这个结果验证了运行库的来源，本次未从 LLVM 源码编译 NDK。 |

所有比较均针对 APK 中解压后的条目。自行编译与发布包不同，不能由此判定行为差异或推断差异原因。脚本没有分析已发布库的内部实现。确认包内文件来源也不能代替完整源码整理、许可复核或设备测试。

## 离线复查方法

需要 macOS、Apple 开发工具中的 make 和 Python、系统 Perl 与 sandbox-exec，以及用于运行本仓库脚本的 Python 3.12 以上版本。实测使用 Apple Silicon 和 Python 3.13。路径请避免空格与 shell 特殊符号。工具链以本次固定的 macOS 归档为准。

在仓库根目录执行。第一条命令的 `--fetch` 只下载缺少的公开输入。已备好归档时去掉该参数可全程离线。建议先审阅[固定清单](../scripts/upstream/inputs.json)和对应 SDK 条款。

```sh
python3.13 -I -B scripts/upstream/materials.py --fetch
python3.13 -I -B scripts/upstream/native.py prepare
python3.13 -I -B scripts/upstream/native.py build arm64-v8a
```

- [材料脚本](../scripts/upstream/materials.py) 只获取明确列出的归档，核对长度和 SHA-256。若已有 `build/airplay-inputs/airplayer.tgz` 与 `uxplay.tgz`，优先只读使用它们。其余文件位于 `build/upstream-native/inputs/`。缺少或不匹配的输入会导致验证终止。
- [构建脚本](../scripts/upstream/native.py) 的 `prepare` 核对八个归档、展开后的工具链、源码提交标记及独立工作副本。构建在受限子进程中运行，禁止网络访问，使用独立 HOME 和临时目录，每次一个低优先级编译任务。准备和编译阶段都不调用上游联网下载命令。
- `build` 接受一个 ABI，也可指定 `armeabi-v7a` 或 `x86_64`。每种 ABI 只在新的对象目录构建。已有结果时可以运行 `python3.13 -I -B scripts/upstream/native.py compare arm64-v8a` 单独复核。要保留已有结果再构建，使用 `python3.13 -I -B scripts/upstream/native.py build arm64-v8a --run second`。这会在 `runs/second/` 下另建对象和输出目录。复核该次结果时，在 compare 后指定相同 ABI 和 `--run second`。
- 二进制和摘要报告位于 `build/upstream-native/results/<ABI>/`，构建日志在同一实验目录的 `logs/`。脚本返回 0 表示指定检查通过，返回 2 且生成 `comparison.json` 表示库已生成但有上游摘要差异。正式打包不读取这些结果。
- 日志、工具、外部源码归档和编译目录仅用于本地验证。公开前应另行整理可分发的对应源码和材料，避免把整个构建缓存或含本机路径的日志交付出去。

## 固定输入与环境

| 项目 | 本次取值与依据 |
| --- | --- |
| 源码 | AirPlayer `374f2545fbb0927c566921e76a03c68827dc93a1`，UxPlay、alac、libplist、openssl-cmake 的固定提交及 OpenSSL 3.4.4 详见[清单](../scripts/upstream/inputs.json)。 |
| 工具 | [Google Android 仓库元数据](https://dl.google.com/android/repository/repository2-3.xml) 中的 NDK 27.0.12077973、CMake 3.22.1。先按官方公布的大小和 SHA-1 核对归档，另记录两份归档的 SHA-256。Ninja 1.10.2 取自 CMake 归档。 |
| 构建配置 | 上游的最低平台 android-26，c++_shared，RelWithDebInfo，目标 airplay_native。按 [Android Gradle 插件 8.7.3 源码包](https://dl.google.com/dl/android/maven2/com/android/tools/build/gradle/8.7.3/gradle-8.7.3-sources.jar) 中 CreateCxxVariantModel.kt 和 StripDebugSymbolsTask.kt 核对默认 release 配置及 `llvm-strip --strip-unneeded`。 |
| 构建时间 | [上游工作流](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/.github/workflows/apk.yml#L54-L60) 使用提交时间。脚本固定 SOURCE_DATE_EPOCH 为 `1794562226`，已与[提交元数据](https://github.com/seancheung/airplayer/commit/374f2545fbb0927c566921e76a03c68827dc93a1)和源码归档时间核对。 |
| 本地差异 | 在隔离副本的 BuildOpenSSL.cmake 中把远程下载地址替换为已校验的官方本地归档，指定其摘要，把自动并行度改为 1。保留上游库选项及其自带的构建信息处理脚本。没有更改接收、认证或加密实现。 |
| 未覆盖部分 | 上游工作流使用 Linux 与 Gradle，本实验在 macOS 直接执行上游原生 CMake 目标。没有运行 Gradle、构建完整 AirPlayer 应用、重建本项目额外的 JNI 适配器或测试播放。 |

## NDK 运行库进一步溯源

[NDK r27](https://github.com/android/ndk/releases/tag/r27) 中 `toolchains/llvm/prebuilt/darwin-x86_64/` 下的 AndroidVersion.txt 标明 18.0.1、r522817。随附 clang_source_info.md 的 SHA-256 为 `a0a8579710627e72a55861ab50e106903ff4bfc40b96f1f038ae871a2c8f3f6f`，列出 [LLVM 基线](https://github.com/llvm/llvm-project/tree/3c92011b600bdf70424e2547594dd461fe411a41)及 [Android 工具链补丁](https://android.googlesource.com/toolchain/llvm_android/+/5ab132bd1afa945695853fa093dfcc839e45f97c/)的 68 条引用。进一步归档时请保留该版本的工具链来源、补丁清单、NOTICE、NOTICE.toolchain 及运行库许可。构建用的 NDK 本体和应用携带的 C++ 运行库应分别核对。

## 隔离与复核检查

已在新的临时目录中重新解包工具，核对展开后的完整工具链清单。另以独立测试目录检查了公开归档获取、拒绝覆盖、错误归档、试次路径校验以及沙箱读写范围。构建子进程能读本次源码，不能写入输入归档或其他试次，也不能读取仓库的其他项目文档。命名试次共享已校验的源码和工具，不复用已有编译对象。

## 实测结果

首轮 arm64-v8a 与 x86_64 沿用本地构建时间。复核上游工作流后，脚本增加了提交时间设置。下表区分这两种构建条件。同一个输入在不同条件下不一定产生相同字节。

| ABI | 固定提交时间 | 配置与编译耗时 | 接收库大小差 | libcrypto 大小差 | C++ 运行库 |
| --- | --- | ---: | ---: | ---: | --- |
| arm64-v8a | 否 | 187 秒 | +184 B | +184 B | SHA-256 匹配 |
| x86_64 | 否 | 230 秒 | +184 B | 0 B | SHA-256 匹配 |
| armeabi-v7a | 是 | 159 秒 | +184 B | +184 B | SHA-256 匹配 |
| arm64-v8a 复试 | 是 | 219 秒 | +184 B | +184 B | SHA-256 匹配 |

大小差以本机输出减去发布 APK 对应条目的解压大小计算。x86_64 的 libcrypto.so 长度相同，摘要仍有差异。所列时间为本机单任务记录，不含工具下载和准备。上游 libplist 在编译时报告了 9 条指针类型不匹配警告，已保留上游源码与编译选项。构建成功不表示这些警告经过设备验证。


arm64-v8a 复试使用新的对象目录和固定提交时间。两次构建的 `libairplay_native.so` 哈希一致，`libcrypto.so` 的哈希有变化。复试后两者都未匹配上游发布文件，仅调整时间不足以复现发行结果。初次构建与复试、归档和工具合计占用约 4.5 GiB。

### 本机实验输出摘要

下表仅用于复核本次实验，不作为新发行版的受信输入。上游摘要仍以[原始清单](dependencies/airplay.csv)为准。C++ 运行库已全部匹配，故仅列两个源码库。

| 构建 | 文件 | 本机输出 SHA-256 |
| --- | --- | --- |
| arm64-v8a | libairplay_native.so | `45be93de2aba29a587e9115299a50b44937709139e37b3fadfb46fdae8dfe154` |
| arm64-v8a | libcrypto.so | `af88afa49b482f3b92e34f83d4fa9980bcc03116a51507187f229977863758bc` |
| x86_64 | libairplay_native.so | `16bbdcd83ba7822459737c40d93b3ff9d51ca28a9ff67f20c462b896923988b2` |
| x86_64 | libcrypto.so | `9637d8cf46e79e3ea4aaceb147ef3ff1b3ecedf77c775181c77af04f91301def` |
| armeabi-v7a | libairplay_native.so | `ffbe50943eb64279a578488761609b2bba61977738cfb8c564912952fa05d407` |
| armeabi-v7a | libcrypto.so | `99774940eae2eead8dc7903577ed0ee36fc04f1a3107ccc150b4a5263b66968f` |
| arm64-v8a 复试 | libairplay_native.so | `45be93de2aba29a587e9115299a50b44937709139e37b3fadfb46fdae8dfe154` |
| arm64-v8a 复试 | libcrypto.so | `3aed0331c46242c2df2f2608b12809e353d1d2e2473cfe6e02e31ac5b738b84e` |

下一步应在与上游一致的 Linux 工具链和 Gradle 任务中复核实际编译参数、镜像归档、打包步骤和完整依赖记录。若选择采用独立源码构建的输出，则需单独记录差异、更新对应源码材料、做全套集成和设备验证，再决定是否更换生产输入。当前脚本不会执行这项替换。
