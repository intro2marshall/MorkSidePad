# MorkSidePad

Use an Android tablet as a separate Mac display over USB, Wi-Fi, or AirPlay. Drag a window across, control it from the tablet and keep the main display available for other work. Closing Settings keeps the session running.

[简体中文](README.md) · [Releases](https://github.com/intro2marshall/MorkSidePad/releases/latest) · [Build guide](docs/BUILD.md) · [Security](SECURITY.md)

![Mac settings showing an example connected tablet](docs/images/desktop-overview.png)

## Install

Use a Mac with Apple silicon and macOS 14 or later, and a tablet with Android 12 or later. The v3.0.0 controls are in Simplified Chinese. Download the Mac arm64 ZIP and Android APK from the same release and compare their SHA-256 digests against the release manifest.

The Mac build uses a project signing identity. It has not been notarized by Apple. Verify the download before opening it. Follow [Apple’s guidance](https://support.apple.com/102445) if Gatekeeper asks for confirmation. Do not disable macOS security features.

1. Drag MorkSidePad into Applications and launch it there. Grant screen recording for the display stream. Accessibility is used for compatible touch input, the keyboard and window controls.
2. Open MorkSidePad on the unlocked tablet. Use a data cable and authorize USB debugging only for a computer you trust.
3. On the Mac, select **使用 USB** in **设备总览**. If another computer is selected, confirm **切换到 USB** on the tablet within 45 seconds.
4. To switch computers, disconnect the old session first. A Mac mini needs an existing display or working remote desktop for setup. This app runs after login.

## Other connection options

- **Local network**. Select **添加电脑** on Android and **无线配对** on the Mac. Verify the matching characters on both screens. A cable is optional. Select one paired computer at a time.
- **AirPlay**. Select **接收 AirPlay** on the tablet. In macOS Screen Mirroring, choose the tablet and extend the desktop. No Mac app is required for this path. The system determines the available modes. Automatic touch reassociation is not guaranteed.

The client can request up to 144 Hz on capable hardware. Actual presentation rates depend on the app, codec, network and device. Scrolling and direct touch dragging have different delivery rates. Bluetooth direct touch requires macOS 27 or later, a compatible tablet, a landscape USB extension, Bluetooth pairing and touch verification. Compatible touch is available on earlier systems.

## Build and contribute

The desktop uses Tauri 2, Rust, React, TypeScript, Vite and native Swift modules. The Android client renders the stream and collects input. The [build guide](docs/BUILD.md) lists toolchains. For development, run `zsh scripts/build.zsh --development` and `zsh -f scripts/verify.zsh`. Use both outputs of the same build. Development APKs should be installed on separate devices or emulators.

To reproduce release dependencies from the v3.0.0 tag or ZIP, apply the [build patch](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Rebuild.patch) once using `git apply` in the project root. The default branch already contains this fix. The [complete source archive](https://github.com/intro2marshall/MorkSidePad/releases/download/v3.0.0/MorkSidePad-3.0.0-Source.zip) includes the tagged project and six upstream source archives for the AirPlay build. See [contributing](CONTRIBUTING.md), [protocol](docs/PROTOCOL.md) and [release builds](docs/DISTRIBUTION.md). Mac and standalone tools are licensed under [MIT](LICENSES/MIT.txt). The Android app is licensed under [GPL-3.0-only](LICENSES/GPL-3.0-only.txt). See [scope and exceptions](LICENSE) and [third-party notices](docs/THIRD_PARTY.md).

This project is independent of Apple and Xiaomi.
