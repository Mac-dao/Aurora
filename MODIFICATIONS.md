# Modifications

> **中文版在下方 ↓**

This repository is based on [nab138/isideload](https://github.com/nab138/isideload) (MIT License) and uses its bundled `aurora` command-line tool.

Adapts to the Apple ID sign-in changes that took effect after 2026-12-25.

## Changes

1. `aurora/src/anisette/remote_v3/mod.rs` and `examples/cli/src/utils/account.rs`:
   client info changed from `27.2.1;26B131` to `26.2.2;25C56`
2. `examples/cli`: account / anisette state moved from Keychain to file storage in `~/Library/Application Support/Aurora/isideload-state` (with a one-time migration from the old local folder). The CLI and GUI share the same state and default Anisette server.
3. `examples/cli`: added an interactive numbered menu, batch `sign` / `sideload`, an install-only command, and a hidden safe `extract` helper used by the GUI for patching and updates.
4. `aurora/src/sideload/archive.rs` and the related signing / install / patch paths: bounded IPA and ZIP validation, header-consistency checks, rejection of symlinks and special file types, path and Unicode / APFS collision checks, a 4 MiB `Info.plist` limit, private (`0700`) workspaces, owner-only file permissions, no-overwrite extraction, and reuse of one validated archive handle for extraction.
5. `aurora/src/sideload/install.rs`: unique `PublicStaging` directories, cooperative cancellation, and cleanup after success, failure, upload error, installation-service connection error, and GUI-triggered cancellation.
6. Signed output names are length-limited and atomically reserved; `--output-dir` is normalized to an absolute path; `FsStorage` creates private files with checked permissions; stale temporary workspaces are cleaned up on startup.
7. `GUI/AuroraApp.swift`: new SwiftUI macOS 14+ front end added on top of the CLI.

The remaining upstream authentication, certificate, signing and installation logic comes from the original isideload authors. See `CHANGELOG.md` for the full list of changes and fixes.

## Aurora GUI

The macOS GUI includes:

- drag/drop or picker-based `.ipa` selection, IPA info cards, validation before signing, multi-file selection, batch sign-only and batch sign-and-install
- multiple-device picker, sign-only and install-only modes, Finder reveal, signing history, logs and finish notifications
- app patching (display name, Bundle ID, icon), multiple Apple ID accounts, and startup online login verification
- an in-app updater with Ed25519-signed packages, bounded download sizes, safe extraction, replacement rollback watchdog and failure cleanup
- 15 languages plus Follow System, system / light / dark appearance and macOS 26+ Liquid Glass effects
- a hidden Developer page with simulations for devices, updates, Liquid Glass, batch signing and sign-in
- security hardening in the GUI: private temporary workspaces, bounded `Info.plist` reads, Keychain status checks, cooperative cancellation and failure-path cleanup

## Release notes

- Added `GUI/AuroraApp.swift`, `GUI/Resources/` (app `Info.plist` and icons) and the `Aurora-1.0.dmg` installer image.
- Added Chinese and English READMEs plus full guides (`docs/GUIDE.md`, `docs/GUIDE.zh-CN.md`) for the GUI app and release process.
- Login / anisette state stays in the per-user Application Support folder and is not bundled in the app, DMG or source repository.
- The prebuilt CLI (`bin/aurora`) is built with path remapping so local home-directory paths are not embedded in it.

## Usage

```sh
cargo build --release -p aurora-cli
# output: target/release/aurora
```

## License

isideload is MIT licensed. This repository keeps the original license and copyright notices.

## Author

Written by DSH (DeepSeek Harness); reviewed by ChatGPT.


---

# 修改说明（中文）

本仓库基于 [nab138/isideload](https://github.com/nab138/isideload)（MIT License），并使用其自带的 `aurora` 命令行工具。

适配 2026-12-25 之后生效的 Apple ID 登录变更。

## 修改内容

1. `aurora/src/anisette/remote_v3/mod.rs` 和 `examples/cli/src/utils/account.rs`：
   client info 从 `27.2.1;26B131` 改为 `26.2.2;25C56`
2. `examples/cli`：账号 / anisette 状态从 Keychain 改为文件存储，位置在 `~/Library/Application Support/Aurora/isideload-state`（会从旧的本地目录一次性迁移）。CLI 和 GUI 共用这份状态和默认 Anisette 服务器。
3. `examples/cli`：新增数字菜单、批量 `sign` / `sideload`、仅安装命令，以及给图形版改包和更新使用的隐藏安全 `extract` 助手。
4. `aurora/src/sideload/archive.rs` 及相关签名 / 安装 / 改包路径：限制 IPA 和 ZIP 大小、校验头一致性、拒绝符号链接和特殊文件类型、检查路径及 Unicode / APFS 冲突、限制 `Info.plist` 为 4 MiB、使用私有（`0700`）临时目录、只保留属主文件权限、不覆盖已有文件，并让校验和解压复用同一个已打开的文件。
5. `aurora/src/sideload/install.rs`：每次安装使用唯一的 `PublicStaging` 目录，支持协作式取消，并在成功、失败、上传出错、安装服务连接失败和图形版取消后清理。
6. 签名输出文件名按长度安全截断并原子占名；`--output-dir` 规范化为绝对路径；`FsStorage` 创建文件时设置并检查私有权限；启动时清理残留的过期临时工作区。
7. `GUI/AuroraApp.swift`：在 CLI 之上新增的 SwiftUI macOS 14+ 图形界面。

其余上游的登录、证书、签名和安装逻辑来自原 isideload 作者。完整修改和修复见 `CHANGELOG.md`。

## Aurora 图形界面

macOS 图形版包含：

- 拖放或选择器选择 `.ipa`、IPA 信息卡、签名前校验、多文件选择、批量仅签名和批量签名安装
- 多设备选择、仅签名和仅安装模式、Finder 定位、签名历史、日志和完成通知
- 改包（显示名、Bundle ID、图标）、多 Apple ID 账号和启动时联网验证登录状态
- 应用内更新器：Ed25519 签名更新包、下载大小限制、安全解压、替换回滚看门狗和失败清理
- 15 种语言及跟随系统、系统 / 浅色 / 深色外观、macOS 26+ 液态玻璃效果
- 隐藏的开发者页，包含设备、更新、液态玻璃、批量签名和登录的模拟测试
- 图形版的安全加固：私有临时目录、限制 `Info.plist` 读取大小、检查 Keychain 返回状态、协作式取消和失败路径清理

## 发布说明

- 新增 `GUI/AuroraApp.swift`、`GUI/Resources/`（App 的 `Info.plist` 和图标）和 `Aurora-1.0.dmg` 安装镜像。
- 新增中英文 README 和完整说明（`docs/GUIDE.md`、`docs/GUIDE.zh-CN.md`），包含图形版及发布流程说明。
- 登录 / anisette 状态保存在各用户的 Application Support 目录，不会打包进 App、DMG 或源码仓库。
- 预编译的命令行（`bin/aurora`）使用路径重映射构建，不会嵌进本机的用户目录路径。

## 使用方法

```sh
cargo build --release -p aurora-cli
# 输出：target/release/aurora
```

## 许可证

isideload 使用 MIT License。本仓库保留原始的许可证和版权声明。

## 作者

由 DSH（DeepSeek Harness）编写，ChatGPT 检查。
