![Aurora — 免费 Apple ID 签名 · iPhone / iPad 应用安装](https://github.com/Mac-dao/Aurora/raw/main/docs/banner.zh-CN.png)

<div align="center">

[English](https://github.com/Mac-dao/Aurora/blob/main/README.md) | **简体中文**

</div>

<div align="center">
  <div>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square&logo=apple&logoColor=white" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img alt="iOS 15+" src="https://img.shields.io/badge/iOS-15%2B-5B5BD6?style=flat-square" /></a>
  </div>

  <p>
    <a href="https://github.com/Mac-dao/Aurora/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="license" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases/latest"><img src="https://img.shields.io/badge/release-v1.0.3-blue?style=flat-square" alt="latest release" /></a>
    <a href="https://github.com/Mac-dao/Aurora/releases"><img src="https://img.shields.io/badge/download-DMG-black?style=flat-square" alt="downloads" /></a>
  </p>
</div>

![Aurora 主界面](https://github.com/Mac-dao/Aurora/raw/main/docs/main-window.png)

Aurora 是一个用 Apple ID 给 iPhone / iPad 签名并安装 `.ipa` 的 macOS 工具，提供图形界面和命令行。免费、开源，支持 15 种语言。

它基于 [isideload](https://github.com/nab138/isideload)（MIT License）修改而来。

## 功能

- 图形界面和命令行，用免费 Apple ID 签名安装
- 批量签名、仅签名、仅安装
- 查看 IPA 信息、签名历史和完成通知
- 修改显示名、Bundle ID 和图标
- 15 种语言、浅色 / 深色、跟随系统和液态玻璃界面
- 应用内检查和安装更新

## 系统要求

- Apple Silicon 的 Mac
- 图形版需要 macOS 14+，命令行需要 macOS 11+
- iOS / iPadOS 15+ 的 iPhone / iPad
- 一个 Apple ID

## 下载和使用

从 [Releases](https://github.com/Mac-dao/Aurora/releases/latest) 下载 `Aurora-1.0.3.dmg`。**先打开下载好的 DMG**，把窗口里的 `Aurora.app` 拖进「应用程序」——不要把 `.dmg` 文件本身拖进去。

当前版本是 **Ad Hoc 签名、未经 Apple 公证**。首次启动如果被 macOS 拦截：在「应用程序」里右键 Aurora →「打开」，或到「系统设置 → 隐私与安全性」里允许打开。

1. 连接 iPhone / iPad，点「信任」
2. 点「登录 Apple ID」
3. 把 `.ipa` 拖进窗口，点「开始签名安装」

免费 Apple ID 签名 **7 天后过期**，重新签名即可续期。覆盖安装不要删 App，数据会保留。iOS / iPadOS 16+ 需要开启「开发者模式」。

## 命令行

从 [Releases](https://github.com/Mac-dao/Aurora/releases/latest) 下载 `Aurora-CLI-1.0.0-macos-arm64.tar.gz`，解压后在终端运行其中的 `./aurora`。

也可以直接用仓库里的这份：

```sh
./bin/aurora
```

按菜单选择登录、签名安装或仅安装。更完整的步骤、排错和构建发布说明在 [使用说明](https://github.com/Mac-dao/Aurora/blob/main/docs/GUIDE.zh-CN.md)。

## 赞助

Aurora 是免费开源项目。如果它帮到了你，可以在 [爱发电](https://ifdian.net/a/macdao/plan) 支持后续开发。

也可以直接扫码赞赏：

<p align="center">
  <img src="https://github.com/Mac-dao/Aurora/raw/main/docs/sponsor-qr.jpg" alt="微信赞赏码" width="220">
</p>

## 开源许可与致谢

Aurora 基于 [nab138/isideload](https://github.com/nab138/isideload)，使用 MIT License，保留原有的版权声明。修改记录见 [MODIFICATIONS.md](https://github.com/Mac-dao/Aurora/blob/main/MODIFICATIONS.md) 和 [CHANGELOG.md](https://github.com/Mac-dao/Aurora/blob/main/CHANGELOG.md)。

Aurora 由 DSH（DeepSeek Harness）编写，ChatGPT 检查。
