# MorkSidePad 3.0.0 发行构建

[下载 v3.0.0](https://github.com/intro2marshall/MorkSidePad/releases/tag/v3.0.0) · [用户安装指南](SETUP.md) · [开发环境](BUILD.md) · [授权范围](../LICENSE)

## 下载哪份源码

| 文件 | 内容 |
| --- | --- |
| [MorkSidePad-3.0.0-Source.zip](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Source.zip) | 与标签相同的项目文件、构建脚本、许可证，另含六份原始上游源码归档 |
| GitHub 自动生成的 Source code | 标签中的项目文件。上游原始归档可按下方步骤下载 |
| [SHA256SUMS](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/SHA256SUMS) | 本次发布的 Mac ZIP、平板 APK、完整源码 ZIP 的 SHA-256 |

完整源码包中，额外的原始归档位于 `build/upstream-native/inputs/`。包括 AirPlayer v0.3.0、UxPlay、ALAC、libplist、openssl-cmake 和 OpenSSL 3.4.4。修订、来源、大小和摘要见[固定输入](../scripts/upstream/inputs.json)。SDK、编译器、个人签名和开发缓存不随包提供。Mac 端的 Rust 和前端依赖由各自的锁文件固定。安装工具及首次取回依赖可能需要联网。

### v3.0.0 标签与构建补丁

当前 `main` 已包含修复。**只有从 v3.0.0 标签或下载的源码 ZIP 复编发行依赖时**，才需要把[构建补丁](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Rebuild.patch)放在项目根目录，先核对 SHA-256 并应用一次。安装 Mac 版或平板版无需补丁。

```sh
printf '%s  %s\n' b5a63228e2ab4ad1044375640b7a2d0b8795dd0c1aaf794c131bdc319dc33567 MorkSidePad-3.0.0-Rebuild.patch | shasum -a 256 -c - &&
  git apply --check MorkSidePad-3.0.0-Rebuild.patch &&
  git apply MorkSidePad-3.0.0-Rebuild.patch
```

原版在不同路径下编译时，六个库的 ELF 构建编号可能不同。补丁只更新 `scripts/upstream/native.py`，为 v3.0.0 的固定输入向链接器传入对应编号。所有库仍按原始清单逐字节验证 SHA-256。修改代码、工具链或发布新版本时，请重新生成编号和发行清单。

## 从源码构建与发行版相同配置的接收端

在 Apple 芯片 Mac 上准备[开发工具](BUILD.md)，使用一个新目录。路径不要包含空格或 shell 特殊字符。以下命令在解压后的项目根目录执行。先按适用条款准备 Android SDK。第一条材料命令只补齐缺失的归档，包括 NDK r27 及 CMake 3.22.1。已备齐时可省略 `--fetch`。

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 17+)"
export ANDROID_SDK_ROOT="$HOME/Library/Android/sdk"
export ANDROID_NDK_HOME="$ANDROID_SDK_ROOT/ndk/29.0.14206865"
export MORK_AIRPLAY_INPUTS="$PWD/build/upstream-native/inputs"
python3.13 -I -B scripts/upstream/materials.py --fetch
python3.13 -I -B scripts/upstream/native.py prepare
for abi in arm64-v8a armeabi-v7a x86_64; do
  python3.13 -I -B scripts/upstream/native.py build "$abi" --distribution --run public || break
done
export MORK_AIRPLAY_DISTRIBUTION="$PWD/build/upstream-native/runs/public/results"
python3 scripts/prepare-airplay.py --offline
zsh src/tablet/build.sh --development
python3 scripts/check-apk.py build/android/MorkSidePad-3.0.0-dev.apk development
```

中途有错误请先停止并检查输入与工具版本。再次编译时请使用新的 `--run` 名称并同步修改结果目录。验证已有结果可用 `python3.13 -I -B scripts/upstream/native.py compare arm64-v8a --distribution --run public`。该配置不会读取第三方 APK。不要把另一套配置生成的 `src/tablet/airplay/lib/` 混进同一份工作目录。

- [原生构建脚本](../scripts/upstream/native.py) 在独立副本中填充各上游子模块，将 OpenSSL 改为已校验的本地归档，编译并行度设为 1。使用 NDK r27 构建接收库，并从同一工具链提取对应的 libc++ 运行库。OpenSSL 显式使用 API 31，64 位库按 16 KB 对齐。
- [接收适配器](../src/tablet/airplay/native/Receiver.cpp) 使用 NDK r29 和上游公开回调接口。Android 层提供前台授权、配对管理、设备发现和视频解码。修改说明和第三方许可在 [NOTICES.txt](../src/tablet/airplay/NOTICES.txt)、[COPYING](../src/tablet/airplay/COPYING) 和 [THIRD_PARTY.txt](../src/tablet/airplay/THIRD_PARTY.txt)，也在 APK 的 `assets/airplay/`。
- 发布构建按[发行文件摘要](../src/tablet/airplay/distribution.json)检查每个 ABI 的四个库。本次在两个独立构建目录复编核对了九个上游文件，另核对了三个 JNI 适配器。工具链或输入有变时，脚本会拒绝摘要不符的文件。若自行修改上游代码，应复核并更新自己分支中的清单。
- 日常开发的[快捷构建](BUILD.md)未设置 `MORK_AIRPLAY_DISTRIBUTION` 时会使用固定的 AirPlayer 发布 APK 作为输入。历史上与上游 APK 的比较记录在[来源核对](AIRPLAY_UPSTREAM.md)及[对照实验](AIRPLAY_SOURCE_BUILD.md)。

## 两端配套构建

保留上面的环境变量，执行 `zsh scripts/build.zsh --development` 可同时生成本地测试用 Mac 应用及匹配 APK。Android 测试签名只能装在空白测试机或模拟器。修改程序后可以自行构建并签名，勿用不同签名覆盖个人设备中的已有安装。

维护者使用[发行检查清单](RELEASE.md)中的独立身份，运行 `zsh scripts/build.zsh --release`。也可通过 `MORK_RECEIVER_APK` 传入对应的已签名 APK。签名与设备验证独立于源码构建，重新签名的 APK 摘要会改变，须同时更新 Mac 包中的接收端摘要。发行版 Mac 使用项目代码签名，未获 Apple 公证。

## 验证下载

在同一目录放置三个附件和校验文件，运行 `shasum -a 256 -c SHA256SUMS`。解压后可执行以下检查。签名验证说明包内文件的完整性，开发者身份与 Apple 公证状态需另外核对。

```sh
codesign --verify --deep --strict MorkSidePad.app
"$ANDROID_SDK_ROOT/build-tools/35.0.1/apksigner" verify MorkSidePad-3.0.0-Android.apk
"$ANDROID_SDK_ROOT/build-tools/35.0.1/zipalign" -c -P 16 4 MorkSidePad-3.0.0-Android.apk
```
