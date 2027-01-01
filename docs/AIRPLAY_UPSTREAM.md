# AirPlay 接收库的来源与可复现性

> 本页记录早期与 AirPlayer 发布 APK 的对照实验。MorkSidePad 3.0.0 公开发行包使用独立源码构建，具体配置和校验方法见[发行构建](DISTRIBUTION.md)。

此页记录第一轮来源核对。后续已从源码编译三种架构，逐文件对照结果见[独立源码构建验证](AIRPLAY_SOURCE_BUILD.md)。

**首轮已核对来源，当时尚未从源码复现九个上游库。** 本次验证的对象是 MorkSidePad 3.0.0 的 Android 构建输入。三个 ABI 各有三个库，与 [AirPlayer v0.3.0 发布包](https://github.com/seancheung/airplayer/releases/tag/v0.3.0) 对应文件逐个计算 SHA-256，九项均与本地输入及[预期摘要](dependencies/airplay.csv)一致。GitHub [发布资产元数据](https://github.com/seancheung/airplayer/releases/expanded_assets/v0.3.0) 中的 APK 摘要也一致。核对范围不含最终发行 APK、可执行代码分析或许可结论。

## 装入了哪些库

下表的数值为上游 APK 中各条目解压后的字节数。完整路径为 `lib/<ABI>/<库名>`。

| ABI | libairplay_native.so | libcrypto.so | libc++_shared.so |
| --- | ---: | ---: | ---: |
| arm64-v8a | 520536 | 5887056 | 1292896 |
| armeabi-v7a | 382792 | 3033968 | 872872 |
| x86_64 | 532632 | 6241944 | 1252080 |

[嵌入脚本](../src/tablet/airplay/embed.py) 从上游 APK 取上述三类文件。该 APK 还带有 AndroidX 图形和 DataStore 的本地库，这两类未被选入。MorkSidePad 的第四个库 `libpadside_air.so` 来自本项目的 [JNI 适配器](../src/tablet/airplay/native/Receiver.cpp)，其文件头标注 GPL-3.0-only。[重建脚本](../src/tablet/airplay/native/rebuild.py) 使用 NDK r29 和固定来源的头文件编译适配器。它仍会链接现有接收库，单独重建适配器无法验证上表九个文件。

## 上游源码与归档

AirPlayer v0.3.0 的 [源码提交](https://github.com/seancheung/airplayer/tree/374f2545fbb0927c566921e76a03c68827dc93a1) 为 `374f2545fbb0927c566921e76a03c68827dc93a1`。源码归档的提交标记与此相符。发布 APK 和该归档的摘要见 [airplay.csv](dependencies/airplay.csv)。归档内四个子模块目录为空，单用该归档无法恢复全部构建输入。

子模块位置由 [.gitmodules](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/.gitmodules) 声明。已对照[标签目录](https://github.com/seancheung/airplayer/tree/v0.3.0/app/src/main/cpp/third_party)与[固定提交目录](https://github.com/seancheung/airplayer/tree/374f2545fbb0927c566921e76a03c68827dc93a1/app/src/main/cpp/third_party)核实四个指针，逐项核对源码归档的提交标记。表中归档链接对应本次计算 SHA-256 的具体下载地址。

| 子目录与归档 | 固定提交 | 归档 SHA-256 |
| --- | --- | --- |
| [UxPlay](https://codeload.github.com/seancheung/UxPlay/tar.gz/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31) | `5f5f9357e4bf5d1c972fc2546ee247a231c6bc31` | `9c203c05479bb594d08bcec06f6f2b29dfc0c66540e78d3839b47fa4d539a8d4` |
| [alac](https://codeload.github.com/macosforge/alac/tar.gz/c38887c5c5e64a4b31108733bd79ca9b2496d987) | `c38887c5c5e64a4b31108733bd79ca9b2496d987` | `98635ece42fb1c3fceb75eaa4b5164d866e09f0195b3e7ec4085f1123c5e272f` |
| [libplist](https://codeload.github.com/libimobiledevice/libplist/tar.gz/f41b1ea67045e0c09339974d83e389972d84f166) | `f41b1ea67045e0c09339974d83e389972d84f166` | `78babb3267616444233aca10360cd7ac66f60b07aa133e1589edbda4c8e81465` |
| [openssl-cmake](https://codeload.github.com/viaduck/openssl-cmake/tar.gz/4edd36a8dab5f85a8f92650b5bdf6e0cab13aab8) | `4edd36a8dab5f85a8f92650b5bdf6e0cab13aab8` | `52c616b722cd7c11856b996955784b0a90da1b4606563d2727b796d8cd3dd0a2` |

### 接收库

上游 [CMake 构建清单](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/app/src/main/cpp/CMakeLists.txt#L21-L142) 明确将 ALAC 解码器源文件、UxPlay 核心和 Android 桥接源文件纳入接收库构建。同时静态构建并链接 libplist（含 libcnary）及 UxPlay 中的 llhttp 和 playfair，再链接 crypto 和系统库。由此可确认 ALAC 参与了该版本的构建配置。具体发布包的编译输入仍需用构建记录或独立重建核对。

| 组件 | 对应版本下需随源码核对的文件 |
| --- | --- |
| AirPlayer、UxPlay | [AirPlayer LICENSE](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/LICENSE) 与 [UxPlay LICENSE](https://github.com/seancheung/UxPlay/blob/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31/LICENSE) 是 GPL v3 文本。另有 `lib/llhttp/LICENSE-MIT` 和 `lib/playfair/LICENSE.md`。保留各源文件自己的许可版本声明。 |
| ALAC | [LICENSE](https://github.com/macosforge/alac/blob/c38887c5c5e64a4b31108733bd79ca9b2496d987/LICENSE) 为 Apache 2.0。 |
| libplist | [README](https://github.com/libimobiledevice/libplist/blob/f41b1ea67045e0c09339974d83e389972d84f166/README.md#L269-L273) 指向 LGPL 2.1。归档中 `COPYING.LESSER` 与 `libcnary/COPYING` 为 LGPL 2.1 文本，根目录 `COPYING` 为 GPL v2 文本。需逐项核对实际纳入的文件及静态链接对应的重链接材料。 |
| openssl-cmake | [LICENSE](https://github.com/viaduck/openssl-cmake/blob/4edd36a8dab5f85a8f92650b5bdf6e0cab13aab8/LICENSE) 为 MIT。单独核对该构建工具和它下载的运行库。 |

### libcrypto.so

上游 [CMake 配置](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/app/src/main/cpp/CMakeLists.txt#L12-L19) 强制使用 OpenSSL **3.4.4**。已独立核对[官方源码包](https://github.com/openssl/openssl/releases/download/openssl-3.4.4/openssl-3.4.4.tar.gz)与[官方摘要](https://github.com/openssl/openssl/releases/download/openssl-3.4.4/openssl-3.4.4.tar.gz.sha256)，SHA-256 为 `7bdf55ac20f2779e99e5eca306f824fad2b37dee5a06cc35ed5a8b85a6060010`，其中 LICENSE.txt 为 Apache 2.0 文本。

仍缺少原构建使用的归档摘要。[下载规则](https://github.com/viaduck/openssl-cmake/blob/4edd36a8dab5f85a8f92650b5bdf6e0cab13aab8/cmake/BuildOpenSSL.cmake#L177-L187) 使用 viaduck 镜像，[校验逻辑](https://github.com/viaduck/openssl-cmake/blob/4edd36a8dab5f85a8f92650b5bdf6e0cab13aab8/cmake/BuildOpenSSL.cmake#L44-L46) 依赖 OPENSSL_BUILD_HASH。已查的上游构建清单中未见传入该值。重建时应保留 AirPlayer [自带的 CMake 附加文件](https://github.com/seancheung/airplayer/tree/374f2545fbb0927c566921e76a03c68827dc93a1/app/src/main/cpp/cmake)。如改用官方归档，应记录下载来源变更和实测结果。现有证据无法证明镜像当时的字节与官方包完全一致。

### libc++_shared.so

[Gradle 配置](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/app/build.gradle.kts#L17-L53) 同时指定 NDK **27.0.12077973** 和 `ANDROID_STL=c++_shared`。[Android NDK r27 发布记录](https://github.com/android/ndk/releases/tag/r27) 标明 LLVM 工具链为 clang-r522817。由此推断 r27 是核对该共享库的首选来源。本次未下载 NDK，也未核对三种 ABI 下 NDK 原文件、Gradle 合并来源及打包过程中的剥离步骤。仍需保存实际使用的 NDK 包版本、工具链中的 clang_source_info.md、运行库对应源码与许可，并在相同打包阶段比较摘要。

## 重建与公开前还缺什么

1. **还原上游版本。** 在 AirPlayer 固定提交下按表恢复 `app/src/main/cpp/third_party` 的四个目录。保存上述源码、许可、CMake 文件、补丁、构建脚本和所有实际调整。保留本地 Java 接口改写、JNI 适配器及其构建材料。
2. **固定构建环境。** [上游工作流](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/.github/workflows/apk.yml) 使用 JDK 21、CMake 3.22.1、NDK r27，执行 assembleRelease。[Gradle 包装器](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/gradle/wrapper/gradle-wrapper.properties) 指向 8.11.1，[版本清单](https://github.com/seancheung/airplayer/blob/374f2545fbb0927c566921e76a03c68827dc93a1/gradle/libs.versions.toml) 指定 AGP 8.7.3、Kotlin 2.1.0，APK 中的 AGP 元数据与之吻合。上游 compileSdk 35、minSdk 26，与本地适配器的 API 31 区分。标签为 v0.3.0，但该提交的 Gradle 默认 versionName 为 0.0.8，复核时以提交与摘要定位。
3. **保留实际解析结果。** 上游完整应用还有 Compose、Media3、DataStore、Hilt、OkHttp、dd-plist 等依赖。归档中未见 Gradle 依赖锁或验证元数据，工作流使用 ubuntu-latest。若重建上游 APK，应固定构建环境、工具和依赖解析清单。这些 Java 依赖不会因本项目只提取三个库而自动成为本项目的直接 Java 依赖。
4. **以实际发行内容为准。** 在干净环境中重建，分别保存每个 ABI 的输入、产物、打包步骤及摘要。若与上游二进制不同，记录差异，向上游取得可对应的完整构建材料，或采用可独立重建的自有产物并重新测试。将实际发行二进制、可对应的源码及构建说明关联到同一版本。补齐声明后再更新目前标为本地开发用途的 [NOTICES.txt](../src/tablet/airplay/NOTICES.txt)。

## 离线复核九个输入文件

已有原始 AirPlayer APK 和本地库时，可在项目根目录执行以下只读检查。它只复核归档和文件摘要，不执行上游代码或构建任务。

```python
from pathlib import Path
import csv, hashlib, zipfile

def check(data, digest):
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit("SHA-256 mismatch")

rows = list(csv.DictReader(Path("docs/dependencies/airplay.csv").read_text().splitlines()))
apk = Path("build/airplay-inputs/airplayer.apk")
check(apk.read_bytes(), next(r["expected_sha256"] for r in rows if r["name"] == "airplayer.apk"))
items = [r for r in rows if r["origin"] == "airplayer.apk"]
if len(items) != 9 or len({(r["abi"], r["name"]) for r in items}) != 9:
    raise SystemExit("Expected nine upstream libraries")
with zipfile.ZipFile(apk) as z:
    for item in items:
        entry = f"lib/{item['abi']}/{item['name']}"
        check(z.read(entry), item["expected_sha256"])
        check((Path("src/tablet/airplay") / entry).read_bytes(), item["expected_sha256"])
print("9/9")
```
