![Aurora — Free Apple ID IPA signing for iPhone & iPad](https://github.com/Mac-dao/Aurora/raw/main/docs/banner.png)

<div align="center">

**English** | [简体中文](https://github.com/Mac-dao/Aurora/blob/main/README.zh-CN.md)

</div>

<div align="center">
  <div>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square&logo=apple&logoColor=white" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="iOS 15+" src="https://img.shields.io/badge/iOS-15%2B-5B5BD6?style=flat-square" /></a>
  </div>

  <p>
    <a href="https://github.com/Mac-dao/Aurora/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="license" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases/latest"><img src="https://img.shields.io/badge/release-v1.0.2-blue?style=flat-square" alt="latest release" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img src="https://img.shields.io/badge/download-DMG-black?style=flat-square" alt="downloads" /></a>
  </p>
</div>

![Aurora main window](https://github.com/Mac-dao/Aurora/raw/main/docs/main-window-en.png)

Aurora is a macOS tool for signing and installing `.ipa` files on iPhone and iPad with your own Apple ID. It includes a graphical app and a command-line tool, is free and open source, and supports 15 languages.

It is a modified build of [isideload](https://github.com/nab138/isideload) (MIT License).

## Features

- Graphical app and CLI, signed with a free Apple ID
- Batch sign, sign only, and install only
- IPA info, signing history, and finish notifications
- Change the display name, Bundle ID, and icon
- 15 languages, light / dark / system appearance, and Liquid Glass
- Check for and install updates from inside the app

## Requirements

- An Apple Silicon Mac
- macOS 14+ for the GUI, macOS 11+ for the CLI
- An iPhone or iPad running iOS / iPadOS 15+
- An Apple ID

## Download and use

Download `Aurora-1.0.2.dmg` from [Releases](https://github.com/Mac-dao/Aurora/releases/latest). **Open the downloaded DMG first**, then drag `Aurora.app` from the window into Applications — do not drag the `.dmg` file itself into Applications.

This build is **Ad Hoc signed and not notarized**. If macOS blocks the first launch, right-click Aurora in Applications → **Open**, or allow it in **System Settings → Privacy & Security**.

1. Connect the iPhone / iPad and tap Trust.
2. Click **Sign in with Apple ID**.
3. Drop an `.ipa` into the window and click **Sign & Install**.

A free Apple ID signature expires after **7 days**; simply sign again to renew it. Install over the old app to keep your data. On iOS / iPadOS 16+, turn on **Developer Mode**.

## Command line

Download `Aurora-CLI-1.0.0-macos-arm64.tar.gz` from [Releases](https://github.com/Mac-dao/Aurora/releases/latest), extract it, and run `./aurora` in Terminal.

Or run the copy in this repository:

```sh
./bin/aurora
```

Use the numbered menu to sign in, sign and install, or install only. Full steps, troubleshooting, build and release notes are in the [guide](https://github.com/Mac-dao/Aurora/blob/main/docs/GUIDE.md).

## Sponsor

Aurora is free and open source. If it helps you, you can support its development on [爱发电](https://ifdian.net/a/macdao/plan).

Or scan the WeChat reward code below:

<p align="center">
  <img src="https://github.com/Mac-dao/Aurora/raw/main/docs/sponsor-qr.jpg" alt="WeChat reward code" width="220">
</p>

## License and credits

Aurora is based on [nab138/isideload](https://github.com/nab138/isideload), licensed under the MIT License. The original copyright notices are kept in this repository. See [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md) and [CHANGELOG.md](https://github.com/Mac-dao/Aurora/blob/main/CHANGELOG.md) for changes.

Aurora was written by DSH (DeepSeek Harness) and reviewed by ChatGPT.
